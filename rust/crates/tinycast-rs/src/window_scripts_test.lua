-- Runs the Lua that Tinycast sends to Hyprland on tools/tests/hl_mock.lua, the repo's strict
-- fake of Hyprland 0.57.2's Lua API. engine.rs feeds this file to `lua - MOCK` after a
-- prelude that fills the table S with the scripts: S.focus[address], S.focus_missing,
-- S.snap[mode], S.layout, S.minimize.
local mock = dofile(arg[1])

local function fresh(workspace)
    mock.reset()
    -- 1600x900 once scaled; the bar takes 35.
    mock.add_monitor({ name = "eDP-1", workspace = workspace or "1", x = 0, y = 0, width = 1920, height = 1080, scale = 1.2 })
end

-- `hyprctl eval` tries the text as an expression first, then as it is.
local function eval(src)
    local fn = load("return " .. src .. ";") or assert(load(src))
    return fn()
end

local function check(cond, what)
    if not cond then error(what, 2) end
end
local function clean(what)
    check(#mock.problems == 0, what .. ": " .. table.concat(mock.problems, "\n"))
end
local function frame(w) return string.format("%d,%d %dx%d", w.at.x, w.at.y, w.size.x, w.size.y) end
local function sel(w) return "address:" .. w.address end
-- Only what Hyprland's own API tells: the fake keeps its state to itself.
local function focused(w)
    local active = hl.get_active_window()
    return active ~= nil and active.address == w.address
end

local function stash(w, hide)
    if hide then hl.dispatch(hl.dsp.window.tag({ tag = "+quickintosh-hidden", window = sel(w) })) end
    hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = sel(w) }))
end

-- A minimized or hidden window comes back to the current Space, in front and focused.
for _, workspace in ipairs({ "1", "web" }) do
    for _, hide in ipairs({ false, true }) do
        fresh(workspace)
        local a = mock.open({ class = "kitty" })
        local b = mock.open({ class = "firefox" })
        stash(b, hide)
        check(focused(a) and b.workspace.name == "special:minimized", "setup")
        eval(S.focus[b.address])
        local what = "minimized window on Space " .. workspace
        check(b.workspace.name == workspace, what .. " stayed on " .. b.workspace.name)
        check(focused(b), what .. " is not focused")
        check(#b.tags == 0, what .. " is still marked hidden")
        check(hl.get_active_monitor().active_special_workspace == nil, what .. " opened the shelf over the desktop")
        clean(what)
    end
end

-- A window on another Space takes the user there.
fresh()
mock.open({ class = "kitty" })
local far = mock.open({ class = "mpv", workspace = "3", focus = false })
eval(S.focus[far.address])
check(focused(far), "window on another Space is not focused")
check(far.workspace.name == "3" and hl.get_active_monitor().active_workspace.name == "3", "did not switch Space")
clean("window on another Space")

-- A window that is gone is an error, so the palette can say so.
fresh()
mock.open({ class = "kitty" })
local found, err = pcall(eval, S.focus_missing)
check(not found and tostring(err):find("window not found", 1, true), "a missing window must be an error")
clean("missing window")

-- Snapping: every mode keeps the window on the screen below the bar.
local SNAPPED = {
    maximize = "10,45 1580x845",
    left = "10,45 785x845",
    right = "805,45 785x845",
    top = "10,45 1580x417",
    bottom = "10,472 1580x418",
    top_left = "10,45 785x417",
    top_right = "805,45 785x417",
    bottom_left = "10,472 785x418",
    bottom_right = "805,472 785x418",
    almost_max = "89,87 1422x760",
    center = "231,138 1137x659",
}
local modes = 0
for mode, src in pairs(S.snap) do
    for _, start in ipairs({ "floating", "tiled", "fullscreen" }) do
        fresh()
        local w = mock.open({ class = "kitty", floating = start ~= "tiled" })
        if start == "fullscreen" then
            hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 2, client = 2, window = sel(w) }))
        end
        eval(src)
        local what = "snap " .. mode .. " from " .. start
        clean(what)
        check(SNAPPED[mode], what .. ": no expected frame")
        check(frame(w) == SNAPPED[mode], what .. ": " .. frame(w) .. ", want " .. SNAPPED[mode])
        check(w.floating and w.fullscreen == 0, what .. ": still tiled or fullscreen")
    end
    modes = modes + 1
end
check(modes == 11, "snap modes tried: " .. modes)

-- With nothing focused there is nothing to do, and no error.
fresh()
eval(S.snap.left)
eval(S.layout)
eval(S.minimize)
clean("no window")

-- Two windows side by side: the active one left, the one used before it right.
fresh()
local old = mock.open({ class = "kitty" })
local prev = mock.open({ class = "firefox", floating = false })
local cur = mock.open({ class = "mpv" })
mock.open({ class = "elsewhere", workspace = "2", focus = false })
eval(S.layout)
clean("layout")
check(frame(cur) == "10,45 785x845", "layout left: " .. frame(cur))
check(frame(prev) == "805,45 785x845", "layout right: " .. frame(prev))
check(frame(old) == "100,100 800x600", "layout moved a third window")
check(focused(cur) and prev.floating, "layout left the other window tiled or took the focus away")

-- Alone, the window fills the screen.
fresh()
local only = mock.open({ class = "kitty" })
eval(S.layout)
clean("layout of one")
check(frame(only) == "10,45 1580x845", "layout of one: " .. frame(only))

-- Minimizing puts the window on the shelf without showing the shelf.
fresh()
local behind = mock.open({ class = "kitty" })
local front = mock.open({ class = "firefox" })
eval(S.minimize)
clean("minimize")
check(front.workspace.name == "special:minimized", "minimize left the window on " .. front.workspace.name)
check(hl.get_active_monitor().active_special_workspace == nil, "minimize opened the shelf over the desktop")
check(focused(behind), "minimize left nothing focused")
