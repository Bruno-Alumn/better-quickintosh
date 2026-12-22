-- A small fake of Hyprland 0.57.2's Lua API, just enough to load hypr/hyprland.lua and drive
-- its bindings offline. It is strict where the real one fails quietly, following
-- src/config/lua/ of the v0.57.2 sources:
--   * workspace.id is nil for special workspaces
--   * window.move({workspace=}) is silent only with follow = false; other keys are ignored
--   * float/pin/dpms treat an unknown `action` as a toggle
--   * focus_history_id is -1 for a window that was never focused
--   * monitor width/height are not rotated
--   * key codes are XKB codes, unknown events are errors
local M = {}

local state, binds, handlers, timers, gestures, problems
local down = {} -- keysym name or XKB code -> held

local function problem(msg)
    problems[#problems + 1] = msg .. "\n" .. debug.traceback("", 3)
end

local function set(list)
    local s = {}
    for _, v in ipairs(list) do s[v] = true end
    return s
end

local EVENTS = set({
    "window.open", "window.open_early", "window.close", "window.destroy", "window.kill",
    "window.active", "window.urgent", "window.title", "window.class", "window.pin",
    "window.fullscreen", "window.update_state", "window.update_rules", "window.move_to_workspace",
    "window.bell", "window.minimize", "layer.opened", "layer.closed", "monitor.added",
    "monitor.removed", "monitor.focused", "monitor.layout_changed", "workspace.active",
    "workspace.special_active", "workspace.created", "workspace.created_early",
    "workspace.removed", "workspace.move_to_monitor", "config.reloaded",
    "config.props_refreshed", "config.unload", "keybinds.submap", "screenshare.state",
    "hyprland.start", "hyprland.shutdown", "input.keyboard.key",
})

local function emit(name, ...)
    for _, fn in ipairs(handlers[name] or {}) do fn(...) end
end

-- --- objects ---------------------------------------------------------------------------------

function M.workspace(name, monitor)
    local ws = state.workspaces[name]
    if not ws then
        ws = { name = name, addressable_name = name, special = name:match("^special:") ~= nil }
        ws.id = (not ws.special) and tonumber(name) or nil
        ws.monitor = monitor or state.focusedMonitor
        state.workspaces[name] = ws
    end
    return ws
end

function M.add_monitor(m)
    m.scale = m.scale or 1
    m.transform = m.transform or 0
    m.reserved = m.reserved or { top = 35, right = 0, bottom = 0, left = 0 }
    m.id = #state.monitors
    state.monitors[#state.monitors + 1] = m
    state.focusedMonitor = state.focusedMonitor or m
    m.active_workspace = M.workspace(m.workspace, m)
    return m
end

local function history(w)
    for i, other in ipairs(state.focus) do
        if other == w then return i - 1 end
    end
    return -1
end

local window_mt = {
    __index = function(w, k)
        local raw = rawget(w, "_")
        if raw.closed then return nil end
        if k == "focus_history_id" then return history(w) end
        if k == "active" then return state.active == w end
        if k == "monitor" then return raw.workspace.monitor end
        if k == "visible" then
            local mon = raw.workspace.monitor
            return mon.active_workspace == raw.workspace or mon.active_special_workspace == raw.workspace
        end
        return raw[k]
    end,
    __newindex = function(_, k) problem("wrote to window field " .. tostring(k)) end,
}

local function raise(w)
    for i, other in ipairs(state.windows) do
        if other == w then table.remove(state.windows, i); break end
    end
    state.windows[#state.windows + 1] = w
end

local function focus(w)
    if state.active == w then return end
    state.active = w
    if w then
        for i, other in ipairs(state.focus) do
            if other == w then table.remove(state.focus, i); break end
        end
        table.insert(state.focus, 1, w)
        state.focusedMonitor = w.monitor
    end
    emit("window.active", w)
end
M.focus = focus

-- opts: class, title, at, size, workspace, floating, focus=false
function M.open(opts)
    state.nextAddr = state.nextAddr + 1
    local w = setmetatable({ _ = {
        address = string.format("0x%x", state.nextAddr), class = opts.class, initial_class = opts.class,
        title = opts.title or "", at = opts.at or { x = 100, y = 100 }, size = opts.size or { x = 800, y = 600 },
        workspace = opts.workspace and M.workspace(opts.workspace) or state.focusedMonitor.active_workspace,
        floating = opts.floating ~= false, hidden = false, mapped = true, pinned = false,
        fullscreen = 0, fullscreen_client = 0, tags = {},
    } }, window_mt)
    state.windows[#state.windows + 1] = w
    emit("window.open", w)
    if opts.focus ~= false then focus(w) end
    return w
end

function M.close(w)
    emit("window.close", w)
    for _, list in ipairs({ state.windows, state.focus }) do
        for i, other in ipairs(list) do
            if other == w then table.remove(list, i); break end
        end
    end
    w._.closed = true
    if state.active == w then focus(state.focus[1]) end
end

local function resolve(sel)
    if sel == nil then return state.active end
    if type(sel) == "table" then return sel end
    local addr = sel:match("^address:(.+)$")
    if not addr then problem("unsupported window selector " .. sel) return nil end
    for _, w in ipairs(state.windows) do
        if w.address == addr then return w end
    end
end

local function activate(ws)
    if ws.special then
        ws.monitor.active_special_workspace = ws
        return
    end
    if ws.monitor.active_workspace ~= ws then
        ws.monitor.active_workspace = ws
        state.focusedMonitor = ws.monitor
        emit("workspace.active", ws)
    end
end

-- --- dispatchers -----------------------------------------------------------------------------

local TOGGLE = { enable = true, on = true, disable = false, off = false }
local function toggled(t, current)
    local action = t and t.action
    if action ~= nil and action ~= "toggle" and TOGGLE[action] == nil then
        problem("action \"" .. tostring(action) .. "\" is not known to Hyprland, which toggles instead")
    end
    if TOGGLE[action] == nil then return not current end
    return TOGGLE[action]
end

local function workspaceArg(v)
    if type(v) == "table" then return v end
    v = tostring(v)
    return M.workspace((v:gsub("^name:", "")))
end

local D = { window = {}, workspace = {} }

function D.window.move(t)
    if t.silent ~= nil then problem("window.move ignores `silent`; use follow = false") end
    local w = resolve(t.window)
    if not w then return end
    if t.x and t.y then
        if w.fullscreen ~= 0 then problem("move on a fullscreen window is refused") return end
        w._.at = { x = t.x, y = t.y }
    elseif t.workspace then
        local ws, old = workspaceArg(t.workspace), w.workspace
        if ws == old then return end
        w._.workspace = ws
        if t.follow == false then
            if state.active == w then
                local nextWin
                for _, other in ipairs(state.windows) do -- first, not most recent: like Hyprland
                    if other.workspace == old then nextWin = other; break end
                end
                focus(nextWin)
            end
        else
            if old.special then old.monitor.active_special_workspace = nil end
            activate(ws)
            focus(w)
        end
        emit("window.move_to_workspace", w, ws)
    end
end

function D.window.resize(t)
    if not t then return end
    local w = resolve(t.window)
    if not w then return end
    if w.fullscreen ~= 0 then problem("resize on a fullscreen window is refused") return end
    if t.x < 1 or t.y < 1 then problem("invalid size") return end
    w._.size = { x = t.x, y = t.y }
end

function D.window.float(t)
    local w = resolve(t and t.window)
    if w then w._.floating = toggled(t, w.floating) end
end

function D.window.pin(t)
    local w = resolve(t and t.window)
    if w then w._.pinned = toggled(t, w.pinned) end
end

function D.window.fullscreen_state(t)
    local w = resolve(t.window)
    if not w then return end
    if type(t.internal) ~= "number" or type(t.client) ~= "number" then problem("internal and client are required") end
    if t.action and not (t.action == "set" or t.action == "toggle" or t.action == "unset") then
        problem("fullscreen_state: invalid action")
    end
    local before = w.fullscreen
    w._.fullscreen, w._.fullscreen_client = t.internal, t.client
    if before ~= t.internal then emit("window.fullscreen", w) end
end

function D.window.tag(t)
    local w = resolve(t.window)
    if not w then return end
    local op, tag = t.tag:match("^([+-])(.+)$")
    for i = #w.tags, 1, -1 do
        if w.tags[i] == tag then table.remove(w.tags, i) end
    end
    if op == "+" then table.insert(w.tags, tag) end
end

function D.window.close(t)
    local w = resolve(t and t.window)
    if w then M.close(w) end
end

function D.window.alter_zorder(t)
    if t.mode ~= "top" and t.mode ~= "bottom" then problem("bad z-order") end
    local w = resolve(t.window)
    if w then raise(w) end
end

function D.focus(t)
    if t.workspace then
        activate(workspaceArg(t.workspace))
    elseif t.window then
        local w = resolve(t.window)
        if not w then return end
        activate(w.workspace)
        focus(w)
    end
end

function D.workspace.toggle_special(name)
    local ws = M.workspace("special:" .. name)
    local mon = state.focusedMonitor
    mon.active_special_workspace = (mon.active_special_workspace ~= ws) and ws or nil
end

function D.global(name) state.globals[#state.globals + 1] = name end
function D.exec_cmd(cmd) state.commands[#state.commands + 1] = cmd end
-- Recorded as "MODS+key -> where": a window selector, or "keyboard" (whatever has the keyboard)
-- when no window is named. Hyprland wants `mods` even when it is empty.
function D.send_shortcut(t)
    if type(t.mods) ~= "string" then problem("hl.send_shortcut: 'mods' is required") end
    if type(t.key) ~= "string" then problem("hl.send_shortcut: 'key' is required") end
    state.shortcuts[#state.shortcuts + 1] = tostring(t.mods) .. "+" .. tostring(t.key) .. " -> " .. (t.window or "keyboard")
end
function D.dpms(t) toggled(t, true) end

-- Known to Hyprland, without an effect here.
for _, name in ipairs({ "exec_raw", "exit", "reload_config", "submap", "pass", "send_key_state", "layout",
    "event", "force_renderer_reload", "force_idle", "no_op" }) do
    D[name] = D[name] or function() end
end
for _, name in ipairs({ "fullscreen", "pseudo", "swap", "center", "cycle_next", "clear_tags", "toggle_swallow",
    "bring_to_top", "set_prop", "deny_from_group", "drag", "kill", "signal" }) do
    D.window[name] = D.window[name] or function() end
end
for _, name in ipairs({ "rename", "change_id", "move", "swap_monitors" }) do D.workspace[name] = function() end end

-- hl.dsp.x(args) returns a closure; hl.dispatch() runs it.
local function lazy(tbl)
    return setmetatable({}, { __index = function(_, k)
        local v = tbl[k]
        if type(v) == "table" then return lazy(v) end
        if type(v) ~= "function" then
            problem("unknown dispatcher " .. tostring(k))
            return function() return function() end end
        end
        return function(...)
            local args = table.pack(...)
            return function() return v(table.unpack(args, 1, args.n)) end
        end
    end })
end

-- --- hl --------------------------------------------------------------------------------------

-- hl.unbind() ignores case and spaces, but not the order of the modifiers.
local function displayKey(key) return (key:gsub("%s+", ""):lower()) end

local function normalize(key)
    local parts = {}
    for p in key:gmatch("[^+]+") do parts[#parts + 1] = p:gsub("^%s+", ""):gsub("%s+$", ""):lower() end
    local last = table.remove(parts)
    table.sort(parts)
    parts[#parts + 1] = last
    return table.concat(parts, "+")
end

function M.reset()
    state = { windows = {}, focus = {}, monitors = {}, workspaces = {}, layers = {}, cursor = { x = 0, y = 0 },
        globals = {}, commands = {}, shortcuts = {}, nextAddr = 0x1000 }
    binds, handlers, timers, gestures, problems, down = {}, {}, {}, {}, {}, {}
    M.state, M.problems, M.binds = state, problems, binds

    local function noop() end
    local hl = { dsp = lazy(D), plugin = { load = noop } }
    for _, name in ipairs({ "config", "device", "monitor", "window_rule", "layer_rule", "workspace_rule", "env",
        "permission", "curve", "animation", "clear_crashed_lockscreen" }) do
        hl[name] = noop
    end
    function hl.gesture(g)
        local id = table.concat({ g.fingers, g.direction, g.mods or "" }, "/")
        if gestures[id] then problem("duplicate gesture " .. id) end
        gestures[id] = g
    end
    function hl.on(name, fn)
        if not EVENTS[name] then problem("unknown event " .. name) end
        handlers[name] = handlers[name] or {}
        table.insert(handlers[name], fn)
    end
    function hl.bind(key, fn, opts)
        opts = opts or {}
        if opts.repeating and (opts.release or opts.long_press) then problem("bind " .. key .. ": repeat with release") end
        if fn == nil then problem("bind " .. key .. ": no dispatcher") end
        binds[#binds + 1] = { key = key, id = normalize(key), displayKey = displayKey(key), fn = fn, opts = opts }
    end
    function hl.unbind(key)
        local id = displayKey(key)
        for i = #binds, 1, -1 do
            if binds[i].displayKey == id then table.remove(binds, i) end
        end
    end
    function hl.dispatch(d)
        if type(d) ~= "function" then problem("dispatch needs a dispatcher") return end
        return d()
    end
    hl.exec_cmd = D.exec_cmd
    function hl.timer(fn, opts)
        local t = { fn = fn, timeout = opts.timeout, type = opts.type, enabled = true }
        assert(opts.type == "repeat" or opts.type == "oneshot", "timer type")
        function t:set_enabled(v) self.enabled = v end
        function t:is_enabled() return self.enabled end
        function t:set_timeout(v) self.timeout = v end
        timers[#timers + 1] = t
        return t
    end
    function hl.is_key_down(key)
        if type(key) == "number" and key < 9 then error("invalid keycode") end
        return down[key] == true
    end
    function hl.get_windows()
        local out = {}
        for _, w in ipairs(state.windows) do out[#out + 1] = w end
        return out
    end
    hl.get_window = resolve
    function hl.get_workspace_windows(ws)
        local out = {}
        for _, w in ipairs(state.windows) do
            if w.workspace == ws then out[#out + 1] = w end
        end
        return out
    end
    function hl.get_active_window() return state.active end
    function hl.get_monitors() return state.monitors end
    function hl.get_active_monitor() return state.focusedMonitor end
    function hl.get_monitor_at(x, y)
        for _, m in ipairs(state.monitors) do
            local w, h = m.width / m.scale, m.height / m.scale
            if m.transform % 2 == 1 then w, h = h, w end
            if x >= m.x and x < m.x + w and y >= m.y and y < m.y + h then return m end
        end
    end
    function hl.get_monitor_at_cursor() return hl.get_monitor_at(state.cursor.x, state.cursor.y) end
    function hl.get_active_workspace() return state.focusedMonitor and state.focusedMonitor.active_workspace end
    function hl.get_active_special_workspace() return state.focusedMonitor and state.focusedMonitor.active_special_workspace end
    function hl.get_workspaces()
        local out = {}
        for _, ws in pairs(state.workspaces) do out[#out + 1] = ws end
        return out
    end
    function hl.get_layers() return state.layers end
    function hl.get_cursor_pos() return { x = state.cursor.x, y = state.cursor.y } end
    _G.hl = setmetatable(hl, { __index = function(_, k)
        if type(k) == "string" and k:sub(1, 1) ~= "_" then problem("unknown function hl." .. k) end
    end })
end

-- --- driving it ------------------------------------------------------------------------------

M.emit = emit

-- Run every binding of a chord, like a key press.
function M.press(key, release)
    local id, n = normalize(key), 0
    for _, b in ipairs({ table.unpack(binds) }) do
        if b.id == id and (b.opts.release or false) == (release or false) then
            n = n + 1
            b.fn()
        end
    end
    assert(n > 0, "nothing is bound to " .. key)
end

function M.key(code, pressed, sym)
    down[code] = pressed or nil
    if sym then down[sym] = pressed or nil end
    emit("input.keyboard.key", code, 0, pressed and 1 or 0)
end

function M.gesture(id) gestures[id].action() end

-- Let `ms` milliseconds pass.
function M.advance(ms)
    for _ = 1, ms, 5 do
        for _, t in ipairs({ table.unpack(timers) }) do
            if t.enabled then
                t.elapsed = (t.elapsed or 0) + 5
                if t.elapsed >= t.timeout then
                    t.elapsed = 0
                    if t.type == "oneshot" then t.enabled = false end
                    t.fn()
                end
            end
        end
    end
end

return M
