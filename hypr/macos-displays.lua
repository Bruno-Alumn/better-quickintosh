-- Displays that come and go.
--   1. Unplug: Hyprland moves the Spaces to another display but leaves every window the size it
--      had, so half of one can end up out of reach. Snapped and zoomed windows are fitted to the
--      display they are on now, the others are made to fit in it.
--   2. Plugging the same display back in puts them where they were, unless they were moved since.
--   3. Lid closed with another display connected: the built-in panel is switched off, so no
--      window stays on a screen nobody sees. Without another display logind suspends as before.
-- Runs on events only; one timer waits for a burst of them to end.

local SETTLE_MS = 300
local PANELS = { "^eDP", "^LVDS", "^DSI" }

local function isPanel(name)
    for _, pat in ipairs(PANELS) do
        if type(name) == "string" and name:match(pat) then return true end
    end
    return false
end

-- Enabled displays, without the invisible one Hyprland makes up while there is none.
local function displays()
    local out = {}
    for _, m in ipairs(hl.get_monitors() or {}) do
        if m.name and m.name ~= "FALLBACK" then out[#out + 1] = m end
    end
    return out
end

local function geometry()
    local out = {}
    for _, m in ipairs(displays()) do
        out[m.name] = table.concat({ m.x, m.y, m.width, m.height, m.scale, m.transform }, " ")
    end
    return out
end

local function sameFrame(w, x, y, ww, wh)
    return math.abs(w.at.x - x) <= 2 and math.abs(w.at.y - y) <= 2
        and math.abs(w.size.x - ww) <= 2 and math.abs(w.size.y - wh) <= 2
end

local function setFrame(w, x, y, ww, wh)
    if sameFrame(w, x, y, ww, wh) then return end
    local sel = "address:" .. w.address
    hl.dispatch(hl.dsp.window.resize({ x = ww, y = wh, exact = true, window = sel }))
    hl.dispatch(hl.dsp.window.move({ x = x, y = y, exact = true, window = sel }))
end

local known = geometry() -- display name -> geometry the windows were last fitted to
local movedSpaces = {}   -- Spaces that changed display since then
-- [address] = { display, x, y, w, h (relative frame there), nx, ny, nw, nh (relative frame since) }
local away = MACOS_APPS.kept("away")

-- Fit one floating window to the display it is on.
local function refit(w, m)
    local z = MACOS_SNAP.compute_zones(m)
    local snap = MACOS_SNAP.get_pre_snap(w.address)
    local rect = snap and z[snap.zone]
    if type(rect) == "table" then
        setFrame(w, rect.x, rect.y, rect.w, rect.h)
        MACOS_SNAP.keep_inside(w.address)
        return
    end
    if MACOS_WINDOWS.refit_zoomed(w) then return end
    local ww, wh = math.min(w.size.x, z.fill.w), math.min(w.size.y, z.fill.h)
    setFrame(w,
        math.max(z.mx, math.min(w.at.x, z.mx + z.mw - ww)),
        math.max(z.my + z.topBarH, math.min(w.at.y, z.my + z.mh - wh)),
        ww, wh)
end

local function settle()
    local current = geometry()
    if next(current) == nil then return end -- nothing to fit to; the next display brings an event
    local changed = {}
    for name, geo in pairs(current) do
        if known[name] ~= geo then changed[name] = true end
    end
    local moved = movedSpaces
    known, movedSpaces = current, {}
    if next(changed) == nil and next(moved) == nil then return end

    -- Their saved frames are from the old arrangement: put them back first, then fit.
    if MACOS_EXPOSE.is_active() then MACOS_EXPOSE.exit(nil) end
    if MACOS_REVEAL.is_active() then MACOS_REVEAL.exit(nil) end

    for _, w in ipairs(hl.get_windows()) do
        local m, ws = w.monitor, w.workspace
        if w.address and w.floating and m and ws and (changed[m.name] or moved[ws.name])
            and current[m.name] and (w.fullscreen or 0) == 0 and not MACOS_APPS.is_popup(w) and not MACOS_APPS.is_game(w)
        then
            local a = away[w.address]
            if a and a.display == m.name then
                away[w.address] = nil
                -- Hyprland carries a window over by the difference of the two corners.
                if (not a.nx or sameFrame(w, m.x + a.nx, m.y + a.ny, a.nw, a.nh)) and not MACOS_WINDOWS.refit_zoomed(w) then
                    setFrame(w, m.x + a.x, m.y + a.y, a.w, a.h)
                end
            end
            refit(w, m)
            a = away[w.address]
            if a then
                a.nx, a.ny, a.nw, a.nh = w.at.x - m.x, w.at.y - m.y, w.size.x, w.size.y
            end
        end
    end
end

-- --- the lid ---------------------------------------------------------------------------------

local lidClosed = false -- what the last lid event said
local lidSeen = false   -- a lid event arrived since this file was loaded
local panelOff = nil    -- name of the panel this file switched off

-- Switching the panel off by mistake leaves an open laptop without its screen, so every source
-- that has an opinion must say "closed": the kernel's lid file (some firmware leaves it stale)
-- and the last lid event (one can be missed across a suspend). The file alone decides until the
-- first event, because a reload forgets the events.
local function isLidClosed()
    local file = nil
    for _, lid in ipairs({ "LID", "LID0", "LID1", "LIDD" }) do
        local f = io.open("/proc/acpi/button/lid/" .. lid .. "/state", "r")
        if f then
            local text = f:read("*a") or ""
            f:close()
            file = text:find("closed", 1, true) ~= nil
            break
        end
    end
    if file == nil then return lidClosed end
    if lidSeen then return file and lidClosed end
    return file
end

local function setPanel(name, off)
    panelOff = off and name or nil
    hl.monitor({ output = name, disabled = off })
    -- Hyprland applies a changed rule with the next frame. Setting any window option, even to
    -- what it is, asks for one.
    local border = hl.get_config("general.border_size")
    if border ~= nil then hl.config({ general = { border_size = border } }) end
end

local checkLid
local retry = nil
local function retryIn(ms)
    if retry and retry:is_enabled() then return end
    retry = hl.timer(function() checkLid() end, { timeout = ms, type = "oneshot" })
end

-- Nothing is on, and not because of this file, or it forgot in a reload: a saved arrangement of Settings
-- can say so. A reload forgets that rule. It starts this file anew and may bring events of its own, so the
-- last time is kept in a file: no more than one of these in half a minute, and after two that did not help none
-- for ten minutes, unless another display was there since. A computer whose only monitor is off has none for hours.
local CALLED = (os.getenv("XDG_RUNTIME_DIR") or "") .. "/quickintosh-panel-called"
local function callPanel()
    local f = io.open(CALLED, "r")
    local last, calls = (f and f:read("l") or ""):match("(%d+) (%d+)")
    last, calls = tonumber(last) or 0, tonumber(calls) or 0
    if f then f:close() end
    local ago = math.abs(os.time() - last)
    if ago >= 600 then calls = 0 end
    if calls >= 2 then return end
    if ago < 30 then return retryIn((30 - ago) * 1000 + 500) end
    f = io.open(CALLED, "w")
    if not f then return end
    f:write(os.time(), " ", calls + 1, "\n")
    f:close()
    hl.dispatch(hl.dsp.reload_config())
end

function checkLid(loading)
    local panel, external = nil, false
    for _, m in ipairs(displays()) do
        if isPanel(m.name) then panel = m.name else external = true end
    end
    if external then os.remove(CALLED) end
    if loading and external and not panel and isLidClosed() then
        for _, m in ipairs(hl.get_monitors({ all = true })) do if isPanel(m.name) then panel = m.name end end
    end
    if external and panel and isLidClosed() then
        setPanel(panel, true)
    elseif panelOff and not (external and isLidClosed()) then
        setPanel(panelOff, false)
        -- With no display left there is no next frame; a reload applies the rules at once.
        if not external then hl.dispatch(hl.dsp.reload_config()) end
    elseif not panel and not external then
        -- Not a reload from within a load, and at login the displays may still be on their way.
        if loading then retryIn(3000) else callPanel() end
    end
end

-- --- events ----------------------------------------------------------------------------------

local pending = nil
local function later()
    if pending and pending:is_enabled() then
        pending:set_timeout(SETTLE_MS)
        return
    end
    pending = hl.timer(function()
        checkLid()
        settle()
    end, { timeout = SETTLE_MS, type = "oneshot" })
end

hl.on("workspace.move_to_monitor", function(ws)
    if ws and ws.name then movedSpaces[ws.name] = true end
    later()
end)

-- The Spaces have already been carried over here, their windows still have the size they had.
hl.on("monitor.removed", function(gone)
    if gone and gone.name then
        known[gone.name] = nil
        for _, w in ipairs(hl.get_windows()) do
            local m, ws = w.monitor, w.workspace
            if w.address and w.floating and (w.fullscreen or 0) == 0 and m and ws and movedSpaces[ws.name] and not away[w.address] then
                local real = MACOS_EXPOSE.frame_of(w.address) -- not that of its thumbnail
                away[w.address] = real
                    and { display = gone.name, x = real.x - gone.x, y = real.y - gone.y, w = real.w, h = real.h }
                    or { display = gone.name, x = w.at.x - m.x, y = w.at.y - m.y, w = w.size.x, h = w.size.y }
            end
        end
    end
    later()
end)
hl.on("monitor.added", later)
hl.on("monitor.layout_changed", later)

hl.on("window.fullscreen", function(w)
    if not w or not w.address or (w.fullscreen or 0) ~= 0 then return end
    local addr = w.address
    hl.timer(function()
        local win = hl.get_window("address:" .. addr)
        local m = win and win.monitor
        if not m or not win.floating or win.pinned or win.fullscreen ~= 0 or MACOS_EXPOSE.is_active() or MACOS_REVEAL.is_active()
            or MACOS_SNAP.is_dragging() or MACOS_APPS.is_popup(win) or MACOS_APPS.is_game(win) then return end
        local z = MACOS_SNAP.compute_zones(m)
        local x, y = win.at.x - z.mx, win.at.y - z.my
        if win.size.x > z.mw or win.size.y > z.mh - z.topBarH or x + win.size.x < 80 or x > z.mw - 80 or y < 0 or y > z.mh - 40 then refit(win, m) end
    end, { timeout = 45, type = "oneshot" })
end)

hl.on("window.close", function(w)
    if w and w.address then away[w.address] = nil end
end)

-- Sent to a Space of a smaller display, a window keeps its size and its distance from the corner. Not in
-- the event: it fires in the middle of the move.
hl.on("window.move_to_workspace", function(w, ws)
    if not w or not w.address or not ws or ws.special or #displays() < 2 then return end
    local addr = w.address
    hl.timer(function()
        for _, win in ipairs(hl.get_windows()) do
            local m = win.monitor
            if win.address == addr and m and win.floating and not win.pinned and (win.fullscreen or 0) == 0
                and not MACOS_EXPOSE.is_active() and not MACOS_REVEAL.is_active() and not MACOS_SNAP.is_dragging()
                and not MACOS_APPS.is_popup(win) and not MACOS_APPS.is_game(win)
            then
                local z = MACOS_SNAP.compute_zones(m)
                local x, y = win.at.x - z.mx, win.at.y - z.my
                -- Its title bar is out of reach, or it cannot fit. Half of one over the edge may be meant so.
                if win.size.x > z.mw or win.size.y > z.mh - z.topBarH or x + win.size.x < 80 or x > z.mw - 80 or y < 0 or y > z.mh - 40 then
                    refit(win, m)
                end
            end
        end
    end, { timeout = 15, type = "oneshot" })
end)

local bind = hl._quickintoshNativeBind or hl.bind -- not a row in the shortcut settings
for state, closed in pairs({ on = true, off = false }) do
    bind("switch:" .. state .. ":Lid Switch", function()
        lidClosed, lidSeen = closed, true
        later()
    end, { locked = true, ignore_mods = true, description = "Mac: Lid " .. (closed and "closed" or "opened") })
end

checkLid(true) -- a reload forgets the rule that switched the panel off

-- Reloaded before the windows of an unplugged display were fitted.
for _, w in ipairs(hl.get_windows()) do
    local a = away[w.address]
    if a and not a.nx and w.workspace then
        movedSpaces[w.workspace.name] = true
        later()
    end
end
