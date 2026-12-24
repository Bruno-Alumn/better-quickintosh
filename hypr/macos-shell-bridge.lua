-- What the shell asks of the compositor since Quickintosh 2026-12-23. Upstream's own
-- macos-windows.lua answers it with a window policy of its own; here the same names lead to ours.
-- Load after macos-keys.lua and macos-windows.lua. Callers:
--   hl._quickintoshWM                Dock, switcher, green button, Finder (WindowManager.qml installs
--                                    upstream's policy next to ours if this is missing)
--   hl._quickintoshMacState.unhide   Dock click on a hidden app
--   hl._quickintoshReloadBindings    Settings, after a shortcut was changed
--   $XDG_RUNTIME_DIR/quickintosh-window-mode   which of upstream's window modes is on
local function windowOf(addr)
    if type(addr) ~= "string" or not addr:match("^0x%x+$") then return nil end
    local w = hl.get_window("address:" .. addr)
    return w and w.address and w or nil
end

local function workspaceName(w)
    return w.workspace and tostring(w.workspace.name or "") or ""
end

-- The special workspaces that hold minimized and hidden windows, ours and those upstream's policy
-- left behind. Any other one is a scratchpad.
local function isPutAway(w)
    local name = workspaceName(w)
    return name == "special:minimized" or name:sub(1, 15) == "special:hidden_"
end

local wm = {}

function wm.minimize(addr)
    local w = windowOf(addr)
    if not w or not w.workspace or w.workspace.special then return false end
    MACOS_APP.minimize(addr)
    return true
end

-- `focus = false`: the user went on to another window meanwhile.
function wm.restore(addr, focus)
    local w = windowOf(addr)
    if not w then return false end
    if workspaceName(w) == "special:desktop_reveal" and MACOS_REVEAL.is_active() then
        MACOS_REVEAL.exit(addr)
        return true
    end
    if not isPutAway(w) then return false end
    MACOS_MINIMIZE.restore(w, focus)
    return true
end

function wm.activate(addr)
    if wm.restore(addr) then return true end
    if not windowOf(addr) then return false end
    hl.dispatch(hl.dsp.focus({ window = "address:" .. addr }))
    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = "address:" .. addr }))
    return true
end

function wm.request(addr, restore)
    if restore then return wm.restore(addr) end
    return wm.minimize(addr)
end

-- The green button. A floating window zooms like a double-click on its title bar does, and
-- comes back to its place; a tiled one is maximized.
function wm.zoom(addr, fullscreen)
    local w = windowOf(addr)
    if not w then return end
    local sel = "address:" .. addr
    if fullscreen then
        hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle", window = sel }))
    elseif w.floating and (w.fullscreen or 0) == 0 then
        MACOS_WINDOWS.toggle_zoom(w)
    else
        hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle", window = sel }))
    end
end

-- Windows float and only a click moves the focus, on every Space: what upstream calls "macos".
function wm.mode() return "macos" end

function wm.publish()
    local runtime = os.getenv("XDG_RUNTIME_DIR")
    if not runtime or runtime == "" then return end
    local path = runtime .. "/quickintosh-window-mode"
    local f = io.open(path .. ".tmp", "w")
    if not f then return end
    f:write(wm.mode() .. "\n")
    f:close()
    os.rename(path .. ".tmp", path)
end

hl._quickintoshWM = wm
hl._quickintoshMacState = { unhide = wm.restore, restore = wm.activate }

-- The chords are read while the config loads. Not from inside this call: it runs in the Lua state
-- that a reload throws away.
hl._quickintoshReloadBindings = function() hl.exec_cmd("hyprctl reload") end

wm.publish()
