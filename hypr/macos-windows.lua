-- macOS-style Desktop & Window Parity Module:
--   1. Default floating windows (opening/closing never auto-resizes other windows).
--   2. Per-app resolution & position memory (~/.local/state/quickintosh/window-geometry.tsv)
--      with dialog/popup protection (small popups never stretch or poison main app sizes!)
--      and authentic +28px macOS cascade for duplicate app windows.
--   3. macOS Sonoma/Sequoia "Click Wallpaper to Reveal Desktop" (plus Cmd+F3 / F11):
--      widget-aware (clicking Weather/Music/Tasks/Notes widgets never hides windows!).
--   4. macOS Mission Control / Exposé (3-finger swipe up or Ctrl+Up) with geometry protection.
--   5. Targeted Click-to-Raise (`alter_zorder` on exact clicked window, never raising wrong window!).
--   6. macOS Titlebar Double-Click Zoom (tab-bar safe: never hijacks browser/editor tab clicks!).
--   7. macOS Cmd+Option+H ("Hide Others") & Cmd+Option+W ("Close All Windows of App").

local STATE_DIR = (os.getenv("XDG_STATE_HOME") or (os.getenv("HOME") .. "/.local/state")) .. "/quickintosh"
local STATE_FILE = STATE_DIR .. "/window-geometry.tsv"
local WIDGETS_FILE = (os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/quickintosh/core/widgets.json"
local RUNTIME_DIR = os.getenv("XDG_RUNTIME_DIR")
local HITBOXES_FILE = RUNTIME_DIR and (RUNTIME_DIR .. "/quickintosh-desktop-hitboxes.tsv") or nil
local CLICKS_FILE = RUNTIME_DIR and (RUNTIME_DIR .. "/quickintosh-click-boxes.tsv") or nil
local TOP_BAR_FALLBACK = 35
local DOCK_H = 78
local GAP = 10
local CASCADE_STEP = 28
local MIN_MAIN_W = 460
local MIN_MAIN_H = 300

os.execute('mkdir -p "' .. STATE_DIR .. '"')

-- Default all ordinary windows to floating so new windows never tile/resize existing ones.
hl.window_rule({
    name = "macos-default-float",
    match = { class = ".*" },
    float = true,
})

-- Forward declarations so rememberWindow ALWAYS sees active Exposé / Reveal states!
local reveal = {
    active = false,
    workspaceSel = nil, -- selector to move windows back to
    workspaceName = nil,
    monitorName = nil,
    prevFocusAddr = nil,
    windows = {},
}
local expose = {
    active = false,
    workspaceName = nil,
    monitorName = nil,
    saved = {},
    order = {},
}

local function loadGeometry()
    local map = {}
    local f = io.open(STATE_FILE, "r")
    if not f then return map end
    for line in f:lines() do
        local cls, w, h, x, y = line:match("^(.-)\t(%d+)\t(%d+)\t(-?%d+)\t(-?%d+)$")
        if cls and cls ~= "" then
            w, h, x, y = tonumber(w), tonumber(h), tonumber(x), tonumber(y)
            if w and h and w >= MIN_MAIN_W and h >= MIN_MAIN_H then
                map[cls] = { w = w, h = h, x = x, y = y }
            end
        end
    end
    f:close()
    return map
end

local function saveGeometry(map)
    local keys = {}
    for k in pairs(map) do keys[#keys + 1] = k end
    table.sort(keys)
    local tmp = STATE_FILE .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return false end
    local ok = true
    for _, k in ipairs(keys) do
        local g = map[k]
        ok = f:write(string.format("%s\t%d\t%d\t%d\t%d\n", k, g.w, g.h, g.x, g.y)) and ok
    end
    -- On a full disk the old file is better than half of the new one.
    if f:close() and ok then return (os.rename(tmp, STATE_FILE)) end
    os.remove(tmp)
    return false
end

local function loadDesktopWidgetBoxes()
    local boxes = {}
    local f = io.open(WIDGETS_FILE, "r")
    if not f then return boxes end
    local text = f:read("*all") or ""
    f:close()
    -- Extract the "desktop": [ ... ] array only
    local desktopSection = text:match('"desktop"%s*:%s*(%b[])')
    if not desktopSection then return boxes end
    for obj in desktopSection:gmatch("%b{}") do
        local sz = obj:match('"size"%s*:%s*"([^"]+)"') or "m"
        local x = tonumber(obj:match('"x"%s*:%s*(-?%d+)'))
        local y = tonumber(obj:match('"y"%s*:%s*(-?%d+)'))
        if x and y then
            local w = (sz == "s") and 164 or 340
            local h = (sz == "l") and 340 or 164
            boxes[#boxes + 1] = { x = x, y = y, w = w, h = h }
        end
    end
    return boxes
end

local desktopWidgetBoxes = loadDesktopWidgetBoxes()

local function classOf(w)
    if not w then return nil end
    local c = w.initial_class
    if not c or c == "" then c = w.class end
    if type(c) ~= "string" or c == "" or c:find("[%c]") then return nil end
    return c
end

local SYSTEM_MODAL_TITLES = {
    ["About Quickintosh"] = true,
    ["Quickintosh Calculator"] = true,
    ["Quickintosh Transform"] = true,
    ["Quickintosh File Tray"] = true,
    ["Quickintosh Floating Player"] = true,
    ["Quickintosh Screen Sharing"] = true,
}

local function isSystemModal(w)
    if not w then return true end
    local cls = classOf(w) or ""
    local title = w.title or ""
    if cls:match("^org[.]quickintosh[.]") then return true end
    if cls == "xdg-desktop-portal-gtk" or cls == "xdg-desktop-portal-hyprland" then return true end
    if cls == "org.gnome.Nautilus" and title:match("^Finder — ") then return true end
    if MACOS_APPS.is_pip(w) then return true end
    if SYSTEM_MODAL_TITLES[title] or title:match("^Quickintosh Quick Look") then return true end
    return false
end

-- Apps of the desktop itself. They place themselves, as the other windows of it do, but on a Mac they are
-- apps like any other: in Exposé, and when the others are hidden.
local OWN_APPS = { settings = true, calculator = true, activitymonitor = true }
local function isAppWindow(w)
    if not w then return false end
    local name = (classOf(w) or ""):lower():match("^org[.]quickintosh[.](%w+)$")
    return OWN_APPS[name or ""] or w.title == "Quickintosh Calculator" or not isSystemModal(w)
end

-- English and Spanish: a dialog that is not recognised gets the size of the app's main window.
local DIALOG_TITLES = {
    ["about"] = true, ["preferences"] = true, ["settings"] = true,
    ["acerca de"] = true, ["preferencias"] = true, ["ajustes"] = true, ["configuración"] = true,
}
local DIALOG_PATTERNS = {
    "^open ", "^save ", "^choose ", "^select ", "^confirm", "^warning", "^alert",
    "^error", "^sign in", "^log in", "^print", "^extension:", "^page info", "^about ",
    "^abrir ", "^guardar ", "^elegir ", "^seleccionar ", "^advertencia", "^aviso", "^alerta",
    "^iniciar sesi", "^imprimir", "^extensión:", "^acerca de ",
}

local function isDialogTitle(title)
    if type(title) ~= "string" or title == "" then return false end
    local low = title:lower()
    if DIALOG_TITLES[low] then return true end
    for _, pat in ipairs(DIALOG_PATTERNS) do
        if low:match(pat) then return true end
    end
    return false
end

local function vecXY(v)
    if not v then return nil, nil end
    local okx, vx = pcall(function() return v.x end)
    local oky, vy = pcall(function() return v.y end)
    if okx and oky and type(vx) == "number" and type(vy) == "number" then
        return math.floor(vx + 0.5), math.floor(vy + 0.5)
    end
    if type(v) == "table" and type(v[1]) == "number" and type(v[2]) == "number" then
        return math.floor(v[1] + 0.5), math.floor(v[2] + 0.5)
    end
    return nil, nil
end

-- focus_history_id is 0 for the most recent window and -1 for one that was never focused:
-- rank the latter last instead of first.
local function focusRank(w)
    local h = w and w.focus_history_id
    return (type(h) == "number" and h >= 0) and h or 999998
end

-- `workspace.id` is nil for special and named workspaces in Hyprland 0.57, so never compare
-- it with a number; `special` and `name` always exist.
local function sameWorkspace(a, b)
    return a ~= nil and b ~= nil and a.name ~= nil and a.name == b.name
end

local function workspaceSelector(ws)
    if not ws then return nil end
    if ws.id then return tostring(ws.id) end
    if ws.special then return ws.name end
    return "name:" .. (ws.addressable_name or ws.name)
end

local function cursorMonitor()
    return (hl.get_monitor_at_cursor and hl.get_monitor_at_cursor()) or hl.get_active_monitor()
end

local function monitorOf(w)
    local m = w and w.monitor
    if m and m.width then return m end
    return cursorMonitor()
end

local function monitorBox(m)
    m = m or cursorMonitor()
    local sc = (m and m.scale and m.scale > 0) and m.scale or 1.0
    local mx = (m and m.x) or 0
    local my = (m and m.y) or 0
    local rawW = (m and m.width) or 1920
    local rawH = (m and m.height) or 1080
    local tf = (m and m.transform) or 0
    if tf % 2 == 1 then rawW, rawH = rawH, rawW end
    local mw = math.floor(rawW / sc + 0.5)
    local mh = math.floor(rawH / sc + 0.5)
    local topH = (MACOS_SNAP and MACOS_SNAP.top_bar_height and MACOS_SNAP.top_bar_height(m)) or TOP_BAR_FALLBACK
    return mx, my, mw, mh, topH
end

local function workArea(m)
    m = m or cursorMonitor()
    if MACOS_SNAP and MACOS_SNAP.compute_zones then
        local z = MACOS_SNAP.compute_zones(m)
        if z and z.fill then
            return z.fill.x, z.fill.y, z.fill.w, z.fill.h
        end
    end
    local mx, my, mw, mh, topH = monitorBox(m)
    return mx + GAP, my + topH + GAP, mw - GAP * 2, mh - topH - GAP * 2
end

local function nowMs()
    local f = io.open("/proc/uptime", "r")
    if f then
        local s = f:read("*line")
        f:close()
        local secs = s and tonumber(s:match("^([%d%.]+)"))
        if secs then return math.floor(secs * 1000) end
    end
    return os.time() * 1000
end

local geomMap = loadGeometry()
local geomSaved = true -- false after a full disk: try again with the next window
local restoring = {}
local zoomedPrev = MACOS_APPS.kept("zoomed") -- [addr] = { x, y, w, h, zx, zy, zw, zh } (frame before / after zoom)
local lastFocused = hl.get_active_window and hl.get_active_window() or nil

-- Zoom record of a window, dropped once the user moved or resized the zoomed window: from
-- then on its frame is an ordinary one (remember it, and zoom again on double-click).
local function zoomRecord(w)
    local z = w and w.address and zoomedPrev[w.address]
    if not z then return nil end
    local ax, ay = vecXY(w.at)
    local aw, ah = vecXY(w.size)
    if ax and aw and math.abs(ax - z.zx) <= 24 and math.abs(ay - z.zy) <= 24
        and math.abs(aw - z.zw) <= 24 and math.abs(ah - z.zh) <= 24
    then
        return z
    end
    zoomedPrev[w.address] = nil
    return nil
end

-- Saved positions are absolute. If one belongs to another display, carry it over to the same
-- relative place on `m` rather than letting the clamp push it against an edge. If its display
-- is not there any more, centre it on `m`.
local function translateToMonitor(x, y, w, h, m)
    local cx, cy = x + w / 2, y + h / 2
    local function holds(mon)
        local mx, my, mw, mh = monitorBox(mon)
        return cx >= mx and cx < mx + mw and cy >= my and cy < my + mh, mx, my
    end
    local inside, tx, ty = holds(m)
    if inside then return x, y end
    for _, other in ipairs(hl.get_monitors() or {}) do
        local hit, ox, oy = holds(other)
        if hit then return x - ox + tx, y - oy + ty end
    end
    -- On a display of today, just past its edge: the clamp is right for that.
    for _, other in ipairs(hl.get_monitors() or {}) do
        local mx, my, mw, mh = monitorBox(other)
        if x < mx + mw and x + w > mx and y < my + mh and y + h > my then return x, y end
    end
    local ax, ay, aw, ah = workArea(m)
    return ax + math.floor((aw - math.min(w, aw)) / 2), ay + math.floor((ah - math.min(h, ah)) / 2)
end

local function hasLargerSibling(w, cls, bw, bh)
    for _, other in ipairs(hl.get_windows()) do
        if other.address ~= w.address and classOf(other) == cls then
            local ow, oh = vecXY(other.size)
            if ow and oh and (ow > bw + 120 or oh > bh + 120) then
                return true
            end
        end
    end
    return false
end

local function rememberWindow(w)
    if not w or not w.address or restoring[w.address] then return end
    if expose.active or reveal.active then return end
    if not w.floating or (w.fullscreen and w.fullscreen ~= 0) then return end
    -- Before zoomRecord, which forgets a zoomed window that has another frame now.
    if MACOS_APPS.in_pip and MACOS_APPS.in_pip(w.address) then return end
    if zoomRecord(w) then return end
    if MACOS_SNAP and MACOS_SNAP.is_snapped and MACOS_SNAP.is_snapped(w.address) then return end
    if isSystemModal(w) or isDialogTitle(w.title) or MACOS_APPS.is_popup(w) or MACOS_APPS.is_game(w) then return end
    local cls = classOf(w)
    if not cls then return end
    local bw, bh = vecXY(w.size)
    local bx, by = vecXY(w.at)
    if not bw or not bh or not bx or not by then return end
    -- Never save tiny dialogs/popups as the main application window size
    if bw < MIN_MAIN_W or bh < MIN_MAIN_H or bw > 16384 or bh > 16384 then return end
    if hasLargerSibling(w, cls, bw, bh) then return end

    local _, my, _, mh, topH = monitorBox(monitorOf(w))
    local maxUsableH = mh - topH
    if bh > maxUsableH then bh = maxUsableH end
    if by < my + topH then by = my + topH end

    local prev = geomMap[cls]
    if geomSaved and prev and prev.w == bw and prev.h == bh and prev.x == bx and prev.y == by then
        return
    end
    geomMap[cls] = { w = bw, h = bh, x = bx, y = by }
    geomSaved = saveGeometry(geomMap)
end

local function hasSiblingAt(w, cls, tx, ty)
    for _, other in ipairs(hl.get_windows()) do
        if other.address ~= w.address and other.floating and classOf(other) == cls then
            local ox, oy = vecXY(other.at)
            if ox and oy and math.abs(ox - tx) <= 16 and math.abs(oy - ty) <= 16 then
                return true
            end
        end
    end
    return false
end

local BASELINE_LAYERS = {
    ["quickshell:wallpaper"] = true,
    ["quickshell:desktop"] = true,
    ["quickshell:desktop-info"] = true, -- Get Info: a click on a window closes it
    ["quickshell"] = true,
    ["quickshell:dock"] = true,
    ["quickintosh-dock-edge"] = true, -- the strip that calls the Dock over to another display
    ["qs-notifications"] = true,
    ["quickintosh-drag-basket"] = true,
    ["quickintosh-sequoia-snap"] = true,
    ["quickintosh-screen-corners"] = true,
    ["quickintosh:desktop-input"] = true,    -- the wallpaper's menu, on displays without icons
    ["quickintosh:dock-inset"] = true,       -- keeps the Dock's strip free
    ["qs-island"] = true,                    -- stays while music plays; its dashboard is a layer of its own
    ["quickintosh:stage-manager"] = true,
    ["quickintosh:recording-control"] = true,
    ["quickintosh:scroll-tools"] = true,
    ["quickintosh-fullscreen-privacy"] = true,
    ["quickintosh:notification-banners"] = true,
    ["quickintosh:pinned-capture"] = true,   -- pictures pinned to the screen, and the camera
    ["quickshell:osd"] = true,               -- volume, brightness
    ["quickshell:batteryosd"] = true,
    ["quickintosh:window-genie"] = true,
    ["quickintosh:capture-flash"] = true,
    ["quickintosh-inteligence-glow"] = true,
}

-- Those of them that take clicks in front of the windows: anywhere, or only in the parts that the shell writes
-- down (ClickBoxes.qml). A click there is for the shell alone, but Hyprland calls the handlers below as well.
local CLICK_LAYERS = {
    ["quickintosh:notification-banners"] = "parts",
    ["quickshell:batteryosd"] = "parts",
    ["quickintosh:recording-control"] = "all",
    ["quickintosh:scroll-tools"] = "all",
    ["quickintosh-drag-basket"] = "all",
    ["quickshell:dock"] = "parts",
    ["qs-island"] = "parts",
    ["quickintosh:stage-manager"] = "parts",
    ["quickintosh:pinned-capture"] = "parts",
}

local function within(cx, cy, x, y, w, h)
    return cx >= x and cx < x + w and cy >= y and cy < y + h
end

-- "LAYER<TAB>DISPLAY<TAB>X<TAB>Y<TAB>W<TAB>H", from the corner of the layer.
local function clickParts()
    local parts = {}
    local f = CLICKS_FILE and io.open(CLICKS_FILE, "r")
    if not f then return parts end
    for line in f:lines() do
        local key, x, y, w, h = line:match("^([^\t]+\t[^\t]+)\t(-?%d+)\t(-?%d+)\t(%d+)\t(%d+)$")
        if key then
            parts[key] = parts[key] or {}
            table.insert(parts[key], { x = tonumber(x), y = tonumber(y), w = tonumber(w), h = tonumber(h) })
        end
    end
    f:close()
    return parts
end

local function pointOnShell(cx, cy)
    local parts
    local ok, layers = pcall(hl.get_layers)
    for _, l in ipairs(ok and type(layers) == "table" and layers or {}) do
        local taking = l.mapped ~= false and l.x and CLICK_LAYERS[l.namespace]
        if taking == "all" then
            if within(cx, cy, l.x, l.y, l.w, l.h) then return true end
        elseif taking then
            parts = parts or clickParts()
            for _, b in ipairs(parts[l.namespace .. "\t" .. (l.monitor and l.monitor.name or "")] or {}) do
                if within(cx, cy, l.x + b.x, l.y + b.y, b.w, b.h) then return true end
            end
        end
    end
    return false
end

-- The island opens downwards over the wallpaper, and only it knows how far: leave clicks around it alone.
local function pointNearIsland(cx, cy, mon)
    local mx, my, mw = monitorBox(mon)
    if math.abs(cx - (mx + mw / 2)) > 280 or cy - my > 240 then return false end
    local ok, layers = pcall(hl.get_layers)
    for _, l in ipairs(ok and type(layers) == "table" and layers or {}) do
        if l.namespace == "qs-island" and l.mapped ~= false
            and (not mon or not l.monitor or l.monitor.name == mon.name) then return true end
    end
    return false
end

-- Asked each time, not remembered: Hyprland says "layer.closed" while the layer is still mapped, so
-- what was noted then was that the panel is open, until another one opened or closed.
local function hasPopupLayerOpen()
    local ok, layers = pcall(hl.get_layers)
    for _, l in ipairs(ok and type(layers) == "table" and layers or {}) do
        local okns, ns = pcall(function() return l.mapped ~= false and l.namespace end)
        if okns and type(ns) == "string" and ns ~= "" and not BASELINE_LAYERS[ns]
            and not ns:match("^quickintosh%-hot%-corner%-") then
            return true
        end
    end
    return false
end

-- After a click on it, the desktop may have the keyboard while Hyprland still calls a window active.
local function desktopTakesKeys()
    local ok, layers = pcall(hl.get_layers)
    for _, l in ipairs(ok and type(layers) == "table" and layers or {}) do
        if l.namespace == "quickshell:desktop" and l.mapped and l.keyboard_interactivity ~= 0 then return true end
    end
    return false
end

local function pointHitsDesktopItem(cx, cy, mx, my, topH)
    -- Prefer live icon + widget hitboxes published by DesktopLayer.qml (monitor-relative px).
    -- "monitor<TAB>NAME" says whose: the other displays have no icons.
    local f = HITBOXES_FILE and io.open(HITBOXES_FILE, "r")
    if f then
        local rx = cx - mx
        local ry = cy - my
        local hit = false
        local here = hl.get_monitor_at(cx, cy)
        for line in f:lines() do
            local owner = line:match("^monitor\t(.+)$")
            if owner and here and here.name ~= owner then break end
            local bx, by, bw, bh = line:match("^(-?%d+)\t(-?%d+)\t(%d+)\t(%d+)$")
            if bx then
                bx, by, bw, bh = tonumber(bx), tonumber(by), tonumber(bw), tonumber(bh)
                if rx >= bx - 6 and rx <= bx + bw + 6 and ry >= by - 6 and ry <= by + bh + 6 then
                    hit = true
                    break
                end
            end
        end
        f:close()
        return hit
    end
    -- Fallback before Quickshell writes the hitbox file: static widgets.json boxes
    local rx = cx - mx
    local ry = cy - (my + topH)
    for _, b in ipairs(desktopWidgetBoxes) do
        if rx >= b.x - 8 and rx <= b.x + b.w + 8 and ry >= b.y - 8 and ry <= b.y + b.h + 8 then
            return true
        end
    end
    return false
end

local function pointHitsVisibleWindow(cx, cy, ws)
    if not ws then return nil end
    local wins = hl.get_workspace_windows(ws)
    local active = hl.get_active_window()
    if active and active.address and sameWorkspace(active.workspace, ws) and not active.hidden then
        local ax, ay = vecXY(active.at)
        local aw, ah = vecXY(active.size)
        if ax and ay and aw and ah and cx >= ax and cx <= ax + aw and cy >= ay and cy <= ay + ah then
            return active
        end
    end
    local best, bestHist = nil, 999999
    for _, w in ipairs(wins) do
        if w and w.address and not w.hidden then
            local ax, ay = vecXY(w.at)
            local aw, ah = vecXY(w.size)
            if ax and ay and aw and ah and cx >= ax and cx <= ax + aw and cy >= ay and cy <= ay + ah then
                local rank = focusRank(w)
                if rank < bestHist then
                    best = w
                    bestHist = rank
                end
            end
        end
    end
    return best
end

-- Window under the pointer on the pointer's own display; an open special workspace is on top.
local function windowAtCursor(cx, cy, m)
    if not m then return pointHitsVisibleWindow(cx, cy, hl.get_active_workspace()) end
    return pointHitsVisibleWindow(cx, cy, m.active_special_workspace)
        or pointHitsVisibleWindow(cx, cy, m.active_workspace)
end

local exitExpose -- defined with Exposé below

-- ============================================================================
-- macOS Sonoma/Sequoia "Click Wallpaper to Reveal Desktop" (plus Cmd+F3 / F11)
-- ============================================================================
local function enterRevealDesktop()
    -- Hide the windows at their real frames, not at their Exposé thumbnails.
    if expose.active then exitExpose(nil) end
    local ws = hl.get_active_workspace()
    if not ws or ws.special then return false end
    local wins = hl.get_workspace_windows(ws)
    local toHide = {}
    local active = hl.get_active_window()
    local activeAddr = active and active.address or nil

    for _, w in ipairs(wins) do
        if w and w.address and not w.hidden and not w.pinned then
            local ax, ay = vecXY(w.at)
            local aw, ah = vecXY(w.size)
            toHide[#toHide + 1] = {
                addr = w.address,
                x = ax, y = ay, w = aw, h = ah,
                floating = w.floating,
                fullscreen = w.fullscreen or 0,
            }
        end
    end
    if #toHide == 0 then return false end

    reveal.active = true
    reveal.workspaceSel = workspaceSelector(ws)
    reveal.workspaceName = ws.name
    reveal.monitorName = ws.monitor and ws.monitor.name or nil
    reveal.prevFocusAddr = activeAddr
    reveal.windows = toHide

    for _, item in ipairs(toHide) do
        hl.dispatch(hl.dsp.window.move({
            workspace = "special:desktop_reveal",
            follow = false,
            window = "address:" .. item.addr,
        }))
    end
    return true
end

-- `noFocus`: put the windows back without focusing one (the user moved to another Space).
local function exitRevealDesktop(keepNewWindowAddr, noFocus)
    if not reveal.active then return false end
    local targetWs = reveal.workspaceSel
    local prevFocus = reveal.prevFocusAddr
    local items = reveal.windows
    reveal.active = false
    reveal.workspaceSel = nil
    reveal.workspaceName = nil
    reveal.monitorName = nil
    reveal.prevFocusAddr = nil
    reveal.windows = {}

    if not targetWs then return false end
    local existing = {}
    for _, w in ipairs(hl.get_windows()) do
        if w and w.address then existing[w.address] = true end
    end

    for _, item in ipairs(items) do
        if existing[item.addr] then
            local sel = "address:" .. item.addr
            restoring[item.addr] = true
            hl.dispatch(hl.dsp.window.move({
                workspace = targetWs,
                follow = false,
                window = sel,
            }))
            if item.floating and item.w and item.h and item.x and item.y and item.fullscreen == 0 then
                hl.dispatch(hl.dsp.window.resize({ x = item.w, y = item.h, exact = true, window = sel }))
                hl.dispatch(hl.dsp.window.move({ x = item.x, y = item.y, exact = true, window = sel }))
            end
            restoring[item.addr] = nil
        end
    end

    if keepNewWindowAddr and existing[keepNewWindowAddr] then
        local sel = "address:" .. keepNewWindowAddr
        hl.dispatch(hl.dsp.window.move({ workspace = targetWs, follow = false, window = sel }))
    end
    if noFocus then return true end
    local focusTarget = (keepNewWindowAddr and existing[keepNewWindowAddr]) and keepNewWindowAddr
        or ((prevFocus and existing[prevFocus]) and prevFocus or nil)
    if focusTarget then
        hl.dispatch(hl.dsp.focus({ window = "address:" .. focusTarget }))
        hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = "address:" .. focusTarget }))
    end
    return true
end

local function rescueStrandedRevealWindows()
    local ws = hl.get_active_workspace()
    local targetWs = (ws and not ws.special and workspaceSelector(ws)) or "1"
    local rescued = false
    for _, w in ipairs(hl.get_windows()) do
        if w and w.address and w.workspace and w.workspace.name == "special:desktop_reveal" then
            hl.dispatch(hl.dsp.window.move({
                workspace = targetWs,
                follow = false,
                window = "address:" .. w.address,
            }))
            rescued = true
        end
    end
    return rescued
end

local function toggleRevealDesktop()
    if reveal.active then
        exitRevealDesktop(nil)
    elseif rescueStrandedRevealWindows() then
        return
    else
        enterRevealDesktop()
    end
end

-- Rescue any windows left in special:desktop_reveal if Hyprland reloaded Lua state mid-reveal.
rescueStrandedRevealWindows()

MACOS_REVEAL = {
    toggle = toggleRevealDesktop,
    enter = enterRevealDesktop,
    exit = function(addr) return exitRevealDesktop(addr) end,
    is_active = function() return reveal.active end,
}

-- ============================================================================
-- Native macOS Mission Control / Exposé (3-finger swipe up or Ctrl+Up)
-- ============================================================================
local exposeEscape, exposeClick -- Escape and the mouse button, taken from the apps only while Exposé is open
exitExpose = function(focusAddr)
    if not expose.active then return false end
    if exposeEscape then exposeEscape:set_enabled(false) end
    if exposeClick then exposeClick:set_enabled(false) end
    local saved = expose.saved
    local order = expose.order
    local display = nil -- the one it was on, as long as that is there
    for _, m in ipairs(hl.get_monitors()) do
        if m.name == expose.monitorName then display = m.name end
    end
    expose.active = false
    expose.workspaceName = nil
    expose.monitorName = nil
    expose.saved = {}
    expose.order = {}

    local existing = {}
    for _, w in ipairs(hl.get_windows()) do
        if w and w.address then existing[w.address] = w end
    end
    for _, addr in ipairs(order) do
        local g = saved[addr]
        if g and existing[addr] then
            local sel = "address:" .. addr
            restoring[addr] = true
            if g.w and g.h and g.x and g.y then
                local x, y, gw, gh = g.x, g.y, g.w, g.h
                -- Sent to another display meanwhile: its old place is on this one.
                local on = monitorOf(existing[addr])
                if display and on and on.name ~= display then
                    x, y, gw, gh = MACOS_SNAP.frame_here(existing[addr], g)
                end
                hl.dispatch(hl.dsp.window.resize({ x = gw, y = gh, exact = true, window = sel }))
                hl.dispatch(hl.dsp.window.move({ x = x, y = y, exact = true, window = sel }))
            end
            if not g.floating then
                hl.dispatch(hl.dsp.window.float({ action = "disable", window = sel }))
            end
            if g.fullscreen ~= 0 or g.fullscreenClient ~= 0 then
                hl.dispatch(hl.dsp.window.fullscreen_state({
                    internal = g.fullscreen, client = g.fullscreenClient,
                    action = "set", layout_aware = false, window = sel,
                }))
                -- fullscreen_state turns sync off when the modes differ (see toggleDecoratedZoom).
                hl.dispatch(hl.dsp.window.set_prop({ prop = "sync_fullscreen", value = "1", window = sel }))
            end
            restoring[addr] = nil
        end
    end
    if focusAddr and existing[focusAddr] then
        hl.dispatch(hl.dsp.focus({ window = "address:" .. focusAddr }))
        hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = "address:" .. focusAddr }))
    end
    return true
end

-- The shell's own overview (Show All Windows, the Spaces tile) is another kind of Mission Control.
local missionAsked = nil -- it takes the shell a moment to show it
local function askMission(name)
    local asked = name == "mission-open" and {} or nil
    missionAsked = asked
    -- Not from the shortcut itself: Hyprland runs one that sent a global again when its key is let go.
    hl.timer(function() hl.dispatch(hl.dsp.global("quickintosh:" .. name)) end, { timeout = 1, type = "oneshot" })
    hl.timer(function() if missionAsked == asked then missionAsked = nil end end, { timeout = 600, type = "oneshot" })
end

local function overviewOpen()
    if missionAsked then return true end
    for _, l in ipairs(hl.get_layers()) do
        if l.mapped and l.namespace == "quickintosh:workspace-overview" then return true end
    end
    return false
end

-- Whether Stage Manager keeps windows of a Space beside the stage. Only the shell can show those.
local function hasStaged(ws)
    for _, w in ipairs(ws.id and hl.get_windows() or {}) do
        if w.workspace and w.workspace.name == "special:qistage_" .. ws.id then return true end
    end
    return false
end

local function enterExpose(onlyAddrs)
    if expose.active or overviewOpen() then return true end
    if reveal.active then exitRevealDesktop(nil) end
    local wanted = nil
    if type(onlyAddrs) == "table" and #onlyAddrs > 0 then
        wanted = {}
        for _, a in ipairs(onlyAddrs) do
            if type(a) == "string" and a ~= "" then
                wanted[a:lower()] = true
            end
        end
    end

    local ws = hl.get_active_workspace()
    if not ws or ws.special then return false end
    if not wanted and hasStaged(ws) then
        askMission("mission-open")
        return true
    end

    -- For App Exposé (filtered by addresses), if none of the app's windows are on the
    -- active workspace, jump to the regular workspace holding its first window first.
    if wanted then
        local onActive = false
        local fallbackWs = nil
        for _, w in ipairs(hl.get_windows()) do
            if w and w.address and wanted[w.address:lower()] and not w.hidden and w.workspace then
                if sameWorkspace(w.workspace, ws) then
                    onActive = true
                    break
                elseif not w.workspace.special and not fallbackWs then
                    fallbackWs = workspaceSelector(w.workspace)
                end
            end
        end
        if not onActive and fallbackWs then
            hl.dispatch(hl.dsp.focus({ workspace = fallbackWs }))
            ws = hl.get_active_workspace() or ws
        end
    end

    local wins = hl.get_workspace_windows(ws)
    local list = {}
    for _, w in ipairs(wins) do
        if w and w.address and not w.hidden and isAppWindow(w) then
            if (not wanted) or wanted[w.address:lower()] then
                list[#list + 1] = w
            end
        end
    end
    if #list == 0 then return false end

    local wx, wy, ww, wh = workArea(ws.monitor)
    local pad = 18
    local n = #list
    local cols = math.ceil(math.sqrt(n))
    local rows = math.ceil(n / cols)
    local cellW = math.floor((ww - pad * (cols + 1)) / cols)
    local cellH = math.floor((wh - pad * (rows + 1)) / rows)

    expose.active = true
    expose.workspaceName = ws.name
    expose.monitorName = ws.monitor and ws.monitor.name or nil
    expose.saved = {}
    expose.order = {}

    for i, w in ipairs(list) do
        local fs, fsClient = w.fullscreen or 0, w.fullscreen_client or 0
        if fs ~= 0 or fsClient ~= 0 then
            -- Hyprland refuses to move or resize fullscreen/maximized windows.
            hl.dispatch(hl.dsp.window.fullscreen_state({
                internal = 0, client = 0, action = "set", layout_aware = false,
                window = "address:" .. w.address,
            }))
        end
        local ax, ay = vecXY(w.at)
        local aw, ah = vecXY(w.size)
        expose.saved[w.address] = {
            x = ax, y = ay, w = aw, h = ah, floating = w.floating,
            fullscreen = fs, fullscreenClient = fsClient,
        }
        expose.order[#expose.order + 1] = w.address

        local idx = i - 1
        local col = idx % cols
        local row = math.floor(idx / cols)
        local rowCount = (row == rows - 1) and (n - row * cols) or cols
        local rowW = rowCount * cellW + (rowCount - 1) * pad
        local startX = wx + math.floor((ww - rowW) / 2)
        local tx = startX + col * (cellW + pad)
        local ty = wy + pad + row * (cellH + pad)

        local sel = "address:" .. w.address
        restoring[w.address] = true
        if not w.floating then
            hl.dispatch(hl.dsp.window.float({ action = "enable", window = sel }))
        end
        hl.dispatch(hl.dsp.window.resize({ x = cellW, y = cellH, exact = true, window = sel }))
        hl.dispatch(hl.dsp.window.move({ x = tx, y = ty, exact = true, window = sel }))
        restoring[w.address] = nil
    end
    -- A window larger than its cell, since it gets no smaller, stays in the middle of it: among many that
    -- was under the menu bar. Some say only later how small they get.
    local saved = expose.saved
    local function keepInside()
        if not expose.active or expose.saved ~= saved then return end
        for _, w in ipairs(list) do
            local now = hl.get_window("address:" .. w.address)
            local x, y = vecXY(now and now.at)
            local aw, ah = vecXY(now and now.size)
            if x and aw and now.workspace and now.workspace.name == expose.workspaceName and (aw > cellW or ah > cellH) then
                local nx = math.max(wx, math.min(x, wx + ww - aw))
                local ny = math.max(wy, math.min(y, wy + wh - ah))
                if nx ~= x or ny ~= y then
                    hl.dispatch(hl.dsp.window.move({ x = nx, y = ny, exact = true, window = "address:" .. w.address }))
                end
            end
        end
    end
    keepInside()
    hl.timer(keepInside, { timeout = 200, type = "oneshot" })
    if exposeEscape then exposeEscape:set_enabled(true) end
    if exposeClick then exposeClick:set_enabled(true) end
    return true
end

local function toggleExpose()
    if overviewOpen() then
        askMission("mission-close")
    elseif expose.active then
        exitExpose(nil)
    else
        enterExpose()
    end
end

MACOS_EXPOSE = {
    toggle = toggleExpose,
    enter = enterExpose,
    exit = function(addr) return exitExpose(addr) end,
    is_active = function() return expose.active end,
    -- { x, y, w, h } of a window that is a thumbnail now, or nil
    frame_of = function(addr) return expose.active and expose.saved[addr] or nil end,
}

-- With its last window closed, minimized, hidden or sent away, Exposé would only keep Escape and the next
-- click. Deferred like the one below: a closing window is still in the list.
local function endEmptyExpose()
    if not expose.active then return end
    hl.timer(function()
        if not expose.active then return end
        for _, w in ipairs(hl.get_windows()) do
            if expose.saved[w.address] and not w.hidden and w.workspace and w.workspace.name == expose.workspaceName then return end
        end
        exitExpose(nil)
    end, { timeout = 15, type = "oneshot" })
end

-- Leaving the Space (swipe, Ctrl+arrow, Dock click) ends Exposé / Show Desktop. Deferred: the
-- event fires in the middle of the switch, where moving windows is not safe.
hl.on("workspace.active", function(ws)
    if not ws or not (expose.active or reveal.active) then return end
    local name, mon = ws.name, ws.monitor and ws.monitor.name or nil
    hl.timer(function()
        if expose.active and name ~= expose.workspaceName and (not mon or mon == expose.monitorName) then
            exitExpose(nil)
        end
        if reveal.active and name ~= reveal.workspaceName and (not mon or mon == reveal.monitorName) then
            exitRevealDesktop(nil, true)
        end
    end, { timeout = 15, type = "oneshot" })
end)

hl.bind("CTRL + up", toggleExpose, { description = "Mac: Mission Control (Exposé)" })
exposeEscape = hl.bind("Escape", function() exitExpose(nil) end)
if exposeEscape then exposeEscape:set_enabled(false) else hl.unbind("Escape") end

-- ============================================================================
-- macOS Double-Click Titlebar -> Zoom / Restore Exact Geometry (Non-Tabbed Apps)
-- ============================================================================
local function toggleTitlebarZoom(w)
    if not w or not w.address or not w.floating then return end
    if w.fullscreen and w.fullscreen ~= 0 then return end
    local sel = "address:" .. w.address
    local prev = zoomRecord(w)
    local snap = MACOS_SNAP and MACOS_SNAP.get_pre_snap and MACOS_SNAP.get_pre_snap(w.address)
    if snap and snap.zone == "fill" and MACOS_SNAP.restore_pre_snap(w) then
        -- Filled by keyboard or edge drag: double-click un-fills, like the green button.
        zoomedPrev[w.address] = nil
    elseif prev then
        zoomedPrev[w.address] = nil
        local px, py, pw, ph = MACOS_SNAP.frame_here(w, prev)
        hl.dispatch(hl.dsp.window.resize({ x = pw, y = ph, exact = true, window = sel }))
        hl.dispatch(hl.dsp.window.move({ x = px, y = py, exact = true, window = sel }))
    else
        local ax, ay = vecXY(w.at)
        local aw, ah = vecXY(w.size)
        if not ax or not ay or not aw or not ah then return end
        local wx, wy, ww, wh = workArea(monitorOf(w))
        zoomedPrev[w.address] = { x = ax, y = ay, w = aw, h = ah, zx = wx, zy = wy, zw = ww, zh = wh }
        hl.dispatch(hl.dsp.window.resize({ x = ww, y = wh, exact = true, window = sel }))
        hl.dispatch(hl.dsp.window.move({ x = wx, y = wy, exact = true, window = sel }))
        -- Apps with size limits settle on another frame: compare against that one later.
        local rec = zoomedPrev[w.address]
        hl.timer(function()
            local zx, zy = vecXY(w.at)
            local zw, zh = vecXY(w.size)
            if zx and zw and zoomedPrev[w.address] == rec then
                rec.zx, rec.zy, rec.zw, rec.zh = zx, zy, zw, zh
            end
        end, { timeout = 120, type = "oneshot" })
    end
    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = sel }))
end

local clickTrack = {
    downX = 0, downY = 0, downTime = 0,
    hadPopup = false,
    ignored = true,
    hitWinAddr = nil,
    inTitlebar = false,
    lastTbTime = 0, lastTbAddr = nil, lastTbX = 0, lastTbY = 0,
}

hl.bind("mouse:272", function()
    clickTrack.ignored = true
    clickTrack.overview = expose.active
    clickTrack.hitWinAddr = nil
    clickTrack.inTitlebar = false
    clickTrack.hadPopup = hasPopupLayerOpen()
    if clickTrack.hadPopup then return end

    local c = hl.get_cursor_pos()
    if not c then return end
    local cx, cy = vecXY(c)
    if not cx or not cy then return end
    clickTrack.downX = cx
    clickTrack.downY = cy

    local mon = cursorMonitor()
    local mx, my, mw, mh, topH = monitorBox(mon)
    if cy < my + topH then return end
    local onShell = pointOnShell(cx, cy)
    if onShell and not expose.active then return end -- there any click is for ending it

    local hitW = not onShell and windowAtCursor(cx, cy, mon) or nil
    if hitW and hitW.address then
        clickTrack.hitWinAddr = hitW.address
        clickTrack.winX, clickTrack.winY = vecXY(hitW.at)
        -- Authentic macOS click-to-focus & raise ONLY on the exact clicked window
        local curActive = hl.get_active_window()
        -- (Hyprland itself does nothing for a click on the window it calls active.)
        if not curActive or curActive.address ~= hitW.address or desktopTakesKeys() then
            hl.dispatch(hl.dsp.focus({ window = "address:" .. hitW.address }))
        end
        if MACOS_APPS.is_fullscreen(hitW) then return end -- no titlebar, nothing to raise
        if hitW.floating then
            hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = "address:" .. hitW.address }))
        end
        if not MACOS_APPS.has_top_tabs(hitW) and not MACOS_APPS.is_game(hitW) then
            local ax, ay = vecXY(hitW.at)
            local aw, _ = vecXY(hitW.size)
            if hitW.floating and ax and ay and aw then
                local relX = cx - ax
                local relY = cy - ay
                if relY >= 0 and relY <= 34 and relX >= 80 and relX <= (aw - 150) then
                    clickTrack.inTitlebar = true
                end
            end
        end
        if clickTrack.inTitlebar or expose.active then
            clickTrack.ignored = false
            clickTrack.downTime = nowMs()
        end
    else
        local ry = cy - my
        if expose.active or (ry > topH and ry < (mh - DOCK_H) and not pointHitsDesktopItem(cx, cy, mx, my, topH)
            and not pointNearIsland(cx, cy, mon)) then
            clickTrack.ignored = false
            clickTrack.downTime = nowMs()
        end
    end
end, { non_consuming = true, transparent = true, ignore_mods = true, description = "macOS: desktop & titlebar click down" })

-- A click that chooses a window in Exposé is not one for the app: it pressed whatever button was under
-- the pointer. Hyprland keeps the release from the app too, so what is not on a thumbnail (the menu bar,
-- the Dock, a panel, a window on another display, a password dialog) gets both from here.
exposeClick = hl.bind("mouse:272", function()
    clickTrack.passed = clickTrack.hadPopup or not expose.saved[clickTrack.hitWinAddr or ""]
    if not clickTrack.passed then return end
    local mods = {} -- Ctrl+click opens a menu
    for _, m in ipairs({ { "CTRL", "Control_L", "Control_R" }, { "SHIFT", "Shift_L", "Shift_R" }, { "ALT", "Alt_L", "Alt_R" } }) do
        if hl.is_key_down(m[2]) or hl.is_key_down(m[3]) then mods[#mods + 1] = m[1] end
    end
    clickTrack.mods = table.concat(mods, " ")
    hl.dispatch(hl.dsp.send_key_state({ mods = clickTrack.mods, key = "mouse:272", state = "down" }))
end, { transparent = true, ignore_mods = true, description = "Mac: Choose a window in Exposé" })
if exposeClick then exposeClick:set_enabled(false) end

-- Cmd+drag moves a window (hyprland.lua), and that binding keeps the press from the app. Let go where it
-- went down, it was a click: hand it over with the Ctrl that Linux apps expect where a Mac has Cmd: a link
-- in a new tab, one more selected file. (`click` bindings need binds.drag_threshold, and that leaves every
-- dragged window behind the pointer by the first step it took.) `send_shortcut` would send only the
-- release here, and a `window` would move the pointer to that window's corner. `transparent`, because
-- the drag binding switches off every other one of the chord until the button is up.
local CLICK_PX = 4
for shift, mods in pairs({ [""] = "CTRL", ["SHIFT + "] = "CTRL SHIFT" }) do
    hl.bind("SUPER + " .. shift .. "mouse:272", function()
        if clickTrack.overview then return end -- it chose a window, and that is all it does
        -- With no window there, the desktop or the Dock got the press itself; see DesktopIcon.qml.
        local w = clickTrack.hitWinAddr and hl.get_window("address:" .. clickTrack.hitWinAddr)
        local x, y = vecXY(hl.get_cursor_pos())
        if not w or MACOS_APPS.is_game(w) or not x then return end
        if math.abs(x - clickTrack.downX) > CLICK_PX or math.abs(y - clickTrack.downY) > CLICK_PX then return end
        local wx, wy = vecXY(w.at)
        if w.floating and clickTrack.winX and (wx ~= clickTrack.winX or wy ~= clickTrack.winY) then -- the hand shook
            hl.dispatch(hl.dsp.window.move({ x = clickTrack.winX, y = clickTrack.winY, exact = true, window = "address:" .. w.address }))
        end
        hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = "mouse:272", state = "down" }))
        hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = "mouse:272", state = "up" }))
    end, { release = true, non_consuming = true, transparent = true, description = "Cmd+click for the app" .. (shift ~= "" and " (Shift)" or "") })
end

hl.bind("mouse:272", function()
    if clickTrack.passed then
        clickTrack.passed = false
        hl.dispatch(hl.dsp.send_key_state({ mods = clickTrack.mods, key = "mouse:272", state = "up" }))
    end
    if clickTrack.ignored or clickTrack.hadPopup or hasPopupLayerOpen() then
        return
    end
    local c = hl.get_cursor_pos()
    if not c then return end
    local cx, cy = vecXY(c)
    if not cx or not cy then return end
    if math.abs(cx - clickTrack.downX) > 18 or math.abs(cy - clickTrack.downY) > 18 then
        return
    end
    local now = nowMs()
    if not expose.active and (now - clickTrack.downTime) > 500 then -- a slow click chooses a window too
        return
    end
    if MACOS_SNAP and MACOS_SNAP.is_dragging and MACOS_SNAP.is_dragging() then
        return
    end

    if expose.active then
        exitExpose(clickTrack.hitWinAddr)
        return
    end

    if clickTrack.inTitlebar and clickTrack.hitWinAddr then
        if clickTrack.lastTbAddr == clickTrack.hitWinAddr
            and (now - clickTrack.lastTbTime) <= 380
            and math.abs(cx - clickTrack.lastTbX) <= 14
            and math.abs(cy - clickTrack.lastTbY) <= 14
        then
            clickTrack.lastTbTime = 0
            clickTrack.lastTbAddr = nil
            local w = hl.get_active_window()
            if w and w.address == clickTrack.hitWinAddr then
                toggleTitlebarZoom(w)
            end
        else
            clickTrack.lastTbTime = now
            clickTrack.lastTbAddr = clickTrack.hitWinAddr
            clickTrack.lastTbX = cx
            clickTrack.lastTbY = cy
        end
        return
    end

    if clickTrack.hitWinAddr ~= nil then return end
    local mx, my, mw, mh, topH = monitorBox()
    local ry = cy - my
    if ry <= topH or ry >= (mh - DOCK_H) then return end
    -- Never trigger Reveal Desktop when interacting with desktop icons or widgets
    if pointHitsDesktopItem(cx, cy, mx, my, topH) then return end

    if reveal.active then
        exitRevealDesktop(nil)
    else
        if not windowAtCursor(cx, cy, cursorMonitor()) then
            enterRevealDesktop()
        end
    end
end, { release = true, non_consuming = true, transparent = true, ignore_mods = true, description = "macOS: desktop & titlebar click up" })

hl.bind("SUPER + F3", toggleRevealDesktop, { description = "Mac: Reveal Desktop" })
hl.bind("F11", toggleRevealDesktop, { description = "Mac: Show Desktop" })

local function hideOthers(active)
    if not active or not active.address or not active.workspace then return end
    local activeClass = classOf(active)
    for _, w in ipairs(hl.get_workspace_windows(active.workspace)) do
        if w and w.address and w.address ~= active.address
            and not w.hidden and not w.pinned and isAppWindow(w)
            and classOf(w) ~= activeClass
        then
            if MACOS_MINIMIZE and MACOS_MINIMIZE.push then
                MACOS_MINIMIZE.push(w.address)
            end
            -- Same tag Cmd+H sets, so un-hiding one window brings back the whole app.
            hl.dispatch(hl.dsp.window.tag({ tag = "+quickintosh-hidden", window = "address:" .. w.address }))
            hl.dispatch(hl.dsp.window.move({
                workspace = "special:minimized",
                follow = false,
                window = "address:" .. w.address,
            }))
        end
    end
end

hl.unbind("SUPER + ALT + H")
hl.bind("SUPER + ALT + H", function()
    if PANEL_TAKES and PANEL_TAKES("SUPER + ALT", "H") then return end -- macos-keys.lua
    hideOthers(hl.get_active_window())
end,
    { description = "Mac: Hide other windows (preserves PiP & modals)" })

hl.unbind("SUPER + ALT + W")
hl.bind("SUPER + ALT + W", function()
    if PANEL_TAKES and PANEL_TAKES("SUPER + ALT", "W") then return end
    local active = hl.get_active_window()
    if not active or not active.address then return end
    local activeClass = classOf(active)
    if not activeClass then return end
    for _, w in ipairs(hl.get_windows()) do
        if w and w.address and classOf(w) == activeClass then
            hl.dispatch(hl.dsp.window.close({ window = "address:" .. w.address }))
        end
    end
end, { description = "Mac: Close all windows of active app" })

-- ============================================================================
-- Window Lifecycle Hooks (Auto-exit Reveal Desktop + Dialog-Safe Geometry Memory)
-- ============================================================================
-- A browser's floating video goes to the bottom right corner, as on macOS.
local function placePip(w)
    local aw, ah = vecXY(w.size)
    if not aw or not w.floating or (w.fullscreen and w.fullscreen ~= 0) then return end
    local mx, my, mw, mh = monitorBox(monitorOf(w))
    hl.dispatch(hl.dsp.window.move({
        x = mx + mw - aw - 18, y = my + mh - ah - 24, exact = true, window = "address:" .. w.address,
    }))
end

-- Is `w` where Show Desktop put the windows away? On another display it goes on.
local function onRevealedSpace(w)
    local name = w.workspace and w.workspace.name
    return name == reveal.workspaceName or name == "special:desktop_reveal"
end

-- Hyprland keeps the keyboard from a window that opens while a layer has it: the desktop after a
-- click, or Spotlight, still closing, that started the app. A new window gets it on a Mac, unless
-- the user went to another one meanwhile.
local function focusOpened(w)
    local addr = w.address
    local before = hl.get_active_window()
    before = before and before.address
    local tries = 0
    local function try()
        tries = tries + 1
        local new = hl.get_window("address:" .. addr)
        if not new or not new.address or new.hidden or not new.visible then return end
        local active = hl.get_active_window()
        active = active and active.address
        if active == addr or (active and active ~= before) then return end
        if (reveal.active and onRevealedSpace(new)) or hasPopupLayerOpen() then
            if tries < 12 then hl.timer(try, { timeout = 100, type = "oneshot" }) end
            return
        end
        hl.dispatch(hl.dsp.focus({ window = "address:" .. addr }))
    end
    hl.timer(try, { timeout = 40, type = "oneshot" })
end

hl.on("window.open", function(w)
    if not w or not w.address then return end
    if MACOS_APPS.is_popup(w) then return end
    if MACOS_APPS.is_pip(w) then placePip(w) return end
    focusOpened(w)
    if reveal.active and isAppWindow(w) and onRevealedSpace(w) then
        exitRevealDesktop(w.address)
    end
    if expose.active and isAppWindow(w) then exitExpose(w.address) end
    if isSystemModal(w) then return end
    -- Hyprland refuses to move or resize a window that opens fullscreen or maximized, and a game
    -- picks its own size.
    if (w.fullscreen and w.fullscreen ~= 0) or MACOS_APPS.is_game(w) then return end
    local cls = classOf(w)
    if not cls then return end
    local sel = "address:" .. w.address
    local mon = monitorOf(w)
    local mx, my, mw, mh, topH = monitorBox(mon)
    local wx, wy, ww, wh = workArea(mon)

    restoring[w.address] = true
    if not w.floating then
        hl.dispatch(hl.dsp.window.float({ action = "enable", window = sel }))
    end

    local cw, ch = vecXY(w.size)
    local isSmallOrDialog = isDialogTitle(w.title)
        or (cw and ch and (cw < MIN_MAIN_W or ch < MIN_MAIN_H))

    local saved = (not isSmallOrDialog) and geomMap[cls] or nil
    if saved then
        local maxH = mh - topH
        local tw = math.max(MIN_MAIN_W, math.min(saved.w, mw))
        local th = math.max(MIN_MAIN_H, math.min(saved.h, maxH))
        local sx, sy = translateToMonitor(saved.x, saved.y, saved.w, saved.h, mon)
        local tx = math.max(mx, math.min(sx, mx + mw - tw))
        local ty = math.max(my + topH, math.min(sy, my + mh - th))

        local tries = 0
        while tries < 6 and hasSiblingAt(w, cls, tx, ty) do
            tx = tx + CASCADE_STEP
            ty = ty + CASCADE_STEP
            if tx + tw > mx + mw then tx = wx end
            if ty + th > my + mh then ty = wy end
            tries = tries + 1
        end

        hl.dispatch(hl.dsp.window.resize({ x = tw, y = th, exact = true, window = sel }))
        hl.dispatch(hl.dsp.window.move({ x = tx, y = ty, exact = true, window = sel }))
    else
        -- Brand-new app or small dialog: keep its natural size (clamped cleanly inside work area) and center
        if cw and ch and cw >= 120 and ch >= 80 then
            local tw = math.min(cw, ww)
            local th = math.min(ch, wh)
            if tw ~= cw or th ~= ch then
                hl.dispatch(hl.dsp.window.resize({ x = tw, y = th, exact = true, window = sel }))
            end
            local cx = wx + math.floor((ww - tw) / 2)
            local cy = wy + math.floor((wh - th) / 2)
            hl.dispatch(hl.dsp.window.move({ x = cx, y = cy, exact = true, window = sel }))
        end
    end
    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = sel }))
    restoring[w.address] = nil
end)

hl.on("window.active", function(w)
    if lastFocused and (not w or lastFocused.address ~= w.address) then
        rememberWindow(lastFocused)
    end
    lastFocused = w
end)

-- ============================================================================
-- Universal Minimize & Maximize/Restore Handlers (Wayland XDG + XWayland)
-- ============================================================================
local minimizedOriginWs = {}
local wasMaximized = {}

-- Whether a window is where nobody sees it: minimized, or of a hidden application.
local function putAway(w)
    local name = w.workspace and w.workspace.name or ""
    return name == "special:minimized" or name:sub(1, 15) == "special:hidden_"
end

-- Address of the front-most window on `wsName` besides `excludeAddr`: the one macOS focuses once
-- that window is minimized or hidden. Ask before moving it away: Hyprland then focuses some
-- other window by itself, which would make that one the most recent.
local function topRemainingOn(wsName, excludeAddr)
    if not wsName or wsName == "" then return nil end
    local best, bestHist = nil, 999999
    local excludeSet = type(excludeAddr) == "table" and excludeAddr or nil
    for _, win in ipairs(hl.get_windows()) do
        local excluded = excludeSet and excludeSet[win.address] or (win.address == excludeAddr)
        if win and win.address and not excluded
            and not win.hidden and win.visible
            and win.workspace and win.workspace.name == wsName
        then
            local rank = focusRank(win)
            if rank < bestHist then
                best = win
                bestHist = rank
            end
        end
    end
    return best and best.address or nil
end

hl.on("window.minimize", function(w, minimized)
    if not w or not w.address then return end
    local addr = w.address
    local ws = w.workspace
    local wsName = (ws and ws.name) or ""
    local stashed = ws ~= nil and ws.special == true

    if minimized == false then
        -- Un-minimize request (e.g., foreign-toplevel / XWayland activate)
        if stashed then
            if wsName == "special:desktop_reveal" and reveal.active then
                exitRevealDesktop(addr)
                return
            end
            local m = hl.get_active_monitor()
            local activeWs = workspaceSelector(m and m.active_workspace) or "1"
            local targetWs = minimizedOriginWs[addr] or activeWs
            minimizedOriginWs[addr] = nil
            if targetWs ~= activeWs then
                hl.dispatch(hl.dsp.focus({ workspace = targetWs }))
            end
            MACOS_MINIMIZE.restore(w) -- all of the app, if it was hidden
        end
        return
    end

    -- Minimize request from ANY Wayland or XWayland app's Minimize button
    if wsName == "special:desktop_reveal" or putAway(w) then return end
    if not stashed then
        minimizedOriginWs[addr] = workspaceSelector(ws)
    end
    if MACOS_MINIMIZE and MACOS_MINIMIZE.push then
        MACOS_MINIMIZE.push(addr)
    end
    local active = hl.get_active_window()
    local nextAddr = (not active or active.address == addr) and topRemainingOn(wsName, addr) or nil
    hl.dispatch(hl.dsp.window.move({
        workspace = "special:minimized",
        follow = false,
        window = "address:" .. addr,
    }))
    if nextAddr then
        hl.dispatch(hl.dsp.focus({ window = "address:" .. nextAddr }))
    end
end)

-- Restored by any other route (Cmd+Tab, Cmd+Option+M, the Dock): forget where it was minimized
-- from, or a later un-minimize would jump back to that old Space.
hl.on("window.move_to_workspace", function(w, ws)
    if w and w.address and ws and not ws.special then
        minimizedOriginWs[w.address] = nil
    end
    endEmptyExpose()
end)

hl.on("window.fullscreen", function(w)
    if not w or not w.address then return end
    local addr = w.address
    local sel = "address:" .. addr
    local fs = w.fullscreen or 0

    if fs == 1 then
        wasMaximized[addr] = true
        hl.dispatch(hl.dsp.window.tag({ tag = "+quickintosh-maximized", window = sel }))
    else
        hl.dispatch(hl.dsp.window.tag({ tag = "-quickintosh-maximized", window = sel }))
        if fs == 0 and wasMaximized[addr] then
            wasMaximized[addr] = nil
            local snap = MACOS_SNAP.get_pre_snap(addr)
            local zone = snap and snap.zone
            -- If a floating window's pre-maximize size already covered the entire workarea,
            -- give it a crisp macOS unmaximized size so clicking Restore always visibly unmaximizes.
            hl.timer(function()
                local cur = nil
                for _, win in ipairs(hl.get_windows()) do
                    if win and win.address == addr then cur = win; break end
                end
                if not cur or not cur.floating or (cur.fullscreen and cur.fullscreen ~= 0) then return end
                -- Un-maximized by Fill or a snap, to be that size.
                local now = MACOS_SNAP.get_pre_snap(addr)
                if now and now.zone ~= zone then return end
                local bw, bh = vecXY(cur.size)
                local wx, wy, ww, wh = workArea(monitorOf(cur))
                if bw and bh and ww > 200 and wh > 200 and bw >= (ww - 24) and bh >= (wh - 24) then
                    local nw = math.max(MIN_MAIN_W, math.floor(ww * 0.82))
                    local nh = math.max(MIN_MAIN_H, math.floor(wh * 0.84))
                    local nx = wx + math.floor((ww - nw) / 2)
                    local ny = wy + math.floor((wh - nh) / 2)
                    restoring[addr] = true
                    hl.dispatch(hl.dsp.window.resize({ x = nw, y = nh, exact = true, window = sel }))
                    hl.dispatch(hl.dsp.window.move({ x = nx, y = ny, exact = true, window = sel }))
                    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = sel }))
                    restoring[addr] = nil
                end
            end, { timeout = 35, type = "oneshot" })
        end
    end
end)

hl.on("window.close", function(w)
    rememberWindow(w)
    if w and w.address then
        MACOS_SNAP.clear_snap(w.address)
        MACOS_APPS.forget_pip(w.address)
        restoring[w.address] = nil
        zoomedPrev[w.address] = nil
        minimizedOriginWs[w.address] = nil
        wasMaximized[w.address] = nil
        endEmptyExpose()
        if lastFocused and lastFocused.address == w.address then
            lastFocused = nil
        end
    end
end)

-- Keyboard focus safety net: when any popup layer (Tinycast, Spotlight, Control Center,
-- Launchpad, Notification Center, Switcher) closes and leaves no window focused, or one that was
-- put away meanwhile (Hide in the menu of a Dock icon), refocus the top visible window on the
-- active workspace so keyboard input can never go dead.
hl.on("layer.closed", function()
    if reveal.active then return end
    hl.timer(function()
        if reveal.active or hasPopupLayerOpen() then return end
        local active = hl.get_active_window()
        if active and active.address and not putAway(active) then return end
        local ws = hl.get_active_workspace()
        if not ws or ws.special then return end
        local best, bestHist = nil, 999999
        for _, w in ipairs(hl.get_workspace_windows(ws)) do
            if w and w.address and not w.hidden and w.visible then
                local rank = focusRank(w)
                if rank < bestHist then
                    best = w
                    bestHist = rank
                end
            end
        end
        if best and best.address then
            hl.dispatch(hl.dsp.focus({ window = "address:" .. best.address }))
        end
    end, { timeout = 35, type = "oneshot" })
end)

local function leaveOverviews()
    if expose.active then exitExpose(nil) end
    if reveal.active then exitRevealDesktop(nil) end
end

-- A reload wipes this Lua state, including the frames Exposé has to restore.
hl.on("config.unload", leaveOverviews)

hl.on("hyprland.shutdown", function()
    leaveOverviews()
    for _, w in ipairs(hl.get_windows()) do
        rememberWindow(w)
    end
end)

MACOS_WINDOWS = {
    remember = function(addr)
        if not addr then return end
        for _, w in ipairs(hl.get_windows()) do
            if w and w.address == addr then
                rememberWindow(w)
                return
            end
        end
    end,
    top_remaining = topRemainingOn,
    hide_others = hideOthers,
    toggle_zoom = toggleTitlebarZoom,
    -- The frame from before the zoom, for a window that is about to be snapped: its zoomed one is not
    -- what it goes back to. `moved`: it was dragged, so only the size tells.
    take_zoom = function(w, moved)
        local z = zoomedPrev[w.address]
        local aw, ah = vecXY(w.size)
        if moved then
            z = z and aw and math.abs(aw - z.zw) <= 24 and math.abs(ah - z.zh) <= 24 and z or nil
        else
            z = zoomRecord(w)
        end
        zoomedPrev[w.address] = nil
        return z
    end,
    -- A zoomed window whose display changed: fill the new one. False if `w` is not zoomed.
    -- `was`: the frame it had when that was not its frame of now.
    refit_zoomed = function(w, was)
        local z = w and w.address and zoomedPrev[w.address]
        local aw, ah = vecXY(w and w.size)
        if was then aw, ah = was.w, was.h end
        if not z or not aw or math.abs(aw - z.zw) > 24 or math.abs(ah - z.zh) > 24 then return false end
        local sel = "address:" .. w.address
        local wx, wy, ww, wh = workArea(monitorOf(w))
        hl.dispatch(hl.dsp.window.resize({ x = ww, y = wh, exact = true, window = sel }))
        hl.dispatch(hl.dsp.window.move({ x = wx, y = wy, exact = true, window = sel }))
        z.zx, z.zy, z.zw, z.zh = wx, wy, ww, wh
        return true
    end,
    reload_widgets = function()
        desktopWidgetBoxes = loadDesktopWidgetBoxes()
    end,
    reload_geometry = function()
        geomMap = loadGeometry()
    end,
    has_popup = hasPopupLayerOpen,
    on_shell = pointOnShell,
}
