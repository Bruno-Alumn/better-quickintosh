-- macOS Sequoia Window Dragging, Top-Bar Ceiling & Edge-Drag Snapping Engine.
--
-- Features:
--   1. Zero warping / zero jelly deformation: disables hyprimate window deformation,
--      Hyprland magnetic snap, wobble, drag-center, and mouse drag animation.
--   2. Hard macOS top-bar ceiling: floating windows never rest inside the menu bar
--      (while pushing the cursor to the top edge still previews Sequoia Fill!).
--      Resize-safe: resizing from the top edge clamps height cleanly without bouncing.
--   3. Sequoia Edge-Drag Snapping with Glass Highlight Preview (~240 ms edge dwell):
--      - Top edge (center)  -> Floating Fill (uniform 10 px macOS Sequoia margins all around!)
--      - Left / Right edge  -> Left / Right half (10 px outer & between-window margins)
--      - Any of 4 corners   -> Quarter tile (10 px uniform outer & inner margins)
--   4. Sequoia Tear-Off Restore: dragging a snapped/filled window away restores its
--      comfortable pre-snap size centered under your cursor.
--   5. Off-screen guard: never loses a window off the bottom or sides of the display.
local HOME = os.getenv("HOME")

hl.config({
    general = {
        snap = {
            enabled = false,
        },
    },
    decoration = {
        wobble = {
            enabled = false,
        },
    },
    misc = {
        animate_mouse_windowdragging = false,
        animate_manual_resizes = false,
    },
    binds = {
        drag_center_window = false,
    },
})

local function disableHyprimateWarp()
    -- hl.config does not raise on a key it does not know: it files a config error (the red
    -- bar at load, a "Runtime error in lua" notification on every later reload), so pcall
    -- alone does not make this optional. The keys exist only while the plugin is loaded.
    for _, key in ipairs({ "enabled", "movement.enabled", "movement.workspace_movement" }) do
        if hl.get_config("plugin.hyprimate.window." .. key) == nil then return end
    end
    pcall(hl.config, {
        plugin = {
            hyprimate = {
                window = {
                    enabled = false,
                    movement = {
                        enabled = false,
                        workspace_movement = false,
                    },
                },
            },
        },
    })
end
disableHyprimateWarp()
hl.on("config.reloaded", disableHyprimateWarp)

-- Load native C++ zero-frame top-bar ceiling plugin (hooks CDefaultFloatingAlgorithm::setPositionGlobal).
-- Note: hl.plugin.load is declarative in Hyprland's Lua config (CPluginSystem::updateConfigPlugins
-- unloads any config-managed plugin omitted on reload, so omitting it when already loaded causes
-- an infinite load/unload config reload loop).
do
    local ceilingSo = HOME .. "/.local/lib/quickintosh-plugins/macos-topbar-ceiling-v3.so"
    local f = io.open(ceilingSo, "r")
    if f then
        f:close()
        if hl.plugin and type(hl.plugin.load) == "function" then
            pcall(hl.plugin.load, ceilingSo)
        end
    end
end

hl.layer_rule({
    name = "quickintosh-sequoia-snap",
    match = { namespace = "^quickintosh-sequoia-snap$" },
    no_anim = true,
    blur = true,
    ignore_alpha = 0.05,
})

local PREVIEW_FILE = (os.getenv("XDG_RUNTIME_DIR") or "") .. "/sequoia-snap-preview.json"
local DWELL_MS = 240
local EDGE_PX = 18
local CORNER_SPAN_PX = 170
local CANCEL_MARGIN_PX = 58
local TOP_BAR_FALLBACK = 35
local GAP = 10
local TITLEBAR_PX = 56 -- tallest usual header bar (GTK 4 with two lines)
local MIN_VISIBLE_X = 90
local MIN_VISIBLE_BOTTOM = 36

local function writePreview(visible, rect)
    local f = io.open(PREVIEW_FILE, "w")
    if not f then return end
    if visible and rect then
        f:write(string.format('{"visible":true,"x":%d,"y":%d,"w":%d,"h":%d}\n',
            rect.x, rect.y, rect.w, rect.h))
    else
        f:write('{"visible":false}\n')
    end
    f:close()
end

local function vecXY(v)
    if not v then return 0, 0 end
    local okx, vx = pcall(function() return v.x end)
    local oky, vy = pcall(function() return v.y end)
    if okx and oky and type(vx) == "number" and type(vy) == "number" then
        return math.floor(vx + 0.5), math.floor(vy + 0.5)
    end
    if type(v) == "table" then
        return math.floor((v[1] or 0) + 0.5), math.floor((v[2] or 0) + 0.5)
    end
    return 0, 0
end

local function getReserved(m)
    local rL, rT, rR, rB = 0, TOP_BAR_FALLBACK, 0, 0
    if m and m.reserved then
        local function pick(field, idx)
            local ok, v = pcall(function() return m.reserved[field] end)
            if ok and type(v) == "number" then return v end
            local ok2, v2 = pcall(function() return m.reserved[idx] end)
            if ok2 and type(v2) == "number" then return v2 end
            return 0
        end
        rL = math.max(0, math.ceil(pick("left", 1)))
        local top = math.ceil(pick("top", 2))
        rT = (top > 0) and top or TOP_BAR_FALLBACK
        rR = math.max(0, math.ceil(pick("right", 3)))
        rB = math.max(0, math.ceil(pick("bottom", 4)))
    end
    return rL, rT, rR, rB
end

local function getTopBarH(m)
    local _, rT = getReserved(m)
    return rT
end

-- Monitor a window lives on (not the one under the cursor: keyboard snapping, timers and
-- open/close hooks act on windows the pointer may be nowhere near).
local function windowMonitor(w)
    local m = w and w.monitor
    if m and m.width then return m end
    return hl.get_monitor_at_cursor() or hl.get_active_monitor()
end

-- focus_history_id is 0 for the most recent window and -1 for one that was never focused;
-- map the latter to "last" so it can't outrank the front window.
local function focusRank(w)
    local h = w and w.focus_history_id
    return (type(h) == "number" and h >= 0) and h or 999998
end

local function sameWorkspace(a, b)
    -- `id` is nil for special and named workspaces, so compare names.
    return a ~= nil and b ~= nil and a.name ~= nil and a.name == b.name
end

-- `width`/`height` are the panel's untransformed pixels: a 90/270 degree output needs a swap.
local function monitorMetrics(m)
    m = m or hl.get_monitor_at_cursor() or hl.get_active_monitor()
    local sc = (m and m.scale and m.scale > 0) and m.scale or 1.0
    local mx = (m and m.x) or 0
    local my = (m and m.y) or 0
    local mw = math.floor(((m and m.width) or 1920) / sc + 0.5)
    local mh = math.floor(((m and m.height) or 1080) / sc + 0.5)
    local tr = (m and m.transform) or 0
    if tr % 2 == 1 then
        mw, mh = mh, mw
    end
    local resL, topBarH, resR, resB = getReserved(m)
    return mx, my, mw, mh, topBarH, resL, resR, resB
end

local function computeZones(m)
    local mx, my, mw, mh, topBarH, resL, resR, resB = monitorMetrics(m)
    local wx = mx + resL + GAP
    local wy = my + topBarH + GAP
    local ww = mw - resL - resR - GAP * 2
    local wh = mh - topBarH - resB - GAP * 2
    local leftW = math.floor((ww - GAP) / 2)
    local rightW = ww - GAP - leftW
    local topH = math.floor((wh - GAP) / 2)
    local bottomH = wh - GAP - topH
    return {
        mx = mx, my = my, mw = mw, mh = mh, topBarH = topBarH,
        resL = resL, resR = resR, resB = resB, gap = GAP,
        -- Authentic macOS Sequoia "Tiled windows have margins": uniform GAP on all 4 edges & between tiles
        fill         = { x = wx,                y = wy,               w = ww,     h = wh },
        left         = { x = wx,                y = wy,               w = leftW,  h = wh },
        right        = { x = wx + leftW + GAP,  y = wy,               w = rightW, h = wh },
        top          = { x = wx,                y = wy,               w = ww,     h = topH },
        bottom       = { x = wx,                y = wy + topH + GAP,  w = ww,     h = bottomH },
        top_left     = { x = wx,                y = wy,               w = leftW,  h = topH },
        top_right    = { x = wx + leftW + GAP,  y = wy,               w = rightW, h = topH },
        bottom_left  = { x = wx,                y = wy + topH + GAP,  w = leftW,  h = bottomH },
        bottom_right = { x = wx + leftW + GAP,  y = wy + topH + GAP,  w = rightW, h = bottomH },
    }
end

local function detectZone(cx, cy, z, currentShown)
    local rx = cx - z.mx
    local ry = cy - z.my
    local mw, mh = z.mw, z.mh
    local topBarH = z.topBarH or TOP_BAR_FALLBACK
    local edge = currentShown and CANCEL_MARGIN_PX or EDGE_PX
    local topEdge = currentShown and (topBarH + CANCEL_MARGIN_PX) or (topBarH + 10)

    local nearLeft   = rx <= edge
    local nearRight  = rx >= (mw - edge)
    local nearTop    = ry <= topEdge
    local nearBottom = ry >= (mh - edge)

    if not (nearLeft or nearRight or nearTop or nearBottom) then
        return nil
    end

    if (nearLeft and ry <= CORNER_SPAN_PX) or (nearTop and rx <= CORNER_SPAN_PX) then
        return "top_left"
    elseif (nearRight and ry <= CORNER_SPAN_PX) or (nearTop and rx >= mw - CORNER_SPAN_PX) then
        return "top_right"
    elseif (nearLeft and ry >= mh - CORNER_SPAN_PX) or (nearBottom and rx <= CORNER_SPAN_PX) then
        return "bottom_left"
    elseif (nearRight and ry >= mh - CORNER_SPAN_PX) or (nearBottom and rx >= mw - CORNER_SPAN_PX) then
        return "bottom_right"
    elseif nearTop then
        return "fill"
    elseif nearLeft then
        return "left"
    elseif nearRight then
        return "right"
    end
    return nil
end

-- Pre-snap geometry per window address for Sequoia tear-off restore
local preSnapGeom = MACOS_APPS.kept("snapped") -- [addr] = { x, y, w, h, zone }

local function clampWindowBounds(w, m, isResize)
    if not w or not w.address or not w.floating then return false end
    if w.fullscreen and w.fullscreen ~= 0 then return false end
    local wx, wy = vecXY(w.at)
    local ww, wh = vecXY(w.size)
    local mx, my, mw, mh, topBarH = monitorMetrics(m)
    local topFloor = my + topBarH
    local sel = "address:" .. w.address

    if isResize then
        -- Top-edge resize into the menu bar: anchor bottom edge and trim height cleanly
        if wy < topFloor then
            local trim = topFloor - wy
            local nh = math.max(160, wh - trim)
            hl.dispatch(hl.dsp.window.resize({ x = ww, y = nh, exact = true, window = sel }))
            hl.dispatch(hl.dsp.window.move({ x = wx, y = topFloor, exact = true, window = sel }))
            return true
        end
        return false
    end

    local nx, ny = wx, wy
    if ny < topFloor then ny = topFloor end
    local maxY = my + mh - MIN_VISIBLE_BOTTOM
    if ny > maxY then ny = maxY end
    local minX = mx - ww + MIN_VISIBLE_X
    local maxX = mx + mw - MIN_VISIBLE_X
    if nx < minX then nx = minX end
    if nx > maxX then nx = maxX end

    if nx ~= wx or ny ~= wy then
        hl.dispatch(hl.dsp.window.move({ x = nx, y = ny, exact = true, window = sel }))
        return true
    end
    return false
end

-- An app with a smallest size of its own stays larger than the zone. What then hangs over the edge of
-- the display comes in, as on macOS.
local function keepInside(addr)
    hl.timer(function()
        if not preSnapGeom[addr] or MACOS_SNAP.is_dragging() then return end
        for _, w in ipairs(hl.get_windows()) do
            if w.address == addr and w.floating and (w.fullscreen or 0) == 0 then
                local f = computeZones(windowMonitor(w)).fill
                local wx, wy = vecXY(w.at)
                local ww, wh = vecXY(w.size)
                local x, y = math.max(f.x, math.min(wx, f.x + f.w - ww)), math.max(f.y, math.min(wy, f.y + f.h - wh))
                if x ~= wx or y ~= wy then
                    hl.dispatch(hl.dsp.window.move({ x = x, y = y, exact = true, window = "address:" .. addr }))
                end
            end
        end
    end, { timeout = 120, type = "oneshot" })
end

local function applySnap(addr, zoneName, rect, startW, startH, startX, startY, tornOff)
    if not addr or not zoneName or not rect then return end
    local sel = "address:" .. addr
    local w = hl.get_active_window()
    if not w or w.address ~= addr then return end

    local zoomed = not tornOff and not preSnapGeom[addr] and MACOS_WINDOWS and MACOS_WINDOWS.take_zoom(w, true)
    if zoomed then startX, startY, startW, startH = zoomed.x, zoomed.y, zoomed.w, zoomed.h end
    if not preSnapGeom[addr] and startW and startH and startW >= 200 and startH >= 140 then
        preSnapGeom[addr] = { x = startX, y = startY, w = startW, h = startH, zone = zoneName }
    elseif preSnapGeom[addr] then
        preSnapGeom[addr].zone = zoneName
    end

    if w.fullscreen and w.fullscreen ~= 0 then
        hl.dispatch(hl.dsp.window.fullscreen_state({
            internal = 0,
            client = 0,
            action = "set",
            layout_aware = false,
            window = sel,
        }))
    end
    if not w.floating then
        hl.dispatch(hl.dsp.window.float({ action = "enable", window = sel }))
    end
    hl.dispatch(hl.dsp.window.resize({ x = rect.w, y = rect.h, exact = true, window = sel }))
    hl.dispatch(hl.dsp.window.move({ x = rect.x, y = rect.y, exact = true, window = sel }))
    keepInside(addr)
end

-- A saved frame { x, y, w, h } as it fits on the display `w` is on now: x, y, w, h.
local function frameHere(w, saved)
    local z = computeZones(windowMonitor(w))
    local tw = math.min(saved.w, z.mw)
    local th = math.min(saved.h, z.mh - z.topBarH)
    local x, y = saved.x, saved.y
    local midX, midY = (x or 0) + tw / 2, (y or 0) + th / 2
    if not x or not y or midX < z.mx or midX > z.mx + z.mw or midY < z.my or midY > z.my + z.mh then
        -- Unknown origin, or it was on another display: centre on this one.
        x = z.fill.x + math.floor((z.fill.w - tw) / 2)
        y = z.fill.y + math.floor((z.fill.h - th) / 2)
    end
    return x, math.max(z.my + z.topBarH, y), tw, th
end

-- Put a snapped/filled window back to its pre-snap frame. Returns false if it isn't snapped.
local function restorePreSnap(w)
    local pre = w and w.address and preSnapGeom[w.address]
    if not pre or not pre.w or not pre.h then return false end
    preSnapGeom[w.address] = nil
    local x, y, tw, th = frameHere(w, pre)
    local sel = "address:" .. w.address
    hl.dispatch(hl.dsp.window.resize({ x = tw, y = th, window = sel }))
    hl.dispatch(hl.dsp.window.move({ x = x, y = y, window = sel }))
    return true
end

-- Two-stage adaptive drag state (0 timers on wallpaper/dock/popup clicks; 60ms idle watch -> 32ms active drag).
local state = {
    pressed = false,
    dragging = false,
    resizing = false,
    tornOff = false,
    pendingTearOff = nil,
    addr = nil,
    topFloor = 35,
    cachedMonId = nil,
    cachedZones = nil,
    startWx = 0, startWy = 0, startWw = 0, startWh = 0,
    startCx = 0, startCy = 0,
    grabbed = false, -- pressed on the titlebar, or with Cmd held
    origX = nil, origY = nil, -- frame origin to restore to after a snap
    candidateZone = nil,
    dwellMs = 0,
    shownZone = nil,
    shownRect = nil,
}

local watchTimer = nil
local dragTimer = nil

local function resetState()
    if watchTimer then
        watchTimer:set_enabled(false)
    end
    if dragTimer then
        dragTimer:set_enabled(false)
    end
    if state.shownZone then
        writePreview(false)
    end
    state.pressed = false
    state.dragging = false
    state.resizing = false
    state.tornOff = false
    state.pendingTearOff = nil
    state.addr = nil
    state.cachedMonId = nil
    state.cachedZones = nil
    state.candidateZone = nil
    state.dwellMs = 0
    state.shownZone = nil
    state.shownRect = nil
end

local function findWindowAtPoint(cx, cy)
    local m = hl.get_monitor_at_cursor() or hl.get_active_monitor()
    local ws = (m and (m.active_special_workspace or m.active_workspace)) or hl.get_active_workspace()
    if not ws then return nil end
    local wins = hl.get_workspace_windows(ws)
    local active = hl.get_active_window()
    local margin = 6
    if active and active.address and sameWorkspace(active.workspace, ws) and not active.hidden then
        local ax, ay = vecXY(active.at)
        local aw, ah = vecXY(active.size)
        if aw and ah and cx >= ax - margin and cx <= ax + aw + margin and cy >= ay - margin and cy <= ay + ah + margin then
            return active
        end
    end
    local best, bestRank = nil, 999999
    for _, w in ipairs(wins) do
        if w and w.address and not w.hidden and w.visible then
            local wx, wy = vecXY(w.at)
            local ww, wh = vecXY(w.size)
            if ww and wh and cx >= wx - margin and cx <= wx + ww + margin and cy >= wy - margin and cy <= wy + wh + margin then
                local rank = focusRank(w)
                if rank < bestRank then best, bestRank = w, rank end
            end
        end
    end
    return best
end

local function getDragZones()
    local m = hl.get_monitor_at_cursor() or hl.get_active_monitor()
    local mid = m and m.id or -1
    if state.cachedZones and state.cachedMonId == mid then
        return state.cachedZones
    end
    local zones = computeZones(m)
    state.cachedMonId = mid
    state.cachedZones = zones
    return zones
end

local function onDragTick()
    if not state.pressed or not state.dragging then
        if dragTimer then dragTimer:set_enabled(false) end
        return
    end
    local w = hl.get_active_window()
    local c = hl.get_cursor_pos()
    if not w or not w.address or not c then return end
    if state.addr and w.address ~= state.addr then return end

    local wx, wy = vecXY(w.at)
    local cx, cy = vecXY(c)
    local dcx = cx - state.startCx
    local dcy = cy - state.startCy
    local zones = getDragZones()

    -- Sequoia Tear-Off: dragging a snapped/filled window away restores its pre-snap size
    -- WITHOUT fighting Hyprland's C++ grabOffsetX (only resize live if cursor stays on the
    -- restored titlebar; otherwise complete the centered restore cleanly on drop!).
    local savedPre = preSnapGeom[w.address]
    if savedPre and not state.tornOff and (math.abs(dcx) >= 28 or math.abs(dcy) >= 28) then
        state.tornOff = true
        preSnapGeom[w.address] = nil
        state.origX, state.origY = savedPre.x, savedPre.y
        local tw = math.min(savedPre.w, zones.mw - GAP * 2)
        local th = math.min(savedPre.h, zones.mh - zones.topBarH - GAP * 2)
        local grabRelX = cx - wx
        if grabRelX >= 0 and grabRelX <= (tw - 40) then
            hl.dispatch(hl.dsp.window.resize({ x = tw, y = th, exact = true, window = "address:" .. w.address }))
            state.startWw, state.startWh = tw, th
        else
            state.pendingTearOff = { w = tw, h = th }
            state.startWw, state.startWh = tw, th
        end
        return
    end

    -- Top-bar ceiling is enforced natively at 0 ms inside macos-topbar-ceiling.so
    -- (CDefaultFloatingAlgorithm::setPositionGlobal) — no after-the-fact Lua move needed!

    local zone = detectZone(cx, cy, zones, state.shownZone ~= nil)
    if not zone then
        if state.shownZone then
            writePreview(false)
            state.shownZone = nil
            state.shownRect = nil
        end
        state.candidateZone = nil
        state.dwellMs = 0
        return
    end

    local rect = zones[zone]
    if state.shownZone then
        if zone ~= state.shownZone then
            state.shownZone = zone
            state.shownRect = rect
            writePreview(true, rect)
        end
    else
        if zone == state.candidateZone then
            state.dwellMs = state.dwellMs + 32
        else
            state.candidateZone = zone
            state.dwellMs = 32
        end
        if state.dwellMs >= DWELL_MS then
            state.shownZone = zone
            state.shownRect = rect
            writePreview(true, rect)
        end
    end
end

local function onWatchTick()
    if not state.pressed then
        resetState()
        return
    end
    local w = hl.get_active_window()
    local c = hl.get_cursor_pos()
    if not w or not w.address or not c then return end

    local wx, wy = vecXY(w.at)
    local ww, wh = vecXY(w.size)
    local cx, cy = vecXY(c)

    if w.address ~= state.addr then
        state.addr = w.address
        state.startWx, state.startWy, state.startWw, state.startWh = wx, wy, ww, wh
        state.startCx, state.startCy = cx, cy
        state.origX, state.origY = wx, wy
        return
    end

    local dcx = cx - state.startCx
    local dcy = cy - state.startCy
    if math.abs(dcx) < 3 and math.abs(dcy) < 3 and wx == state.startWx and wy == state.startWy and ww == state.startWw and wh == state.startWh then
        return
    end

    -- Detect manual resize early and disable watchTimer completely until release!
    if math.abs(ww - state.startWw) > 2 or math.abs(wh - state.startWh) > 2 then
        state.resizing = true
        preSnapGeom[w.address] = nil
        if watchTimer then watchTimer:set_enabled(false) end
        return
    end

    -- Dragging a maximized (fullscreen=1) window: un-maximize cleanly so it moves immediately!
    if w.fullscreen == 1 and (math.abs(dcx) >= 14 or math.abs(dcy) >= 14) then
        local sel = "address:" .. w.address
        hl.dispatch(hl.dsp.window.fullscreen_state({
            internal = 0, client = 0, action = "set", layout_aware = false, window = sel,
        }))
        -- "enable", not "set": Hyprland reads any unknown action as a toggle, which
        -- tiled an already-floating window in the middle of the drag.
        hl.dispatch(hl.dsp.window.float({ action = "enable", window = sel }))
        -- Snapping from here must restore the un-maximized frame, not the maximized one.
        state.startWw, state.startWh = vecXY(w.size)
        state.origX, state.origY = vecXY(w.at)
        state.dragging = true
        if watchTimer then watchTimer:set_enabled(false) end
        if dragTimer then dragTimer:set_enabled(true) end
        return
    end

    local dwx = wx - state.startWx
    local dwy = wy - state.startWy
    local moved = (math.abs(dwx) >= 5) or (math.abs(dwy) >= 5)
    -- A window under the menu bar cannot follow the pointer up. Only a press on its titlebar (or
    -- Cmd held) is a push, though: selecting text upwards in it filled the screen.
    local pushingTop = state.grabbed and (wy <= state.topFloor + 2) and (dcy <= -6) and (math.abs(dwx - dcx) <= 48)
    local tracksCursor = (math.abs(dwx - dcx) <= 48) and (math.abs(dwy - dcy) <= 48)
    if (moved and tracksCursor) or pushingTop then
        state.dragging = true
        if watchTimer then watchTimer:set_enabled(false) end
        if dragTimer then dragTimer:set_enabled(true) end
        onDragTick()
    end
end

watchTimer = hl.timer(onWatchTick, { timeout = 60, type = "repeat" })
watchTimer:set_enabled(false)
dragTimer = hl.timer(onDragTick, { timeout = 32, type = "repeat" })
dragTimer:set_enabled(false)

hl.bind("mouse:272", function()
    resetState()
    -- A thumbnail of Mission Control: its frame there is no window's own.
    if MACOS_EXPOSE and MACOS_EXPOSE.is_active() then return end
    if MACOS_WINDOWS and MACOS_WINDOWS.has_popup and MACOS_WINDOWS.has_popup() then return end
    local c = hl.get_cursor_pos()
    if not c then return end
    local cx, cy = vecXY(c)
    local m = hl.get_monitor_at_cursor() or hl.get_active_monitor()
    local topFloor = ((m and m.y) or 0) + getTopBarH(m)
    -- Never start drag tracking when clicking inside the top menu bar
    if cy < topFloor then return end

    local hitW = findWindowAtPoint(cx, cy)
    if not hitW or not hitW.address then return end
    -- A fullscreen window does not move, and a game or a menu is not ours to snap.
    if MACOS_APPS.is_fullscreen(hitW) or MACOS_APPS.is_game(hitW) or MACOS_APPS.is_popup(hitW) then return end

    state.pressed = true
    state.dragging = false
    state.resizing = false
    state.tornOff = false
    state.addr = hitW.address
    state.topFloor = topFloor
    state.startWx, state.startWy = vecXY(hitW.at)
    state.startWw, state.startWh = vecXY(hitW.size)
    state.startCx, state.startCy = cx, cy
    state.grabbed = cy - state.startWy <= TITLEBAR_PX or hl.is_key_down("Super_L") or hl.is_key_down("Super_R")
    state.origX, state.origY = state.startWx, state.startWy
    watchTimer:set_enabled(true)
end, { non_consuming = true, transparent = true, ignore_mods = true, description = "Sequoia snap: drag watch start" })

hl.bind("mouse:272", function()
    local snapAddr = state.addr
    local snapZone = state.shownZone
    local snapRect = state.shownRect
    local wasDragging = state.dragging
    local wasResizing = state.resizing
    local pendingTearOff = state.pendingTearOff
    local startX, startY = state.startWx, state.startWy
    local startW, startH = state.startWw, state.startWh
    local origX, origY = state.origX, state.origY
    resetState()

    if snapAddr and not wasDragging and not wasResizing then
        local w = hl.get_active_window()
        if w and w.address == snapAddr then
            local wx, wy = vecXY(w.at)
            local ww, wh = vecXY(w.size)
            if math.abs(ww - startW) > 2 or math.abs(wh - startH) > 2 then
                wasResizing = true
                preSnapGeom[snapAddr] = nil
            elseif math.abs(wx - startX) >= 4 or math.abs(wy - startY) >= 4 then
                wasDragging = true
            end
        end
    end

    if snapAddr and snapZone and snapRect then
        local origW = (pendingTearOff and pendingTearOff.w) or startW
        local origH = (pendingTearOff and pendingTearOff.h) or startH
        applySnap(snapAddr, snapZone, snapRect, origW, origH, origX, origY, pendingTearOff ~= nil)
    elseif snapAddr and (wasDragging or wasResizing) then
        local w = hl.get_active_window()
        local m = (wasResizing and w and windowMonitor(w)) or hl.get_monitor_at_cursor() or hl.get_active_monitor()
        if w and w.address == snapAddr then
            if pendingTearOff and w.floating then
                local c = hl.get_cursor_pos()
                local cx, cy = vecXY(c)
                local mx, my, mw, mh, topBarH = monitorMetrics(m)
                local topFloor = my + topBarH
                local tw, th = pendingTearOff.w, pendingTearOff.h
                local tx = math.max(mx + GAP, math.min(cx - math.floor(tw / 2), mx + mw - tw - GAP))
                local ty = math.max(topFloor, math.min(cy - 18, my + mh - th - GAP))
                local sel = "address:" .. snapAddr
                hl.dispatch(hl.dsp.window.resize({ x = tw, y = th, exact = true, window = sel }))
                hl.dispatch(hl.dsp.window.move({ x = tx, y = ty, exact = true, window = sel }))
            else
                clampWindowBounds(w, m, wasResizing)
            end
            hl.timer(function()
                local w2 = hl.get_active_window()
                if w2 and w2.address == snapAddr then
                    clampWindowBounds(w2, windowMonitor(w2), wasResizing)
                    if MACOS_WINDOWS and MACOS_WINDOWS.remember then
                        MACOS_WINDOWS.remember(snapAddr)
                    end
                end
            end, { timeout = 45, type = "oneshot" })
        end
    end
end, { release = true, non_consuming = true, transparent = true, ignore_mods = true, description = "Sequoia snap: drop into zone" })

-- Cmd+right-drag resizes a window from anywhere in it (hyprland.lua): not snapped any more.
local resized = nil
hl.bind("mouse:273", function()
    resized = nil
    if MACOS_EXPOSE and MACOS_EXPOSE.is_active() then return end
    local c = hl.get_cursor_pos()
    if not c or not next(preSnapGeom) then return end
    local w = findWindowAtPoint(vecXY(c))
    if not w or not w.address or not preSnapGeom[w.address] or (w.fullscreen or 0) ~= 0 then return end
    local ww, wh = vecXY(w.size)
    resized = { addr = w.address, w = ww, h = wh }
end, { non_consuming = true, transparent = true, ignore_mods = true, description = "Sequoia snap: resize start" })
hl.bind("mouse:273", function()
    local was = resized
    resized = nil
    local w = was and hl.get_window("address:" .. was.addr)
    if not w or not w.size or (w.fullscreen or 0) ~= 0 then return end
    local ww, wh = vecXY(w.size)
    if math.abs(ww - was.w) > 2 or math.abs(wh - was.h) > 2 then preSnapGeom[was.addr] = nil end
end, { release = true, non_consuming = true, transparent = true, ignore_mods = true, description = "Sequoia snap: resize end" })

-- When a window closes, macos-windows.lua calls clear_snap: it still has to know that the frame is not its own.

MACOS_SNAP = {
    is_dragging = function() return state.dragging or state.resizing end,
    is_snapped = function(addr) return addr ~= nil and preSnapGeom[addr] ~= nil end,
    get_pre_snap = function(addr) return addr and preSnapGeom[addr] or nil end,
    record_pre_snap = function(w, zoneName)
        if not w or not w.address then return end
        local ww, wh = vecXY(w.size)
        local wx, wy = vecXY(w.at)
        local zoomed = not preSnapGeom[w.address] and MACOS_WINDOWS and MACOS_WINDOWS.take_zoom(w)
        if zoomed then wx, wy, ww, wh = zoomed.x, zoomed.y, zoomed.w, zoomed.h end
        if not preSnapGeom[w.address] and ww >= 200 and wh >= 140 then
            preSnapGeom[w.address] = { x = wx, y = wy, w = ww, h = wh, zone = zoneName }
        elseif preSnapGeom[w.address] then
            preSnapGeom[w.address].zone = zoneName
        end
    end,
    set_pre_snap = function(addr, frame) if addr then preSnapGeom[addr] = frame end end,
    clear_snap = function(addr) if addr then preSnapGeom[addr] = nil end end,
    restore_pre_snap = restorePreSnap,
    frame_here = frameHere,
    keep_inside = keepInside,
    window_monitor = windowMonitor,
    focus_rank = focusRank,
    top_bar_height = getTopBarH,
    clamp_window = clampWindowBounds,
    compute_zones = computeZones,
    gap = GAP,
}

writePreview(false)
hl.exec_cmd(HOME .. "/.config/quickintosh/hypr/start-snap-overlay.sh")
