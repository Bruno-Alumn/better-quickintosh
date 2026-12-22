-- hl_mock.lua must refuse what Hyprland 0.57.2 refuses, or the config tests prove nothing.
--   lua tools/tests/test_hl_mock.lua REPO
-- Each case is Lua as the config would write it, and a piece of the complaint it must draw
-- (false: Hyprland takes it, so the mock must too). Every "must refuse" case was read off the
-- real bindings in src/config/lua/; tools/hypr-api.json is the list they were extracted into.
local repo = assert(arg[1], "usage: test_hl_mock.lua REPO")
local mock = dofile(repo .. "/tools/tests/hl_mock.lua")

local cases = {
    -- functions
    { [[hl.get_clients()]], "get_clients" },             -- nil, so calling it is a Lua error there too
    { [[hl.exec("kitty")]], "exec" },
    { [[hl.exec_cmd("kitty")]], false },
    { [[hl.exec_cmd({ "kitty" })]], "exec_cmd" },
    { [[local v, why = hl.get_config("plugin.nothere.key"); assert(v == nil and why:find("unknown config key"))]], false },

    -- dispatchers
    { [[hl.dsp.window.minimize()]], "minimize" },
    { [[hl.dsp.movewindow("l")]], "movewindow" },
    { [[hl.dispatch(hl.dsp.window.close)]], "parentheses" },
    { [[hl.dispatch("killactive")]], "hl.dispatch" },
    { [[hl.dsp.window.close()()]], "not callable" },
    { [[hl.dispatch(hl.dsp.window.move({ x = 10, y = 20 }))]], false },
    { [[hl.dispatch(hl.dsp.window.move({ x = 10, y = 20, exact = true }))]], false }, -- not read, and not refused
    { [[hl.dsp.window.move({ x = 10, y = 20, silent = true })]], "silent" },
    { [[hl.dsp.window.move({ workspace = "2", follow = false })]], false },
    { [[hl.dsp.window.move({ x = "10", y = {} })]], "y" },
    { [[hl.dsp.window.move({})]], "window.move" },
    { [[hl.dsp.window.resize({ x = 800 })]], "window.resize" },
    { [[hl.dsp.send_shortcut({ key = "c" })]], "mods" },
    { [[hl.dsp.send_shortcut({ mods = "", key = "c" })]], false },
    { [[hl.dsp.send_shortcut({ mods = "CTRL", key = "c", window = "class:kitty" })]], false },
    { [[hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL", key = "nosuchkey" }))]], "nosuchkey" },
    { [[hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL", key = "0" }))]], false },
    { [[hl.dsp.window.float({ action = "toggle" })]], false },
    { [[hl.dsp.window.float({ action = "maybe" })]], "maybe" },
    { [[hl.dsp.window.fullscreen({ mode = "sideways" })]], "sideways" },
    { [[hl.dsp.focus({ direction = "left" })]], false },
    { [[hl.dsp.focus({ direction = "sideways" })]], "sideways" },
    { [[hl.dsp.exec_cmd()]], "exec_cmd" },
    { [[hl.dsp.global("quickshell:spotlight")]], false },

    -- events
    { [[hl.on("window.focus", function() end)]], "window.focus" },
    { [[hl.on("window.active", function() end)]], false },
    { [[hl.on("window.active")]], "hl.on" },

    -- objects
    { [[local w = hl.get_active_window(); return w.workspace_name]], "workspace_name" },
    { [[local w = hl.get_active_window(); return w.address, w.class, w.floating, w.at.x, w.size.y, w.workspace.name]], false },
    { [[local w = hl.get_active_window(); w.floating = true]], "floating" },
    { [[return hl.get_active_monitor().resolution]], "resolution" },
    { [[local m = hl.get_active_monitor(); return m.name, m.width, m.height, m.scale, m.x, m.y]], false },
    { [[return hl.get_active_workspace().windows_count]], "windows_count" },
    { [[return hl.get_layers()[1].keyboard]], "keyboard" },
    { [[return hl.get_layers()[1].keyboard_interactivity]], false },

    -- bindings
    { [[hl.bind("SUPER + nosuchkey", function() end)]], "nosuchkey" },
    { [[hl.bind("SUPER + SUPER + A", function() end)]], "SUPER" },
    { [[hl.bind("A + SUPER", function() end)]], "SUPER" },
    { [[hl.bind("SUPER", function() end)]], "trigger" },
    { [[hl.bind("SUPER + A", "kitty")]], "hl.bind" },
    { [[hl.bind("SUPER + A", function() end, { repeating = true, locked = true, description = "x" })]], false },
    { [[hl.bind("SUPER + A", function() end, { repeat_ = true })]], "repeat_" },
    { [[hl.bind("SUPER + A", function() end, { release = true, repeating = true })]], "incompatible with repeat" },
    { [[hl.bind("code:64", function() end)]], false },
    { [[hl.bind("SUPER + mouse:272", hl.dsp.window.drag(), { mouse = true })]], false },

    -- config, rules, gestures, timers
    { [[hl.config({ general = { gaps_in = 4 } })]], false },
    { [[hl.config({ general = { gap_inner = 4 } })]], "general.gap_inner" },
    { [[hl.config({ general = { gaps_in = "wide" } })]], "general.gaps_in" },
    { [[hl.config({ general = { border_size = 1.5 } })]], "general.border_size" },
    { [[hl.config({ plugin = { nothere = { enabled = false } } })]], "plugin.nothere.enabled" },
    { [[hl.window_rule({ match = { class = "kitty" }, float = true })]], false },
    { [[hl.window_rule({ match = { klass = "kitty" }, float = true })]], "klass" },
    { [[hl.window_rule({ match = { class = "kitty" }, floating = true })]], "floating" },
    { [[hl.layer_rule({ match = { namespace = "quickshell:dock" }, blur = true })]], false },
    { [[hl.layer_rule({ match = { namespace = "quickshell:dock" }, blurr = true })]], "blurr" },
    { [[hl.monitor({ output = "eDP-1", mode = "1920x1080@60", position = "0x0", scale = "1.2" })]], false },
    { [[hl.monitor({ mode = "preferred" })]], "output" },
    { [[hl.monitor({ output = "eDP-1", resolution = "1920x1080" })]], "resolution" },
    { [[hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })]], false },
    { [[hl.gesture({ fingers = 3, direction = "sideways", action = "workspace" })]], "sideways" },
    { [[hl.gesture({ fingers = 1, direction = "up", action = function() end })]], "fingers" },
    { [[hl.gesture({ fingers = 3, direction = "up", action = "launchpad" })]], "launchpad" },
    { [[hl.gesture({ fingers = 3, direction = "vertical", action = function() end })
        hl.gesture({ fingers = 3, direction = "up", action = function() end })]], "overshadow" },
    -- The check only looks one way: an axis added after one of its directions is accepted.
    { [[hl.gesture({ fingers = 3, direction = "up", action = function() end })
        hl.gesture({ fingers = 3, direction = "vertical", action = function() end })]], false },
    { [[hl.gesture({ fingers = 3, direction = "up", action = function() end })
        hl.gesture({ fingers = 3, direction = "up", mods = "SUPER", action = function() end })]], false },
    { [[hl.gesture({ fingers = 3, direction = "up", action = function() end })
        hl.gesture({ fingers = 3, direction = "up", action = function() end })]], "overshadow" },
    { [[hl.timer(function() end, { timeout = 100, type = "oneshot" })]], false },
    { [[hl.timer(function() end, { timeout = 100, type = "once" })]], "opts.type" },
    { [[hl.timer(function() end, 100)]], "hl.timer" },
    { [[local t = hl.timer(function() end, { timeout = 5, type = "oneshot" }); t:set_enabled("yes")]], "set_enabled" },
}

local failed = 0
for i, case in ipairs(cases) do
    local code, want = case[1], case[2]
    mock.reset()
    mock.add_monitor({ name = "eDP-1", workspace = "1", x = 0, y = 0, width = 1920, height = 1080, scale = 1.2 })
    mock.open({ class = "kitty" })
    mock.state.layers = { { namespace = "quickshell:dock", mapped = true, keyboard_interactivity = 2 } }
    for k in pairs(mock.problems) do mock.problems[k] = nil end
    local ok, err = pcall(assert(load(code, "case " .. i)))
    local got = (not ok and tostring(err)) or mock.problems[1]
    local verdict
    if want == false then
        if got then verdict = "Hyprland takes this, the mock complained:\n      " .. got:match("^[^\n]*") end
    elseif not got then
        verdict = "Hyprland refuses this (" .. want .. "), the mock took it"
    elseif not got:find(want, 1, true) then
        verdict = "refused for another reason than \"" .. want .. "\":\n      " .. got:match("^[^\n]*")
    end
    if verdict then
        failed = failed + 1
        print("FAIL  " .. code:gsub("%s+", " ") .. "\n      " .. verdict)
    end
end
print(string.format("hl_mock: %d cases, %d failed", #cases, failed))
os.exit(failed == 0 and 0 or 1)
