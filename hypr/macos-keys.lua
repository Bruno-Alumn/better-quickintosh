-- macOS-style Command (Super / physical Left Alt) & Option (Alt / physical Win) shortcuts.
-- Physical Left Alt -> Super (Cmd), Physical Win -> Alt (Option),
-- Physical Ctrl -> Control (normal), Physical Right Alt -> AltGr (Spanish).
local HOME = os.getenv("HOME")
local function winClass(w)
    if not w then return "" end
    if w.class and w.class ~= "" then return w.class end
    return w.initial_class or ""
end

local function isTerminal(w)
    return MACOS_APPS.is_terminal(w)
end

local function isFinder(w)
    local cls = winClass(w)
    return cls == "org.gnome.Nautilus" or cls == "nautilus"
end

-- A panel that holds the keyboard (Tinycast, Spotlight, a Control Center field, a file being
-- renamed on the Desktop) is a layer, not a window. hl.get_active_window() still names the
-- window behind it, and send_shortcut with a `window` moves the keyboard to that window for
-- the keystroke: Cmd+V in Spotlight pasted into the app behind, Cmd+W closed its tab.
-- All of these panels ask for exclusive keyboard focus (1), which Hyprland always grants, so
-- one mapped layer in that mode means the keyboard is not the window's. A shortcut sent with
-- no `window` reaches whatever has the keyboard.
local POPUP = {} -- stands in for the active window while a panel has the keyboard
-- And this one while the desktop has it: after a click on it, or when no window is open. Its layer
-- takes keys (2, on demand) only then (DesktopLayer.qml). It is a part of the Finder.
local DESKTOP = { class = "org.gnome.Nautilus" }
local TINYCAST_NS = "quickintosh-tinycast"

local function keyboardLayer()
    local ok, layers = pcall(hl.get_layers)
    if not ok or type(layers) ~= "table" then return nil end
    for _, l in ipairs(layers) do
        if l.mapped and l.keyboard_interactivity == 1 then return l end
    end
    return nil
end

local function desktopHasKeyboard()
    local ok, layers = pcall(hl.get_layers)
    for _, l in ipairs(ok and type(layers) == "table" and layers or {}) do
        if l.namespace == "quickshell:desktop" and l.mapped and l.keyboard_interactivity == 2 then return true end
    end
    return false
end

-- What a forwarded shortcut is for: POPUP, DESKTOP, the active window, or nil.
local function shortcutTarget()
    if keyboardLayer() then return POPUP end
    if desktopHasKeyboard() then return DESKTOP end
    local w = hl.get_active_window()
    if w and w.address then return w end
    return nil
end

-- A key name is looked up in the keyboard's active layout, and only among the characters a key
-- types without Shift: "bracketleft" does not exist on a Spanish keyboard, "1" not on a French
-- one, "c" not while the Russian layout is on. Then Hyprland answers "key not found" and
-- nothing is typed. So the key that was just pressed is sent on by its number, which is the
-- same on every layout; the name is for keys that nobody pressed (Home, Return).
local pressedCode = nil
hl.on("input.keyboard.key", function(keycode, _time, state)
    if state == 1 then pressedCode = keycode end
end)

local bindKey = nil -- key of the binding that is running
local function keyToSend(key)
    if not bindKey or not pressedCode or key:find("code:", 1, true) or key:lower() ~= bindKey:lower() then return key end
    -- Not the same key if the user moved this shortcut to another chord.
    if #key == 1 then key = key:lower() end
    if hl.is_key_down(pressedCode) and hl.is_key_down(key) then return "code:" .. pressedCode end
    return key
end

-- Run `fn` with `key` as the key that was pressed.
local function withKey(key, fn, ...)
    local before = bindKey
    bindKey = key
    local ok, err = pcall(fn, ...)
    bindKey = before
    if not ok then error(err, 0) end
end

local function sendTo(target, mods, key)
    key = keyToSend(key)
    if target == POPUP or target == DESKTOP then
        hl.dispatch(hl.dsp.send_shortcut({ mods = mods, key = key }))
    elseif target and target.address then
        hl.dispatch(hl.dsp.send_shortcut({ mods = mods, key = key, window = "address:" .. target.address }))
    end
end

-- Tinycast reads Mac chords itself, and a game must not see Cmd+W as "crouch and walk".
local function takesChordAsTyped(target)
    if target == DESKTOP then return false end
    if target ~= POPUP then return MACOS_APPS.is_game(target) end
    local layer = keyboardLayer()
    return layer ~= nil and layer.namespace == TINYCAST_NS
end

-- For the binds that turn a Mac chord into the Linux one (Cmd+V -> Ctrl+V). Tinycast reads
-- Mac chords itself (Cmd+Backspace clears, Option+Backspace deletes a word), so while it has
-- the keyboard it gets the chord as typed. `fn` gets shortcutTarget(), never nil.
-- So does a game.
local function fwdBind(chord, fn, opts)
    local mods, key = chord:match("^(.*) %+ ([^+]+)$")
    local function run()
        local target = shortcutTarget()
        if not target then return end
        if takesChordAsTyped(target) then sendTo(target, mods, key) else fn(target) end
    end
    hl.bind(chord, function() withKey(key, run) end, opts)
end

-- Some keys have no name that works on every keyboard: "bracketleft" needs AltGr on a Spanish
-- one, the digits need Shift on a French one, and the key above Tab is `masculine` here but
-- `grave` on a US keyboard. `physicalBind` binds the key by its place (XKB code) next to the
-- binding by name. Both can match one key press, so this one steps back when the key types a
-- character that has its own Cmd binding. A shortcut the user moved elsewhere (`label` in
-- shortcuts.tsv) has no second binding.
local NAMED = { "bracketleft", "bracketright", "plus", "equal", "minus", "comma", "period", "masculine", "backslash",
    "0", "1", "2", "3", "4", "5", "6", "7", "8", "9" }
local function physicalBind(mods, code, label, fn, opts)
    if hl._quickintoshIsMoved and hl._quickintoshIsMoved(label) then return end
    local native = hl._quickintoshNativeBind or hl.bind -- not a row of its own in the settings
    native(mods .. " + code:" .. code, function()
        for _, name in ipairs(NAMED) do
            if hl.is_key_down(name) then return end
        end
        if type(fn) == "function" then fn() else hl.dispatch(fn) end
    end, opts)
end

-- For the binds that act on the active window itself (quit, minimize, hide). While a panel
-- has the keyboard, that window is the one behind it: Cmd+Q in Spotlight must not quit the
-- app underneath with its unsaved work. As on macOS the key is the panel's: Tinycast gets
-- the chord as typed, the shell's panels have no use for it. True if a panel took the key.
local function panelTakes(mods, key)
    local layer = keyboardLayer()
    if not layer then return desktopHasKeyboard() end -- nor does the Finder quit or hide with its desktop
    if layer.namespace == TINYCAST_NS then
        withKey(key, sendTo, POPUP, mods, key)
    end
    return true
end
_G.PANEL_TAKES = panelTakes -- macos-windows.lua

-- What is typed right after the shortcut of a search panel is meant for the panel, but until its layer
-- is there Hyprland gives it to the window behind: "blue" searched for "ue", and wrote "bl" in the
-- letter being written. So the keys are held in a submap of their own, which takes every key, and sent
-- on when the panel has the keyboard. If it does not come, the window gets them after all.
-- Hyprland's word is not enough for that: Qt drops keys until its window is active, one round trip after
-- the layer is there. The shell's panels say when they are (TypeAhead.qml); if one does not, and for
-- Tinycast, the keys come a little later.
local TYPE_AHEAD, TYPE_AHEAD_MS = "quickintosh-type-ahead", 700
local SETTLE_MS, SETTLE_TINYCAST_MS = 2000, 40 -- a panel has always said so, but on a busy computer after a second
local held = nil -- the keys while they are held
local heldFor, cameSince = nil, false -- the panel they are for, and whether it was opened since
hl.define_submap(TYPE_AHEAD, function()
    (hl._quickintoshNativeBind or hl.bind)("catchall", function() end, { ignore_mods = true })
end)
local function isDown(...)
    for _, code in ipairs({ ... }) do
        if hl.is_key_down(code) then return true end
    end
    return false
end
local MODIFIER_KEYS = { [37] = true, [50] = true, [62] = true, [64] = true, [66] = true, [105] = true, [108] = true, [133] = true, [134] = true }
hl.on("input.keyboard.key", function(keycode, _time, state)
    if not held or state ~= 1 or MODIFIER_KEYS[keycode] or isDown(37, 64, 105, 133, 134) then return end
    local mods = {}
    if isDown(50, 62) then mods[#mods + 1] = "SHIFT" end
    if isDown(108) then mods[#mods + 1] = "MOD5" end -- AltGr
    held[#held + 1] = { mods = table.concat(mods, " + "), key = "code:" .. keycode }
end)
local function letGo()
    local keys = held
    held = nil
    hl.dispatch(hl.dsp.submap("reset"))
    for _, k in ipairs(keys or {}) do hl.dispatch(hl.dsp.send_shortcut(k)) end
end
-- A reload of this file while keys are held forgets that they are.
if hl.get_current_submap() == TYPE_AHEAD then hl.timer(letGo, { timeout = 1, type = "oneshot" }) end

-- Not keyboardLayer(): the AI window can be open below, and it has an exclusive keyboard too.
local function panelHasKeyboard(namespace)
    local ok, layers = pcall(hl.get_layers)
    for _, l in ipairs(ok and type(layers) == "table" and layers or {}) do
        if l.mapped and l.keyboard_interactivity == 1 and l.namespace == namespace then return true end
    end
    return false
end

-- `namespace`: the layer that opens. To be called before what opens it.
local function holdKeysFor(namespace, atMost)
    if held then return end
    if panelHasKeyboard(namespace) then return end -- the shortcut closes it
    -- Escape is Exposé's as long as that is open, and the panel would never see it.
    if MACOS_EXPOSE and MACOS_EXPOSE.is_active() then MACOS_EXPOSE.exit(nil) end
    local mine = {}
    held, heldFor, cameSince = mine, namespace, false
    hl.dispatch(hl.dsp.submap(TYPE_AHEAD))
    local function done()
        if held == mine then letGo() end
    end
    -- Timers of their own for the longest it may take: on a busy machine the one that looks is late every time.
    local there, look = false, nil
    look = hl.timer(function()
        if held ~= mine then look:set_enabled(false) return end
        if there or not panelHasKeyboard(namespace) then return end
        there = true
        hl.timer(done, { timeout = namespace == TINYCAST_NS and SETTLE_TINYCAST_MS or SETTLE_MS, type = "oneshot" })
    end, { timeout = 10, type = "repeat" })
    hl.timer(function()
        if not (there or panelHasKeyboard(namespace)) then done() end
    end, { timeout = atMost or TYPE_AHEAD_MS, type = "oneshot" })
end
_G.HOLD_KEYS_FOR = holdKeysFor
function _G.KEYS_CAN_COME(namespace)
    if held and heldFor == namespace and panelHasKeyboard(namespace) then letGo() end
end
-- Opened and closed again at once: nothing to wait for. Not so if it is still closing from the time before.
hl.on("layer.opened", function(layer)
    if held and layer and layer.namespace == heldFor then cameSince = true end
end)
hl.on("layer.closed", function(layer)
    if not (held and cameSince and layer and layer.namespace == heldFor) then return end
    local mine = held
    hl.timer(function() -- it has the keyboard until after this event
        if held == mine then letGo() end
    end, { timeout = 10, type = "oneshot" })
end)

-- With the app switcher open, Cmd and an arrow choose an app.
local SWITCHER_STEP = { left = "quickshell:switcher-prev", right = "quickshell:switcher-next" }

-- The panel also closes by itself (a click, a while without a key), with Cmd still down.
local function switcherOpen()
    if not (MACOS_SWITCHER and MACOS_SWITCHER.is_visual()) then return false end
    local ok, layers = pcall(hl.get_layers)
    for _, l in ipairs(ok and type(layers) == "table" and layers or {}) do
        if l.mapped and l.namespace == "quickshell:switcher" then return true end
    end
    return false
end

local function cmdBind(key, normalMods, normalKey, termMods, termKey, desc, opts)
    local bindOpts = { description = desc }
    if opts then
        for k, v in pairs(opts) do bindOpts[k] = v end
    end
    hl.unbind("SUPER + " .. key)
    local step = SWITCHER_STEP[key]
    fwdBind("SUPER + " .. key, function(w)
        if step and switcherOpen() then
            hl.dispatch(hl.dsp.global(step))
        elseif termMods == false and isTerminal(w) then
            return -- no safe terminal equivalent (see TERM_NOOP note below)
        elseif termMods and isTerminal(w) then
            sendTo(w, termMods, termKey or normalKey)
        else
            sendTo(w, normalMods, normalKey)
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
fwdBind("SUPER + SHIFT + Z", function(w)
    sendTo(w, "CTRL + SHIFT", "z")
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

-- Windows of the desktop itself, which know no Ctrl+W and have no tabs. The class is not always spelled the same.
for _, name in ipairs({ "settings", "activitymonitor", "about", "music", "quicklook" }) do
    SINGLE_WINDOW_CLASSES["org.quickintosh." .. name] = true
end

-- Tabs, windows, navigation & common app shortcuts
cmdBind("T", "CTRL", "t", "CTRL + SHIFT", "t", "Mac: New tab")
fwdBind("SUPER + SHIFT + T", function(w)
    sendTo(w, "CTRL + SHIFT", "t")
end, { description = "Mac: Reopen closed tab" })
hl.unbind("SUPER + W")
fwdBind("SUPER + W", function(w)
    local cls = winClass(w)
    if SINGLE_WINDOW_CLASSES[cls] or SINGLE_WINDOW_CLASSES[cls:lower()] then
        hl.dispatch(hl.dsp.window.close({ window = "address:" .. w.address }))
    elseif isTerminal(w) then
        sendTo(w, "CTRL + SHIFT", "w")
    else
        sendTo(w, "CTRL", "w")
    end
end, { description = "Mac: Close tab or single-window utility" })
local function quitApp(w)
    if not w or not w.address then return end
    local cls = winClass(w)
    if cls == "" then
        hl.dispatch(hl.dsp.window.close({ window = "address:" .. w.address }))
        return
    end
    for _, win in ipairs(hl.get_windows()) do
        if win.address and winClass(win) == cls then
            hl.dispatch(hl.dsp.window.close({ window = "address:" .. win.address }))
        end
    end
end
hl.unbind("SUPER + Q")
hl.bind("SUPER + Q", function()
    if _G.MACOS_SWITCHER and _G.MACOS_SWITCHER.is_visual and _G.MACOS_SWITCHER.is_visual() then
        hl.dispatch(hl.dsp.global("quickshell:switcher-quit"))
        return
    end
    if panelTakes("SUPER", "Q") then return end
    quitApp(hl.get_active_window())
end, { description = "Mac: Quit application (all windows)" })
hl.unbind("SUPER + N")
fwdBind("SUPER + N", function(w)
    if w == DESKTOP then
        hl.dispatch(hl.dsp.exec_cmd("rice-file-manager"))
    else
        sendTo(w, isTerminal(w) and "CTRL + SHIFT" or "CTRL", "n")
    end
end, { description = "Mac: New window" })
cmdBind("R", "CTRL", "r", false, nil, "Mac: Reload")
cmdBind("L", "CTRL", "l", nil, nil, "Mac: Focus address bar")
cmdBind("P", "CTRL", "p", false, nil, "Mac: Print / Quick open")
cmdBind("O", "CTRL", "o", false, nil, "Mac: Open")
cmdBind("K", "CTRL", "k", "CTRL", "l", "Mac: Command palette / Link (terminal: clear)")
cmdBind("B", "CTRL", "b", false, nil, "Mac: Bold / Sidebar")
hl.unbind("SUPER + I")
fwdBind("SUPER + I", function(w)
    if isFinder(w) then
        sendTo(w, "ALT", "Return")
    else
        sendTo(w, "CTRL", "i")
    end
end, { description = "Mac: Get Info (Finder) / Italic" })
-- macOS Finder shortcuts: Cmd+Shift+N (New Folder; Night Shift elsewhere), Cmd+Shift+. (Hidden files), Cmd+Shift+G (Go to Folder)
hl.unbind("SUPER + SHIFT + N")
hl.bind("SUPER + SHIFT + N", function()
    local w = shortcutTarget()
    if isFinder(w) then
        sendTo(w, "CTRL + SHIFT", "n")
    else
        hl.dispatch(hl.dsp.global("quickintosh:nightlight"))
    end
end, { description = "Mac: New Folder (Finder) / Toggle Night Shift" })
hl.bind("SUPER + SHIFT + period", function()
    local w = shortcutTarget()
    if isFinder(w) then sendTo(w, "CTRL", "h") end
end, { description = "Mac: Toggle hidden files in Finder" })
hl.bind("SUPER + SHIFT + G", function()
    local w = shortcutTarget()
    if not w or takesChordAsTyped(w) then return sendTo(w, "SUPER + SHIFT", "g") end
    if isFinder(w) then sendTo(w, "CTRL", "l") elseif not isTerminal(w) then sendTo(w, "CTRL + SHIFT", "g") end
end, { description = "Mac: Go to Folder in Finder" }) -- a chord from Settings is kept under this name
cmdBind("comma", "CTRL", "comma", nil, nil, "Mac: Preferences")

-- Browser / App Back & Forward (Cmd+[ / Cmd+])
cmdBind("bracketleft", "ALT", "left", nil, nil, "Mac: Back")
cmdBind("bracketright", "ALT", "right", nil, nil, "Mac: Forward")
-- The same two keys where they type something else, and Cmd+AltGr+[ ] as a Spanish keyboard
-- prints them.
local function historyKey(arrow)
    return function()
        local target = shortcutTarget()
        if target and not takesChordAsTyped(target) then sendTo(target, "ALT", arrow) end
    end
end
for _, k in ipairs({ { 34, "Mac: Back", "left" }, { 35, "Mac: Forward", "right" } }) do
    physicalBind("SUPER", k[1], k[2], historyKey(k[3]))
    if not (hl._quickintoshIsMoved and hl._quickintoshIsMoved(k[2])) then
        (hl._quickintoshNativeBind or hl.bind)("SUPER + MOD5 + code:" .. k[1], historyKey(k[3]))
    end
end

-- macOS app zoom (Spanish layout: + is 'plus', - is 'minus', 0 is '0')
cmdBind("plus", "CTRL", "plus", nil, nil, "Mac: Zoom in")
cmdBind("equal", "CTRL", "equal", nil, nil, "Mac: Zoom in (alt)")
cmdBind("minus", "CTRL", "minus", nil, nil, "Mac: Zoom out")
cmdBind("0", "CTRL", "0", nil, nil, "Mac: Reset zoom")
physicalBind("SUPER", 19, "Mac: Reset zoom", function()
    local target = shortcutTarget()
    if target then sendTo(target, takesChordAsTyped(target) and "SUPER" or "CTRL", "code:19") end
end)

-- macOS Text Editing & Cursor Navigation (Option = word, Cmd = line/document)
-- Option + Left/Right: jump by word
fwdBind("ALT + left", function(w)
    if isTerminal(w) then sendTo(w, "ALT", "b") else sendTo(w, "CTRL", "left") end
end, { repeating = true, description = "Mac: Word left" })

fwdBind("ALT + right", function(w)
    if isTerminal(w) then sendTo(w, "ALT", "f") else sendTo(w, "CTRL", "right") end
end, { repeating = true, description = "Mac: Word right" })

-- Option + Shift + Left/Right: select by word
fwdBind("ALT + SHIFT + left", function(w)
    sendTo(w, "CTRL + SHIFT", "left")
end, { repeating = true, description = "Mac: Select word left" })

fwdBind("ALT + SHIFT + right", function(w)
    sendTo(w, "CTRL + SHIFT", "right")
end, { repeating = true, description = "Mac: Select word right" })

-- Option + BackSpace: delete previous word
fwdBind("ALT + BackSpace", function(w)
    if isTerminal(w) then sendTo(w, "CTRL", "w") else sendTo(w, "CTRL", "BackSpace") end
end, { repeating = true, description = "Mac: Delete word" })

-- Cmd + Left/Right: start/end of line (Ctrl+A / Ctrl+E in terminals)
cmdBind("left", "", "Home", "CTRL", "a", "Mac: Start of line", { repeating = true })
cmdBind("right", "", "End", "CTRL", "e", "Mac: End of line", { repeating = true })

-- Cmd + Shift + Left/Right: select to start/end of line
hl.unbind("SUPER + SHIFT + left")
fwdBind("SUPER + SHIFT + left", function(w)
    sendTo(w, "SHIFT", "Home")
end, { repeating = true, description = "Mac: Select to line start" })

hl.unbind("SUPER + SHIFT + right")
fwdBind("SUPER + SHIFT + right", function(w)
    sendTo(w, "SHIFT", "End")
end, { repeating = true, description = "Mac: Select to line end" })

-- Cmd + Up/Down: Enclosing folder / Open in Finder; Top / Bottom of document elsewhere
hl.unbind("SUPER + up")
fwdBind("SUPER + up", function(w)
    if isFinder(w) then sendTo(w, "ALT", "Up") else sendTo(w, "CTRL", "Home") end
end, { description = "Mac: Enclosing folder (Finder) / Top of document" })
hl.unbind("SUPER + down")
fwdBind("SUPER + down", function(w)
    -- Return renames in the Finder.
    if isFinder(w) then sendTo(w, "CTRL", "o") else sendTo(w, "CTRL", "End") end
end, { description = "Mac: Open item (Finder) / Bottom of document" })

-- Cmd + Shift + Up/Down: select to top/bottom of document
hl.unbind("SUPER + SHIFT + up")
fwdBind("SUPER + SHIFT + up", function(w)
    sendTo(w, "CTRL + SHIFT", "Home")
end, { description = "Mac: Select to top of document" })

hl.unbind("SUPER + SHIFT + down")
fwdBind("SUPER + SHIFT + down", function(w)
    sendTo(w, "CTRL + SHIFT", "End")
end, { description = "Mac: Select to bottom of document" })

-- Cmd + BackSpace: Move to Trash in Finder; delete to start of line elsewhere
fwdBind("SUPER + BackSpace", function(w)
    if isFinder(w) then
        sendTo(w, "", "Delete")
    elseif isTerminal(w) then
        sendTo(w, "CTRL", "u")
    else
        sendTo(w, "SHIFT", "Home")
        sendTo(w, "", "BackSpace")
    end
end, { description = "Mac: Move to Trash (Finder) / Delete to line start" })

-- macOS Screenshots (Cmd+Shift+3 / 4 / 5; with Ctrl, 3 and 4 only copy), VA-API Screen Recorder (Cmd+Shift+6) & Emoji Picker (Ctrl+Cmd+Space)
-- CaptureIntegration.qml plays the shutter when a picture is taken, not when the area is still being chosen.
hl.unbind("SUPER + SHIFT + 3")
hl.unbind("SUPER + SHIFT + 4")
hl.unbind("SUPER + SHIFT + 5")
hl.unbind("SUPER + SHIFT + 6")
for digit, shot in pairs({
    [3] = { hl.dsp.global("quickintosh:screenshot-save"), "Mac: Fullscreen screenshot" },
    [4] = { hl.dsp.global("quickintosh:screenshot-save-area"), "Mac: Region screenshot" },
    [5] = { hl.dsp.global("quickintosh:screenshot-region"), "Mac: Screen toolkit & recorder" },
    [6] = { hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/screen-record.sh"), "Mac: Toggle VA-API screen recording" },
}) do
    hl.bind("SUPER + SHIFT + " .. digit, shot[1], { description = shot[2] })
    physicalBind("SUPER + SHIFT", 9 + digit, shot[2], shot[1])
end
for digit, shot in pairs({
    [3] = { hl.dsp.global("quickintosh:screenshot-copy"), "Mac: Copy fullscreen screenshot" },
    [4] = { hl.dsp.global("quickintosh:screenshot-copy-area"), "Mac: Copy region screenshot" },
}) do
    hl.bind("SUPER + CTRL + SHIFT + " .. digit, shot[1], { description = shot[2] })
    physicalBind("SUPER + CTRL + SHIFT", 9 + digit, shot[2], shot[1])
end
hl.bind("SUPER + CTRL + SPACE", function()
    holdKeysFor("quickintosh-emoji-picker", 2000) -- it looks for the text cursor first, which takes a while
    hl.dispatch(hl.dsp.global("quickintosh:emoji"))
end, { description = "Mac: Emoji picker" })

-- Exposé thumbnails are not real window frames: restore those before reading or changing one.
local function leaveExpose()
    if MACOS_EXPOSE and MACOS_EXPOSE.is_active() then MACOS_EXPOSE.exit(nil) end
end

-- macOS Sequoia / Rectangle Window Snapping (Ctrl + Option + Arrows / U,I,J,K / Return / C)
local function snapActive(mode)
    leaveExpose()
    local w = hl.get_active_window()
    if not w or not w.address then return end
    if not MACOS_SNAP then return end
    local sel = "address:" .. w.address
    -- The window's own display: focus can be on another one than the pointer.
    local z = MACOS_SNAP.compute_zones(MACOS_SNAP.window_monitor(w))
    local fill = z.fill

    -- Leave fullscreen first: Hyprland refuses to move a fullscreen window, and the frame to
    -- restore later is the one it returns to.
    if w.fullscreen and w.fullscreen ~= 0 then
        hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 0, client = 0, action = "set", layout_aware = false, window = sel }))
    end
    if not w.floating then
        hl.dispatch(hl.dsp.window.float({ action = "enable", window = sel }))
    end

    if mode == "maximize" then
        local pre = MACOS_SNAP.get_pre_snap(w.address)
        if pre and pre.zone == "fill" then
            MACOS_SNAP.restore_pre_snap(w)
        else
            MACOS_SNAP.record_pre_snap(w, "fill")
            hl.dispatch(hl.dsp.window.resize({ x = fill.w, y = fill.h, window = sel }))
            hl.dispatch(hl.dsp.window.move({ x = fill.x, y = fill.y, window = sel }))
        end
        return
    end

    if mode == "center" then
        -- macOS "Center" keeps the window's size.
        local cw = w.size and w.size.x or fill.w
        local ch = w.size and w.size.y or fill.h
        local tw, th = math.min(cw, fill.w), math.min(ch, fill.h)
        if MACOS_SNAP.is_snapped(w.address) then MACOS_SNAP.record_pre_snap(w, "center") end
        if tw ~= cw or th ~= ch then
            hl.dispatch(hl.dsp.window.resize({ x = tw, y = th, window = sel }))
        end
        hl.dispatch(hl.dsp.window.move({
            x = fill.x + math.floor((fill.w - tw) / 2),
            y = fill.y + math.floor((fill.h - th) / 2),
            window = sel,
        }))
        return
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
    local rect = zoneKey and z[zoneKey]
    if not rect then return end
    MACOS_SNAP.record_pre_snap(w, zoneKey)
    hl.dispatch(hl.dsp.window.resize({ x = rect.w, y = rect.h, window = sel }))
    hl.dispatch(hl.dsp.window.move({ x = rect.x, y = rect.y, window = sel }))
    MACOS_SNAP.keep_inside(w.address)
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
fwdBind("SUPER + Return", function(w)
    sendTo(w, "CTRL", "Return")
end, { description = "Mac: Submit / Queue message (Ctrl+Enter)" })
fwdBind("SUPER + KP_Enter", function(w)
    sendTo(w, "CTRL", "Return")
end, { description = "Mac: Submit / Queue message (Numpad)" })
fwdBind("SUPER + SHIFT + Return", function(w)
    sendTo(w, "CTRL + SHIFT", "Return")
end, { description = "Mac: Ctrl+Shift+Enter" })

-- Common IDE / App Cmd+Shift shortcuts (Antigravity / VS Code / Browsers)
hl.unbind("SUPER + SHIFT + P")
fwdBind("SUPER + SHIFT + P", function(w)
    sendTo(w, "CTRL + SHIFT", "p")
end, { description = "Mac: Command Palette (Ctrl+Shift+P)" })
hl.unbind("SUPER + SHIFT + F")
fwdBind("SUPER + SHIFT + F", function(w)
    sendTo(w, "CTRL + SHIFT", "f")
end, { description = "Mac: Find in Files (Ctrl+Shift+F)" })
hl.unbind("SUPER + SHIFT + S")
fwdBind("SUPER + SHIFT + S", function(w)
    sendTo(w, "CTRL + SHIFT", "s")
end, { description = "Mac: Save As (Ctrl+Shift+S)" })
cmdBind("G", "CTRL", "g", nil, nil, "Mac: Find Next / Go to Line")

-- hyprland.lua has tools of its own on chords that every Mac app uses: Cmd+Shift+R recorded the
-- screen instead of reloading the page, Cmd+Shift+M switched the screen off, Cmd+\ changed the
-- whole desktop, Cmd+D slid in an empty scratchpad. The app gets these keys.
cmdBind("E", "CTRL", "e", false, nil, "Mac: Use selection for search")
cmdBind("U", "CTRL", "u", false, nil, "Mac: Underline / View source")
cmdBind("backslash", "CTRL", "backslash", false, nil, "Mac: Split editor")
cmdBind("period", "CTRL", "period", "CTRL", "c", "Mac: Quick fix (terminal: stop)")
hl.unbind("SUPER + D")
fwdBind("SUPER + D", function(w)
    if w ~= DESKTOP and isFinder(w) then
        sendTo(w, "CTRL + ALT", "d") -- the script "Duplicate" (tools/deploy.sh scripts); Ctrl+D is a bookmark there
    elseif not isTerminal(w) then
        sendTo(w, "CTRL", "d")
    end
end, { description = "Mac: Duplicate (Finder) / Bookmark" })
hl.unbind("SUPER + Y")
fwdBind("SUPER + Y", function(w)
    if isFinder(w) then sendTo(w, "", "space") elseif not isTerminal(w) then sendTo(w, "CTRL", "y") end
end, { description = "Mac: Quick Look (Finder) / Redo" })
for key, desc in pairs({
    B = "Bookmarks bar", C = "Inspect element", D = "Bookmark all tabs", E = "Explorer", M = "Problems / Mute",
    R = "Reload without cache", backslash = "Tab overview", equal = "Zoom in", minus = "Zoom out",
}) do
    hl.unbind("SUPER + SHIFT + " .. key)
    fwdBind("SUPER + SHIFT + " .. key, function(w)
        if isTerminal(w) and key ~= "equal" and key ~= "minus" then return end
        sendTo(w, key == "minus" and "CTRL" or "CTRL + SHIFT", #key == 1 and key:lower() or key)
    end, { description = "Mac: " .. desc })
end
-- The tab to the left and to the right, on both pairs of keys Mac browsers have for it.
local function tabKey(key)
    return function(w)
        -- Not the brackets: a Spanish keyboard has no key of that name.
        if isTerminal(w) then sendTo(w, key == "Prior" and "CTRL + SHIFT" or "CTRL", "Tab")
        else sendTo(w, "CTRL", key) end
    end
end
for _, t in ipairs({ { "left", "bracketleft", 34, "Prior", "Mac: Previous tab" }, { "right", "bracketright", 35, "Next", "Mac: Next tab" } }) do
    hl.unbind("SUPER + ALT + " .. t[1])
    fwdBind("SUPER + ALT + " .. t[1], tabKey(t[4]), { repeating = true, description = t[5] })
    hl.unbind("SUPER + SHIFT + " .. t[2])
    fwdBind("SUPER + SHIFT + " .. t[2], tabKey(t[4]), { repeating = true, description = t[5] .. " (brackets)" })
    physicalBind("SUPER + SHIFT", t[3], t[5] .. " (brackets)", function()
        local w = shortcutTarget()
        if w and not takesChordAsTyped(w) then tabKey(t[4])(w) end
    end, { repeating = true })
end
cmdBind("J", "CTRL", "j", false, nil, "Mac: Downloads / Panel")
hl.unbind("SUPER + slash")
cmdBind("slash", "CTRL", "slash", false, nil, "Mac: Comment")
hl.unbind("SUPER + ALT + S")
fwdBind("SUPER + ALT + S", function(w)
    if isFinder(w) then sendTo(w, "", "F9") else sendTo(w, "CTRL + ALT", "s") end
end, { description = "Mac: Show or hide the sidebar (Finder)" })
hl.unbind("SUPER + SHIFT + W")
hl.bind("SUPER + SHIFT + W", function()
    local w = shortcutTarget()
    if w and w.address then hl.dispatch(hl.dsp.window.close({ window = "address:" .. w.address })) end
end, { description = "Mac: Close window with all its tabs" })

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

-- focus_history_id is 0 for the most recent window and -1 for one that was never focused:
-- rank the latter last instead of first.
local function focusRank(w)
    local h = w and w.focus_history_id
    return (type(h) == "number" and h >= 0) and h or 999998
end

local function sortByRecency(wins)
    table.sort(wins, function(a, b)
        local ra, rb = focusRank(a), focusRank(b)
        if ra ~= rb then return ra < rb end
        return tostring(a.address or "") < tostring(b.address or "")
    end)
    return wins
end

-- Minimized, hidden and scratchpad windows live on special workspaces. Their `workspace.id`
-- is nil in Hyprland 0.57, so an `id < 0` test either misses them or raises an error.
local function isStashed(w)
    return w ~= nil and w.workspace ~= nil and w.workspace.special == true
end

-- Stage Manager keeps the apps beside the stage on special:qistage_N. They are open on Space N, not put away.
local function stageOrigin(w)
    if not isStashed(w) then return nil end
    return tonumber((tostring(w.workspace.name):match("^special:qistage_([1-9]%d*)$")))
end

local function isPutAway(w)
    return isStashed(w) and not stageOrigin(w)
end

local function workspaceSelector(ws)
    if not ws then return nil end
    if ws.id then return tostring(ws.id) end
    if ws.special then return ws.name end
    return "name:" .. (ws.addressable_name or ws.name)
end

local function activeWorkspaceSelector()
    local m = hl.get_active_monitor()
    return workspaceSelector(m and m.active_workspace) or "1"
end

-- One entry per app, most recent first. The entry points at the app's most recent window that
-- is on screen, or at a minimized one only if the app has nothing else.
local function buildAppMru()
    local byClass, apps = {}, {}
    for _, w in ipairs(sortByRecency(hl.get_windows())) do
        local cls = winClass(w)
        if cls ~= "" and w.address then
            local app = byClass[cls]
            if not app or (app.stashed and not isPutAway(w)) then
                if not app then
                    app = { cls = cls }
                    byClass[cls] = app
                    table.insert(apps, app)
                end
                app.addr = w.address
                app.stashed = isPutAway(w)
                app.ws = workspaceSelector(w.workspace)
            end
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

local function quickSwitchApp(dir, apps, activeCls)
    apps = apps or buildAppMru()
    activeCls = activeCls or winClass(hl.get_active_window())
    -- Previous app for a tap, least recent one for Shift. With no focused window (everything
    -- minimized) the most recent app itself is the target.
    local target = nil
    for i = 1, #apps do
        local app = (dir >= 0) and apps[i] or apps[#apps + 1 - i]
        if app.cls ~= activeCls then target = app; break end
    end
    if not target then return end
    local curWs = activeWorkspaceSelector()
    local sel = "address:" .. target.addr
    for _, win in ipairs(hl.get_windows()) do
        if win.address and winClass(win) == target.cls and hasHiddenTag(win) then
            local wsel = "address:" .. win.address
            if isStashed(win) then
                hl.dispatch(hl.dsp.window.move({ workspace = stageOrigin(win) or curWs, follow = false, window = wsel }))
            end
            hl.dispatch(hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = wsel }))
        end
    end
    local win = hl.get_window(sel)
    if isStashed(win) then
        hl.dispatch(hl.dsp.window.move({ workspace = stageOrigin(win) or curWs, follow = false, window = sel }))
    end
    -- Focusing a window on another Space switches to it.
    hl.dispatch(hl.dsp.focus({ window = sel }))
    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = sel }))
end

-- Hyprland passes XKB keycodes (evdev + 8) everywhere: to `input.keyboard.key` and to
-- hl.is_key_down(). Raw evdev numbers name other keys (56 is "b", 28 is "t").
local XKB_ESCAPE, XKB_RETURN = 9, 36
local XKB_CMD = { [64] = true, [133] = true, [134] = true } -- physical Left Alt, Left/Right Win

-- Hyprland refuses to focus a window while the Dock has the keyboard (Control-F3), and gives it to the one under the
-- pointer after that. The Dock lets go when Cmd goes down: back to the window from before, then what Cmd was for.
local dockHome, dockLeaving = nil, nil

local function dockHasKeys()
    local ok, layers = pcall(hl.get_layers)
    for _, l in ipairs(ok and type(layers) == "table" and layers or {}) do
        if l.namespace == "quickshell:dock" and l.mapped and l.keyboard_interactivity == 1 then return true end
    end
    return false
end

local dockTimer
dockTimer = hl.timer(function()
    local from = dockLeaving
    if from then
        from.ticks = from.ticks + 1
        if dockHasKeys() and from.ticks < 50 then return end
    end
    dockTimer:set_enabled(false)
    dockLeaving = nil
    if not from then return end
    local sel = "address:" .. from.addr
    if hl.get_window(sel) then hl.dispatch(hl.dsp.focus({ window = sel })) end
    if from.dir then quickSwitchApp(from.dir, from.apps, from.cls) end
end, { timeout = 10, type = "repeat" })
dockTimer:set_enabled(false)

local function leaveDock()
    if dockLeaving or not dockHome or not dockHasKeys() or dockHome.ws ~= activeWorkspaceSelector() then return end
    dockLeaving = { addr = dockHome.addr, cls = dockHome.cls, apps = buildAppMru(), ticks = 0 }
    dockTimer:set_enabled(true)
end

-- From the desktop the app that was used last comes first: nothing is left behind, the Finder has no window here.
local function tapSwitch(dir, fromDesktop)
    if fromDesktop and MACOS_REVEAL and MACOS_REVEAL.is_active() then MACOS_REVEAL.exit() end
    if dockLeaving then dockLeaving.dir = dir else quickSwitchApp(dir, nil, fromDesktop and "" or nil) end
end

-- The modifiers that are down: Cmd, or what else the shortcut was given in Settings.
local function snapshotModifiers()
    local held = {}
    for _, k in ipairs({ "Super_L", "Super_R", "Control_L", "Control_R", "Alt_L", "Alt_R" }) do
        local ok, down = pcall(hl.is_key_down, k)
        if ok and down == true then
            table.insert(held, k)
        end
    end
    return held
end

local function isCmdStillHeld()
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
    local dir, fromDesktop = switcher.dir, switcher.fromDesktop
    resetSwitcher()
    if wasVisual then
        hl.dispatch(hl.dsp.global("quickshell:switcher-commit"))
    else
        tapSwitch(dir, fromDesktop)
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
    leaveExpose()
    local fromDesktop = desktopHasKeyboard() or (switcher.active and switcher.fromDesktop)
    -- From the desktop itself the windows stay aside until one is chosen: their return would make the last one active.
    if not fromDesktop and MACOS_REVEAL and MACOS_REVEAL.is_active and MACOS_REVEAL.is_active() then
        MACOS_REVEAL.exit()
    end
    if not switcher.active then
        local keys = snapshotModifiers()
        if #keys == 0 then -- nothing to let go of
            tapSwitch(dir, fromDesktop)
            return
        end
        switcher.active = true
        switcher.visualShown = false
        switcher.dir = dir
        switcher.fromDesktop = fromDesktop
        switcher.elapsedMs = 0
        switcher.watchedKeys = keys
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

-- Frozen window order of the current Cmd+` run (see cycleSameApp); nil when none is running.
local windowCycle = nil

-- Immediate 0ms key-release hook.
hl.on("input.keyboard.key", function(keycode, _time, state)
    if state == 0 and XKB_CMD[keycode] then windowCycle = nil end
    if state == 1 and XKB_CMD[keycode] then leaveDock() end
    if state == 1 then switcher.escaped = switcher.active and keycode == XKB_ESCAPE end
    if not switcher.active then return end
    if switcher.escaped and switcher.visualShown then hl.dispatch(hl.dsp.global("quickshell:switcher-cancel")) end
    if state == 1 and (keycode == XKB_ESCAPE or keycode == XKB_RETURN) then
        resetSwitcher()
    elseif state == 0 then
        if XKB_CMD[keycode] or not isCmdStillHeld() then
            finishSwitcher()
        end
    end
end)
_G.MACOS_SWITCHER = {
    quick_switch = quickSwitchApp,
    mru = buildAppMru,
    is_visual = function() return switcher.active and switcher.visualShown end,
    -- The Escape that is down ended the switcher, so Cmd+Escape has nothing else to do.
    escaped = function() return switcher.escaped == true end,
}

-- macOS Cmd+` / Cmd+Shift+` (Spanish º key above Tab): cycle through the windows of the same app,
-- most recent first. One tap flips between the last two windows; holding Cmd and tapping on walks
-- through all of them. The order is frozen while Cmd is held, because every step changes the
-- focus history and re-sorting would bounce between two windows forever.
local function cycleSameApp(dir)
    leaveExpose()
    local active = hl.get_active_window()
    if not active or not active.address then return end
    local cls = winClass(active)
    if cls == "" then
        hl.dispatch(hl.dsp.window.cycle_next())
        hl.dispatch(hl.dsp.window.bring_to_top())
        return
    end
    local same, alive = {}, {}
    for _, win in ipairs(hl.get_windows()) do
        if win.address and not win.hidden and winClass(win) == cls and not isPutAway(win) then
            same[#same + 1] = win
            alive[win.address] = true
        end
    end
    if #same <= 1 then return end

    local run = windowCycle
    if not run or run.cls ~= cls or run.order[run.index] ~= active.address then
        run = { cls = cls, order = {}, index = 1 }
        for _, win in ipairs(sortByRecency(same)) do
            -- The focused window always starts the run, whatever its history says.
            if win.address == active.address then
                table.insert(run.order, 1, win.address)
            else
                run.order[#run.order + 1] = win.address
            end
        end
        windowCycle = run
    end

    local n = #run.order
    for _ = 1, n do
        run.index = (run.index - 1 + dir) % n + 1
        if alive[run.order[run.index]] then break end -- skip windows closed or minimized mid-run
    end
    local sel = "address:" .. run.order[run.index]
    local origin = stageOrigin(hl.get_window(sel))
    if origin then hl.dispatch(hl.dsp.window.move({ workspace = origin, follow = false, window = sel })) end
    hl.dispatch(hl.dsp.focus({ window = sel }))
    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = sel }))
end

hl.bind("SUPER + masculine",         function() cycleSameApp(1) end,  { description = "Mac: Next window of active app" })
hl.bind("SUPER + SHIFT + masculine", function() cycleSameApp(-1) end, { description = "Mac: Previous window of active app" })
physicalBind("SUPER", 49, "Mac: Next window of active app", function() cycleSameApp(1) end)
physicalBind("SUPER + SHIFT", 49, "Mac: Previous window of active app", function() cycleSameApp(-1) end)

-- Unified native Rust background daemon (BatteryOSD dismiss + Suspend-Lock).
-- keep-running.sh starts it again after a crash: it locks the screen before sleep.
hl.exec_cmd(HOME .. "/.config/quickintosh/hypr/keep-running.sh quickintosh-helperd")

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

-- macOS Control-F3: the arrow keys move along the Dock, Return opens, Escape leaves
hl.unbind("CTRL + F3")
hl.bind("CTRL + F3", function()
    if not dockHasKeys() then
        local w = hl.get_active_window()
        dockHome = w and w.address and { addr = w.address, cls = winClass(w), ws = activeWorkspaceSelector() } or nil
    end
    hl.dispatch(hl.dsp.global("quickintosh:dock-focus"))
end, { description = "Mac: Move focus to the Dock" })

-- macOS Cmd+M (minimize active window), Cmd+H (hide all windows of active app),
-- Cmd+Option+M (LIFO restore to current workspace, or toggle shelf if empty).
local minimizedStack = {}
local minimizedSeq = MACOS_APPS.kept("minimized") -- [addr] = { n }, the same order for after a reload
for addr in pairs(minimizedSeq) do minimizedStack[#minimizedStack + 1] = addr end
table.sort(minimizedStack, function(a, b) return (minimizedSeq[a].n or 0) < (minimizedSeq[b].n or 0) end)

local function forgetMinimized(addr)
    minimizedSeq[addr] = nil
    for i = #minimizedStack, 1, -1 do
        if minimizedStack[i] == addr then table.remove(minimizedStack, i) end
    end
end

local function pushMinimized(addr)
    if not addr then return end
    forgetMinimized(addr)
    local last = minimizedSeq[minimizedStack[#minimizedStack]]
    minimizedSeq[addr] = { n = (last and last.n or 0) + 1 }
    table.insert(minimizedStack, addr)
end
hl.on("window.close", function(w) if w and w.address then forgetMinimized(w.address) end end)

-- `follow = false` is what keeps the move silent: Hyprland ignores a `silent` key and would open
-- the special workspace over the desktop.
local function stashWindow(addr, hide)
    pushMinimized(addr)
    if hide then
        hl.dispatch(hl.dsp.window.tag({ tag = "+quickintosh-hidden", window = "address:" .. addr }))
    end
    hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = "address:" .. addr }))
end

-- Stash a window and, if it (or `wasActive`, a window of the same app) had the focus, focus the
-- one behind it.
local function stashAndFocusNext(w, hide, wasActive)
    local nextAddr = wasActive and MACOS_WINDOWS and w.workspace and MACOS_WINDOWS.top_remaining(w.workspace.name, w.address)
    stashWindow(w.address, hide)
    if nextAddr then
        hl.dispatch(hl.dsp.focus({ window = "address:" .. nextAddr }))
    end
end

local function minimizeWindow(w)
    if not w or not w.address then return end
    if isStashed(w) and w.workspace.name == "special:minimized" then return end
    local active = hl.get_active_window()
    stashAndFocusNext(w, false, active ~= nil and active.address == w.address)
end

local function hideApp(w)
    if not w or not w.address then return end
    local cls = winClass(w)
    local active = hl.get_active_window()
    local wasActive = active ~= nil and (active.address == w.address or (cls ~= "" and winClass(active) == cls))
    for _, win in ipairs(hl.get_windows()) do
        if win.address and win.address ~= w.address and cls ~= "" and winClass(win) == cls
            and not win.hidden and not win.pinned and not isPutAway(win)
        then
            stashWindow(win.address, true)
        end
    end
    if isStashed(w) and w.workspace.name == "special:minimized" then return end
    stashAndFocusNext(w, true, wasActive) -- last, so Cmd+Option+M brings this one to the front
end
_G.MACOS_MINIMIZE = { push = pushMinimized }

hl.bind("SUPER + M", function()
    if panelTakes("SUPER", "M") then return end
    minimizeWindow(hl.get_active_window())
end, { description = "Mac: Minimize window" })

hl.unbind("SUPER + H")
hl.bind("SUPER + H", function()
    if _G.MACOS_SWITCHER and _G.MACOS_SWITCHER.is_visual and _G.MACOS_SWITCHER.is_visual() then
        hl.dispatch(hl.dsp.global("quickshell:switcher-hide"))
        return
    end
    if panelTakes("SUPER", "H") then return end
    hideApp(hl.get_active_window())
end, { description = "Mac: Hide application (all windows)" })

-- The same actions for the app of a given window ("0x..."), for the menu bar's app menu:
--   hyprctl eval 'if MACOS_APP and MACOS_APP.hide then MACOS_APP.hide("0x55...") end'
-- The menu still has the keyboard when it asks, and Hyprland lets no window have the focus until it is
-- gone: a hidden app kept the keyboard. So wait for that, but not forever.
local function whenKeysFree(run)
    if not keyboardLayer() then return run() end
    local waited, timer = 0, nil
    timer = hl.timer(function()
        waited = waited + 10
        if keyboardLayer() and waited < 500 then return end
        timer:set_enabled(false)
        run()
    end, { timeout = 10, type = "repeat" })
end

local function forWindow(fn)
    return function(addr)
        if type(addr) ~= "string" or not addr:match("^0x%x+$") then return end
        whenKeysFree(function()
            local w = hl.get_window("address:" .. addr)
            if w and w.address then fn(w) end
        end)
    end
end

local function hideGroup(addrs, wsName)
    if type(addrs) ~= "table" or type(wsName) ~= "string" or not wsName:match("^special:hidden_[A-Za-z0-9_]+$") then return end
    whenKeysFree(function()
        local hiding, list = {}, {}
        for _, addr in ipairs(addrs) do
            if type(addr) == "string" and addr:match("^0x%x+$") and not hiding[addr] then
                hiding[addr] = true
                list[#list + 1] = addr
            end
        end
        if #list == 0 then return end
        local active = hl.get_active_window()
        local nextAddr = active and hiding[active.address] and active.workspace and MACOS_WINDOWS
            and MACOS_WINDOWS.top_remaining(active.workspace.name, hiding)
        for _, addr in ipairs(list) do
            hl.dispatch(hl.dsp.window.tag({ tag = "+quickintosh-hidden", window = "address:" .. addr }))
            hl.dispatch(hl.dsp.window.move({ workspace = wsName, follow = false, window = "address:" .. addr }))
        end
        if nextAddr then
            hl.dispatch(hl.dsp.focus({ window = "address:" .. nextAddr }))
        end
    end)
end

_G.MACOS_APP = {
    hide = forWindow(hideApp),
    hide_group = hideGroup,
    quit = forWindow(quitApp),
    minimize = forWindow(minimizeWindow),
    hide_others = forWindow(function(w) MACOS_WINDOWS.hide_others(w) end),
}

-- Bring a minimized window to `targetWs`, and the whole app if it was hidden. `focus = false`
-- leaves the keyboard where it is.
local function bringBack(win, targetWs, focus)
    local addr = win.address
    local sel = "address:" .. addr
    local cls = winClass(win)
    if cls ~= "" and hasHiddenTag(win) then
        for _, sib in ipairs(hl.get_windows()) do
            if sib.address and sib.address ~= addr and winClass(sib) == cls and hasHiddenTag(sib) then
                local sibSel = "address:" .. sib.address
                if isStashed(sib) then
                    hl.dispatch(hl.dsp.window.move({ workspace = targetWs, follow = false, window = sibSel }))
                end
                hl.dispatch(hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = sibSel }))
            end
        end
    end
    hl.dispatch(hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = sel }))
    hl.dispatch(hl.dsp.window.move({ workspace = targetWs, follow = false, window = sel }))
    if focus == false then return end
    hl.dispatch(hl.dsp.focus({ window = sel }))
    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = sel }))
end
MACOS_MINIMIZE.restore = function(win, focus) bringBack(win, activeWorkspaceSelector(), focus) end

hl.unbind("SUPER + ALT + M")
hl.bind("SUPER + ALT + M", function()
    local targetWs = activeWorkspaceSelector()
    while #minimizedStack > 0 do
        local addr = minimizedStack[#minimizedStack]
        forgetMinimized(addr)
        local win = hl.get_window("address:" .. addr)
        if isStashed(win) then
            bringBack(win, targetWs)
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
    holdKeysFor(TINYCAST_NS)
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
local pipSaved = MACOS_APPS.kept("pip")
MACOS_APPS.in_pip = function(addr) return pipSaved[addr] ~= nil end
MACOS_APPS.forget_pip = function(addr) pipSaved[addr] = nil end -- macos-windows.lua, once a closed window's size is dealt with
local function togglePictureInPicture()
    leaveExpose()
    local w = hl.get_active_window()
    if not w or not w.address then return end
    local sel = "address:" .. w.address
    local saved = pipSaved[w.address]
    if saved then
        pipSaved[w.address] = nil
        if w.pinned then
            hl.dispatch(hl.dsp.window.pin({ action = "disable", window = sel }))
        end
        if saved.x and saved.y and saved.w and saved.h then
            local x, y, sw, sh = MACOS_SNAP.frame_here(w, saved)
            hl.dispatch(hl.dsp.window.resize({ x = sw, y = sh, exact = true, window = sel }))
            hl.dispatch(hl.dsp.window.move({ x = x, y = y, exact = true, window = sel }))
            -- Zoomed, and its display went away meanwhile: it fills this one.
            if sw ~= saved.w or sh ~= saved.h or x ~= saved.x or y ~= saved.y then MACOS_WINDOWS.refit_zoomed(w, saved) end
        end
        if saved.tiled then
            hl.dispatch(hl.dsp.window.float({ action = "disable", window = sel }))
        end
        -- It was snapped: it is again, and dragging it away gives it its own size.
        MACOS_SNAP.set_pre_snap(w.address, saved.snapZone
            and { x = saved.snapX, y = saved.snapY, w = saved.snapW, h = saved.snapH, zone = saved.snapZone } or nil)
        return
    end
    -- Fullscreen off first, so the saved frame is the one to come back to.
    if w.fullscreen and w.fullscreen ~= 0 then
        hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 0, client = 0, action = "set", layout_aware = false, window = sel }))
    end
    local ax = w.at and (w.at.x or w.at[1]) or 100
    local ay = w.at and (w.at.y or w.at[2]) or 80
    local aw = w.size and (w.size.x or w.size[1]) or 900
    local ah = w.size and (w.size.y or w.size[2]) or 600
    pipSaved[w.address] = { x = ax, y = ay, w = aw, h = ah, tiled = not w.floating }
    local snap = MACOS_SNAP.get_pre_snap(w.address)
    if snap then
        -- Not snapped while it is small: the first drag would blow it up.
        local p = pipSaved[w.address]
        p.snapX, p.snapY, p.snapW, p.snapH, p.snapZone = snap.x, snap.y, snap.w, snap.h, snap.zone or "left"
        MACOS_SNAP.clear_snap(w.address)
    end
    if not w.floating then
        hl.dispatch(hl.dsp.window.float({ action = "enable", window = sel }))
    end
    local z = MACOS_SNAP.compute_zones(MACOS_SNAP.window_monitor(w))
    local pw, ph = 480, 270
    local px = z.mx + z.mw - pw - 18
    local py = z.my + z.mh - ph - 24
    hl.dispatch(hl.dsp.window.resize({ x = pw, y = ph, exact = true, window = sel }))
    hl.dispatch(hl.dsp.window.move({ x = px, y = py, exact = true, window = sel }))
    if not w.pinned then
        hl.dispatch(hl.dsp.window.pin({ action = "enable", window = sel }))
    end
end

hl.on("window.close", function(w)
    if w and w.address then
        forgetMinimized(w.address)
    end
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
-- Cmd+1..9 runs the row with that number while Tinycast's palette has the keyboard. It is
-- bound to the Spaces (hyprland.lua), so until now the Space behind the palette changed.
for i = 1, 9 do
    hl.unbind("SUPER + " .. i)
    local label = "Workspace " .. i .. " (Tinycast: run row " .. i .. ")"
    local function go(key)
        local layer = keyboardLayer()
        if layer and layer.namespace == TINYCAST_NS then
            withKey(key, sendTo, POPUP, "SUPER", key)
        else
            hl.dispatch(hl.dsp.focus({ workspace = i }))
        end
    end
    hl.bind("SUPER + " .. i, function() go(tostring(i)) end, { description = label })
    physicalBind("SUPER", 9 + i, label, function() go("code:" .. (9 + i)) end)
    if i < 3 or i > 6 then -- 3 to 6 take screenshots
        physicalBind("SUPER + SHIFT", 9 + i, "Move window to workspace " .. i, hl.dsp.window.move({ workspace = i }))
    end
end
hl.bind("SUPER + ALT + V", function() triggerTinycast("clipboard") end, { description = "Tinycast: TailClip Clipboard History" })
hl.bind("SUPER + ALT + N", function() triggerTinycast("notes") end,     { description = "Tinycast: Floating Markdown Notes" })
hl.bind("SUPER + ALT + Escape", function() triggerTinycast("kill") end, { description = "Mac: Force Quit Applications (Tinycast)" })
hl.bind("SUPER + ALT + Tab", function() triggerTinycast("windows") end, { description = "Mac: Fuzzy Open Windows Switcher" })
hl.bind("SUPER + CTRL + W",  function() triggerTinycast("windows") end, { description = "Mac: Fuzzy Open Windows Switcher" })
hl.bind("SUPER + ALT + P", togglePictureInPicture,                      { description = "Mac: Toggle Floating Picture-in-Picture" })
hl.bind("SUPER + CTRL + D", hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/macos-lookup.sh"), { description = "Mac: Look Up selected word" })
-- The script makes the clipboard plain text and then types the paste chord. Which chord, and
-- whether a window may be named, depends on what has the keyboard; `hyprctl activewindow`
-- cannot tell the script (it names the window behind a panel), so it is told here.
hl.bind("SUPER + SHIFT + V", function()
    local w = shortcutTarget()
    -- Browsers and Electron apps paste plain text themselves, and the clipboard keeps its formatting.
    if w and w.address and MACOS_APPS.pastes_plain(w) then return sendTo(w, "CTRL + SHIFT", "v") end
    local target = ((w == POPUP or w == DESKTOP) and "panel") or (isTerminal(w) and "terminal") or "window"
    hl.dispatch(hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/paste-plain-text.sh " .. target))
end, { description = "Mac: Paste as Plain Text" })
hl.bind("SUPER + ALT + A", hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/switch-audio-output.sh"), { description = "Mac: Switch Audio Output" })
hl.bind("SUPER + SHIFT + O", hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/live-text-ocr.sh"), { description = "Mac: Live Text OCR Screen Region" })
hl.unbind("SUPER + SHIFT + Q")
hl.bind("SUPER + SHIFT + Q", hl.dsp.global("quickintosh:logout"), { description = "Mac: Log Out" })
hl.unbind("SUPER + ALT + Q")
hl.bind("SUPER + ALT + Q", hl.dsp.exec_cmd(HOME .. "/.config/quickintosh/hypr/scan-qr-screen.sh"), { description = "Mac: Scan QR Code on Screen" })
hl.exec_cmd(HOME .. "/.local/bin/tinycast-rs")
