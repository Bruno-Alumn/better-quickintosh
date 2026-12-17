-- macOS-style Command (Super / physical Left Alt) & Option (Alt / physical Win) shortcuts.
-- Physical Left Alt -> Super (Cmd), Physical Win -> Alt (Option),
-- Physical Ctrl -> Control (normal), Physical Right Alt -> AltGr (Spanish).
local HOME = os.getenv("HOME")
local TERMINAL_CLASSES = {
    ["com.mitchellh.ghostty"] = true,
    ["kitty"] = true,
    ["Alacritty"] = true,
    ["foot"] = true,
    ["org.wezfurlong.wezterm"] = true,
    ["konsole"] = true,
    ["org.gnome.Terminal"] = true,
}

local function winClass(w)
    if not w then return "" end
    if w.class and w.class ~= "" then return w.class end
    return w.initial_class or ""
end

local function isTerminal(w)
    return TERMINAL_CLASSES[winClass(w)] == true
end

local function isFinder(w)
    local cls = winClass(w)
    return cls == "org.gnome.Nautilus" or cls == "nautilus"
end

local function sendToActive(mods, key)
    local w = hl.get_active_window()
    if not w or not w.address then return end
    hl.dispatch(hl.dsp.send_shortcut({
        mods = mods,
        key = key,
        window = "address:" .. w.address,
    }))
end

local function cmdBind(key, normalMods, normalKey, termMods, termKey, desc, opts)
    local bindOpts = { description = desc }
    if opts then
        for k, v in pairs(opts) do bindOpts[k] = v end
    end
    hl.unbind("SUPER + " .. key)
    hl.bind("SUPER + " .. key, function()
        local w = hl.get_active_window()
        if not w or not w.address then return end
        if termMods == false and isTerminal(w) then
            return -- no safe terminal equivalent (see TERM_NOOP note below)
        elseif termMods and isTerminal(w) then
            sendToActive(termMods, termKey or normalKey)
        else
            sendToActive(normalMods, normalKey)
        end
    end, bindOpts)
end

-- Core clipboard & editing (Ctrl+Shift in terminals so physical Ctrl+C stays SIGINT)
-- termMods = false means "do nothing in terminals": forwarding Cmd+Z/S/X as
-- plain Ctrl would suspend the running job (Ctrl+Z, SIGTSTP), freeze output
-- (Ctrl+S, XOFF) or cut the shell line, none of which macOS's Cmd key does.
cmdBind("C", "CTRL", "c", "CTRL + SHIFT", "c", "Mac: Copy")
cmdBind("V", "CTRL", "v", "CTRL + SHIFT", "v", "Mac: Paste")
cmdBind("X", "CTRL", "x", false, nil, "Mac: Cut")
cmdBind("A", "CTRL", "a", "CTRL + SHIFT", "a", "Mac: Select all")
cmdBind("Z", "CTRL", "z", false, nil, "Mac: Undo")
hl.bind("SUPER + SHIFT + Z", function()
    sendToActive("CTRL + SHIFT", "z")
end, { description = "Mac: Redo" })
cmdBind("S", "CTRL", "s", false, nil, "Mac: Save")
cmdBind("F", "CTRL", "f", "CTRL + SHIFT", "f", "Mac: Find")

local SINGLE_WINDOW_CLASSES = {
    ["org.gnome.Calculator"] = true,
    ["org.gnome.Loupe"] = true,
    ["imv"] = true,
    ["feh"] = true,
    ["org.pulseaudio.pavucontrol"] = true,
    ["pavucontrol"] = true,
    ["nm-connection-editor"] = true,
    ["blueman-manager"] = true,
    ["org.quickintosh.KeyringPrompter"] = true,
    ["org.quickintosh.PolkitAgent"] = true,
    ["xdg-desktop-portal-gtk"] = true,
}

-- Tabs, windows, navigation & common app shortcuts
cmdBind("T", "CTRL", "t", "CTRL + SHIFT", "t", "Mac: New tab")
hl.bind("SUPER + SHIFT + T", function()
    sendToActive("CTRL + SHIFT", "t")
end, { description = "Mac: Reopen closed tab" })
hl.unbind("SUPER + W")
hl.bind("SUPER + W", function()
    local w = hl.get_active_window()
    if not w or not w.address then return end
    local cls = winClass(w)
    if SINGLE_WINDOW_CLASSES[cls] then
        hl.dispatch(hl.dsp.window.close({ window = "address:" .. w.address }))
    elseif isTerminal(w) then
        sendToActive("CTRL + SHIFT", "w")
    else
        sendToActive("CTRL", "w")
    end
end, { description = "Mac: Close tab or single-window utility" })
hl.unbind("SUPER + Q")
hl.bind("SUPER + Q", function()
    if _G.MACOS_SWITCHER and _G.MACOS_SWITCHER.is_visual and _G.MACOS_SWITCHER.is_visual() then
        hl.dispatch(hl.dsp.global("quickshell:switcher-quit"))
        return
    end
    local w = hl.get_active_window()
    if not w or not w.address then return end
    local cls = winClass(w)
    if cls == "" then
        hl.dispatch(hl.dsp.window.close({ window = "address:" .. w.address }))
        return
    end
    for _, win in ipairs(hl.get_windows()) do
        if win.address and (winClass(win) == cls) then
            hl.dispatch(hl.dsp.window.close({ window = "address:" .. win.address }))
        end
    end
end, { description = "Mac: Quit application (all windows)" })
cmdBind("N", "CTRL", "n", "CTRL + SHIFT", "n", "Mac: New window")
cmdBind("R", "CTRL", "r", false, nil, "Mac: Reload")
cmdBind("L", "CTRL", "l", nil, nil, "Mac: Focus address bar")
cmdBind("P", "CTRL", "p", false, nil, "Mac: Print / Quick open")
cmdBind("O", "CTRL", "o", false, nil, "Mac: Open")
cmdBind("K", "CTRL", "k", "CTRL", "l", "Mac: Command palette / Link (terminal: clear)")
cmdBind("B", "CTRL", "b", false, nil, "Mac: Bold / Sidebar")
hl.unbind("SUPER + I")
hl.bind("SUPER + I", function()
    local w = hl.get_active_window()
    if not w or not w.address then return end
    if isFinder(w) then
        sendToActive("ALT", "Return")
    else
        sendToActive("CTRL", "i")
    end
end, { description = "Mac: Get Info (Finder) / Italic" })
-- macOS Finder shortcuts: Cmd+Shift+N (New Folder; Night Shift elsewhere), Cmd+Shift+. (Hidden files), Cmd+Shift+G (Go to Folder)
hl.unbind("SUPER + SHIFT + N")
hl.bind("SUPER + SHIFT + N", function()
    local w = hl.get_active_window()
    if isFinder(w) then
        sendToActive("CTRL + SHIFT", "n")
    else
        hl.dispatch(hl.dsp.global("quickintosh:nightlight"))
    end
end, { description = "Mac: New Folder (Finder) / Toggle Night Shift" })
hl.bind("SUPER + SHIFT + period", function()
    local w = hl.get_active_window()
    if isFinder(w) then sendToActive("CTRL", "h") end
end, { description = "Mac: Toggle hidden files in Finder" })
hl.bind("SUPER + SHIFT + G", function()
    local w = hl.get_active_window()
    if isFinder(w) then sendToActive("CTRL", "l") end
end, { description = "Mac: Go to Folder in Finder" })
cmdBind("comma", "CTRL", "comma", nil, nil, "Mac: Preferences")

-- Browser / App Back & Forward (Cmd+[ / Cmd+])
cmdBind("bracketleft", "ALT", "left", nil, nil, "Mac: Back")
cmdBind("bracketright", "ALT", "right", nil, nil, "Mac: Forward")

-- macOS app zoom (Spanish layout: + is 'plus', - is 'minus', 0 is '0')
cmdBind("plus", "CTRL", "plus", nil, nil, "Mac: Zoom in")
cmdBind("equal", "CTRL", "equal", nil, nil, "Mac: Zoom in (alt)")
cmdBind("minus", "CTRL", "minus", nil, nil, "Mac: Zoom out")
cmdBind("0", "CTRL", "0", nil, nil, "Mac: Reset zoom")

-- macOS Text Editing & Cursor Navigation (Option = word, Cmd = line/document)
-- Option + Left/Right: jump by word
hl.bind("ALT + left", function()
    local w = hl.get_active_window()
    if not w then return end
    if isTerminal(w) then sendToActive("ALT", "b") else sendToActive("CTRL", "left") end
end, { repeating = true, description = "Mac: Word left" })

hl.bind("ALT + right", function()
    local w = hl.get_active_window()
    if not w then return end
    if isTerminal(w) then sendToActive("ALT", "f") else sendToActive("CTRL", "right") end
end, { repeating = true, description = "Mac: Word right" })

-- Option + Shift + Left/Right: select by word
hl.bind("ALT + SHIFT + left", function()
    sendToActive("CTRL + SHIFT", "left")
end, { repeating = true, description = "Mac: Select word left" })

hl.bind("ALT + SHIFT + right", function()
    sendToActive("CTRL + SHIFT", "right")
end, { repeating = true, description = "Mac: Select word right" })

-- Option + BackSpace: delete previous word
hl.bind("ALT + BackSpace", function()
    local w = hl.get_active_window()
    if not w then return end
    if isTerminal(w) then sendToActive("CTRL", "w") else sendToActive("CTRL", "BackSpace") end
end, { repeating = true, description = "Mac: Delete word" })

-- Cmd + Left/Right: start/end of line (Ctrl+A / Ctrl+E in terminals)
cmdBind("left", "", "Home", "CTRL", "a", "Mac: Start of line", { repeating = true })
cmdBind("right", "", "End", "CTRL", "e", "Mac: End of line", { repeating = true })

-- Cmd + Shift + Left/Right: select to start/end of line
hl.unbind("SUPER + SHIFT + left")
hl.bind("SUPER + SHIFT + left", function()
    sendToActive("SHIFT", "Home")
end, { repeating = true, description = "Mac: Select to line start" })

hl.unbind("SUPER + SHIFT + right")
hl.bind("SUPER + SHIFT + right", function()
    sendToActive("SHIFT", "End")
end, { repeating = true, description = "Mac: Select to line end" })

-- Cmd + Up/Down: Enclosing folder / Open in Finder; Top / Bottom of document elsewhere
hl.unbind("SUPER + up")
hl.bind("SUPER + up", function()
    local w = hl.get_active_window()
    if not w then return end
    if isFinder(w) then sendToActive("ALT", "Up") else sendToActive("CTRL", "Home") end
end, { description = "Mac: Enclosing folder (Finder) / Top of document" })
hl.unbind("SUPER + down")
hl.bind("SUPER + down", function()
    local w = hl.get_active_window()
    if not w then return end
    if isFinder(w) then sendToActive("", "Return") else sendToActive("CTRL", "End") end
end, { description = "Mac: Open item (Finder) / Bottom of document" })

-- Cmd + Shift + Up/Down: select to top/bottom of document
hl.unbind("SUPER + SHIFT + up")
hl.bind("SUPER + SHIFT + up", function()
    sendToActive("CTRL + SHIFT", "Home")
end, { description = "Mac: Select to top of document" })

hl.unbind("SUPER + SHIFT + down")
hl.bind("SUPER + SHIFT + down", function()
    sendToActive("CTRL + SHIFT", "End")
end, { description = "Mac: Select to bottom of document" })

-- Cmd + BackSpace: Move to Trash in Finder; delete to start of line elsewhere
hl.bind("SUPER + BackSpace", function()
    local w = hl.get_active_window()
    if not w then return end
    if isFinder(w) then
        sendToActive("", "Delete")
    elseif isTerminal(w) then
        sendToActive("CTRL", "u")
    else
        sendToActive("SHIFT", "Home")
        sendToActive("", "BackSpace")
    end
end, { description = "Mac: Move to Trash (Finder) / Delete to line start" })

-- macOS Screenshots (Cmd+Shift+3 / 4 / 5), VA-API Screen Recorder (Cmd+Shift+6) & Emoji Picker (Ctrl+Cmd+Space)
-- Shutter audio fires at the exact moment of capture inside CaptureIntegration.qml for all capture modes.
hl.unbind("SUPER + SHIFT + 3")
hl.unbind("SUPER + SHIFT + 4")
hl.unbind("SUPER + SHIFT + 5")
hl.unbind("SUPER + SHIFT + 6")
hl.bind("SUPER + SHIFT + 3", hl.dsp.global("quickintosh:screenshot-fullscreen"), { description = "Mac: Fullscreen screenshot" })
hl.bind("SUPER + SHIFT + 4", hl.dsp.global("quickintosh:screenshot-region"), { description = "Mac: Region screenshot" })
hl.bind("SUPER + SHIFT + 5", hl.dsp.exec_cmd(HOME .. "/.local/share/quickintosh/bin/rice-shell action screen-toolkit"), { description = "Mac: Screen toolkit & recorder" })
hl.bind("SUPER + SHIFT + 6", hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/screen-record.sh"), { description = "Mac: Toggle VA-API screen recording" })
hl.bind("SUPER + CTRL + SPACE", hl.dsp.global("quickintosh:emoji"), { description = "Mac: Emoji picker" })

-- macOS Sequoia / Rectangle Window Snapping (Ctrl + Option + Arrows / U,I,J,K / Return / C)
local function snapActive(mode)
    local w = hl.get_active_window()
    if not w or not w.address then return end
    local sel = "address:" .. w.address
    local m = hl.get_active_monitor()

    local z
    if MACOS_SNAP and MACOS_SNAP.compute_zones then
        z = MACOS_SNAP.compute_zones(m)
    else
        local sc = (m and m.scale and m.scale > 0) and m.scale or 1.0
        local mx = (m and m.x) or 0
        local my = (m and m.y) or 0
        local mw = math.floor(((m and m.width) or 1920) / sc + 0.5)
        local mh = math.floor(((m and m.height) or 1080) / sc + 0.5)
        local topReserved = 35
        local gap = 10
        local wx = mx + gap
        local wy = my + topReserved + gap
        local ww = mw - gap * 2
        local wh = mh - topReserved - gap * 2
        local lw = math.floor((ww - gap) / 2)
        local rw = ww - gap - lw
        local th = math.floor((wh - gap) / 2)
        local bh = wh - gap - th
        z = {
            mx = mx, my = my, mw = mw, mh = mh, topBarH = topReserved, gap = gap,
            fill         = { x = wx,          y = wy,          w = ww, h = wh },
            left         = { x = wx,          y = wy,          w = lw, h = wh },
            right        = { x = wx + lw + gap, y = wy,        w = rw, h = wh },
            top          = { x = wx,          y = wy,          w = ww, h = th },
            bottom       = { x = wx,          y = wy + th + gap, w = ww, h = bh },
            top_left     = { x = wx,          y = wy,          w = lw, h = th },
            top_right    = { x = wx + lw + gap, y = wy,        w = rw, h = th },
            bottom_left  = { x = wx,          y = wy + th + gap, w = lw, h = bh },
            bottom_right = { x = wx + lw + gap, y = wy + th + gap, w = rw, h = bh },
        }
    end
    local fill = z.fill

    if mode == "maximize" then
        if w.fullscreen and w.fullscreen ~= 0 then
            hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 0, client = 0, action = "set", layout_aware = false, window = sel }))
        end
        if not w.floating then
            hl.dispatch(hl.dsp.window.float({ action = "set", window = sel }))
        end
        local pre = MACOS_SNAP and MACOS_SNAP.get_pre_snap and MACOS_SNAP.get_pre_snap(w.address) or nil
        if pre and pre.zone == "fill" and pre.w and pre.h then
            MACOS_SNAP.clear_snap(w.address)
            local rx = pre.x or (fill.x + math.floor((fill.w - pre.w) / 2))
            local ry = math.max(z.my + z.topBarH, pre.y or (fill.y + math.floor((fill.h - pre.h) / 2)))
            hl.dispatch(hl.dsp.window.resize({ x = pre.w, y = pre.h, exact = true, window = sel }))
            hl.dispatch(hl.dsp.window.move({ x = rx, y = ry, exact = true, window = sel }))
        else
            if MACOS_SNAP and MACOS_SNAP.record_pre_snap then
                MACOS_SNAP.record_pre_snap(w, "fill")
            end
            hl.dispatch(hl.dsp.window.resize({ x = fill.w, y = fill.h, exact = true, window = sel }))
            hl.dispatch(hl.dsp.window.move({ x = fill.x, y = fill.y, exact = true, window = sel }))
        end
        return
    end

    if w.fullscreen and w.fullscreen ~= 0 then
        hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 0, client = 0, action = "set", layout_aware = false, window = sel }))
    end
    if not w.floating then
        hl.dispatch(hl.dsp.window.float({ action = "set", window = sel }))
    end

    local zoneMap = {
        left = "left",
        right = "right",
        up = "top",
        down = "bottom",
        top_left = "top_left",
        top_right = "top_right",
        bottom_left = "bottom_left",
        bottom_right = "bottom_right",
    }
    local zoneKey = zoneMap[mode]
    local rect = zoneKey and z[zoneKey] or nil
    if MACOS_SNAP and MACOS_SNAP.record_pre_snap then
        MACOS_SNAP.record_pre_snap(w, zoneKey or mode)
    end

    local tx, ty, tw, th = fill.x, fill.y, fill.w, fill.h
    if rect then
        tx, ty, tw, th = rect.x, rect.y, rect.w, rect.h
    elseif mode == "center" then
        tw = math.floor(fill.w * 0.78)
        th = math.floor(fill.h * 0.82)
        tx = fill.x + math.floor((fill.w - tw) / 2)
        ty = fill.y + math.floor((fill.h - th) / 2)
    end

    hl.dispatch(hl.dsp.window.resize({ x = tw, y = th, exact = true, window = sel }))
    hl.dispatch(hl.dsp.window.move({ x = tx, y = ty, exact = true, window = sel }))
end

hl.bind("CTRL + ALT + left",   function() snapActive("left") end,         { description = "Mac: Snap left half" })
hl.bind("CTRL + ALT + right",  function() snapActive("right") end,        { description = "Mac: Snap right half" })
hl.bind("CTRL + ALT + up",     function() snapActive("up") end,           { description = "Mac: Snap top half" })
hl.bind("CTRL + ALT + down",   function() snapActive("down") end,         { description = "Mac: Snap bottom half" })
hl.bind("CTRL + ALT + U",      function() snapActive("top_left") end,     { description = "Mac: Snap top-left quarter" })
hl.bind("CTRL + ALT + I",      function() snapActive("top_right") end,    { description = "Mac: Snap top-right quarter" })
hl.bind("CTRL + ALT + J",      function() snapActive("bottom_left") end,  { description = "Mac: Snap bottom-left quarter" })
hl.bind("CTRL + ALT + K",      function() snapActive("bottom_right") end, { description = "Mac: Snap bottom-right quarter" })
hl.bind("CTRL + ALT + Return", function() snapActive("maximize") end,     { description = "Mac: Fill / zoom window" })
hl.bind("CTRL + ALT + C",      function() snapActive("center") end,       { description = "Mac: Center window" })

-- Cmd+Return / Cmd+Shift+Return -> Ctrl+Return / Ctrl+Shift+Return (macOS submit / queue message in Antigravity, Slack, IDEs, browsers)
hl.unbind("SUPER + Return")
hl.unbind("SUPER + SHIFT + Return")
hl.bind("SUPER + Return", function()
    sendToActive("CTRL", "Return")
end, { description = "Mac: Submit / Queue message (Ctrl+Enter)" })
hl.bind("SUPER + KP_Enter", function()
    sendToActive("CTRL", "Return")
end, { description = "Mac: Submit / Queue message (Numpad)" })
hl.bind("SUPER + SHIFT + Return", function()
    sendToActive("CTRL + SHIFT", "Return")
end, { description = "Mac: Ctrl+Shift+Enter" })

-- Common IDE / App Cmd+Shift shortcuts (Antigravity / VS Code / Browsers)
hl.unbind("SUPER + SHIFT + P")
hl.bind("SUPER + SHIFT + P", function()
    sendToActive("CTRL + SHIFT", "p")
end, { description = "Mac: Command Palette (Ctrl+Shift+P)" })
hl.unbind("SUPER + SHIFT + F")
hl.bind("SUPER + SHIFT + F", function()
    sendToActive("CTRL + SHIFT", "f")
end, { description = "Mac: Find in Files (Ctrl+Shift+F)" })
hl.unbind("SUPER + SHIFT + S")
hl.bind("SUPER + SHIFT + S", function()
    sendToActive("CTRL + SHIFT", "s")
end, { description = "Mac: Save As (Ctrl+Shift+S)" })
cmdBind("G", "CTRL", "g", nil, nil, "Mac: Find Next / Go to Line")

-- Terminal shortcut (Ghostty) moved cleanly to Cmd+Option+Return and Ctrl+Option+T so Cmd+Return stays free for apps
hl.unbind("SUPER + ALT + Return")
hl.bind("SUPER + ALT + Return", hl.dsp.exec_cmd("env -u LD_LIBRARY_PATH -u LD_PRELOAD ghostty --gtk-single-instance=true"), { description = "Mac: Terminal (Ghostty)" })
hl.bind("CTRL + ALT + T", hl.dsp.exec_cmd("env -u LD_LIBRARY_PATH -u LD_PRELOAD ghostty --gtk-single-instance=true"), { description = "Terminal (Ghostty)" })

-- Zero-latency compositor presentation + true live-window Apple Liquid Glass (hyprglass)
-- for all OSDs, notification banners, Notification Center, Control Center, Switcher, and shell popups
-- (refracts & blurs live windows underneath at 60fps — never static wallpaper!).
hl.layer_rule({ name = "quickintosh-switcher-instant", match = { namespace = "^quickshell:switcher$" }, no_anim = true })
hl.layer_rule({ name = "quickintosh-osd-instant", match = { namespace = "^quickshell:(osd|batteryosd|btbattery)$" }, no_anim = true })
hl.layer_rule({ name = "quickintosh-screen-corners-instant", match = { namespace = "^quickintosh-screen-corners$" }, no_anim = true })
if hl.plugin.hyprglass then
    local glass = hl.plugin.hyprglass
    glass.preset("quickintosh-osd", {
        inherits = "pomme",
        refraction_strength = 1.25,
        blur_strength = 1.65,
        blur_iterations = 2,
        bevel_strength = 0.22,
        bevel_size = 6.0,
        specular_strength = 0.26,
        fresnel_strength = 0.16,
        edge_thickness_px = 5,
        dark  = { brightness = 1.0, contrast = 1.04, saturation = 1.15, vibrancy = 0.20, tint_color = 0 },
        light = { brightness = 1.0, contrast = 1.02, saturation = 1.10, vibrancy = 0.15, tint_color = 0 },
    })
    local liveGlassLayers = {
        "quickshell:osd",
        "quickshell:batteryosd",
        "quickshell:btbattery",
        "quickshell:switcher",
        "quickintosh:notification-banners",
        "quickshell:notifcenter",
        "quickshell:cc",
        "quickshell:spotlight",
        "quickshell:applemenu",
        "quickshell:globalmenu",
        "quickshell:power",
        "quickshell:about",
        "quickshell:ai",
        "quickintosh-tinycast",
        "quickshell:statusmenu",
        "quickshell:dock-catcher",
        "quickintosh:dock-stack",
        "quickintosh:dock-confirm",
        "quickintosh:control-gallery",
        "quickintosh:widget-gallery",
        "quickintosh:widget-editor",
        "quickintosh:desktop-menu",
        "quickshell:desktop",
        "quickintosh-action-ring",
        "quickintosh-selection-actions",
        "quickintosh-drag-basket",
        "quickintosh-nearby-share",
        "quickintosh:recording-control",
        "quickshell:reload-popup",
        "quickintosh-quickshot-controls",
        "quickintosh-sharing-panel",
        "quickintosh-status-popover",
    }
    glass.config({ layers = { enabled = true, live_resample = true, live_resample_fps = 60 } })
    for _, ns in ipairs(liveGlassLayers) do
        glass.layer(ns, {
            preset = "quickintosh-osd",
            mask_mode = "alpha",
            mask_threshold = 0.004,
            mask_feather = 0.004,
            live_resample = true,
        })
    end
end

-- macOS Cmd+Tab (physical Left Alt + Tab): authentic WindowServer hybrid switcher!
--   * Ultra-fast tap (<70ms): 0.1ms native in-compositor MRU switch (zero IPC latency, zero flash!)
--   * Hold (>=70ms) or multi-Tab: instant Liquid Glass WindowSwitcher + FIFO Wayland GlobalShortcut commit.
local switcher = {
    active = false,
    visualShown = false,
    dir = 1,
    elapsedMs = 0,
    watchedKeys = {},
}
local switcherWatchTimer = nil

local function buildAppMru()
    local wins = hl.get_windows()
    table.sort(wins, function(a, b)
        local fa = (type(a.focus_history_id) == "number") and a.focus_history_id or 999999
        local fb = (type(b.focus_history_id) == "number") and b.focus_history_id or 999999
        if fa ~= fb then return fa < fb end
        return tostring(a.address or "") < tostring(b.address or "")
    end)
    local seen = {}
    local apps = {}
    for _, w in ipairs(wins) do
        local cls = winClass(w)
        if cls ~= "" and w.address and not seen[cls] then
            seen[cls] = true
            table.insert(apps, {
                cls = cls,
                addr = w.address,
                ws = (w.workspace and w.workspace.id) or 0,
            })
        end
    end
    return apps
end

local function hasHiddenTag(w)
    if not w or type(w.tags) ~= "table" then return false end
    for _, t in ipairs(w.tags) do
        if t == "quickintosh-hidden" or t == "quickintosh-hidden*" then
            return true
        end
    end
    return false
end

local function quickSwitchApp(dir)
    local apps = buildAppMru()
    if #apps < 2 then return end
    local target = (dir >= 0) and apps[2] or apps[#apps]
    if not target or not target.addr then return end
    local m = hl.get_active_monitor()
    local curWs = (m and m.active_workspace and m.active_workspace.id) or 1
    local sel = "address:" .. target.addr
    local restoredAnyHidden = false
    for _, win in ipairs(hl.get_windows()) do
        if win.address and winClass(win) == target.cls and hasHiddenTag(win) then
            local wsel = "address:" .. win.address
            local wsId = (win.workspace and win.workspace.id) or 0
            if wsId < 0 then
                hl.dispatch(hl.dsp.window.move({ workspace = tostring(curWs), silent = true, window = wsel }))
                restoredAnyHidden = true
            end
            hl.dispatch(hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = wsel }))
        end
    end
    if target.ws < 0 then
        hl.dispatch(hl.dsp.window.move({ workspace = tostring(curWs), window = sel }))
    elseif not restoredAnyHidden and target.ws > 0 and target.ws ~= curWs then
        hl.dispatch(hl.dsp.focus({ workspace = tostring(target.ws) }))
    end
    hl.dispatch(hl.dsp.focus({ window = sel }))
    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = sel }))
end

local function snapshotCmdKeys()
    local held = {}
    for _, k in ipairs({ "Super_L", "Super_R", "Alt_L", 56, 125 }) do
        local ok, down = pcall(hl.is_key_down, k)
        if ok and down == true then
            table.insert(held, k)
        end
    end
    return held
end

local function isCmdStillHeld()
    if #switcher.watchedKeys == 0 then
        return true
    end
    for _, k in ipairs(switcher.watchedKeys) do
        local ok, down = pcall(hl.is_key_down, k)
        if ok and down == true then
            return true
        end
    end
    return false
end

local function resetSwitcher()
    switcher.active = false
    switcher.visualShown = false
    switcher.elapsedMs = 0
    switcher.watchedKeys = {}
    if switcherWatchTimer then
        switcherWatchTimer:set_enabled(false)
    end
end

local function finishSwitcher()
    if not switcher.active then return end
    local wasVisual = switcher.visualShown
    local dir = switcher.dir
    resetSwitcher()
    if wasVisual then
        hl.dispatch(hl.dsp.global("quickshell:switcher-commit"))
    else
        quickSwitchApp(dir)
    end
end

switcherWatchTimer = hl.timer(function()
    if not switcher.active then
        switcherWatchTimer:set_enabled(false)
        return
    end
    if not isCmdStillHeld() then
        finishSwitcher()
        return
    end
    if not switcher.visualShown then
        switcher.elapsedMs = switcher.elapsedMs + 10
        if switcher.elapsedMs >= 70 then
            switcher.visualShown = true
            hl.dispatch(hl.dsp.global(switcher.dir >= 0 and "quickshell:switcher-next" or "quickshell:switcher-prev"))
        end
    end
end, { timeout = 10, type = "repeat" })
switcherWatchTimer:set_enabled(false)

local function onCmdTab(dir)
    if MACOS_REVEAL and MACOS_REVEAL.is_active and MACOS_REVEAL.is_active() then
        MACOS_REVEAL.exit()
    end
    if not switcher.active then
        switcher.active = true
        switcher.visualShown = false
        switcher.dir = dir
        switcher.elapsedMs = 0
        switcher.watchedKeys = snapshotCmdKeys()
        switcherWatchTimer:set_enabled(true)
    else
        if not switcher.visualShown then
            switcher.visualShown = true
            hl.dispatch(hl.dsp.global(switcher.dir >= 0 and "quickshell:switcher-next" or "quickshell:switcher-prev"))
        end
        hl.dispatch(hl.dsp.global(dir >= 0 and "quickshell:switcher-next" or "quickshell:switcher-prev"))
    end
end

hl.unbind("SUPER + TAB")
hl.unbind("SUPER + Tab")
hl.unbind("SUPER + SHIFT + TAB")
hl.unbind("SUPER + SHIFT + Tab")
hl.bind("SUPER + Tab",         function() onCmdTab(1) end,  { description = "Mac: Switch apps (next)" })
hl.bind("SUPER + SHIFT + Tab", function() onCmdTab(-1) end, { description = "Mac: Switch apps (prev)" })

-- Immediate 0ms key-release hook (handles both evdev 56/125/1/28 and XKB 64/133/9/36 + isCmdStillHeld).
hl.on("input.keyboard.key", function(keycode, _time, state)
    if not switcher.active then return end
    if state == 1 and (keycode == 1 or keycode == 9 or keycode == 28 or keycode == 36) then
        resetSwitcher()
    elseif state == 0 then
        if (not isCmdStillHeld()) or keycode == 56 or keycode == 64 or keycode == 125 or keycode == 133 then
            finishSwitcher()
        end
    end
end)
_G.MACOS_SWITCHER = {
    quick_switch = quickSwitchApp,
    mru = buildAppMru,
    is_visual = function() return switcher.active and switcher.visualShown end,
}

-- macOS Cmd+` / Cmd+Shift+` (Spanish º key above Tab): cycle cleanly through windows of the SAME app!
local function cycleSameApp(dir)
    local active = hl.get_active_window()
    if not active or not active.address then return end
    local cls = winClass(active)
    if cls == "" then
        hl.dispatch(hl.dsp.window.cycle_next())
        hl.dispatch(hl.dsp.window.bring_to_top())
        return
    end
    local same = {}
    for _, win in ipairs(hl.get_windows()) do
        if win and win.address and not win.hidden and winClass(win) == cls then
            local ws = win.workspace and win.workspace.id or 0
            if ws >= 0 then
                table.insert(same, win)
            end
        end
    end
    if #same <= 1 then return end
    table.sort(same, function(a, b) return tostring(a.address) < tostring(b.address) end)
    local idx = 1
    for i, win in ipairs(same) do
        if win.address == active.address then idx = i; break end
    end
    local target = same[((idx - 1 + dir) % #same) + 1]
    if target and target.address then
        local activeWs = active.workspace and active.workspace.id or 0
        local targetWs = target.workspace and target.workspace.id or 0
        if targetWs > 0 and targetWs ~= activeWs then
            hl.dispatch(hl.dsp.focus({ workspace = tostring(targetWs) }))
        end
        hl.dispatch(hl.dsp.focus({ window = "address:" .. target.address }))
        hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = "address:" .. target.address }))
    end
end

hl.bind("SUPER + masculine",         function() cycleSameApp(1) end,  { description = "Mac: Next window of active app" })
hl.bind("SUPER + SHIFT + masculine", function() cycleSameApp(-1) end, { description = "Mac: Previous window of active app" })

-- Unified native Rust background daemon (BatteryOSD dismiss + Suspend-Lock + Auto Night Shift).
hl.exec_cmd(HOME .. "/.local/bin/quickintosh-helperd")

-- Idle dim / lock / sleep (battery only, see battery-idle-action.sh). Supervised by systemd so a
-- crash can't silently disable auto-lock; `start` is a no-op when it is already running.
hl.exec_cmd("systemctl --user import-environment WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE XDG_RUNTIME_DIR PATH; systemctl --user start quickintosh-idled.service")

-- macOS Ctrl+Cmd+Q -> hyprlock (native parallel Touch ID + password, falls back to Quickintosh lock).
hl.bind("SUPER + CTRL + Q", hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/lock-screen.sh"), { description = "Mac: Lock screen (Touch ID)" })

-- macOS Volume & Perceptual Brightness keys (fast direct wpctl clamped 0..100% + authentic Apple macOS volume pop + instant OSD!)
local VOL_POP = " && (pw-play --volume 0.55 " .. HOME .. "/.local/share/quickintosh/sounds/volume-pop.wav >/dev/null 2>&1 &)"
hl.unbind("XF86AudioRaiseVolume")
hl.unbind("XF86AudioLowerVolume")
hl.unbind("XF86AudioMute")
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 && wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+" .. VOL_POP), { locked = true, repeating = true, description = "Mac: Volume up (5%)" })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 && wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-" .. VOL_POP), { locked = true, repeating = true, description = "Mac: Volume down (5%)" })
hl.bind("XF86AudioMute",        hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true, description = "Mac: Mute audio" })
hl.bind("ALT + SHIFT + XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 && wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 2%+" .. VOL_POP), { locked = true, repeating = true, description = "Mac: Fine volume up (2%)" })
hl.bind("ALT + SHIFT + XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 && wpctl set-volume @DEFAULT_AUDIO_SINK@ 2%-" .. VOL_POP), { locked = true, repeating = true, description = "Mac: Fine volume down (2%)" })

-- Apple-style true exponential brightness keys (sub-ms native Unix datagram -> quickintosh-helperd)
hl.unbind("XF86MonBrightnessUp")
hl.unbind("XF86MonBrightnessDown")
hl.bind("XF86MonBrightnessUp",                  hl.dsp.exec_cmd(HOME .. "/.local/bin/brightness-send +1"),    { locked = true, repeating = true, description = "Mac: Exponential brightness up" })
hl.bind("XF86MonBrightnessDown",                hl.dsp.exec_cmd(HOME .. "/.local/bin/brightness-send -1"),    { locked = true, repeating = true, description = "Mac: Exponential brightness down" })
hl.bind("ALT + SHIFT + XF86MonBrightnessUp",    hl.dsp.exec_cmd(HOME .. "/.local/bin/brightness-send +0.33"), { locked = true, repeating = true, description = "Mac: Micro exponential brightness up" })
hl.bind("ALT + SHIFT + XF86MonBrightnessDown",  hl.dsp.exec_cmd(HOME .. "/.local/bin/brightness-send -0.33"), { locked = true, repeating = true, description = "Mac: Micro exponential brightness down" })

-- macOS Cmd+Option+D: toggle Dock Auto-Hide (native GlobalShortcut, <1ms)
hl.unbind("SUPER + ALT + D")
hl.bind("SUPER + ALT + D", hl.dsp.global("quickintosh:dock-autohide"), { description = "Mac: Toggle Dock auto-hide" })

-- macOS Cmd+M (minimize active window), Cmd+H (hide all windows of active app),
-- Cmd+Option+M (LIFO restore to current workspace, or toggle shelf if empty).
local minimizedStack = {}

local function pushMinimized(addr)
    if not addr then return end
    for i = #minimizedStack, 1, -1 do
        if minimizedStack[i] == addr then table.remove(minimizedStack, i) end
    end
    table.insert(minimizedStack, addr)
end
_G.MACOS_MINIMIZE = { push = pushMinimized }

hl.bind("SUPER + M", function()
    local w = hl.get_active_window()
    if not w or not w.address then return end
    pushMinimized(w.address)
    hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", silent = true, window = "address:" .. w.address }))
end, { description = "Mac: Minimize window" })

hl.unbind("SUPER + H")
hl.bind("SUPER + H", function()
    if _G.MACOS_SWITCHER and _G.MACOS_SWITCHER.is_visual and _G.MACOS_SWITCHER.is_visual() then
        hl.dispatch(hl.dsp.global("quickshell:switcher-hide"))
        return
    end
    local w = hl.get_active_window()
    if not w or not w.address then return end
    local cls = winClass(w)
    if cls == "" then
        pushMinimized(w.address)
        hl.dispatch(hl.dsp.window.tag({ tag = "+quickintosh-hidden", window = "address:" .. w.address }))
        hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", silent = true, window = "address:" .. w.address }))
        return
    end
    local moved = 0
    for _, win in ipairs(hl.get_windows()) do
        if win.address and not win.hidden and not win.pinned and (winClass(win) == cls) then
            local ws = win.workspace and win.workspace.id or 0
            if ws >= 0 then
                pushMinimized(win.address)
                hl.dispatch(hl.dsp.window.tag({ tag = "+quickintosh-hidden", window = "address:" .. win.address }))
                hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", silent = true, window = "address:" .. win.address }))
                moved = moved + 1
            end
        end
    end
    if moved == 0 then
        pushMinimized(w.address)
        hl.dispatch(hl.dsp.window.tag({ tag = "+quickintosh-hidden", window = "address:" .. w.address }))
        hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", silent = true, window = "address:" .. w.address }))
    end
end, { description = "Mac: Hide application (all windows)" })

hl.unbind("SUPER + ALT + M")
hl.bind("SUPER + ALT + M", function()
    local m = hl.get_active_monitor()
    local targetWs = (m and m.active_workspace and m.active_workspace.id) or 1
    local byAddr = {}
    for _, win in ipairs(hl.get_windows()) do
        if win.address then byAddr[win.address] = win end
    end
    while #minimizedStack > 0 do
        local addr = table.remove(minimizedStack)
        local win = byAddr[addr]
        if win and win.workspace and win.workspace.id < 0 then
            if hasHiddenTag(win) then
                local cls = winClass(win)
                if cls ~= "" then
                    for _, sib in ipairs(hl.get_windows()) do
                        if sib.address and sib.address ~= addr and winClass(sib) == cls and hasHiddenTag(sib) then
                            local sws = (sib.workspace and sib.workspace.id) or 0
                            if sws < 0 then
                                hl.dispatch(hl.dsp.window.move({ workspace = tostring(targetWs), silent = true, window = "address:" .. sib.address }))
                            end
                            hl.dispatch(hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = "address:" .. sib.address }))
                        end
                    end
                end
            end
            hl.dispatch(hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = "address:" .. addr }))
            hl.dispatch(hl.dsp.window.move({ workspace = tostring(targetWs), window = "address:" .. addr }))
            hl.dispatch(hl.dsp.focus({ window = "address:" .. addr }))
            hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = "address:" .. addr }))
            return
        end
    end
    hl.dispatch(hl.dsp.workspace.toggle_special("minimized"))
end, { description = "Mac: Restore last minimized/hidden window" })

-- HP ENVY 13 hardware optimization on login (webcam 50Hz anti-flicker + lighting, PipeWire B&O EQ check).
hl.exec_cmd(HOME .. "/.config/quickintosh/hypr/optimize-hardware.sh")

-- Native macOS Touch ID Keyring & Polkit Prompter floating Liquid Glass sheets
hl.window_rule({
    name = "quickintosh-keyring-prompter-clear-disabled",
    match = { class = "^org[.]quickintosh[.](KeyringPrompter|PolkitAgent)(Demo)?$" },
    tag = "-hyprglass_disabled",
})
hl.window_rule({
    name = "quickintosh-keyring-prompter",
    match = { class = "^org[.]quickintosh[.](KeyringPrompter|PolkitAgent)(Demo)?$" },
    float = true,
    center = true,
    pin = true,
    stay_focused = true,
    rounding = 12,
    border_size = 0,
    opacity = "1.0 1.0",
    tag = "+hyprglass_enabled",
})

-- Low-latency opaque window rules for typing/coding/browsing apps (eliminates 3-pass blur on every keystroke!)
hl.window_rule({
    name = "low-latency-solid-editors",
    match = { class = "^(antigravity|code|code-oss|cursor|firefox|obsidian|libreoffice.*)$" },
    opacity = "1.0 1.0",
    no_blur = true,
})

-- Tinycast-RS for Linux (zero-fork pure-Lua inotify trigger <0.3 ms; Quickintosh Spotlight on Cmd+Option+Space).
local tinycastSeq = os.time() * 1000000
local xdgRuntime = os.getenv("XDG_RUNTIME_DIR") or ""
local tinycastIpcPath = xdgRuntime .. "/quickintosh-ipc/tinycast-cmd.json"

local function triggerTinycast(mode)
    tinycastSeq = tinycastSeq + 1
    local payload = string.format('{"seq":%d,"action":"toggle","mode":"%s"}\n', tinycastSeq, mode)
    local f = io.open(tinycastIpcPath, "w")
    if f then
        f:write(payload)
        f:close()
    else
        hl.dispatch(hl.dsp.exec_cmd(HOME .. "/.local/bin/tinycast " .. (mode == "root" and "toggle" or mode)))
    end
end
_G.TRIGGER_TINYCAST = triggerTinycast

-- macOS Floating Picture-in-Picture (Cmd+Option+P): pin & float active window in bottom-right corner across all workspaces
local pipSaved = {}
local function togglePictureInPicture()
    local w = hl.get_active_window()
    if not w or not w.address then return end
    local sel = "address:" .. w.address
    local saved = pipSaved[w.address]
    if saved then
        pipSaved[w.address] = nil
        if w.pinned then
            hl.dispatch(hl.dsp.window.pin({ window = sel }))
        end
        if saved.w and saved.h then
            hl.dispatch(hl.dsp.window.resize({ x = saved.w, y = saved.h, exact = true, window = sel }))
        end
        if saved.x and saved.y then
            hl.dispatch(hl.dsp.window.move({ x = saved.x, y = saved.y, exact = true, window = sel }))
        end
        return
    end
    local ax = w.at and (w.at.x or w.at[1]) or 100
    local ay = w.at and (w.at.y or w.at[2]) or 80
    local aw = w.size and (w.size.x or w.size[1]) or 900
    local ah = w.size and (w.size.y or w.size[2]) or 600
    pipSaved[w.address] = { x = ax, y = ay, w = aw, h = ah }
    if w.fullscreen and w.fullscreen ~= 0 then
        hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 0, client = 0, action = "set", layout_aware = false, window = sel }))
    end
    if not w.floating then
        hl.dispatch(hl.dsp.window.float({ action = "set", window = sel }))
    end
    local m = hl.get_active_monitor()
    local sc = (m and m.scale and m.scale > 0) and m.scale or 1.0
    local mx = (m and m.x) or 0
    local my = (m and m.y) or 0
    local mw = math.floor(((m and m.width) or 1920) / sc + 0.5)
    local mh = math.floor(((m and m.height) or 1080) / sc + 0.5)
    local pw, ph = 480, 270
    local px = mx + mw - pw - 18
    local py = my + mh - ph - 24
    hl.dispatch(hl.dsp.window.resize({ x = pw, y = ph, exact = true, window = sel }))
    hl.dispatch(hl.dsp.window.move({ x = px, y = py, exact = true, window = sel }))
    if not w.pinned then
        hl.dispatch(hl.dsp.window.pin({ window = sel }))
    end
end

hl.on("window.close", function(w)
    if w and w.address then pipSaved[w.address] = nil end
end)

hl.layer_rule({ name = "quickintosh-tinycast", match = { namespace = "^quickintosh-tinycast$" }, no_anim = true, blur = true, ignore_alpha = 0.05 })
hl.unbind("SUPER + SPACE")
hl.unbind("SUPER + SHIFT + V")
hl.unbind("SUPER + ALT + N")
hl.unbind("SUPER + ALT + A")
hl.unbind("SUPER + ALT + P")
hl.unbind("SUPER + ALT + Escape")
hl.unbind("SUPER + ALT + Tab")
hl.unbind("SUPER + CTRL + W")
hl.bind("SUPER + SPACE", function() triggerTinycast("root") end,      { description = "Tinycast: Toggle command palette" })
hl.bind("SUPER + ALT + V", function() triggerTinycast("clipboard") end, { description = "Tinycast: TailClip Clipboard History" })
hl.bind("SUPER + ALT + N", function() triggerTinycast("notes") end,     { description = "Tinycast: Floating Markdown Notes" })
hl.bind("SUPER + ALT + Escape", function() triggerTinycast("kill") end, { description = "Mac: Force Quit Applications (Tinycast)" })
hl.bind("SUPER + ALT + Tab", function() triggerTinycast("windows") end, { description = "Mac: Fuzzy Open Windows Switcher" })
hl.bind("SUPER + CTRL + W",  function() triggerTinycast("windows") end, { description = "Mac: Fuzzy Open Windows Switcher" })
hl.bind("SUPER + ALT + P", togglePictureInPicture,                      { description = "Mac: Toggle Floating Picture-in-Picture" })
hl.bind("SUPER + CTRL + D", hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/macos-lookup.sh"), { description = "Mac: Look Up selected word" })
hl.bind("SUPER + SHIFT + V", hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/paste-plain-text.sh"), { description = "Mac: Paste as Plain Text" })
hl.bind("SUPER + ALT + A", hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/switch-audio-output.sh"), { description = "Mac: Switch Audio Output" })
hl.bind("SUPER + SHIFT + O", hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/live-text-ocr.sh"), { description = "Mac: Live Text OCR Screen Region" })
hl.unbind("SUPER + SHIFT + Q")
hl.bind("SUPER + SHIFT + Q", hl.dsp.global("quickintosh:logout"), { description = "Mac: Log Out" })
hl.unbind("SUPER + ALT + Q")
hl.bind("SUPER + ALT + Q", hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/scan-qr-screen.sh"), { description = "Mac: Scan QR Code on Screen" })
hl.exec_cmd(HOME .. "/.local/bin/tinycast-rs")
