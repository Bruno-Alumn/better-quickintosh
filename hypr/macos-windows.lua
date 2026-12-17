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
local HITBOXES_FILE = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/quickintosh-desktop-hitboxes.tsv"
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
    workspaceId = nil,
    prevFocusAddr = nil,
    windows = {},
}
local expose = {
    active = false,
    workspaceId = nil,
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
    if not f then return end
    for _, k in ipairs(keys) do
        local g = map[k]
        f:write(string.format("%s\t%d\t%d\t%d\t%d\n", k, g.w, g.h, g.x, g.y))
    end
    f:close()
    os.rename(tmp, STATE_FILE)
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
    ["Picture-in-Picture"] = true,
    ["About Quickintosh"] = true,
    ["Quickintosh Calculator"] = true,
    ["Quickintosh Transform"] = true,
    ["Quickintosh File Tray"] = true,
    ["Quickintosh Floating Player"] = true,
    ["Quickintosh Screen Sharing"] = true,
}

-- Apps whose top 34 px contains interactive tabs or toolbar buttons (never hijack double-clicks there!)
local TABBED_TITLEBAR_CLASSES = {
    ["firefox"] = true,
    ["brave-browser"] = true,
    ["chromium"] = true,
    ["org.chromium.chromium"] = true,
    ["google-chrome"] = true,
    ["zen"] = true,
    ["librewolf"] = true,
    ["antigravity"] = true,
    ["code"] = true,
    ["code-oss"] = true,
    ["cursor"] = true,
    ["obsidian"] = true,
    ["discord"] = true,
    ["discord-ptb"] = true,
    ["discord-canary"] = true,
    ["vesktop"] = true,
    ["spotify"] = true,
    ["ardia"] = true,
}

local function isSystemModal(w)
    if not w then return true end
    local cls = classOf(w) or ""
    local title = w.title or ""
    if cls:match("^org[.]quickintosh[.]") then return true end
    if cls == "xdg-desktop-portal-gtk" or cls == "xdg-desktop-portal-hyprland" then return true end
    if cls == "org.gnome.Nautilus" and title:match("^Finder — ") then return true end
    if SYSTEM_MODAL_TITLES[title] or title:match("^Quickintosh Quick Look") then return true end
    return false
end

local function isDialogTitle(title)
    if type(title) ~= "string" or title == "" then return false end
    local low = title:lower()
    if low == "picture-in-picture" or low == "about" or low == "preferences" or low == "settings" then
        return true
    end
    for _, pat in ipairs({
        "^open ", "^save ", "^choose ", "^select ", "^confirm", "^warning", "^alert",
        "^error", "^sign in", "^log in", "^print", "^extension:", "^page info", "^about ",
    }) do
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

local function monitorBox()
    local m = (hl.get_monitor_at_cursor and hl.get_monitor_at_cursor()) or hl.get_active_monitor()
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

local function workArea()
    if MACOS_SNAP and MACOS_SNAP.compute_zones then
        local m = (hl.get_monitor_at_cursor and hl.get_monitor_at_cursor()) or hl.get_active_monitor()
        local z = MACOS_SNAP.compute_zones(m)
        if z and z.fill then
            return z.fill.x, z.fill.y, z.fill.w, z.fill.h
        end
    end
    local mx, my, mw, mh, topH = monitorBox()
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
local restoring = {}
local zoomedPrev = {} -- [addr] = { x, y, w, h }
local lastFocused = hl.get_active_window and hl.get_active_window() or nil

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
    if zoomedPrev[w.address] then return end
    if MACOS_SNAP and MACOS_SNAP.is_snapped and MACOS_SNAP.is_snapped(w.address) then return end
    if isSystemModal(w) or isDialogTitle(w.title) then return end
    local cls = classOf(w)
    if not cls then return end
    local bw, bh = vecXY(w.size)
    local bx, by = vecXY(w.at)
    if not bw or not bh or not bx or not by then return end
    -- Never save tiny dialogs/popups as the main application window size
    if bw < MIN_MAIN_W or bh < MIN_MAIN_H or bw > 16384 or bh > 16384 then return end
    if hasLargerSibling(w, cls, bw, bh) then return end

    local _, my, _, mh, topH = monitorBox()
    local maxUsableH = mh - topH
    if bh > maxUsableH then bh = maxUsableH end
    if by < my + topH then by = my + topH end

    local prev = geomMap[cls]
    if prev and prev.w == bw and prev.h == bh and prev.x == bx and prev.y == by then
        return
    end
    geomMap[cls] = { w = bw, h = bh, x = bx, y = by }
    saveGeometry(geomMap)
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
    ["quickshell"] = true,
    ["quickshell:dock"] = true,
    ["qs-notifications"] = true,
    ["quickintosh-drag-basket"] = true,
    ["quickintosh-sequoia-snap"] = true,
    ["quickintosh-screen-corners"] = true,
}

local popupLayerOpen = false

local function refreshPopupLayerState()
    local ok, layers = pcall(hl.get_layers)
    if not ok or type(layers) ~= "table" then
        popupLayerOpen = false
        return false
    end
    for _, l in ipairs(layers) do
        local okns, ns = pcall(function() return l.namespace end)
        if okns and type(ns) == "string" and ns ~= "" then
            if not BASELINE_LAYERS[ns] and not ns:match("^quickintosh%-hot%-corner%-") then
                popupLayerOpen = true
                return true
            end
        end
    end
    popupLayerOpen = false
    return false
end

local function hasPopupLayerOpen()
    return popupLayerOpen
end

refreshPopupLayerState()
hl.on("layer.opened", refreshPopupLayerState)

local function pointHitsDesktopItem(cx, cy, mx, my, topH)
    -- Prefer live icon + widget hitboxes published by DesktopLayer.qml (monitor-relative px)
    local f = io.open(HITBOXES_FILE, "r")
    if f then
        local rx = cx - mx
        local ry = cy - my
        local hit = false
        for line in f:lines() do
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
    if active and active.address and active.workspace and active.workspace.id == ws.id and not active.hidden then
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
                local okh, fh = pcall(function() return w.focus_history_id end)
                local rank = (okh and type(fh) == "number") and fh or 1000
                if rank < bestHist then
                    best = w
                    bestHist = rank
                end
            end
        end
    end
    return best
end

-- ============================================================================
-- macOS Sonoma/Sequoia "Click Wallpaper to Reveal Desktop" (plus Cmd+F3 / F11)
-- ============================================================================
local function enterRevealDesktop()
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
    reveal.workspaceId = ws.id
    reveal.prevFocusAddr = activeAddr
    reveal.windows = toHide

    for _, item in ipairs(toHide) do
        hl.dispatch(hl.dsp.window.move({
            workspace = "special:desktop_reveal",
            silent = true,
            window = "address:" .. item.addr,
        }))
    end
    return true
end

local function exitRevealDesktop(keepNewWindowAddr)
    if not reveal.active then return false end
    local targetWs = reveal.workspaceId
    local prevFocus = reveal.prevFocusAddr
    local items = reveal.windows
    reveal.active = false
    reveal.workspaceId = nil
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
                silent = true,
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
        hl.dispatch(hl.dsp.window.move({ workspace = targetWs, silent = true, window = sel }))
    end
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
    local targetWs = (ws and not ws.special and ws.id) or 1
    local rescued = false
    for _, w in ipairs(hl.get_windows()) do
        if w and w.address and w.workspace and w.workspace.name == "special:desktop_reveal" then
            hl.dispatch(hl.dsp.window.move({
                workspace = targetWs,
                silent = true,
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
local function exitExpose(focusAddr)
    if not expose.active then return false end
    local saved = expose.saved
    local order = expose.order
    expose.active = false
    expose.workspaceId = nil
    expose.saved = {}
    expose.order = {}

    local existing = {}
    for _, w in ipairs(hl.get_windows()) do
        if w and w.address then existing[w.address] = true end
    end
    for _, addr in ipairs(order) do
        local g = saved[addr]
        if g and existing[addr] then
            local sel = "address:" .. addr
            restoring[addr] = true
            if g.floating and g.w and g.h and g.x and g.y then
                hl.dispatch(hl.dsp.window.resize({ x = g.w, y = g.h, exact = true, window = sel }))
                hl.dispatch(hl.dsp.window.move({ x = g.x, y = g.y, exact = true, window = sel }))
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

local function enterExpose(onlyAddrs)
    if expose.active then return true end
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

    -- For App Exposé (filtered by addresses), if none of the app's windows are on the
    -- active workspace, jump to the regular workspace holding its first window first.
    if wanted then
        local onActive = false
        local fallbackWs = nil
        for _, w in ipairs(hl.get_windows()) do
            if w and w.address and wanted[w.address:lower()] and not w.hidden and w.workspace then
                if w.workspace.id == ws.id then
                    onActive = true
                    break
                elseif not w.workspace.special and w.workspace.id and w.workspace.id > 0 and not fallbackWs then
                    fallbackWs = w.workspace.id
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
        if w and w.address and not w.hidden and not isSystemModal(w) then
            if (not wanted) or wanted[w.address:lower()] then
                list[#list + 1] = w
            end
        end
    end
    if #list == 0 then return false end

    local wx, wy, ww, wh = workArea()
    local pad = 18
    local n = #list
    local cols = math.ceil(math.sqrt(n))
    local rows = math.ceil(n / cols)
    local cellW = math.floor((ww - pad * (cols + 1)) / cols)
    local cellH = math.floor((wh - pad * (rows + 1)) / rows)

    expose.active = true
    expose.workspaceId = ws.id
    expose.saved = {}
    expose.order = {}

    for i, w in ipairs(list) do
        local ax, ay = vecXY(w.at)
        local aw, ah = vecXY(w.size)
        expose.saved[w.address] = { x = ax, y = ay, w = aw, h = ah, floating = w.floating }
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
    return true
end

local function toggleExpose()
    if expose.active then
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
}

hl.bind("CTRL + up", toggleExpose, { description = "Mac: Mission Control (Exposé)" })

-- ============================================================================
-- macOS Double-Click Titlebar -> Zoom / Restore Exact Geometry (Non-Tabbed Apps)
-- ============================================================================
local function toggleTitlebarZoom(w)
    if not w or not w.address or not w.floating then return end
    if w.fullscreen and w.fullscreen ~= 0 then return end
    local sel = "address:" .. w.address
    local prev = zoomedPrev[w.address]
    if prev then
        zoomedPrev[w.address] = nil
        hl.dispatch(hl.dsp.window.resize({ x = prev.w, y = prev.h, exact = true, window = sel }))
        hl.dispatch(hl.dsp.window.move({ x = prev.x, y = prev.y, exact = true, window = sel }))
    else
        local ax, ay = vecXY(w.at)
        local aw, ah = vecXY(w.size)
        if not ax or not ay or not aw or not ah then return end
        zoomedPrev[w.address] = { x = ax, y = ay, w = aw, h = ah }
        local wx, wy, ww, wh = workArea()
        hl.dispatch(hl.dsp.window.resize({ x = ww, y = wh, exact = true, window = sel }))
        hl.dispatch(hl.dsp.window.move({ x = wx, y = wy, exact = true, window = sel }))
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
    clickTrack.hitWinAddr = nil
    clickTrack.inTitlebar = false
    clickTrack.hadPopup = popupLayerOpen
    if popupLayerOpen then return end

    local c = hl.get_cursor_pos()
    if not c then return end
    local cx, cy = vecXY(c)
    if not cx or not cy then return end
    clickTrack.downX = cx
    clickTrack.downY = cy

    local mx, my, mw, mh, topH = monitorBox()
    if cy < my + topH then return end

    local ws = hl.get_active_workspace()
    local hitW = pointHitsVisibleWindow(cx, cy, ws)
    if hitW and hitW.address then
        clickTrack.hitWinAddr = hitW.address
        -- Authentic macOS click-to-focus & raise ONLY on the exact clicked window
        local curActive = hl.get_active_window()
        if not curActive or curActive.address ~= hitW.address then
            hl.dispatch(hl.dsp.focus({ window = "address:" .. hitW.address }))
        end
        if hitW.floating then
            hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = "address:" .. hitW.address }))
        end
        local cls = (classOf(hitW) or ""):lower()
        if not TABBED_TITLEBAR_CLASSES[cls] then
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
        if expose.active or (ry > topH and ry < (mh - DOCK_H) and not pointHitsDesktopItem(cx, cy, mx, my, topH)) then
            clickTrack.ignored = false
            clickTrack.downTime = nowMs()
        end
    end
end, { non_consuming = true, transparent = true, ignore_mods = true, description = "macOS: desktop & titlebar click down" })

hl.bind("mouse:272", function()
    if clickTrack.ignored or clickTrack.hadPopup or popupLayerOpen then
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
    if (now - clickTrack.downTime) > 500 then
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
        local ws = hl.get_active_workspace()
        if not pointHitsVisibleWindow(cx, cy, ws) then
            enterRevealDesktop()
        end
    end
end, { release = true, non_consuming = true, transparent = true, ignore_mods = true, description = "macOS: desktop & titlebar click up" })

hl.bind("SUPER + F3", toggleRevealDesktop, { description = "Mac: Reveal Desktop" })
hl.bind("F11", toggleRevealDesktop, { description = "Mac: Show Desktop" })

hl.unbind("SUPER + ALT + H")
hl.bind("SUPER + ALT + H", function()
    local active = hl.get_active_window()
    if not active or not active.address or not active.workspace then return end
    local activeClass = classOf(active)
    for _, w in ipairs(hl.get_workspace_windows(active.workspace)) do
        if w and w.address and w.address ~= active.address
            and not w.hidden and not w.pinned and not isSystemModal(w)
            and classOf(w) ~= activeClass
        then
            if MACOS_MINIMIZE and MACOS_MINIMIZE.push then
                MACOS_MINIMIZE.push(w.address)
            end
            hl.dispatch(hl.dsp.window.move({
                workspace = "special:minimized",
                silent = true,
                window = "address:" .. w.address,
            }))
        end
    end
end, { description = "Mac: Hide other windows (preserves PiP & modals)" })

hl.unbind("SUPER + ALT + W")
hl.bind("SUPER + ALT + W", function()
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
hl.on("window.open", function(w)
    if not w or not w.address then return end
    if reveal.active and not isSystemModal(w) then
        exitRevealDesktop(w.address)
    end
    if isSystemModal(w) then return end
    local cls = classOf(w)
    if not cls then return end
    local sel = "address:" .. w.address
    local mx, my, mw, mh, topH = monitorBox()
    local wx, wy, ww, wh = workArea()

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
        local tx = math.max(mx, math.min(saved.x, mx + mw - tw))
        local ty = math.max(my + topH, math.min(saved.y, my + mh - th))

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

local function focusTopRemainingOn(wsId, excludeAddr)
    if not wsId or wsId < 1 then return end
    local best, bestHist = nil, 999999
    for _, win in ipairs(hl.get_windows()) do
        if win and win.address and win.address ~= excludeAddr
            and not win.hidden and win.visible
            and win.workspace and win.workspace.id == wsId
        then
            local okh, fh = pcall(function() return win.focus_history_id end)
            local rank = (okh and type(fh) == "number") and fh or 1000
            if rank < bestHist then
                best = win
                bestHist = rank
            end
        end
    end
    if best and best.address then
        hl.dispatch(hl.dsp.focus({ window = "address:" .. best.address }))
    end
end

hl.on("window.minimize", function(w, minimized)
    if not w or not w.address then return end
    local addr = w.address
    local ws = w.workspace
    local wsName = (ws and ws.name) or ""
    local wsId = (ws and ws.id) or 0

    if minimized == false then
        -- Un-minimize request (e.g., foreign-toplevel / XWayland activate)
        if wsId < 0 or wsName:sub(1, 8) == "special:" then
            local m = hl.get_active_monitor()
            local activeWs = (m and m.active_workspace and m.active_workspace.id) or 1
            local targetWs = minimizedOriginWs[addr] or activeWs
            minimizedOriginWs[addr] = nil
            if targetWs ~= activeWs then
                hl.dispatch(hl.dsp.focus({ workspace = targetWs }))
            end
            hl.dispatch(hl.dsp.window.move({ workspace = tostring(targetWs), window = "address:" .. addr, follow = false }))
            hl.dispatch(hl.dsp.focus({ window = "address:" .. addr }))
            hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = "address:" .. addr }))
        end
        return
    end

    -- Minimize request from ANY Wayland or XWayland app's Minimize button
    if wsName == "special:minimized" or wsName == "special:desktop_reveal" or wsName:sub(1, 15) == "special:hidden_" then
        return
    end
    if wsId > 0 then
        minimizedOriginWs[addr] = wsId
    end
    if MACOS_MINIMIZE and MACOS_MINIMIZE.push then
        MACOS_MINIMIZE.push(addr)
    end
    hl.dispatch(hl.dsp.window.move({
        workspace = "special:minimized",
        silent = true,
        window = "address:" .. addr,
    }))
    focusTopRemainingOn(wsId, addr)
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
            -- If a floating window's pre-maximize size already covered the entire workarea,
            -- give it a crisp macOS unmaximized size so clicking Restore always visibly unmaximizes.
            hl.timer(function()
                local cur = nil
                for _, win in ipairs(hl.get_windows()) do
                    if win and win.address == addr then cur = win; break end
                end
                if not cur or not cur.floating or (cur.fullscreen and cur.fullscreen ~= 0) then return end
                local bw, bh = vecXY(cur.size)
                local wx, wy, ww, wh = workArea()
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
        restoring[w.address] = nil
        zoomedPrev[w.address] = nil
        minimizedOriginWs[w.address] = nil
        wasMaximized[w.address] = nil
        if lastFocused and lastFocused.address == w.address then
            lastFocused = nil
        end
    end
end)

-- Keyboard focus safety net: when any popup layer (Tinycast, Spotlight, Control Center,
-- Launchpad, Notification Center, Switcher) closes and leaves no window focused, refocus
-- the top visible window on the active workspace so keyboard input can never go dead.
hl.on("layer.closed", function()
    refreshPopupLayerState()
    if reveal.active then return end
    hl.timer(function()
        if reveal.active or hasPopupLayerOpen() then return end
        local active = hl.get_active_window()
        if active and active.address then return end
        local ws = hl.get_active_workspace()
        if not ws or ws.special then return end
        local best, bestHist = nil, 999999
        for _, w in ipairs(hl.get_workspace_windows(ws)) do
            if w and w.address and not w.hidden and w.visible then
                local okh, fh = pcall(function() return w.focus_history_id end)
                local rank = (okh and type(fh) == "number") and fh or 1000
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

hl.on("hyprland.shutdown", function()
    if expose.active then
        exitExpose(nil)
    end
    if reveal.active then
        exitRevealDesktop(nil)
    end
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
    reload_widgets = function()
        desktopWidgetBoxes = loadDesktopWidgetBoxes()
    end,
    reload_geometry = function()
        geomMap = loadGeometry()
    end,
    has_popup = function()
        return refreshPopupLayerState()
    end,
}
