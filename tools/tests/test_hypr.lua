-- Loads the whole Hyprland config against hl_mock.lua and drives it.
--   lua tools/tests/test_hypr.lua REPO TEMP_HOME
-- TEMP_HOME must have the repo's hypr/ at .config/quickintosh/hypr (verify-offline.sh does it),
-- and HOME, XDG_RUNTIME_DIR etc. must point into it.
local repo, home = arg[1], arg[2]
assert(repo and home and os.getenv("HOME") == home, "run this through tools/verify-offline.sh")
local mock = dofile(repo .. "/tools/tests/hl_mock.lua")

-- hyprland.lua asks the shell what it supports; answer for it instead of running anything.
io.popen = function()
    return {
        read = function() return 'return { ["switcher-next"] = true, ["screenshot-fullscreen"] = true, reload = true }' end,
        close = function() end,
    }
end
local realExecute = os.execute
os.execute = function(cmd)
    assert(cmd:match("^mkdir %-p ") and cmd:find(home, 1, true), "unexpected os.execute: " .. cmd)
    return realExecute(cmd)
end

local LAPTOP = { name = "eDP-1", workspace = "1", x = 0, y = 0, width = 1920, height = 1080, scale = 1.2 }
local ROTATED = { name = "DP-1", workspace = "5", x = 1600, y = 0, width = 2560, height = 1440, transform = 1 }

local function copy(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

local laptop, rotated
local function boot()
    os.remove(home .. "/.local/state/quickintosh/window-geometry.tsv")
    for _, name in ipairs({ "MACOS_SNAP", "MACOS_WINDOWS", "MACOS_EXPOSE", "MACOS_REVEAL", "MACOS_MINIMIZE", "MACOS_SWITCHER" }) do
        _G[name] = nil
    end
    mock.reset()
    laptop = mock.add_monitor(copy(LAPTOP))
    rotated = mock.add_monitor(copy(ROTATED))
    dofile(home .. "/.config/quickintosh/hypr/hyprland.lua")
end

local function eq(got, want, what)
    if got ~= want then
        error(string.format("%s: got %s, want %s", what or "value", tostring(got), tostring(want)), 2)
    end
end
local function frame(w) return string.format("%d,%d %dx%d", w.at.x, w.at.y, w.size.x, w.size.y) end
local function wsOf(w) return w.workspace.name end
local function active() return mock.state.active end
local function place(w, x, y, ww, h) w._.at = { x = x, y = y }; w._.size = { x = ww, y = h } end
-- The config places new windows itself; put this one somewhere known.
local function openAt(opts, x, y, ww, h)
    local w = mock.open(opts)
    place(w, x, y, ww or 800, h or 600)
    return w
end
local function cmdDown() mock.key(64, true, "Super_L") end
local function cmdUp() mock.key(64, false, "Super_L") end
local function click(x, y)
    mock.state.cursor = { x = x, y = y }
    mock.press("mouse:272")
    mock.press("mouse:272", true)
end

local tests = {}
local function test(name, fn) tests[#tests + 1] = { name = name, fn = fn } end

test("no chord is bound twice", function()
    local seen = {}
    for _, b in ipairs(mock.binds) do
        if not b.id:find("mouse:", 1, true) then
            local id = b.id .. (b.opts.release and " (release)" or "")
            assert(not seen[id], id .. " is bound to both \"" .. tostring(seen[id]) .. "\" and \"" .. tostring(b.opts.description) .. "\"")
            seen[id] = b.opts.description or "?"
        end
    end
end)

-- What each one does is checked below; this is about what they hand to Hyprland. A dispatcher,
-- field or value it does not take is a "Runtime error in lua" notification on the laptop, and a
-- shortcut that silently does nothing.
test("every binding, gesture and event handler runs without a rejected call", function()
    local steps = {}
    for _, b in ipairs(mock.binds) do
        local id, release = b.id, b.opts.release and true or nil
        steps[#steps + 1] = { name = "bind " .. b.key .. (release and " (release)" or ""), run = function() mock.press(id, release) end }
    end
    for id, g in pairs(mock.gestures) do
        if type(g.action) == "function" then
            steps[#steps + 1] = { name = "gesture " .. id, run = function() mock.gesture(id) end }
        end
    end
    for _, name in ipairs({ "config.reloaded", "hyprland.start", "hyprland.shutdown", "config.unload" }) do
        steps[#steps + 1] = { name = "event " .. name, run = function() mock.emit(name) end }
    end
    steps[#steps + 1] = { name = "a new workspace", run = function() mock.emit("workspace.created", mock.workspace("7")) end }
    steps[#steps + 1] = { name = "a special workspace opens and closes", run = function()
        mock.emit("workspace.special_active", mock.workspace("special:minimized"), laptop)
        mock.emit("workspace.special_active", nil, laptop)
    end }
    steps[#steps + 1] = { name = "a panel maps and unmaps", run = function()
        local l = mock.open_layer({ namespace = "quickshell:spotlight", keyboard_interactivity = 1 })
        mock.advance(400)
        mock.close_layer(l)
    end }
    assert(#steps > 150, "only " .. #steps .. " bindings and handlers found")
    table.sort(steps, function(a, b) return a.name < b.name end)

    local scenes = {
        { name = "an empty desktop", set = function() end },
        { name = "a terminal in front of a browser", set = function()
            mock.open({ class = "firefox", title = "A" })
            mock.open({ class = "kitty", title = "K" })
        end },
        { name = "a tiled window on the second display", set = function()
            mock.open({ class = "kitty", title = "K" })
            mock.focus(mock.open({ class = "firefox", title = "A", floating = false, workspace = "5" }))
        end },
    }
    for _, scene in ipairs(scenes) do
        for _, step in ipairs(steps) do
            boot()
            scene.set()
            local ok, err = pcall(function()
                step.run()
                mock.advance(1000)
            end)
            local why = not ok and tostring(err) or mock.problems[1]
            if why then error(step.name .. " with " .. scene.name .. ":\n" .. why, 0) end
        end
    end
end)

test("Cmd+` flips between the two most recent windows", function()
    local a = mock.open({ class = "kitty" })
    local b = mock.open({ class = "kitty" })
    local c = mock.open({ class = "kitty" })
    mock.open({ class = "firefox" })
    mock.focus(a); mock.focus(c)
    for _, want in ipairs({ a, c, a }) do
        cmdDown(); mock.press("SUPER + masculine"); cmdUp()
        eq(active(), want)
    end
    assert(active() ~= b)
end)

test("holding Cmd and tapping ` reaches every window, and Shift goes back", function()
    local a = mock.open({ class = "kitty" })
    local b = mock.open({ class = "kitty" })
    local c = mock.open({ class = "kitty" })
    cmdDown()
    mock.press("SUPER + masculine"); eq(active(), b, "1st")
    mock.press("SUPER + masculine"); eq(active(), a, "2nd")
    mock.press("SUPER + SHIFT + masculine"); eq(active(), b, "back")
    mock.press("SUPER + masculine"); mock.press("SUPER + masculine"); eq(active(), c, "wrapped")
    cmdUp()
end)

test("Cmd+` skips never-focused order bugs, minimized and closed windows", function()
    local never = mock.open({ class = "kitty", focus = false })
    local a = mock.open({ class = "kitty" })
    local mini = mock.open({ class = "kitty", workspace = "special:minimized", focus = false })
    local b = mock.open({ class = "kitty" })
    cmdDown()
    mock.press("SUPER + masculine"); eq(active(), a, "recent one before the never-focused one")
    mock.close(b)
    mock.press("SUPER + masculine"); eq(active(), never)
    mock.press("SUPER + masculine"); eq(active(), a, "closed window skipped")
    cmdUp()
    eq(wsOf(mini), "special:minimized")
end)

test("Cmd+Tab tap goes to the previous app and only Cmd's release commits it", function()
    local ff = mock.open({ class = "firefox" })
    local k = mock.open({ class = "kitty" })
    mock.open({ class = "never", focus = false })
    cmdDown(); mock.press("SUPER + Tab")
    mock.key(56, true); mock.key(56, false) -- "b": evdev 56 is Left Alt, XKB 56 is not
    eq(active(), k, "still switching")
    cmdUp()
    eq(active(), ff)
end)

test("Cmd+Tab brings back an app hidden with Cmd+H", function()
    local ff = mock.open({ class = "firefox" })
    local k1 = mock.open({ class = "kitty" })
    local k2 = mock.open({ class = "kitty" })
    mock.press("SUPER + H")
    eq(wsOf(k1), "special:minimized"); eq(wsOf(k2), "special:minimized")
    eq(laptop.active_special_workspace, nil, "the shelf must not open")
    eq(active(), ff)
    cmdDown(); mock.press("SUPER + Tab"); cmdUp()
    eq(active(), k2); eq(wsOf(k1), "1"); eq(wsOf(k2), "1"); eq(#k1.tags, 0)
end)

test("Cmd+M minimizes silently and focuses the front-most window left", function()
    local a = mock.open({ class = "a" })
    local b = mock.open({ class = "b" })
    local c = mock.open({ class = "c" })
    mock.press("SUPER + M")
    eq(wsOf(c), "special:minimized"); eq(laptop.active_special_workspace, nil); eq(active(), b)
    mock.press("SUPER + M"); eq(active(), a)
    mock.press("SUPER + ALT + M"); eq(active(), b, "last in, first out"); eq(wsOf(b), "1")
    mock.close(c)
    mock.press("SUPER + ALT + M")
    eq(laptop.active_special_workspace and laptop.active_special_workspace.name, "special:minimized", "empty stack opens the shelf")
end)

test("a client's minimize button round-trips", function()
    local a = mock.open({ class = "a" })
    local b = mock.open({ class = "b" })
    mock.emit("window.minimize", b, true)
    eq(wsOf(b), "special:minimized"); eq(active(), a)
    mock.emit("window.minimize", b, false)
    eq(wsOf(b), "1"); eq(active(), b)
end)

test("un-minimizing does not return to a Space the window has left since", function()
    local w = mock.open({ class = "a" })
    mock.emit("window.minimize", w, true) -- from Space 1
    hl.dispatch(hl.dsp.focus({ workspace = 2 }))
    mock.press("SUPER + ALT + M")
    eq(wsOf(w), "2")
    mock.press("SUPER + M")
    mock.emit("window.minimize", w, false)
    eq(wsOf(w), "2"); eq(laptop.active_workspace.name, "2")
end)

test("snapping and PiP during Exposé use the real frame, not the thumbnail", function()
    for _, chord in ipairs({ "CTRL + ALT + Return", "SUPER + ALT + P" }) do
        local w = openAt({ class = chord }, 200, 200)
        MACOS_EXPOSE.enter()
        assert(frame(w) ~= "200,200 800x600")
        mock.press(chord)
        assert(not MACOS_EXPOSE.is_active(), chord)
        mock.press(chord)
        eq(frame(w), "200,200 800x600", chord)
        mock.close(w)
    end
end)

test("snapping uses the window's display, rotated or not", function()
    local w = openAt({ class = "a" }, 200, 200)
    mock.state.cursor = { x = 1700, y = 500 } -- pointer on the other display
    mock.press("CTRL + ALT + Return")
    eq(frame(w), "10,45 1580x845", "fill on the laptop panel")
    mock.press("CTRL + ALT + Return")
    eq(frame(w), "200,200 800x600", "restored")
    local r = openAt({ class = "b", workspace = "5" }, 1700, 300)
    mock.state.cursor = { x = 10, y = 500 }
    mock.press("CTRL + ALT + Return")
    eq(frame(r), "1610,45 1420x2505", "1440x2560 portrait")
    mock.press("CTRL + ALT + left")
    eq(frame(r), "1610,45 705x2505")
end)

test("Center keeps the size", function()
    local w = openAt({ class = "a" }, 0, 40, 600, 400)
    mock.press("CTRL + ALT + C")
    eq(frame(w), "500,267 600x400")
end)

test("dragging to an edge snaps, and un-snapping returns to the old place", function()
    local w = mock.open({ class = "a" })
    place(w, 300, 200, 800, 600)
    mock.state.cursor = { x = 700, y = 210 }
    mock.press("mouse:272")
    for _, x in ipairs({ 500, 200, 5 }) do
        mock.state.cursor = { x = x, y = 500 }
        place(w, x - 400, 490, 800, 600)
        mock.advance(64)
    end
    mock.advance(400)
    mock.press("mouse:272", true)
    eq(frame(w), "10,45 785x845")
    mock.press("CTRL + ALT + Return"); mock.press("CTRL + ALT + Return")
    eq(frame(w), "300,200 800x600")
end)

test("dragging a maximized window leaves it floating", function()
    local w = mock.open({ class = "a" })
    w._.fullscreen = 1
    mock.state.cursor = { x = 700, y = 210 }
    mock.press("mouse:272")
    mock.state.cursor = { x = 740, y = 260 }
    mock.advance(120)
    eq(w.fullscreen, 0); eq(w.floating, true)
    mock.press("mouse:272", true)
end)

test("Exposé restores frames, tiling and maximized state", function()
    local a = openAt({ class = "a" }, 50, 60)
    local b = mock.open({ class = "b" })
    b._.floating = false
    local c = openAt({ class = "c" }, 300, 90)
    c._.fullscreen = 1
    local before = { frame(a), frame(b), frame(c) }
    mock.gesture("3/up/")
    assert(MACOS_EXPOSE.is_active()); assert(frame(a) ~= before[1]); eq(c.fullscreen, 0)
    mock.gesture("3/up/")
    assert(MACOS_EXPOSE.is_active(), "a second swipe up must not close it")
    mock.gesture("3/down/")
    eq(frame(a), before[1]); eq(frame(b), before[2]); eq(frame(c), before[3])
    eq(b.floating, false); eq(c.fullscreen, 1); assert(not MACOS_EXPOSE.is_active())
end)

test("Exposé ends on a new window, a Space change and a config reload", function()
    local a = openAt({ class = "a" }, 50, 60)
    for name, leave in pairs({
        open = function() mock.open({ class = "z" }) end,
        space = function() hl.dispatch(hl.dsp.focus({ workspace = 2 })); mock.advance(30); hl.dispatch(hl.dsp.focus({ workspace = 1 })) end,
        reload = function() mock.emit("config.unload") end,
    }) do
        MACOS_EXPOSE.enter()
        leave()
        assert(not MACOS_EXPOSE.is_active(), name); eq(frame(a), "50,60 800x600", name)
    end
end)

test("Show Desktop hides silently, restores, and does not pull you back from another Space", function()
    local a = openAt({ class = "a" }, 50, 60)
    local b = mock.open({ class = "b" })
    mock.press("F11")
    eq(wsOf(a), "special:desktop_reveal"); eq(laptop.active_special_workspace, nil)
    mock.press("F11")
    eq(wsOf(a), "1"); eq(frame(a), "50,60 800x600"); eq(active(), b)
    mock.press("F11")
    hl.dispatch(hl.dsp.focus({ workspace = 2 })); mock.advance(30)
    eq(wsOf(a), "1"); eq(laptop.active_workspace.name, "2")
end)

test("Exposé, Show Desktop and the wallpaper click act on the display they are used on", function()
    local l = openAt({ class = "laptop" }, 100, 100)
    local a = openAt({ class = "a", workspace = "5" }, 1700, 300)
    local b = openAt({ class = "b", workspace = "5" }, 1900, 600, 1000, 900)
    mock.state.cursor = { x = 2000, y = 800 }
    MACOS_EXPOSE.enter()
    for _, w in ipairs({ a, b }) do -- DP-1 is 1440x2560 at 1600,0
        assert(w.at.x >= 1600 and w.at.y >= 35 and w.at.x + w.size.x <= 3040 and w.at.y + w.size.y <= 2560, frame(w))
    end
    eq(frame(l), "100,100 800x600")
    MACOS_EXPOSE.exit()
    eq(frame(a), "1700,300 800x600"); eq(frame(b), "1900,600 1000x900")
    mock.press("F11")
    eq(wsOf(a), "special:desktop_reveal"); eq(wsOf(b), "special:desktop_reveal"); eq(wsOf(l), "1")
    mock.press("F11")
    eq(wsOf(a), "5"); eq(frame(b), "1900,600 1000x900")
    click(2600, 2000)
    assert(MACOS_REVEAL.is_active()); eq(wsOf(a), "special:desktop_reveal"); eq(wsOf(l), "1")
    click(2600, 2000)
    assert(not MACOS_REVEAL.is_active()); eq(wsOf(a), "5")
end)

test("a click focuses the front window under it; the wallpaper reveals the desktop", function()
    openAt({ class = "never", focus = false }, 100, 100)
    local a = openAt({ class = "a" }, 100, 100)
    openAt({ class = "b" }, 1000, 100, 500, 500)
    click(400, 400)
    eq(active(), a)
    click(950, 750)
    assert(MACOS_REVEAL.is_active())
end)

test("titlebar double-click zooms, and zooms again after a manual move", function()
    local w = mock.open({ class = "a" })
    place(w, 100, 100, 800, 600)
    click(400, 110); click(400, 110)
    eq(frame(w), "10,45 1580x845")
    mock.advance(200)
    click(400, 55); click(400, 55)
    eq(frame(w), "100,100 800x600")
    click(400, 110); click(400, 110); mock.advance(200)
    place(w, 300, 200, 700, 500)
    click(500, 210); click(500, 210)
    eq(frame(w), "10,45 1580x845", "zooms instead of jumping to a stale frame")
end)

test("window size and place are remembered per app and carried across displays", function()
    local w = mock.open({ class = "a" })
    place(w, 200, 150, 900, 640)
    mock.close(w)
    local again = mock.open({ class = "a" })
    eq(frame(again), "200,150 900x640")
    mock.close(again)
    local other = mock.open({ class = "a", workspace = "5" })
    eq(frame(other), "1800,150 900x640")
end)

test("Cmd+Option+P floats in the corner and restores a tiled window", function()
    local w = mock.open({ class = "a", workspace = "5" })
    w._.floating = false
    place(w, 1700, 300, 800, 600)
    mock.press("SUPER + ALT + P")
    eq(frame(w), "2542,2266 480x270"); eq(w.pinned, true); eq(w.floating, true)
    mock.press("SUPER + ALT + P")
    eq(frame(w), "1700,300 800x600"); eq(w.pinned, false); eq(w.floating, false)
end)

test("Hide Others hides whole apps", function()
    local a = mock.open({ class = "a" })
    local b = mock.open({ class = "b" })
    mock.press("SUPER + ALT + H")
    eq(wsOf(a), "special:minimized"); eq(a.tags[1], "quickintosh-hidden"); eq(wsOf(b), "1")
end)

test("spreading four fingers closes a panel before showing the desktop", function()
    mock.open({ class = "a" })
    mock.state.layers = { { namespace = "quickshell:launchpad" } }
    mock.gesture("4/pinchout/"); assert(not MACOS_REVEAL.is_active())
    mock.state.layers = {}
    mock.gesture("4/pinchout/"); assert(MACOS_REVEAL.is_active())
end)

local function sent() return table.concat(mock.state.shortcuts, "; ") end
local function panel(namespace, interactivity)
    mock.state.layers = { { namespace = "quickshell:dock", mapped = true, keyboard_interactivity = 2 },
        { namespace = namespace, mapped = true, keyboard_interactivity = interactivity or 1 } }
end

test("Cmd shortcuts become the app's own, and a terminal's", function()
    local app = mock.open({ class = "firefox" })
    mock.press("SUPER + V"); mock.press("SUPER + BackSpace")
    local to = " -> address:" .. app.address
    eq(sent(), "CTRL+v" .. to .. "; SHIFT+Home" .. to .. "; +BackSpace" .. to)
    mock.state.shortcuts = {}
    local term = mock.open({ class = "com.mitchellh.ghostty" })
    mock.press("SUPER + V"); mock.press("SUPER + Z"); mock.press("ALT + left")
    to = " -> address:" .. term.address
    eq(sent(), "CTRL + SHIFT+v" .. to .. "; ALT+b" .. to, "Cmd+Z must not suspend the shell")
end)

test("a panel that holds the keyboard gets the shortcut, not the window behind it", function()
    local term = mock.open({ class = "com.mitchellh.ghostty" })
    panel("quickshell:spotlight")
    mock.press("SUPER + V"); mock.press("SUPER + W"); mock.press("SUPER + Return"); mock.press("ALT + BackSpace")
    eq(sent(), "CTRL+v -> keyboard; CTRL+w -> keyboard; CTRL+Return -> keyboard; CTRL+BackSpace -> keyboard")
    assert(term.mapped ~= false and wsOf(term) == "1", "the terminal behind was touched")
    -- Finder shortcuts are for Finder, not for the panel in front of it.
    mock.state.shortcuts = {}
    mock.open({ class = "org.gnome.Nautilus" })
    mock.press("SUPER + SHIFT + period"); mock.press("SUPER + up")
    eq(sent(), "CTRL+Home -> keyboard")
end)

test("a panel takes shortcuts on an empty desktop, and one that only may take the keyboard does not", function()
    panel("quickshell:cc")
    mock.press("SUPER + A")
    eq(sent(), "CTRL+a -> keyboard")
    mock.state.shortcuts = {}
    local app = mock.open({ class = "firefox" })
    panel("quickshell:cc", 2)
    mock.press("SUPER + A")
    eq(sent(), "CTRL+a -> address:" .. app.address)
    mock.state.layers = { { namespace = "quickshell:spotlight", mapped = false, keyboard_interactivity = 1 } }
    mock.press("SUPER + C")
    eq(mock.state.shortcuts[2], "CTRL+c -> address:" .. app.address, "an unmapped layer has no keyboard")
end)

test("Tinycast gets Mac chords as typed", function()
    mock.open({ class = "firefox" })
    panel("quickintosh-tinycast")
    mock.press("SUPER + BackSpace"); mock.press("ALT + BackSpace"); mock.press("SUPER + SHIFT + Z"); mock.press("SUPER + K")
    eq(sent(), "SUPER+BackSpace -> keyboard; ALT+BackSpace -> keyboard; SUPER + SHIFT+Z -> keyboard; SUPER+K -> keyboard")
end)

test("Cmd+number runs a Tinycast row, and switches Space when its palette is closed", function()
    mock.open({ class = "firefox" })
    mock.press("SUPER + 3")
    eq(hl.get_active_workspace().name, "3"); eq(sent(), "")
    panel("quickintosh-tinycast")
    mock.press("SUPER + 2")
    eq(sent(), "SUPER+2 -> keyboard"); eq(hl.get_active_workspace().name, "3", "the Space behind the palette")
    -- Another panel has no numbered rows: the Space changes, which also closes it.
    panel("quickshell:spotlight")
    mock.press("SUPER + 1")
    eq(hl.get_active_workspace().name, "1")
end)

test("Cmd+Q, Cmd+M and Cmd+H leave the app behind a panel alone", function()
    local a = mock.open({ class = "firefox" })
    local b = mock.open({ class = "firefox" })
    panel("quickshell:spotlight")
    mock.press("SUPER + Q"); mock.press("SUPER + M"); mock.press("SUPER + H")
    mock.advance(1000)
    eq(#hl.get_windows(), 2, "windows behind Spotlight after Cmd+Q")
    eq(wsOf(a), "1"); eq(wsOf(b), "1"); eq(sent(), "", "a shell panel has no use for these keys")
    panel("quickintosh-tinycast")
    mock.press("SUPER + Q"); mock.press("SUPER + M"); mock.press("SUPER + H")
    mock.advance(1000)
    eq(#hl.get_windows(), 2, "windows behind Tinycast after Cmd+Q")
    eq(wsOf(a), "1"); eq(wsOf(b), "1")
    eq(sent(), "SUPER+Q -> keyboard; SUPER+M -> keyboard; SUPER+H -> keyboard")
    -- A panel that does not hold the keyboard (the Dock) changes nothing.
    panel("quickshell:dock", 2)
    mock.press("SUPER + M"); eq(wsOf(b), "special:minimized")
    mock.press("SUPER + Q")
    mock.advance(1000)
    eq(#hl.get_windows(), 0, "Cmd+Q quits the app in front")
end)

test("Paste as Plain Text is told what has the keyboard", function()
    local function target()
        mock.press("SUPER + SHIFT + V")
        return mock.state.commands[#mock.state.commands]:match("/paste%-plain%-text%.sh (%a+)$")
    end
    eq(target(), "window", "an empty desktop")
    mock.open({ class = "firefox" }); eq(target(), "window")
    mock.open({ class = "kitty" }); eq(target(), "terminal")
    panel("quickshell:spotlight"); eq(target(), "panel", "Spotlight over a terminal")
    panel("quickshell:dock", 2); eq(target(), "terminal")
end)

local failed = 0
for _, t in ipairs(tests) do
    local ok, err = xpcall(function() boot(); t.fn() end, debug.traceback)
    if ok and #mock.problems > 0 then
        ok, err = false, "Hyprland would reject or misread this:\n" .. mock.problems[1]
    end
    if not ok then
        failed = failed + 1
        print("FAIL  " .. t.name .. "\n" .. err)
    end
end
print(string.format("hypr config: %d tests, %d failed", #tests, failed))
os.exit(failed == 0 and 0 or 1)
