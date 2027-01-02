-- Loads the whole Hyprland config against hl_mock.lua and drives it.
--   lua tools/tests/test_hypr.lua REPO TEMP_HOME
-- TEMP_HOME must have the repo's hypr/ at .config/quickintosh/hypr (verify-offline.sh does it),
-- and HOME, XDG_RUNTIME_DIR etc. must point into it.
local repo, home = arg[1], arg[2]
assert(repo and home and os.getenv("HOME") == home, "run this through tools/verify-offline.sh")
local mock = dofile(repo .. "/tools/tests/hl_mock.lua")

-- hyprland.lua asks the shell what it supports; answer for it instead of running anything.
local CAPABILITIES = 'return { ["switcher-next"] = true, ["screenshot-fullscreen"] = true, reload = true, session = true }'
local capabilities = CAPABILITIES
local realPopen = io.popen
io.popen = function()
    return {
        read = function() return capabilities end,
        close = function() end,
    }
end
-- The time of the config. The real one made a slow click of a quick one now and then: a Mac has no
-- /proc/uptime, and the whole seconds used instead had one more between the press and the release.
local uptime, realOpen = 100, io.open
io.open = function(path, ...)
    if path ~= "/proc/uptime" then return realOpen(path, ...) end
    return { read = function() return string.format("%.2f 1.00", uptime) end, close = function() end }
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
local function boot(reload)
    if not reload then os.remove(home .. "/.local/state/quickintosh/window-geometry.tsv") end
    for _, name in ipairs({ "MACOS_SNAP", "MACOS_WINDOWS", "MACOS_EXPOSE", "MACOS_REVEAL", "MACOS_MINIMIZE", "MACOS_SWITCHER",
        "MACOS_APPS", "MACOS_APP" }) do
        _G[name] = nil
    end
    mock.reset(reload)
    if not reload then
        laptop = mock.add_monitor(copy(LAPTOP))
        rotated = mock.add_monitor(copy(ROTATED))
    end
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

test("a launcher that does not answer costs no shortcut", function()
    local function count()
        local n = 0
        for _ in pairs(mock.binds) do n = n + 1 end
        return n
    end
    local usual = count()
    for _, answer in ipairs({ "", "return {}", "return nil", "rice-shell: not found" }) do
        capabilities = answer
        local ok, err = pcall(boot)
        capabilities = CAPABILITIES
        assert(ok, err)
        assert(count() >= usual, ("%q: %d bindings of %d"):format(answer, count(), usual))
        assert(MACOS_EXPOSE and hl._quickintoshWM, "the Mac parts are loaded")
    end
    boot()
end)

-- What each one does is checked below; this is about what they hand to Hyprland. A dispatcher,
-- field or value it does not take is a "Runtime error in lua" notification on the laptop, and a
-- shortcut that silently does nothing.
test("every binding, gesture and event handler runs without a rejected call", function()
    local steps = {}
    for _, b in ipairs(mock.binds) do
        local id, release = b.id, b.opts.release and true or nil
        if b.enabled then -- Escape has a test of its own
            steps[#steps + 1] = { name = "bind " .. b.key .. (release and " (release)" or ""), run = function()
                mock.state.submap = b.submap
                mock.press(id, release)
                if b.submap ~= "" then mock.state.submap = "" end
            end }
        end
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
    hl.dispatch(hl.dsp.window.move({ workspace = "special:hidden_b", follow = false, window = "address:" .. b.address }))
    mock.emit("window.minimize", b, true); eq(wsOf(b), "special:hidden_b", "it is put away already")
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

-- Bindings of the bare button run whatever the modifiers are.
local function cmdClick(chord, x, y, by)
    mock.state.cursor = { x = x, y = y }
    mock.press("mouse:272")
    mock.press(chord)
    mock.state.cursor = { x = x + (by or 0), y = y }
    mock.press("mouse:272", true)
    local before = #mock.state.shortcuts
    mock.press(chord, true)
    return table.concat(mock.state.shortcuts, ", ", before + 1)
end

test("Cmd+click reaches the app as Ctrl+click, a drag and Mission Control do not", function()
    openAt({ class = "a" }, 300, 200)
    eq(cmdClick("SUPER + mouse:272", 500, 400), "CTRL+mouse:272 down, CTRL+mouse:272 up")
    eq(cmdClick("SUPER + SHIFT + mouse:272", 500, 400), "CTRL SHIFT+mouse:272 down, CTRL SHIFT+mouse:272 up")
    eq(cmdClick("SUPER + mouse:272", 500, 400, 60), "", "after a drag")
    eq(cmdClick("SUPER + mouse:272", 500, 400, 2), "CTRL+mouse:272 down, CTRL+mouse:272 up", "a hand that shakes")
    eq(cmdClick("SUPER + mouse:272", 1400, 800), "", "beside the window: the desktop has the click already")
    MACOS_EXPOSE.toggle()
    eq(cmdClick("SUPER + mouse:272", 500, 400), "", "in Mission Control")
end)

test("Cmd+click is not sent to a game", function()
    openAt({ class = "steam_app_1", content = "game" }, 300, 200)
    eq(cmdClick("SUPER + mouse:272", 500, 400), "")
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

local function dragTo(w, points)
    local width, height = w.size.x, w.size.y
    mock.state.cursor = { x = w.at.x + 200, y = w.at.y + 10 }
    mock.press("mouse:272")
    for _, p in ipairs(points) do
        mock.state.cursor = { x = p[1], y = p[2] }
        place(w, p[1] - 200, p[2] - 10, w.size.x or width, w.size.y or height)
        mock.advance(64)
    end
    mock.advance(400)
    mock.press("mouse:272", true)
    mock.advance(100)
end

test("a reload of the configuration knows snapped, small and zoomed windows", function()
    local snapped = openAt({ class = "a" }, 300, 200)
    mock.press("CTRL + ALT + left")
    local small = openAt({ class = "b" }, 320, 220)
    mock.press("SUPER + ALT + P")
    eq(small.size.x, 480)
    local gone = openAt({ class = "c" }, 340, 240)
    mock.press("CTRL + ALT + left")
    local addr = gone.address
    mock.emit("config.unload")
    mock.close(gone)
    boot(true)
    assert(MACOS_SNAP.is_snapped(snapped.address), "forgot the snapped window")
    assert(not MACOS_SNAP.is_snapped(addr), "remembers a window that is gone")
    mock.focus(small); mock.press("SUPER + ALT + P")
    eq(frame(small), "320,220 800x600", "back from picture-in-picture")
    mock.focus(snapped); mock.press("CTRL + ALT + Return"); mock.press("CTRL + ALT + Return")
    eq(frame(snapped), "300,200 800x600", "back from the snap")
    boot()
    assert(not MACOS_SNAP.is_snapped(snapped.address), "a new session starts with nothing")
end)

test("a thumbnail of Mission Control does not snap", function()
    local a = openAt({ class = "a" }, 300, 200)
    openAt({ class = "b" }, 350, 250); openAt({ class = "c" }, 400, 300)
    mock.advance(600)
    mock.press("CTRL + up")
    assert(MACOS_EXPOSE.is_active())
    mock.focus(a)
    dragTo(a, { { 500, 500 }, { 200, 500 }, { 5, 500 } })
    MACOS_EXPOSE.exit()
    mock.advance(600)
    assert(not MACOS_SNAP.is_snapped(a.address), "the thumbnail counts as snapped")
    eq(frame(a), "300,200 800x600")
end)

test("a snapped window stays small in picture-in-picture, and is snapped again after it", function()
    local w = openAt({ class = "a" }, 300, 200)
    mock.press("CTRL + ALT + left")
    local half = frame(w)
    mock.press("SUPER + ALT + P")
    eq(w.size.x, 480)
    dragTo(w, { { 700, 500 }, { 800, 450 } })
    eq(w.size.x .. "x" .. w.size.y, "480x270", "after a drag")
    mock.press("SUPER + ALT + P")
    eq(frame(w), half); assert(MACOS_SNAP.is_snapped(w.address))
    mock.press("CTRL + ALT + left")
end)

test("a maximized window that is dragged snaps at the edge like any other", function()
    local w = openAt({ class = "a" }, 10, 45, 1580, 845)
    w._.fullscreen = 1
    mock.state.cursor = { x = 700, y = 60 }
    mock.press("mouse:272")
    -- The app asks for a move, and Hyprland gives the window its own size under the pointer (DragController.cpp).
    w._.fullscreen = 0
    for _, x in ipairs({ 690, 400, 200, 5 }) do
        mock.state.cursor = { x = x, y = 500 }
        place(w, x - 350, 490, 800, 600)
        mock.advance(64)
    end
    mock.advance(400)
    mock.press("mouse:272", true); mock.advance(100)
    eq(frame(w), "10,45 785x845")
    mock.press("CTRL + ALT + Return"); mock.press("CTRL + ALT + Return")
    eq(w.size.x .. "x" .. w.size.y, "800x600", "its own size again")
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

test("Escape leaves Exposé, and is the apps' own key otherwise", function()
    local a = openAt({ class = "a" }, 50, 60)
    assert(not pcall(mock.press, "Escape"), "Escape is not taken without Exposé")
    for _ = 1, 2 do
        mock.press("CTRL + up")
        assert(MACOS_EXPOSE.is_active())
        mock.press("Escape")
        assert(not MACOS_EXPOSE.is_active()); eq(frame(a), "50,60 800x600")
        assert(not pcall(mock.press, "Escape"), "Escape is given back")
    end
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

test("desktop icons are only in the way on the display that shows them", function()
    local path = os.getenv("XDG_RUNTIME_DIR") .. "/quickintosh-desktop-hitboxes.tsv"
    local function boxes(text) local f = assert(io.open(path, "w")); f:write(text); f:close() end
    local ok, err = pcall(function()
        mock.open_layer({ namespace = "quickintosh-dock-edge" }) -- always there, not a popup
        openAt({ class = "a", workspace = "5" }, 1700, 1500)
        boxes("monitor\teDP-1\n400\t400\t100\t100\n")
        click(2050, 450) -- the same relative place on DP-1
        assert(MACOS_REVEAL.is_active()); click(2050, 450); assert(not MACOS_REVEAL.is_active())
        boxes("monitor\tDP-1\n400\t400\t100\t100\n")
        click(2050, 450); assert(not MACOS_REVEAL.is_active(), "on the icon")
        boxes("400\t400\t100\t100\n")
        click(2050, 450); assert(not MACOS_REVEAL.is_active(), "a file without the line")
    end)
    os.remove(path)
    if not ok then error(err, 0) end
end)

test("a click on what the shell shows in front of the windows is not one for what is behind", function()
    local path = os.getenv("XDG_RUNTIME_DIR") .. "/quickintosh-click-boxes.tsv"
    local function told(text) local f = assert(io.open(path, "w")); f:write(text); f:close() end
    local ok, err = pcall(function()
        local behind = openAt({ class = "behind" }, 300, 500, 600, 398)
        local front = openAt({ class = "front" }, 100, 100, 200, 200)
        local function ignored(x, y, where)
            click(x, y); eq(active(), front, where .. ", window behind it")
            place(behind, 1500, 1400, 90, 90)
            click(x, y); assert(not MACOS_REVEAL.is_active(), where .. ", wallpaper behind it")
            place(behind, 300, 500, 600, 398)
        end
        local one = mock.state.monitors[1]
        mock.open_layer({ namespace = "quickshell:dock", mapped = true, monitor = one, x = 0, y = 700, w = 1600, h = 200 })
        told("quickshell:dock\teDP-1\t400\t95\t800\t105\n")
        ignored(800, 800, "the Dock with its icons enlarged")
        click(800, 790); eq(active(), behind, "just above it"); hl.dispatch(hl.dsp.focus({ window = "address:" .. front.address }))
        click(350, 850); eq(active(), behind, "beside it"); hl.dispatch(hl.dsp.focus({ window = "address:" .. front.address }))
        told("quickshell:dock\tDP-1\t400\t95\t800\t105\n")
        click(800, 800); eq(active(), behind, "the box of another display"); hl.dispatch(hl.dsp.focus({ window = "address:" .. front.address }))
        told("")
        click(800, 800); eq(active(), behind, "a hidden Dock"); hl.dispatch(hl.dsp.focus({ window = "address:" .. front.address }))
        -- These take clicks wherever they are. None is an open panel.
        for _, namespace in ipairs({ "quickintosh:recording-control", "quickintosh:scroll-tools", "quickintosh-drag-basket" }) do
            local layer = { namespace = namespace, mapped = true, monitor = one, x = 500, y = 600, w = 260, h = 46 }
            mock.open_layer(layer); eq(MACOS_WINDOWS.has_popup(), false)
            ignored(600, 620, namespace)
            mock.close_layer(layer)
            click(600, 620); eq(active(), behind, namespace .. " is gone"); hl.dispatch(hl.dsp.focus({ window = "address:" .. front.address }))
        end
        -- Notification banners and Battery OSD have transparent margins: only their ClickBoxes block clicks.
        local banner = { namespace = "quickintosh:notification-banners", mapped = true, monitor = one, x = 500, y = 560, w = 418, h = 160 }
        mock.open_layer(banner); eq(MACOS_WINDOWS.has_popup(), false)
        told("quickintosh:notification-banners\teDP-1\t20\t42\t384\t80\n")
        ignored(600, 620, "banner card")
        click(505, 570); eq(active(), behind, "transparent banner margin passes through"); hl.dispatch(hl.dsp.focus({ window = "address:" .. front.address }))
        mock.close_layer(banner)
        -- Non-zero monitor origin (second display) and right-side Dock.
        local two = { id = 2, name = "DP-1", x = 1600, y = 0, width = 1920, height = 1080, scale = 1, active_workspace = { id = 2, name = "2" } }
        mock.state.monitors[2] = two
        mock.open_layer({ namespace = "quickshell:dock", mapped = true, monitor = two, x = 3140, y = 0, w = 380, h = 1080 })
        told("quickshell:dock\tDP-1\t300\t200\t80\t680\n")
        eq(MACOS_WINDOWS.on_shell(3480, 500), true, "right-side dock on second monitor")
        eq(MACOS_WINDOWS.on_shell(3200, 500), false, "transparent area beside right-side dock")
        mock.state.monitors[2] = nil
        -- Two pictures pinned to the screen: each has all of it, and takes clicks where the picture is.
        for _ = 1, 2 do mock.open_layer({ namespace = "quickintosh:pinned-capture", mapped = true, monitor = one, x = 0, y = 0, w = 1600, h = 900 }) end
        told("quickintosh:pinned-capture\teDP-1\t350\t550\t100\t100\nquickintosh:pinned-capture\teDP-1\t600\t550\t100\t100\n")
        ignored(400, 600, "the first picture"); ignored(650, 600, "the second")
        click(500, 600); eq(active(), behind, "between them")
    end)
    os.remove(path)
    if not ok then error(err, 0) end
end)

test("a click on the Dock ends Exposé and is for the Dock", function()
    local path = os.getenv("XDG_RUNTIME_DIR") .. "/quickintosh-click-boxes.tsv"
    local f = assert(io.open(path, "w")); f:write("quickshell:dock\teDP-1\t400\t95\t800\t105\n"); f:close()
    local ok, err = pcall(function()
        mock.open_layer({ namespace = "quickshell:dock", mapped = true, monitor = mock.state.monitors[1], x = 0, y = 700, w = 1600, h = 200 })
        local a = openAt({ class = "a" }, 300, 100); local b = openAt({ class = "b" }, 400, 150)
        MACOS_EXPOSE.enter()
        place(a, 300, 500, 900, 390) -- one that gets no smaller, so that it is under the Dock
            click(800, 800)
        assert(not MACOS_EXPOSE.is_active()); eq(active(), b, "chosen through the Dock")
    end)
    os.remove(path)
    if not ok then error(err, 0) end
end)

test("selecting text in a maximized window leaves it maximized", function()
    local w = openAt({ class = "firefox" }, 200, 200, 800, 500)
    hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 1, client = 1, action = "set", window = "address:" .. w.address }))
    eq(w.fullscreen, 1, "as its own button does it")
    mock.state.cursor = { x = 700, y = 500 }; mock.press("mouse:272")
    for i = 1, 10 do mock.state.cursor = { x = 700 - 69 * i, y = 500 + i }; mock.advance(64) end -- up to the edge
    mock.advance(600)
    mock.press("mouse:272", true); mock.advance(200)
    eq(w.fullscreen, 1, "after the selection"); assert(not MACOS_SNAP.is_snapped(w.address), "nor is it snapped")
end)

test("clicking a maximized window's restore button with pointer jitter does not snap it", function()
    local w = openAt({ class = "firefox" }, 0, 36, 1600, 864)
    hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 1, client = 1, action = "set", window = "address:" .. w.address }))
    mock.state.cursor = { x = 60, y = 48 }; mock.press("mouse:272"); mock.advance(64)
    -- The app un-maximizes itself while the button is still down with small pointer jitter; the window stays put.
    w._.fullscreen = 0; w._.at = { x = 200, y = 120 }; w._.size = { x = 800, y = 500 }
    mock.state.cursor = { x = 52, y = 44 }; mock.advance(64)
    mock.state.cursor = { x = 2, y = 44 }; mock.advance(600)
    mock.press("mouse:272", true); mock.advance(200)
    assert(not MACOS_SNAP.is_snapped(w.address), "window never tracked cursor, so it must not snap")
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
    local settings = mock.open({ class = "org.quickintosh.Settings" })
    local ask = mock.open({ class = "org.quickintosh.PolkitAgent" })
    hl.dispatch(hl.dsp.focus({ window = "address:" .. b.address })); mock.press("SUPER + ALT + H")
    eq(wsOf(settings), "special:minimized"); eq(wsOf(ask), "1", "a password dialog")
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

test("Cmd+Up and Cmd+Down go through folders in the Finder", function()
    local finder = mock.open({ class = "org.gnome.Nautilus" })
    mock.press("SUPER + up"); mock.press("SUPER + down")
    local to = " -> address:" .. finder.address
    eq(sent(), "ALT+Up" .. to .. "; CTRL+o" .. to, "Return would ask for a new name")
end)

test("chords of Mac apps go to the app, not to tools of the desktop", function()
    local app = mock.open({ class = "firefox" })
    local to = " -> address:" .. app.address
    for _, key in ipairs({ "D", "E", "U", "period", "backslash", "SHIFT + R", "SHIFT + D", "SHIFT + M", "SHIFT + B" }) do
        mock.press("SUPER + " .. key)
    end
    eq(sent(), table.concat({ "CTRL+d", "CTRL+e", "CTRL+u", "CTRL+period", "CTRL+backslash", "CTRL + SHIFT+r",
        "CTRL + SHIFT+d", "CTRL + SHIFT+m", "CTRL + SHIFT+b" }, to .. "; ") .. to)
    mock.state.shortcuts = {}
    local finder = mock.open({ class = "org.gnome.Nautilus" })
    to = " -> address:" .. finder.address
    mock.press("SUPER + D"); mock.press("SUPER + Y")
    eq(sent(), "CTRL + ALT+d" .. to .. "; +space" .. to)
    mock.state.shortcuts = {}
    mock.open({ class = "kitty" })
    mock.press("SUPER + D"); mock.press("SUPER + SHIFT + R"); mock.press("SUPER + U")
    eq(sent(), "", "Ctrl+D would end the shell")
    mock.press("SUPER + SHIFT + W")
    eq(#hl.get_windows(), 2, "Cmd+Shift+W closes the window")
end)

test("tabs, comment and find previous reach the app", function()
    local app = mock.open({ class = "firefox" })
    local to = " -> address:" .. app.address
    for _, key in ipairs({ "ALT + left", "ALT + right", "SHIFT + bracketleft", "SHIFT + bracketright", "J", "slash", "SHIFT + G" }) do
        mock.press("SUPER + " .. key)
    end
    eq(sent(), table.concat({ "CTRL+Prior", "CTRL+Next", "CTRL+Prior", "CTRL+Next", "CTRL+j", "CTRL+slash", "CTRL + SHIFT+g" }, to .. "; ") .. to)
    mock.state.shortcuts = {}
    mock.press("SUPER + SHIFT + V")
    eq(sent(), "CTRL + SHIFT+v" .. to, "a browser pastes plain text itself")
    mock.state.shortcuts = {}
    mock.press("SUPER + ALT + S"); eq(wsOf(app), "1", "Cmd+Option+S must not take the window away")
    local term = mock.open({ class = "com.mitchellh.ghostty" })
    mock.state.shortcuts = {}
    mock.press("SUPER + ALT + left"); mock.press("SUPER + SHIFT + bracketright")
    eq(sent(), "CTRL + SHIFT+Tab -> address:" .. term.address .. "; CTRL+Tab -> address:" .. term.address)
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
    local other = mock.open({ class = "kitty" })
    mock.focus(b)
    mock.press("SUPER + ALT + W"); mock.press("SUPER + ALT + H")
    mock.advance(1000)
    eq(#hl.get_windows(), 3, "windows behind Spotlight after Cmd+Option+W"); eq(wsOf(other), "1")
    mock.close(other)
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

test("what is typed while Spotlight opens goes to Spotlight", function()
    mock.open({ class = "firefox" })
    mock.press("SUPER + ALT + SPACE")
    eq(mock.state.globals[#mock.state.globals], "quickintosh:spotlight")
    mock.type("", 56, "b")
    mock.key(50, true); mock.type("SHIFT", 46, "l"); mock.key(50, false)
    mock.advance(50)
    eq(sent(), "", "held until it is there")
    panel("quickshell:spotlight")
    mock.advance(100)
    mock.type("", 30, "u")
    eq(sent(), "", "its layer is there, but Qt would still drop them")
    KEYS_CAN_COME("quickintosh-emoji-picker"); mock.advance(20)
    eq(sent(), "", "another panel's word does not count")
    KEYS_CAN_COME("quickshell:spotlight")
    eq(sent(), "+code:56 -> keyboard; SHIFT+code:46 -> keyboard; +code:30 -> keyboard")
    eq(hl.get_current_submap(), "")
    -- Pressed again, the shortcut closes it.
    mock.state.shortcuts = {}
    mock.press("SUPER + ALT + SPACE")
    eq(hl.get_current_submap(), "", "nothing to wait for")
end)

test("a panel that never says it is ready gets the keys all the same", function()
    mock.open({ class = "firefox" })
    KEYS_CAN_COME("quickintosh-emoji-picker") -- a word from before does not count
    mock.press("SUPER + CTRL + SPACE")
    mock.type("", 33, "p")
    mock.advance(1900); eq(sent(), "", "still looking for the text cursor")
    panel("quickintosh-emoji-picker")
    mock.advance(1900); eq(sent(), "", "there, not yet ready")
    mock.advance(150); eq(sent(), "+code:33 -> keyboard"); eq(hl.get_current_submap(), "")
    mock.state.shortcuts = {}
    mock.state.layers = {}
    mock.press("SUPER + SPACE"); mock.type("", 56, "b")
    panel("quickintosh-tinycast")
    mock.advance(20); eq(sent(), "")
    mock.advance(40); eq(sent(), "+code:56 -> keyboard", "Tinycast is not one of the shell's")
end)

test("Spotlight over the AI window gets what is typed, and closes at once", function()
    mock.open_layer({ namespace = "quickshell:ai", mapped = true, keyboard_interactivity = 1 })
    mock.press("SUPER + ALT + SPACE")
    mock.type("", 56, "b")
    mock.open_layer({ namespace = "quickshell:spotlight", mapped = true, keyboard_interactivity = 1 })
    KEYS_CAN_COME("quickshell:spotlight")
    eq(sent(), "+code:56 -> keyboard"); eq(hl.get_current_submap(), "")
    mock.press("SUPER + ALT + SPACE")
    eq(hl.get_current_submap(), "", "nothing to wait for")
end)

test("keys are not held for a panel that is gone again", function()
    mock.open({ class = "firefox" })
    local before = mock.open_layer({ namespace = "quickintosh-emoji-picker", mapped = true, keyboard_interactivity = 0 })
    mock.press("SUPER + CTRL + SPACE")
    mock.type("", 33, "p")
    mock.close_layer(before); mock.advance(50)
    eq(sent(), "", "it was still closing from the time before")
    local now = mock.open_layer({ namespace = "quickintosh-emoji-picker", mapped = true, keyboard_interactivity = 1 })
    mock.close_layer(now)
    mock.advance(20); eq(sent(), "+code:33 -> keyboard"); eq(hl.get_current_submap(), "")
end)

test("keys are not held for longer than a moment, if Tinycast does not come", function()
    mock.open({ class = "firefox" })
    mock.press("SUPER + SPACE")
    mock.type("", 56, "b")
    mock.advance(600); eq(sent(), "")
    mock.advance(200); eq(sent(), "+code:56 -> keyboard"); eq(hl.get_current_submap(), "")
    mock.type("", 56, "b"); mock.advance(100); eq(sent(), "+code:56 -> keyboard", "the window gets the keys itself again")
end)

test("Cmd shortcuts are for the files on the desktop while it has the keyboard", function()
    local app = mock.open({ class = "kitty" })
    panel("quickshell:desktop", 0)
    mock.press("SUPER + C")
    eq(sent(), "CTRL + SHIFT+c -> address:" .. app.address, "the desktop without the keyboard")
    mock.state.shortcuts = {}
    panel("quickshell:desktop", 2)
    mock.press("SUPER + C"); mock.press("SUPER + X"); mock.press("SUPER + BackSpace"); mock.press("SUPER + I")
    mock.press("SUPER + down"); mock.press("SUPER + SHIFT + N")
    eq(sent(), "CTRL+c -> keyboard; CTRL+x -> keyboard; +Delete -> keyboard; ALT+Return -> keyboard; CTRL+o -> keyboard; CTRL + SHIFT+n -> keyboard")
    mock.press("SUPER + N")
    eq(mock.state.commands[#mock.state.commands], "rice-file-manager")
    mock.state.shortcuts = {}
    mock.press("SUPER + Q"); mock.press("SUPER + M"); mock.press("SUPER + H")
    mock.advance(1000)
    eq(#hl.get_windows(), 1, "the window behind after Cmd+Q"); eq(wsOf(app), "1"); eq(sent(), "")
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

-- Key codes are places on the keyboard; the names are what they type without Shift (libxkbcommon).
test("punctuation and number shortcuts work by place on every layout, and once per key press", function()
    local app = mock.open({ class = "firefox" })
    local to = " -> address:" .. app.address
    local function types(mods, code, sym)
        mock.state.shortcuts = {}
        mock.type(mods, code, sym)
        return sent()
    end
    eq(types("SUPER", 34, "bracketleft"), "ALT+left" .. to, "US [")
    eq(types("SUPER", 35, "bracketright"), "ALT+right" .. to, "US ]")
    eq(types("SUPER", 34, "dead_grave"), "ALT+left" .. to, "Spanish, the key right of P")
    eq(types("SUPER", 35, "plus"), "CTRL+code:35" .. to, "Spanish + still zooms, and only zooms")
    eq(types("SUPER + MOD5", 34, "dead_grave"), "ALT+left" .. to, "Spanish Cmd+AltGr+[")
    eq(types("SUPER + MOD5", 35, "plus"), "ALT+right" .. to, "Spanish Cmd+AltGr+]")
    eq(types("SUPER", 19, "0"), "CTRL+code:19" .. to, "Cmd+0")
    eq(types("SUPER", 19, "agrave"), "CTRL+code:19" .. to, "French Cmd+0")
    mock.type("SUPER", 12, "quotedbl"); eq(hl.get_active_workspace().name, "3", "French Cmd+3")
    mock.type("SUPER", 11, "2"); eq(hl.get_active_workspace().name, "2", "Spanish Cmd+2")
    mock.state.globals = {}
    mock.type("SUPER + SHIFT", 12, "quotedbl"); mock.type("SUPER + SHIFT", 12, "3")
    eq(table.concat(mock.state.globals, " "), "quickintosh:screenshot-save quickintosh:screenshot-save")
end)

test("the key above Tab cycles windows on a Spanish and on a US keyboard", function()
    for sym, code in pairs({ masculine = 49, grave = 49 }) do
        local a, b = mock.open({ class = "kitty" }), mock.open({ class = "kitty" })
        cmdDown(); mock.type("SUPER", code, sym); cmdUp()
        eq(active(), a, sym)
        mock.close(a); mock.close(b)
    end
end)

test("the pressed key is sent on by its place, so a layout without that letter works too", function()
    local app = mock.open({ class = "firefox" })
    local to = " -> address:" .. app.address
    mock.type("SUPER", 54, "c")
    mock.type("SUPER", 35, "plus")
    eq(sent(), "CTRL+code:54" .. to .. "; CTRL+code:35" .. to)
    -- A shortcut that sends another key still names it.
    mock.state.shortcuts = {}
    mock.type("SUPER", 113, "left")
    eq(sent(), "+Home" .. to)
    -- Tinycast on a French keyboard: the row key as pressed.
    mock.state.shortcuts = {}
    panel("quickintosh-tinycast")
    mock.type("SUPER", 11, "eacute")
    eq(sent(), "SUPER+code:11 -> keyboard")
end)

test("a shortcut the user moved is not left behind on the old key", function()
    local dir = home .. "/.config/quickintosh/core"
    os.execute('mkdir -p "' .. dir .. '"')
    local f = assert(io.open(dir .. "/shortcuts.tsv", "w"))
    f:write("Mac: Back\tSUPER + Y\nMac: Copy\tSUPER + J\n"); f:close()
    local ok, err = pcall(function()
        boot()
        local app = mock.open({ class = "firefox" })
        mock.type("SUPER", 34, "dead_grave"); mock.type("SUPER + MOD5", 34, "dead_grave")
        eq(sent(), "")
        mock.type("SUPER", 44, "j")
        eq(sent(), "CTRL+c -> address:" .. app.address, "Copy moved to J must not send Ctrl+J")
        mock.state.shortcuts = {}
        mock.press("SUPER + Y")
        eq(sent(), "ALT+left -> address:" .. app.address, "Back moved to Y, which has a default of its own")
    end)
    os.remove(dir .. "/shortcuts.tsv")
    if not ok then error(err, 0) end
end)

test("a chord given to a shortcut that is gone is free again", function()
    local dir = home .. "/.config/quickintosh/core"
    os.execute('mkdir -p "' .. dir .. '"')
    local f = assert(io.open(dir .. "/shortcuts.tsv", "w"))
    f:write("Mac: Of an older version\tSUPER + Y\n"); f:close()
    local ok, err = pcall(function()
        boot()
        local app = mock.open({ class = "firefox" })
        mock.press("SUPER + Y")
        eq(sent(), "CTRL+y -> address:" .. app.address)
    end)
    os.remove(dir .. "/shortcuts.tsv")
    if not ok then error(err, 0) end
end)

test("a shortcut of the desktop on a chord that ours gave up works", function()
    local dir = home .. "/.config/quickintosh/core"
    os.execute('mkdir -p "' .. dir .. '"')
    local f = assert(io.open(dir .. "/shortcuts.tsv", "w"))
    f:write("Tinycast: Toggle command palette\tSUPER + ALT + SPACE\nSpotlight\tSUPER + SPACE\nNotification center\tSUPER + ALT + N\n"); f:close()
    local ok, err = pcall(function()
        boot()
        mock.press("SUPER + SPACE")
        eq(mock.state.globals[#mock.state.globals], "quickintosh:spotlight")
        local n = 0
        for _, b in ipairs(mock.binds) do if b.id == "SUPER+ALT+N" or b.id == "ALT+SUPER+N" then n = n + 1 end end
        assert(n <= 1, "Cmd+Option+N does two things")
    end)
    os.remove(dir .. "/shortcuts.tsv")
    if not ok then error(err, 0) end
end)

test("terminals are recognised whatever the case and packaging of their class", function()
    for _, class in ipairs({ "kitty", "Alacritty", "alacritty", "org.kde.konsole", "org.gnome.Ptyxis", "footclient", "XTerm" }) do
        local w = mock.open({ class = class })
        mock.state.shortcuts = {}
        mock.press("SUPER + C"); mock.press("SUPER + Z")
        eq(sent(), "CTRL + SHIFT+c -> address:" .. w.address, class)
    end
    local tabs = openAt({ class = "org.mozilla.firefox" }, 100, 100)
    click(400, 110); click(400, 110)
    eq(frame(tabs), "100,100 800x600", "a double click on Flatpak Firefox's tab bar is Firefox's")
end)

test("a game keeps its keys, its place and its drags", function()
    local w = mock.open({ class = "steam_app_620", at = { x = 0, y = 0 }, size = { x = 1600, y = 900 } })
    eq(frame(w), "0,0 1600x900", "not moved on open")
    mock.press("SUPER + W"); mock.press("ALT + left")
    eq(sent(), "SUPER+W -> address:" .. w.address .. "; ALT+left -> address:" .. w.address)
    mock.state.cursor = { x = 700, y = 200 }
    mock.press("mouse:272")
    mock.state.cursor = { x = 700, y = 36 }
    mock.advance(800)
    mock.press("mouse:272", true)
    eq(frame(w), "0,0 1600x900", "no snap")
    mock.state.shortcuts = {}
    local native = mock.open({ class = "sdl-game", content_type = "game" })
    mock.press("SUPER + W"); eq(sent(), "SUPER+W -> address:" .. native.address)
end)

test("Cmd+W closes Settings, which has no tabs, and leaves the tabs of others to them", function()
    local settings, other = openAt({ class = "org.quickintosh.Settings" }, 100, 100), openAt({ class = "firefox" }, 200, 200)
    mock.state.shortcuts = {}
    mock.focus(other); mock.press("SUPER + W"); eq(sent(), "CTRL+w -> address:" .. other.address)
    mock.focus(settings); mock.state.shortcuts = {}; mock.press("SUPER + W"); mock.advance(100)
    eq(sent(), "")
    for _, w in ipairs(hl.get_windows()) do assert(w.address ~= settings.address, "Settings is still open") end
end)

test("dragging in a fullscreen window does not end fullscreen", function()
    local w = openAt({ class = "mpv" }, 0, 0, 1600, 900)
    w._.fullscreen = 2
    mock.state.cursor = { x = 800, y = 400 }
    mock.press("mouse:272")
    mock.state.cursor = { x = 800, y = 36 }
    mock.advance(800)
    mock.press("mouse:272", true)
    eq(w.fullscreen, 2); eq(frame(w), "0,0 1600x900")
end)

test("selecting text upwards under the menu bar does not fill the screen, pushing the titlebar does", function()
    local w = openAt({ class = "a" }, 200, 36)
    local function pull(y)
        mock.state.cursor = { x = 600, y = y }
        mock.press("mouse:272")
        mock.state.cursor = { x = 600, y = 37 }
        mock.advance(800)
        mock.press("mouse:272", true)
    end
    pull(400); eq(frame(w), "200,36 800x600")
    local bpath = os.getenv("XDG_RUNTIME_DIR") .. "/quickintosh-click-boxes.tsv"
    local bf = assert(io.open(bpath, "w")); bf:write("quickintosh:notification-banners\teDP-1\t0\t0\t400\t90\n"); bf:close()
    local banner = { namespace = "quickintosh:notification-banners", mapped = true, monitor = mock.state.monitors[1], x = 400, y = 36, w = 400, h = 90 }
    mock.open_layer(banner); pull(50); eq(frame(w), "200,36 800x600", "a banner over the titlebar"); mock.close_layer(banner)
    os.remove(bpath)
    pull(50); eq(frame(w), "10,45 1580x845")
end)

test("menus of XWayland apps and windows that open fullscreen are left alone", function()
    local main = mock.open({ class = "jetbrains-idea", xwayland = true, title = "Project" })
    place(main, 100, 100, 1200, 700)
    local menu = mock.open({ class = "jetbrains-idea", xwayland = true, title = "win0", at = { x = 130, y = 140 }, size = { x = 200, y = 300 } })
    eq(frame(menu), "130,140 200x300")
    local toast = mock.open({ class = "steam", xwayland = true, title = "notificationtoasts_1_desktop", at = { x = 1300, y = 800 }, size = { x = 300, y = 100 } })
    eq(frame(toast), "1300,800 300x100")
    -- The mock reports a problem for a move or resize that Hyprland refuses.
    local full = mock.open({ class = "mpv", fullscreen = 2, at = { x = 0, y = 0 }, size = { x = 1600, y = 900 } })
    eq(frame(full), "0,0 1600x900"); eq(full.fullscreen, 2)
end)

test("a browser's floating video goes to the corner in any language", function()
    for _, title in ipairs({ "Picture-in-Picture", "Picture in picture", "Pantalla en pantalla" }) do
        local w = mock.open({ class = "firefox", title = title, size = { x = 480, y = 270 } })
        eq(frame(w), "1102,606 480x270", title)
        mock.press("SUPER + ALT + H"); eq(wsOf(w), "1")
        mock.close(w)
    end
end)

test("an app that is closed while snapped, zoomed or in PiP opens at its own size", function()
    local w = openAt({ class = "a" }, 300, 200); mock.focus(w)
    mock.press("CTRL + ALT + left"); mock.advance(300); mock.close(w); mock.advance(100)
    local again = mock.open({ class = "a" })
    assert(again.size.x ~= 785 and again.size.y ~= 845, "the size of the snapped window: " .. frame(again))
    -- Zoomed, then in PiP while another window is used.
    local other = openAt({ class = "b" }, 900, 500, 500, 350)
    local z = openAt({ class = "z" }, 100, 100)
    MACOS_WINDOWS.toggle_zoom(z); mock.advance(200)
    mock.focus(z); mock.press("SUPER + ALT + P"); mock.focus(other); mock.focus(z); mock.press("SUPER + ALT + P"); mock.advance(1000)
    MACOS_WINDOWS.toggle_zoom(z); mock.advance(300); eq(frame(z), "100,100 800x600", "zoomed back after PiP")
    -- Closed in a PiP that was made larger.
    mock.close(openAt({ class = "p" }, 300, 200, 900, 640))
    local p = mock.open({ class = "p" }); mock.focus(p); mock.press("SUPER + ALT + P"); mock.advance(100)
    hl.dispatch(hl.dsp.window.resize({ x = 640, y = 360, exact = true, window = "address:" .. p.address })); mock.close(p); mock.advance(100)
    local after = mock.open({ class = "p" }); eq(after.size.x .. "x" .. after.size.y, "900x640", "closed in PiP")
end)

test("a zoomed window whose display goes away during PiP stays zoomed", function()
    local w = openAt({ class = "m", workspace = "5" }, 1700, 300, 900, 640); mock.focus(w)
    MACOS_WINDOWS.toggle_zoom(w); mock.advance(200)
    mock.press("SUPER + ALT + P"); mock.advance(200); mock.unplug(rotated); mock.advance(1000)
    mock.focus(w); mock.press("SUPER + ALT + P"); mock.advance(500)
    MACOS_WINDOWS.toggle_zoom(w); mock.advance(300); eq(w.size.x .. "x" .. w.size.y, "900x640")
end)

test("a full disk does not cost the remembered window sizes", function()
    local path = home .. "/.local/state/quickintosh/window-geometry.tsv"
    local function saved() local f = assert(io.open(path)); local text = f:read("a"); f:close(); return text end
    mock.close(openAt({ class = "a" }, 200, 150, 900, 640))
    local before, open = saved(), io.open
    assert(before:find("a\t900\t640", 1, true), before)
    io.open = function(name, mode)
        local f = open(name, mode)
        if mode ~= "w" or not name:find("window-geometry", 1, true) then return f end
        return { write = function() return nil, "No space left on device", 28 end, close = function() return f:close() end }
    end
    local ok, err = pcall(function() mock.close(openAt({ class = "b" }, 200, 150, 900, 640)) end)
    io.open = open
    assert(ok, err); eq(saved(), before)
    -- With room again, the same frame is saved after all.
    mock.close(openAt({ class = "b" }, 200, 150, 900, 640)); assert(saved():find("b\t900\t640", 1, true), saved())
end)

test("a reload while a display is unplugged keeps the places on it", function()
    local w = openAt({ class = "m", workspace = "5" }, 1700, 1500, 1300, 1000)
    mock.unplug(rotated); mock.advance(1000)
    mock.emit("config.unload"); boot(true); mock.advance(500)
    mock.plug(rotated); mock.advance(1000); eq(frame(w), "1700,1500 1300x1000")
end)

test("a reload right after a display was unplugged fits its windows", function()
    local w = openAt({ class = "m", workspace = "5" }, 1700, 1500, 1300, 1000)
    mock.unplug(rotated); mock.advance(100)
    mock.emit("config.unload"); boot(true); mock.advance(1000)
    assert(w.at.y + w.size.y <= 900, "out of reach: " .. frame(w))
    local sel = "address:" .. w.address -- the user makes it smaller
    hl.dispatch(hl.dsp.window.resize({ x = 700, y = 500, exact = true, window = sel }))
    hl.dispatch(hl.dsp.window.move({ x = 100, y = 100, exact = true, window = sel }))
    mock.plug(rotated); mock.advance(1000); assert(w.size.x == 700 and w.size.y == 500, "moved by the user: " .. frame(w))
end)

test("a dialog with a Spanish title keeps its size", function()
    mock.close(openAt({ class = "gimp" }, 100, 100, 1200, 700))
    local d = mock.open({ class = "gimp", title = "Guardar imagen", size = { x = 700, y = 400 } })
    eq(d.size.x, 700); eq(d.size.y, 400)
end)

test("unplugging a display fits its windows, plugging it back restores them", function()
    local tall = openAt({ class = "tall", workspace = "5" }, 1700, 1500, 1300, 1000)
    local snapped = openAt({ class = "snapped", workspace = "5" }, 1700, 300)
    mock.press("CTRL + ALT + left"); eq(frame(snapped), "1610,45 705x2505")
    local moved = openAt({ class = "moved", workspace = "5" }, 1700, 300)
    local here = openAt({ class = "here", workspace = "1" }, 1200, 700) -- hangs over the edge on purpose
    mock.unplug(rotated); mock.advance(1000)
    eq(frame(tall), "100,55 1300x845", "all of it on the panel")
    eq(frame(snapped), "10,45 785x845", "left half of the panel")
    eq(frame(here), "1200,700 800x600", "a window that was here already")
    place(moved, 50, 60, 700, 500)
    mock.plug(rotated); mock.advance(1000)
    eq(frame(tall), "1700,1500 1300x1000"); eq(frame(snapped), "1610,45 705x2505")
    eq(frame(moved), "1650,60 700x500", "moved in between: carried over, not reset")
    eq(frame(here), "1200,700 800x600")
end)

test("Exposé survives an unplug", function()
    local a = openAt({ class = "a", workspace = "5" }, 1700, 300)
    mock.focus(a)
    MACOS_EXPOSE.enter()
    mock.unplug(rotated); mock.advance(1000)
    assert(not MACOS_EXPOSE.is_active())
    assert(a.at.x >= 0 and a.at.x + a.size.x <= 1600 and a.at.y >= 35 and a.at.y + a.size.y <= 900, frame(a))
    eq(a.size.x, 800)
end)

local function names()
    local out = {}
    for _, m in ipairs(hl.get_monitors()) do out[#out + 1] = m.name end
    table.sort(out)
    return table.concat(out, " ")
end

test("closing the lid with a display connected switches the panel off, opening it back on", function()
    local w = openAt({ class = "a" }, 100, 100)
    mock.press("switch:on:Lid Switch"); mock.advance(1000)
    eq(names(), "DP-1"); eq(w.monitor.name, "DP-1")
    mock.press("switch:off:Lid Switch"); mock.advance(1000)
    eq(names(), "DP-1 eDP-1"); eq(w.monitor.name, "eDP-1"); eq(frame(w), "100,100 800x600")
    eq(mock.state.reloads, 0)
end)

test("zoomed window, lid closed and opened, un-zoom", function()
  local w = openAt({class="app"}, 100, 100, 900, 700)
  MACOS_WINDOWS.toggle_zoom(w); mock.advance(500)
  mock.press("switch:on:Lid Switch"); mock.advance(1000)
  mock.press("switch:off:Lid Switch"); mock.advance(1000)
  MACOS_WINDOWS.toggle_zoom(w); mock.advance(500)
  eq(frame(w), "100,100 900x700", "un-zoomed")
end)
test("zoomed window, lid closed and opened, app closed: remembered size", function()
  local w = openAt({class="app"}, 100, 100, 900, 700); MACOS_WINDOWS.toggle_zoom(w); mock.advance(500)
  mock.press("switch:on:Lid Switch"); mock.advance(1000); mock.press("switch:off:Lid Switch"); mock.advance(1000)
  mock.close(w)
  local f = io.open(home .. "/.local/state/quickintosh/window-geometry.tsv"); local got = f and f:read("a") or ""
  assert(not got:find("1580\t845"), "saved as the app's size: " .. got)
end)

test("maximized at the unplug, placed by the user, display back", function()
  local w = openAt({class="app",workspace="5"}, 1700, 300, 900, 700); local s = "address:"..w.address
  hl.dispatch(hl.dsp.window.fullscreen({mode="maximized",action="set",window=s})); place(w, 1600, 35, 1440, 2525)
  mock.unplug(rotated); mock.advance(1000)
  hl.dispatch(hl.dsp.window.fullscreen({mode="maximized",action="unset",window=s}))
  place(w, 300, 150, 800, 600); mock.advance(1000)
  mock.plug(rotated); mock.advance(1000)
  eq(frame(w), "1900,150 800x600", "after the replug")
end)

test("fullscreen at the unplug, then left", function()
  local w = openAt({class="app",workspace="5"}, 2000, 300, 900, 700); local s = "address:"..w.address
  hl.dispatch(hl.dsp.window.fullscreen({mode="fullscreen",action="set",window=s}))
  mock.unplug(rotated); mock.advance(1000)
  place(w, 2000, 300, 900, 700) -- as Hyprland does: the last box, in global coordinates
  hl.dispatch(hl.dsp.window.fullscreen({mode="fullscreen",action="unset",window=s})); mock.advance(2000)
  assert(w.at.x < 1520, "off the 1600x900 display: " .. frame(w))
end)

test("a reload with the lid closed", function()
  local w = openAt({ class = "a", workspace = "5" }, 1700, 300)
  mock.press("switch:on:Lid Switch"); mock.advance(1000); eq(#hl.get_monitors(), 1)
  local real = io.open
  io.open = function(p, ...)
    if p:find("^/proc/acpi/button/lid/LID/") then return { read=function() return "state: closed" end, close=function() end } end
    if p:find("^/proc/acpi") then return nil end
    return real(p, ...) end
  mock.emit("config.unload"); mock.state.monitor_rules = {}; boot(true)
  local on, off = 0, 0
  hl.on("monitor.added", function(m) if m.name == "eDP-1" then on = on + 1 end end)
  hl.on("monitor.removed", function(m) if m.name == "eDP-1" then off = off + 1 end end)
  hl.config({ general = { border_size = 0 } }); mock.advance(3000)
  io.open = real
  eq(on .. " on, " .. off .. " off", "0 on, 0 off", "panel under the closed lid")
end)

test("Control-F3 gives the Dock the keyboard", function()
    openAt({ class = "a" }, 100, 100)
    mock.press("CTRL + F3")
    eq(table.concat(mock.state.globals, " "), "quickintosh:dock-focus")
end)

test("the panel comes back when the last display is unplugged with the lid closed", function()
    mock.press("switch:on:Lid Switch"); mock.advance(1000)
    mock.unplug(rotated); mock.advance(1000)
    eq(names(), "eDP-1"); eq(mock.state.reloads, 1, "no display, no frame: only a reload applies the rule")
end)

test("the lid alone switches nothing off", function()
    mock.unplug(rotated); mock.advance(1000)
    mock.press("switch:on:Lid Switch"); mock.advance(1000)
    eq(names(), "eDP-1")
end)

test("the panel comes back when a saved arrangement had switched it off", function()
    os.remove(os.getenv("XDG_RUNTIME_DIR") .. "/quickintosh-panel-called")
    hl.monitor({ output = "eDP-1", disabled = true }); hl.config({ general = { border_size = 0 } }); mock.advance(1000)
    eq(names(), "DP-1")
    mock.unplug(rotated); mock.advance(1000)
    eq(mock.state.reloads, 1)
    mock.emit("monitor.layout_changed"); mock.advance(1000)
    eq(mock.state.reloads, 1, "once, not for ever")
    mock.advance(31000)
    eq(names(), "eDP-1")
    os.remove(os.getenv("XDG_RUNTIME_DIR") .. "/quickintosh-panel-called")
end)

test("an unplug soon after another one does not leave the laptop dark", function()
    local called = os.getenv("XDG_RUNTIME_DIR") .. "/quickintosh-panel-called"
    local f = io.open(called, "w"); f:write(os.time(), " 1\n"); f:close() -- called a moment ago
    hl.monitor({ output = "eDP-1", disabled = true }); hl.config({ general = { border_size = 0 } })
    mock.emit("monitor.layout_changed"); mock.advance(1000)
    eq(names(), "DP-1")
    mock.unplug(rotated); mock.advance(1000)
    eq(names(), "eDP-1"); eq(mock.state.reloads, 1, "another display was there since")
    os.remove(called)
end)

test("a call for the panel that has to wait is made later", function()
    local called = os.getenv("XDG_RUNTIME_DIR") .. "/quickintosh-panel-called"
    hl.monitor({ output = "eDP-1", disabled = true }); hl.config({ general = { border_size = 0 } }); mock.advance(1000)
    mock.unplug(rotated)
    local f = io.open(called, "w"); f:write(os.time(), " 1\n"); f:close()
    mock.advance(1000)
    eq(mock.state.reloads, 0)
    os.remove(called) -- the clock of the test stands still
    mock.advance(31000)
    eq(names(), "eDP-1"); eq(mock.state.reloads, 1)
    os.remove(called)
end)

test("a computer whose only monitor is off does not reload for ever", function()
    local called = os.getenv("XDG_RUNTIME_DIR") .. "/quickintosh-panel-called"
    local function reloadsAfter(seconds, calls)
        local f = io.open(called, "w"); f:write(os.time() - seconds, " ", calls, "\n"); f:close()
        local before = mock.state.reloads
        mock.emit("monitor.layout_changed"); mock.advance(1000)
        return mock.state.reloads - before
    end
    hl.monitor({ output = "eDP-1", disabled = true }); hl.config({ general = { border_size = 0 } }); mock.advance(1000)
    local real = hl.get_monitors
    hl.get_monitors = function() return {} end
    eq(reloadsAfter(40, 1), 1, "the second try")
    eq(reloadsAfter(40, 2), 0, "that was enough")
    eq(reloadsAfter(700, 2), 1, "later it may be worth it again")
    hl.get_monitors = real
    os.remove(called)
end)

test("un-zooming after an unplug stays on the display that is left", function()
    for _, chord in ipairs({ "zoom", "SUPER + ALT + P" }) do
        local w = openAt({ class = chord, workspace = "5" }, 1700, 1500, 900, 640)
        local function toggle() if chord == "zoom" then MACOS_WINDOWS.toggle_zoom(w) else mock.focus(w); mock.press(chord) end end
        toggle(); mock.advance(200)
        mock.unplug(rotated); mock.advance(1000)
        toggle()
        assert(w.at.x >= 0 and w.at.x + w.size.x <= 1600 and w.at.y >= 35 and w.at.y + w.size.y <= 900, chord .. " " .. frame(w))
        eq(w.size.x, 900, chord)
        mock.close(w)
        mock.plug(rotated); mock.advance(1000)
    end
end)

test("unplugging during Exposé keeps the real frames for the way back", function()
    local a = openAt({ class = "a", workspace = "5" }, 1700, 300)
    openAt({ class = "b", workspace = "5" }, 1800, 900)
    mock.focus(a)
    MACOS_EXPOSE.enter()
    assert(frame(a) ~= "1700,300 800x600")
    mock.unplug(rotated); mock.advance(1000)
    mock.plug(rotated); mock.advance(1000)
    eq(frame(a), "1700,300 800x600")
end)

test("a window sent to a Space of a smaller display is all there", function()
    local w = openAt({ class = "a", workspace = "5" }, 1700, 1800, 1400, 700)
    hl.dispatch(hl.dsp.window.move({ workspace = "1", window = "address:" .. w.address, follow = false })); mock.advance(100)
    assert(w.at.y >= 35 and w.at.y + w.size.y <= 900 and w.at.x + w.size.x <= 1600, frame(w))
    local edge = openAt({ class = "b", workspace = "1" }, 1200, 700) -- hangs over the edge on purpose
    hl.dispatch(hl.dsp.window.move({ workspace = "2", window = "address:" .. edge.address, follow = false })); mock.advance(100)
    eq(frame(edge), "1200,700 800x600")
end)

test("a snapped window that will not get as small stays on the display", function()
    local w = openAt({ class = "a" }, 200, 200)
    w._.min_size = { x = 1000, y = 500 }
    mock.press("CTRL + ALT + right"); mock.advance(200)
    eq(frame(w), "590,45 1000x845")
    mock.press("CTRL + ALT + K"); mock.advance(200)
    eq(frame(w), "590,390 1000x500")
    mock.press("CTRL + ALT + left"); mock.advance(200)
    eq(frame(w), "10,45 1000x845")
end)

test("a window remembered on a display that is gone opens in the middle", function()
    local w = openAt({ class = "a", workspace = "5" }, 1700, 1500, 900, 640)
    mock.unplug(rotated) -- closed before the windows are fitted
    place(w, 1700, 1500, 900, 640)
    mock.close(w)
    eq(frame(mock.open({ class = "a" })), "350,147 900x640")
end)

test("a Space change does not make Hyprland recompute every display again", function()
    for i = 1, 4 do hl.dispatch(hl.dsp.focus({ workspace = i })) end
    local before = #mock.state.workspace_rules
    for i = 1, 4 do hl.dispatch(hl.dsp.focus({ workspace = i })) end
    eq(#mock.state.workspace_rules, before)
    mock.workspace("2")._.tiled_layout = "scrolling" -- changed from outside: set it right
    hl.dispatch(hl.dsp.focus({ workspace = 2 }))
    eq(#mock.state.workspace_rules, before + 1)
end)

test("the menu bar can hide, minimize and quit the app of any window", function()
    local a1, a2 = mock.open({ class = "a" }), mock.open({ class = "a" })
    local b, c = mock.open({ class = "b" }), mock.open({ class = "c" })
    panel("quickshell:globalmenu")
    MACOS_APP.hide(a1.address)
    mock.advance(100); eq(wsOf(a1), "1", "not while the menu has the keyboard: no window could get it")
    panel("quickshell:globalmenu", 0) -- it fades out
    mock.advance(10)
    eq(wsOf(a1), "special:minimized"); eq(wsOf(a2), "special:minimized"); eq(a2.tags[1], "quickintosh-hidden")
    eq(active(), c, "another app had the focus and keeps it")
    MACOS_APP.minimize(c.address); eq(wsOf(c), "special:minimized"); eq(active(), b); eq(#c.tags, 0)
    mock.press("SUPER + ALT + M"); eq(active(), c)
    MACOS_APP.hide_others(b.address); eq(wsOf(c), "special:minimized"); eq(wsOf(b), "1")
    MACOS_APP.quit(a1.address); eq(#hl.get_windows(), 2)
    MACOS_APP.quit("0xdead"); MACOS_APP.hide(nil); MACOS_APP.hide("x"); eq(#hl.get_windows(), 2)
end)

test("an app that is hidden from the menu of its Dock icon does not keep the keyboard", function()
    local a, b = mock.open({ class = "a" }), mock.open({ class = "b" })
    mock.advance(1000)
    -- Hyprland gives no window the focus while the menu has the keyboard: the hidden one still has it then.
    local function from(space)
        local menu = mock.open_layer({ namespace = "quickshell:dockmenu", mapped = true, keyboard_interactivity = 1 })
        hl.dispatch(hl.dsp.window.move({ workspace = space, follow = false, window = "address:" .. b.address }))
        mock.focus(b)
        mock.close_layer(menu); mock.advance(100)
        return active()
    end
    eq(from("special:hidden_b"), a, "hidden")
    eq(from("special:minimized"), a, "minimized")
    eq(from("1"), b, "a window that can be seen")
    eq(from("special:music"), b, "a scratchpad")
    -- MACOS_APP.hide_group waits for the Dock menu to close, hides all windows, and focuses the next visible window.
    hl.dispatch(hl.dsp.window.move({ workspace = "1", follow = false, window = "address:" .. b.address }))
    local c = mock.open({ class = "b" }); mock.focus(c)
    local menu = mock.open_layer({ namespace = "quickshell:dockmenu", mapped = true, keyboard_interactivity = 1 })
    MACOS_APP.hide_group({ b.address, c.address }, "special:hidden_b")
    mock.advance(30)
    eq(b.workspace.name, "1", "waits while menu holds keyboard")
    mock.close_layer(menu); mock.advance(30)
    eq(b.workspace.name, "special:hidden_b", "both windows hidden together")
    eq(c.workspace.name, "special:hidden_b")
    eq(active(), a, "next visible window focused atomically")
end)

test("the shell's window requests go through our own minimize, hide and zoom", function()
    local wm = hl._quickintoshWM
    local f = assert(io.open(home .. "/run/quickintosh-window-mode"))
    eq(f:read("a"), "macos\n"); f:close()
    local a1, a2 = mock.open({ class = "a" }), mock.open({ class = "a" })
    local b = openAt({ class = "b" }, 200, 200)
    eq(wm.minimize(b.address), true); eq(wsOf(b), "special:minimized"); eq(active(), a2)
    eq(wm.minimize(b.address), false, "already minimized")
    hl.dispatch(hl.dsp.focus({ workspace = 2 }))
    eq(wm.restore(b.address), true); eq(wsOf(b), "2", "to the Space in front"); eq(active(), b)
    eq(wm.restore(b.address), false, "nothing to restore")
    -- The user picked another window while the animation ran.
    local c = mock.open({ class = "c" })
    wm.request(b.address, false); eq(wsOf(b), "special:minimized")
    eq(wm.restore(b.address, false), true); eq(wsOf(b), "2"); eq(active(), c)
    -- A hidden app comes back whole, from the Dock and from the switcher.
    for _, back in ipairs({ hl._quickintoshMacState.unhide, wm.activate }) do
        MACOS_APP.hide(a1.address); eq(wsOf(a1), "special:minimized"); eq(wsOf(a2), "special:minimized")
        back(a1.address)
        eq(wsOf(a1), "2"); eq(wsOf(a2), "2"); eq(active(), a1); eq(#a1.tags + #a2.tags, 0)
    end
    wm.activate(c.address); eq(active(), c)
    -- A window that upstream's policy had put away before the update.
    hl.dispatch(hl.dsp.window.move({ workspace = "special:hidden_qimin_5_1", follow = false, window = "address:" .. c.address }))
    wm.activate(c.address); eq(wsOf(c), "2"); eq(active(), c)
    -- A scratchpad window is not minimized.
    hl.dispatch(hl.dsp.window.move({ workspace = "special:music", follow = false, window = "address:" .. c.address }))
    eq(wm.restore(c.address), false); eq(wsOf(c), "special:music")
    for _, bad in ipairs({ "0xdead", "x", "" }) do
        eq(wm.minimize(bad), false); eq(wm.restore(bad), false); eq(wm.activate(bad), false); wm.zoom(bad, false)
    end
    eq(wm.restore(nil), false)
end)

test("the green button zooms a floating window and gives its frame back", function()
    local w = openAt({ class = "a" }, 200, 200)
    local before = frame(w)
    hl._quickintoshWM.zoom(w.address, false)
    assert(w.size.x > 1500, "not zoomed: " .. frame(w)); eq(w.fullscreen, 0)
    hl._quickintoshWM.zoom(w.address, false); eq(frame(w), before)
    hl._quickintoshWM.zoom(w.address, true); eq(w.fullscreen, 2)
    hl._quickintoshWM.zoom(w.address, true); eq(w.fullscreen, 0)
end)

test("Settings lists the shortcuts that have no chord yet, and can reload them", function()
    local listed = {}
    for line in io.lines(home .. "/.config/hypr/quickintosh-shortcut-defaults.tsv") do
        local label, chord = line:match("^(.-)\t(.*)$")
        listed[label] = chord
    end
    eq(listed["Stage Manager"], ""); eq(listed["Gaming Mode"], ""); assert(listed["Spotlight"] ~= "")
    for _, b in ipairs(mock.binds) do assert(b.key ~= "", "bound to nothing: " .. tostring(b.opts.description)) end
    hl._quickintoshReloadBindings()
end)

test("what the shell keeps on screen all the time is not an open panel", function()
    -- As seen in a running shell with two displays (tools/shell-rig/layers.py).
    for _, ns in ipairs({ "quickshell", "quickshell:dock", "quickshell:desktop", "quickshell:wallpaper", "quickintosh-dock-edge",
        "quickintosh-screen-corners", "quickintosh:desktop-input", "quickintosh:dock-inset", "qs-island" }) do
        mock.open_layer({ namespace = ns })
    end
    eq(MACOS_WINDOWS.has_popup(), false)
    local w = mock.open({ class = "a" })
    place(w, 200, 500, 300, 200)
    click(800, 150); eq(wsOf(w), "1", "a click on the open island")
    click(1200, 400); eq(wsOf(w), "special:desktop_reveal", "a click on the wallpaper")
    mock.open_layer({ namespace = "quickintosh-island-dashboard" }); eq(MACOS_WINDOWS.has_popup(), true)
end)

test("Settings, Calculator and Activity Monitor are in Exposé, password dialogs are not", function()
    local a = openAt({ class = "a" }, 50, 60)
    local own = {}
    for i, class in ipairs({ "org.quickintosh.Settings", "org.quickintosh.Calculator", "org.quickintosh.ActivityMonitor" }) do
        own[i] = openAt({ class = class }, 100 * i, 90)
    end
    own[4] = openAt({ class = "org.quickshell", title = "Quickintosh Calculator" }, 400, 90) -- its window belongs to the shell
    local ask = openAt({ class = "org.quickintosh.PolkitAgent" }, 500, 300)
    MACOS_EXPOSE.enter()
    for _, w in ipairs(own) do assert(MACOS_EXPOSE.frame_of(w.address), w.class) end
    eq(MACOS_EXPOSE.frame_of(ask.address), nil); eq(frame(ask), "500,300 800x600")
    mock.state.cursor = { x = own[1].at.x + 100, y = own[1].at.y + 100 }
    mock.press("mouse:272"); mock.press("mouse:272", true)
    assert(not MACOS_EXPOSE.is_active()); eq(active(), own[1]); eq(frame(own[1]), "100,90 800x600")
    MACOS_EXPOSE.enter()
    mock.open({ class = "org.quickintosh.PolkitAgent" }); assert(MACOS_EXPOSE.is_active())
    mock.open({ class = "org.quickintosh.Settings" }); assert(not MACOS_EXPOSE.is_active(), "an app that opens ends it")
    eq(frame(a), "50,60 800x600")
    MACOS_REVEAL.enter(); mock.open({ class = "org.quickintosh.PolkitAgent" }); assert(MACOS_REVEAL.is_active())
    mock.open({ class = "org.quickintosh.Calculator" }); assert(not MACOS_REVEAL.is_active(), "and Show Desktop")
end)

test("a window larger than its cell in Exposé stays on the screen", function()
    for i = 1, 8 do openAt({ class = "a" .. i }, 50, 60) end
    local big = openAt({ class = "org.quickintosh.Settings" }, 300, 200)
    big._.min_size = { x = 640, y = 420 }
    local late = openAt({ class = "late" }, 300, 200)
    MACOS_EXPOSE.enter()
    eq(big.size.x, 640); assert(big.at.y + big.size.y <= 900, frame(big)); assert(big.at.y >= 30, frame(big))
    place(late, late.at.x, 2, 640, 420); mock.advance(250) -- said its smallest size only now
    assert(late.at.y >= 30, frame(late))
    MACOS_EXPOSE.exit(nil); eq(frame(big), "300,200 800x600")
    MACOS_EXPOSE.enter()
    hl.dispatch(hl.dsp.window.move({ workspace = 5, follow = false, window = "address:" .. late.address }))
    place(late, 40, 2, 640, 420); mock.advance(250); assert(MACOS_EXPOSE.is_active())
    eq(frame(late), "40,2 640x420", "sent to another Space at once, it is left alone")
end)

test("the click that chooses a window in Exposé is not one for the app", function()
    local a = openAt({ class = "a" }, 50, 60)
    openAt({ class = "b" }, 700, 90)
    MACOS_EXPOSE.enter()
    mock.state.cursor = { x = a.at.x + 100, y = a.at.y + 100 }
    eq(mock.press("mouse:272"), false); eq(mock.press("mouse:272", true), false)
    assert(not MACOS_EXPOSE.is_active()); eq(active(), a); eq(#mock.state.shortcuts, 0)
    eq(mock.press("mouse:272"), true, "the next click"); eq(mock.press("mouse:272", true), true)
    MACOS_EXPOSE.enter()
    mock.state.cursor = { x = a.at.x + 100, y = a.at.y + 100 }
    mock.press("mouse:272"); uptime = uptime + 2; mock.press("mouse:272", true)
    assert(not MACOS_EXPOSE.is_active(), "a slow one"); eq(active(), a)
    MACOS_EXPOSE.enter() -- the menu bar still gets its clicks
    mock.state.cursor = { x = 300, y = 10 }
    mock.press("mouse:272"); mock.press("mouse:272", true)
    eq(table.concat(mock.state.shortcuts, ","), "+mouse:272 down,+mouse:272 up"); assert(MACOS_EXPOSE.is_active())
    mock.key(37, true, "Control_L"); mock.press("mouse:272"); mock.key(37, false, "Control_L"); mock.press("mouse:272", true)
    eq(table.concat(mock.state.shortcuts, ",", 3), "CTRL+mouse:272 down,CTRL+mouse:272 up", "Ctrl+click opens a menu")
end)

test("during Exposé a window that is no thumbnail gets its clicks", function()
    local a, other = openAt({ class = "a" }, 50, 60), openAt({ class = "b" }, 700, 90)
    hl.dispatch(hl.dsp.window.move({ workspace = 5, follow = false, window = "address:" .. other.address })); mock.advance(50)
    hl.dispatch(hl.dsp.focus({ window = "address:" .. a.address })); MACOS_EXPOSE.enter()
    eq(MACOS_EXPOSE.frame_of(other.address), nil)
    mock.state.cursor = { x = other.at.x + 100, y = other.at.y + 100 }
    mock.press("mouse:272"); mock.press("mouse:272", true)
    eq(table.concat(mock.state.shortcuts, ","), "+mouse:272 down,+mouse:272 up")
end)

test("Exposé ends when its last window is minimized", function()
    local a, b = openAt({ class = "a" }, 50, 60), openAt({ class = "b" }, 700, 90)
    MACOS_EXPOSE.enter()
    hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = "address:" .. b.address })); mock.advance(50)
    assert(MACOS_EXPOSE.is_active())
    mock.close(a); mock.advance(50)
    assert(not MACOS_EXPOSE.is_active(), "only a minimized one is left")
end)

test("Exposé ends with its last window, and for a panel that opens", function()
    local a, b = openAt({ class = "a" }, 50, 60), openAt({ class = "b" }, 700, 90)
    MACOS_EXPOSE.enter()
    mock.close(a); assert(MACOS_EXPOSE.is_active())
    mock.close(b); mock.advance(50); assert(not MACOS_EXPOSE.is_active())
    assert(not pcall(mock.press, "Escape"), "Escape is given back")
    local c = openAt({ class = "c" }, 50, 60)
    MACOS_EXPOSE.enter(); TRIGGER_TINYCAST("root")
    assert(not MACOS_EXPOSE.is_active()); eq(frame(c), "50,60 800x600")
end)

test("a window sent to another display during Exposé stays there", function()
    local a = openAt({ class = "a" }, 200, 200)
    openAt({ class = "b" }, 900, 200)
    MACOS_EXPOSE.enter()
    hl.dispatch(hl.dsp.window.move({ workspace = 5, follow = false, window = "address:" .. a.address })); mock.advance(50)
    MACOS_EXPOSE.exit(nil)
    assert(a.at.x >= 1600 and a.at.x + a.size.x <= 3040, frame(a)); eq(a.size.x, 800); eq(a.size.y, 600)
end)

test("Show Desktop goes on when an app opens on another display", function()
    local a = openAt({ class = "a" }, 200, 200)
    mock.press("F11")
    mock.state.cursor = { x = 1700, y = 500 }; mock.state.focusedMonitor = rotated._
    local n = mock.open({ class = "b", focus = false }); mock.advance(200)
    eq(wsOf(n), "5"); eq(wsOf(a), "special:desktop_reveal"); assert(MACOS_REVEAL.is_active()); eq(active(), n)
end)

test("Fill makes a maximized window that size, and not smaller", function()
    local w = openAt({ class = "a" }, 200, 200)
    hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "set", window = "address:" .. w.address }))
    mock.press("CTRL + ALT + Return")
    local filled = frame(w)
    mock.advance(200); eq(frame(w), filled); assert(w.size.x > 1500, filled)
end)

test("a snapped window that is resized with Cmd and the right button is no longer snapped", function()
    local w = openAt({ class = "a" }, 200, 200)
    mock.press("CTRL + ALT + left"); mock.advance(200)
    mock.state.cursor = { x = 300, y = 300 }
    mock.press("mouse:273"); mock.press("mouse:273", true)
    assert(MACOS_SNAP.is_snapped(w.address), "a click changes nothing")
    mock.press("mouse:273"); place(w, 10, 45, 1100, 700); mock.press("mouse:273", true)
    assert(not MACOS_SNAP.is_snapped(w.address))
end)

test("the order of the minimized windows survives a reload", function()
    local all = {}
    for i, class in ipairs({ "a", "b", "c" }) do all[i] = mock.open({ class = class }) end
    for _, i in ipairs({ 2, 3, 1 }) do MACOS_APP.minimize(all[i].address) end
    mock.emit("config.unload"); boot(true)
    for _, i in ipairs({ 1, 3, 2 }) do
        mock.press("SUPER + ALT + M"); eq(wsOf(all[i]), "1", "window " .. i); eq(active(), all[i])
    end
    eq(laptop.active_special_workspace, nil)
end)

test("a hidden app that shows one of its windows itself comes back whole", function()
    mock.open({ class = "x" })
    local a, b = mock.open({ class = "a" }), mock.open({ class = "a" })
    mock.press("SUPER + H")
    mock.emit("window.minimize", b, false)
    eq(wsOf(a), "1"); eq(wsOf(b), "1"); eq(#a.tags + #b.tags, 0); eq(active(), b)
end)

test("the size of a small floating picture is not the app's", function()
    local w = openAt({ class = "a" }, 200, 200, 900, 700)
    mock.press("SUPER + ALT + P")
    place(w, 900, 300, 640, 500)
    local z = mock.open({ class = "z" }); mock.focus(z)
    mock.press("SUPER + ALT + M")
    local f = io.open(home .. "/.local/state/quickintosh/window-geometry.tsv")
    local text = f and f:read("a") or ""
    if f then f:close() end
    assert(not text:find("640"), text)
end)

test("the app switcher ends on any modifier its shortcut has, and at once without one", function()
    local a, b = mock.open({ class = "a" }), mock.open({ class = "b" })
    local fn
    for _, bind in ipairs(mock.binds) do if bind.opts.description == "Mac: Switch apps (next)" then fn = bind.fn end end
    mock.key(37, true, "Control_L"); fn(); eq(active(), b)
    mock.key(37, false, "Control_L"); mock.advance(20); eq(active(), a)
    fn(); eq(active(), b); assert(not MACOS_SWITCHER.is_visual())
end)

test("a zoomed window that is filled or snapped still knows its own size", function()
    for _, chord in ipairs({ "CTRL + ALT + Return", "CTRL + ALT + left" }) do
        local w = openAt({ class = "a" }, 100, 100)
        local own = frame(w)
        MACOS_WINDOWS.toggle_zoom(w); mock.advance(200)
        mock.press(chord); mock.advance(200)
        assert(MACOS_SNAP.restore_pre_snap(w)); mock.advance(200)
        eq(frame(w), own, chord); mock.close(w)
    end
end)

test("a snapped window that was zoomed and is dragged to the other edge", function()
    local w = openAt({ class = "a" }, 200, 150, 800, 500); local own = frame(w)
    mock.press("CTRL + ALT + left"); mock.advance(200); MACOS_WINDOWS.toggle_zoom(w); mock.advance(200)
    mock.focus(w); mock.state.cursor = { x = 1400, y = 55 }
    local ox, oy = 1400 - w.at.x, 55 - w.at.y
    mock.press("mouse:272"); mock.advance(70)
    for _, p in ipairs({ { 1420, 100 }, { 1500, 300 }, { 1597, 450 } }) do
        mock.state.cursor = { x = p[1], y = p[2] }; w._.at = { x = p[1] - ox, y = p[2] - oy }; mock.advance(100)
    end
    mock.advance(400); mock.press("mouse:272", true); mock.advance(300)
    assert(MACOS_SNAP.is_snapped(w.address)); MACOS_SNAP.restore_pre_snap(w); mock.advance(200)
    eq(frame(w):match("%S+$"), own:match("%S+$"), "its own size")
end)

test("Cmd+Tab out of the Dock goes to the app before, not to the window under the pointer", function()
    local c, b, a = mock.open({ class = "c" }), mock.open({ class = "b" }), mock.open({ class = "a" })
    mock.advance(200) -- a new window gets the keyboard a moment later
    local function tap()
        mock.key(64, true, "Alt_L"); mock.press("SUPER + Tab"); mock.key(64, false, "Alt_L"); mock.advance(20)
        mock.state.layers = {}; mock.focus(c) -- the Dock lets go, and Hyprland looks under the pointer
        mock.advance(20)
    end
    local function dock()
        mock.press("CTRL + F3"); eq(mock.state.globals[#mock.state.globals], "quickintosh:dock-focus")
        mock.state.layers = { { namespace = "quickshell:dock", mapped = true, keyboard_interactivity = 1 } }
    end
    dock(); tap(); eq(active(), b)
    mock.focus(a); dock(); mock.key(64, true, "Alt_L"); mock.state.layers = {}; mock.focus(c); mock.advance(20)
    eq(active(), a, "Cmd alone goes back to the window"); mock.key(64, false, "Alt_L")
    mock.focus(b); mock.focus(a); mock.key(64, true, "Alt_L"); mock.press("SUPER + Tab"); mock.key(64, false, "Alt_L"); mock.advance(20)
    eq(active(), b, "without the Dock as ever")
end)

test("Stage Manager's side windows are open windows on their own Space", function()
    local function stage(w, n) hl.dispatch(hl.dsp.window.move({ workspace = "special:qistage_" .. n, follow = false, window = "address:" .. w.address })) end
    local function tap(mods) cmdDown(); mock.press(mods .. " + Tab"); cmdUp(); mock.advance(30) end
    -- Cmd+Tab brings the window back to its Space, and goes there.
    local side = mock.open({ class = "code", workspace = "2" })
    local front = mock.open({ class = "kitty" })
    mock.advance(200); stage(side, 2); mock.focus(front)
    tap("SUPER")
    eq(active(), side); eq(wsOf(side), "2"); eq(laptop.active_workspace.name, "2"); eq(wsOf(front), "1")
    -- The window used last stands for its application, also from the side.
    local old = mock.open({ class = "mail", workspace = "1" })
    local new = mock.open({ class = "mail", workspace = "1" })
    mock.advance(200); mock.focus(old); mock.focus(new); stage(new, 1); mock.focus(front)
    tap("SUPER"); eq(active(), new); eq(wsOf(new), "1")
    -- But not a minimized one, while another is beside the stage.
    stage(old, 1); mock.focus(new); mock.focus(front)
    hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = "address:" .. new.address }))
    tap("SUPER"); eq(active(), old); eq(wsOf(new), "special:minimized")
    -- Cmd+` goes through the side windows too, but not through minimized ones.
    local a, b = mock.open({ class = "term", workspace = "1" }), mock.open({ class = "term", workspace = "1" })
    local put = mock.open({ class = "term", workspace = "1" })
    mock.advance(200); mock.focus(put); mock.focus(b); mock.focus(a); stage(b, 1)
    hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = "address:" .. put.address }))
    mock.focus(a)
    cmdDown(); mock.press("SUPER + masculine")
    eq(active(), b); eq(wsOf(b), "1")
    mock.press("SUPER + masculine"); cmdUp()
    eq(active(), a); eq(wsOf(put), "special:minimized")
    -- Cmd+H hides them with their application, or Stage Manager would show the next one.
    stage(b, 1); mock.focus(a); mock.press("SUPER + H"); mock.advance(50)
    eq(wsOf(a), "special:minimized"); eq(wsOf(b), "special:minimized")
end)

test("Cmd+Tab from the desktop goes back to the app used last", function()
    local b, a = mock.open({ class = "b" }), mock.open({ class = "a" })
    mock.advance(200)
    local function desktop(on) mock.state.layers = on and { { namespace = "quickshell:desktop", mapped = true, keyboard_interactivity = 2 } } or {} end
    local function tap(down) mock.focus(nil); desktop(true); cmdDown(); mock.press("SUPER + Tab"); if down then down() end; desktop(false); cmdUp(); mock.advance(20) end
    mock.focus(b); mock.focus(a); tap(); eq(active(), a)
    mock.focus(b); tap(); eq(active(), b)
    -- With Show Desktop the windows come back for it. While the panel is there they stay aside.
    mock.focus(a); mock.press("F11"); eq(wsOf(a), "special:desktop_reveal")
    tap(); eq(active(), a); eq(wsOf(a), "1"); assert(not MACOS_REVEAL.is_active())
    mock.press("F11")
    tap(function() mock.advance(100); assert(MACOS_SWITCHER.is_visual() and MACOS_REVEAL.is_active()); desktop(false); mock.press("SUPER + Tab"); assert(MACOS_REVEAL.is_active()) end)
    -- So soon after F11 that the desktop has no keyboard yet.
    MACOS_REVEAL.exit(); mock.advance(100); mock.focus(b); mock.focus(a); mock.press("F11"); assert(MACOS_REVEAL.is_active())
    cmdDown(); mock.press("SUPER + Tab"); cmdUp(); mock.advance(20)
    eq(active(), a); eq(wsOf(b), "1"); assert(not MACOS_REVEAL.is_active())
end)

test("there is one Mission Control at a time, and Stage Manager's windows are in it", function()
    local function sent() local n = mock.state.globals[#mock.state.globals]; mock.state.globals = {}; return n end
    local a, b = openAt({ class = "a" }, 100, 100), openAt({ class = "b" }, 300, 300)
    mock.state.globals = {}
    mock.state.layers = { { namespace = "quickintosh:workspace-overview", mapped = true, keyboard_interactivity = 1 } }
    mock.press("CTRL + up"); eq(sent(), nil, "from within the shortcut"); mock.advance(20); eq(sent(), "quickintosh:mission-close"); assert(not MACOS_EXPOSE.is_active())
    MACOS_EXPOSE.enter(); eq(sent(), nil); assert(not MACOS_EXPOSE.is_active())
    mock.state.layers = {}
    hl.dispatch(hl.dsp.window.move({ workspace = "special:qistage_2", follow = false, window = "address:" .. b.address }))
    MACOS_EXPOSE.toggle(); assert(MACOS_EXPOSE.is_active(), "those of another Space do not matter"); MACOS_EXPOSE.toggle()
    hl.dispatch(hl.dsp.window.move({ workspace = "special:qistage_1", follow = false, window = "address:" .. b.address }))
    mock.state.globals = {}
    MACOS_EXPOSE.toggle(); mock.advance(20); eq(sent(), "quickintosh:mission-open"); assert(not MACOS_EXPOSE.is_active())
    -- Again before it is there, with the windows back already.
    hl.dispatch(hl.dsp.window.move({ workspace = "1", follow = false, window = "address:" .. b.address }))
    MACOS_EXPOSE.toggle(); mock.advance(20); eq(sent(), "quickintosh:mission-close"); assert(not MACOS_EXPOSE.is_active())
    mock.advance(700); MACOS_EXPOSE.toggle(); assert(MACOS_EXPOSE.is_active())
    -- Opened, closed and opened: the first wait must not end the second.
    MACOS_EXPOSE.toggle(); hl.dispatch(hl.dsp.window.move({ workspace = "special:qistage_1", follow = false, window = "address:" .. b.address }))
    MACOS_EXPOSE.toggle(); mock.advance(100); MACOS_EXPOSE.toggle(); mock.advance(400); MACOS_EXPOSE.toggle(); mock.advance(200)
    mock.state.globals = {}; MACOS_EXPOSE.toggle(); mock.advance(20); eq(sent(), "quickintosh:mission-close")
end)

test("arrows and Escape belong to the open app switcher", function()
    mock.open({ class = "a" }); mock.open({ class = "b" })
    local function sent() local n = {}; for _, g in ipairs(mock.state.globals) do n[#n + 1] = g:match("[^:]+$") end; mock.state.globals = {}; return table.concat(n, " ") end
    mock.key(133, true, "Super_L"); mock.press("SUPER + Tab"); mock.advance(100)
    assert(MACOS_SWITCHER.is_visual()); sent()
    mock.press("SUPER + left"); eq(sent(), "", "the panel has closed by itself")
    mock.state.layers = { { namespace = "quickshell:switcher", mapped = true, keyboard_interactivity = 1 } }
    mock.press("SUPER + right"); mock.press("SUPER + left"); eq(sent(), "switcher-next switcher-prev")
    mock.key(9, true, "Escape"); mock.press("SUPER + Escape"); eq(sent(), "switcher-cancel")
    mock.key(9, false, "Escape"); assert(not MACOS_SWITCHER.is_visual())
    mock.key(9, true, "Escape"); mock.press("SUPER + Escape"); eq(sent(), "session", "a second one is its own again")
    mock.key(133, false, "Super_L"); eq(active().class, "b")
end)

test("a media key asks the shell first, and playerctl only without one", function()
    local bin = home .. "/.local/share/quickintosh/bin"
    os.execute("mkdir -p '" .. bin .. "'"); os.execute("mkdir -p '" .. home .. "/fake'")
    local function program(path, text) local f = assert(io.open(path, "w")); f:write("#!/bin/sh\n" .. text .. "\n"); f:close(); realPopen("chmod +x '" .. path .. "'"):close() end
    program(home .. "/fake/timeout", 'shift; exec "$@"') -- macOS has none
    program(bin .. "/playerctl", 'echo "playerctl $*"')
    for answer, wanted in pairs({ ok = "", cannot = "", ["no player"] = "playerctl next\n", [""] = "playerctl next\n" }) do
        program(bin .. "/quickintosh", '[ "$*" = "ipc call mediaKeys press next" ] && echo "' .. answer .. '"')
        mock.state.commands = {}; mock.press("XF86AudioNext")
        local p = assert(realPopen("PATH='" .. home .. "/fake':$PATH; " .. mock.state.commands[1])); local got = p:read("a"); p:close()
        eq(got, wanted, answer)
    end
    os.remove(bin .. "/playerctl"); os.remove(bin .. "/quickintosh")
end)

test("a damaged file of the shell's does not take the Mac shortcuts along", function()
    local glass = home .. "/.local/state/quickintosh/settings/native-glass-config.lua"
    local shell = home .. "/.local/state/quickintosh-arch/rice/active-shell"
    os.execute("mkdir -p '" .. home .. "/.local/state/quickintosh/settings'")
    local function write(path, text) local f = assert(io.open(path, "w")); f:write(text); f:close() end
    write(glass, "hl.config({ plug"); write(shell, "")
    local ok, err = pcall(boot)
    os.remove(glass); write(shell, "quickintosh\n")
    assert(ok, err); assert(MACOS_EXPOSE and hl._quickintoshWM, "the Mac parts are loaded")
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
