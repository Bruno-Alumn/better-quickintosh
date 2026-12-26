-- A fake of Hyprland's Lua API for the offline tests. It takes the real API surface from
-- tools/hypr-api.json (read out of the Hyprland sources by tools/hypr-api-extract.py) and
-- records a "problem" for whatever Hyprland would reject, ignore or misread:
--   * a hl.* function, dispatcher, event, bind option, key name, config key, rule, device or
--     monitor field that does not exist, or a value of the wrong type or out of range
--   * a dispatcher argument Hyprland does not read, a missing required one, one argument too
--     many, a field that loses against another (window.move takes x+y before workspace), an
--     `action` that silently becomes "toggle"
--   * a field that windows, monitors, workspaces or layers do not have (Hyprland answers nil),
--     and a write to one of them
--   * re-arming a one-shot timer that already fired, set_enabled() without a boolean
-- Like Hyprland it hands out a new object on every access (equal with ==, useless as a table
-- key), answers nil for every field of a closed window, and skips a callback that is already
-- running. tools/tests/test_hypr.lua fails a test that left a problem behind.
local M = {}

local state, binds, handlers, timers, gestures, problems, curves
local down = {}    -- keysym name or XKB code -> held
local running = {} -- callbacks on the stack, innermost last
local defining = nil -- the submap whose function runs

local function problem(msg)
    problems[#problems + 1] = msg .. "\n" .. debug.traceback("", 2)
end

local function set(list)
    local s = {}
    for _, v in ipairs(list) do s[v] = true end
    return s
end

-- --- the recorded API ------------------------------------------------------------------------

local function decodeJson(text)
    local pos, value = 1, nil
    local function skip() pos = text:find("%S", pos) or #text + 1 end
    local function str()
        local out = {}
        pos = pos + 1
        while true do
            local stop = text:find('["\\]', pos)
            out[#out + 1] = text:sub(pos, stop - 1)
            if text:sub(stop, stop) == '"' then
                pos = stop + 1
                return table.concat(out)
            end
            local e = text:sub(stop + 1, stop + 1)
            if e == "u" then
                out[#out + 1] = utf8.char(tonumber(text:sub(stop + 2, stop + 5), 16))
                pos = stop + 6
            else
                out[#out + 1] = ({ n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" })[e] or e
                pos = stop + 2
            end
        end
    end
    function value()
        skip()
        local c = text:sub(pos, pos)
        if c == "{" or c == "[" then
            local out, close = {}, c == "{" and "}" or "]"
            pos = pos + 1
            skip()
            if text:sub(pos, pos) == close then
                pos = pos + 1
                return out
            end
            while true do
                if c == "{" then
                    skip()
                    local k = str()
                    skip()
                    pos = pos + 1 -- the colon
                    out[k] = value()
                else
                    out[#out + 1] = value()
                end
                skip()
                pos = pos + 1 -- comma or the closing bracket
                if text:sub(pos - 1, pos - 1) == close then return out end
            end
        elseif c == '"' then
            return str()
        elseif text:sub(pos, pos + 3) == "true" then
            pos = pos + 4
            return true
        elseif text:sub(pos, pos + 4) == "false" then
            pos = pos + 5
            return false
        elseif text:sub(pos, pos + 3) == "null" then
            pos = pos + 4
            return nil
        end
        local num = assert(text:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos), "bad JSON at " .. pos)
        pos = pos + #num
        return tonumber(num)
    end
    return value()
end

local API
do
    local here = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$") or "."
    local f = assert(io.open(here .. "/../hypr-api.json", "r"))
    API = decodeJson(f:read("a"))
    f:close()
end
M.api = API

local KEYSYMS = {}
for name in API.keysyms:gmatch("%S+") do KEYSYMS[name] = true end
local MODIFIERS = set(API.modifiers)
local TOGGLE_ACTIONS = set(API.toggle_actions)
-- Keybinds::MODIFIER_NAMES: several names for one modifier (matched as substrings in `mods`).
local MOD_BIT = {
    SHIFT = "shift", CAPS = "caps", CTRL = "ctrl", CONTROL = "ctrl", ALT = "alt", MOD1 = "alt", MOD2 = "mod2",
    MOD3 = "mod3", SUPER = "super", WIN = "super", LOGO = "super", MOD4 = "super", META = "super", MOD5 = "mod5",
}
for name in pairs(MOD_BIT) do assert(MODIFIERS[name], name .. " is not a Hyprland modifier") end

local function modMask(text)
    local bits, upper = {}, tostring(text or ""):upper()
    for name, bit in pairs(MOD_BIT) do
        if upper:find(name, 1, true) then bits[bit] = true end
    end
    local names = {}
    for bit in pairs(bits) do names[#names + 1] = bit end
    table.sort(names)
    return table.concat(names, "+")
end

-- The C side asks lua_isstring / lua_isnumber, which also take the other type when it converts.
local function isString(v) return type(v) == "string" or type(v) == "number" end
local function isNumber(v) return type(v) == "number" or (type(v) == "string" and tonumber(v) ~= nil) end
local function isInteger(v) return math.type(v) == "integer" end

-- Why Hyprland would refuse `v` for a config, rule, device or monitor value, or nil.
local function valueError(spec, v)
    local kind = spec.type
    local function range(n)
        if spec.min and n < spec.min then return "value " .. tostring(v) .. " is less than the minimum of " .. spec.min end
        if spec.max and n > spec.max then return "value " .. tostring(v) .. " is more than the maximum of " .. spec.max end
    end
    if kind == "bool" then
        if isNumber(v) then
            local n = tonumber(v)
            return (n ~= 0 and n ~= 1) and "boolean type requires a bool, or 0/1" or nil
        end
        return type(v) ~= "boolean" and "boolean type requires a bool" or nil
    elseif kind == "int" then
        if type(v) == "boolean" then return range(v and 1 or 0) end
        if isInteger(v) then return range(v) end
        if isString(v) and spec.map then
            return (not set(spec.map)[tostring(v)]) and ("unknown string value \"" .. tostring(v) .. "\"") or nil
        end
        return "integer type requires a bool or an integer" .. (math.type(v) == "float" and " (a float is not one)" or "")
    elseif kind == "float" then
        if type(v) == "boolean" then return range(v and 1 or 0) end
        if isNumber(v) then return range(tonumber(v)) end
        return "float type requires a number"
    elseif kind == "string" or kind == "color" then
        return (not isString(v)) and (kind .. " type requires a string") or nil
    elseif kind == "gradient" then
        if isString(v) then return nil end
        if type(v) ~= "table" then return "gradient type requires a color string or a table with \"colors\"" end
        if type(v.colors) ~= "table" or #v.colors == 0 then return "gradient table must have a non-empty \"colors\" array" end
        for i, c in ipairs(v.colors) do
            if not isString(c) then return "gradient color at index " .. i .. " must be a string" end
        end
        return (v.angle ~= nil and not isNumber(v.angle)) and "gradient \"angle\" must be a number" or nil
    elseif kind == "css_gap" then
        if isNumber(v) then return nil end
        if type(v) ~= "table" then return "css_gap type requires an integer or a table with top, right, bottom, left" end
        for _, side in ipairs({ "top", "right", "bottom", "left" }) do
            if v[side] ~= nil and not isNumber(v[side]) then return "css_gap \"" .. side .. "\" must be an integer" end
        end
        return nil
    elseif kind == "vec2" then
        if isString(v) then
            return (not tostring(v):gsub(",", " "):match("^%s*-?[%d.]+%s+-?[%d.]+%s*$")) and "vec2 string requires exactly 2 numbers" or nil
        end
        if type(v) ~= "table" then return "vec2 type requires an array or string" end
        if #v ~= 2 or not isNumber(v[1]) or not isNumber(v[2]) then return "vec2 type requires exactly 2 numbers" end
        return nil
    elseif kind == "expression_vec2" then
        if isString(v) then return nil end
        if type(v) ~= "table" then return "expression vec2 type requires an array or string" end
        if #v ~= 2 then return "expression vec2 type requires exactly 2 elements" end
        for i = 1, 2 do
            if not isString(v[i]) or tostring(v[i]) == "" then return "expression vec2 elements must be numbers or non-empty strings" end
        end
        return nil
    elseif kind == "font_weight" then
        if isNumber(v) then return tonumber(v) < 0 and "font weight must not be negative" or nil end
        return type(v) ~= "string" and "font weight type requires a number or a weight name" or nil
    end
    error("hl_mock.lua: unknown value type " .. tostring(kind))
end

-- --- objects ---------------------------------------------------------------------------------
-- The state lives in plain tables ("raw"); the config only ever sees handles on them.

local RAW = setmetatable({}, { __mode = "k" })
local function unwrap(x) return RAW[x] or x end
local handle = {}

local function defineKind(kind, getters)
    local fields = set(API.objects[kind])
    for k in pairs(getters) do assert(fields[k], kind .. "." .. k .. " is not in hypr-api.json") end
    local mt = { __name = "HL." .. kind }
    function mt.__index(h, k)
        local raw = RAW[h]
        if k == "_" then return raw end -- the tests' way to the state behind the object
        if raw.closed then return nil end -- an expired object answers nil to everything
        if not fields[k] then
            problem(kind .. " objects have no field '" .. tostring(k) .. "': Hyprland returns nil")
            return nil
        end
        local get = getters[k]
        if not get then
            problem("hl_mock.lua does not model " .. kind .. "." .. k .. " yet")
            return nil
        end
        return get(raw, h)
    end
    function mt.__newindex(_, k)
        problem("wrote to " .. kind .. " field '" .. tostring(k) .. "': Hyprland's objects are read-only")
    end
    function mt.__eq(a, b) return RAW[a] ~= nil and RAW[a] == RAW[b] end
    function mt.__tostring() return "HL." .. kind end
    handle[kind] = function(raw)
        if raw == nil then return nil end
        local h = setmetatable({}, mt)
        RAW[h] = raw
        return h
    end
end

-- sc<int>(): geometry reaches Lua as whole numbers.
local function int(v)
    v = v >= 0 and math.floor(v) or math.ceil(v)
    return math.tointeger(v) or v
end
local function point(p) return { x = int(p.x), y = int(p.y) } end
local function copy(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = v end
    return out
end

local function history(w)
    for i, other in ipairs(state.focus) do
        if other == w then return i - 1 end
    end
    return -1
end

local function windowsOn(ws)
    local out = {}
    for _, w in ipairs(state.windows) do
        if w.workspace == ws then out[#out + 1] = w end
    end
    return out
end

local function handles(kind, list)
    local out = {}
    for i, raw in ipairs(list) do out[i] = handle[kind](raw) end
    return out
end

defineKind("window", {
    address = function(w) return w.address end,
    mapped = function(w) return w.mapped end,
    hidden = function(w) return w.hidden end,
    -- mapped, takes input and not fully transparent; NOT "on the visible workspace"
    visible = function(w) return w.mapped and not w.hidden end,
    accepts_input = function() return true end,
    at = function(w) return point(w.at) end,
    size = function(w) return point(w.size) end,
    workspace = function(w) return handle.workspace(w.workspace) end,
    monitor = function(w) return handle.monitor(w.workspace.monitor) end,
    floating = function(w) return w.floating end,
    class = function(w) return w.class end,
    title = function(w) return w.title end,
    initial_class = function(w) return w.initial_class end,
    initial_title = function(w) return w.initial_title end,
    pid = function(w) return w.pid end,
    xwayland = function(w) return w.xwayland end,
    content_type = function(w) return w.content_type end, -- "none", "photo", "video" or "game"
    pinned = function(w) return w.pinned end,
    fullscreen = function(w) return w.fullscreen end,
    fullscreen_client = function(w) return w.fullscreen_client end,
    tags = function(w) return copy(w.tags) end,
    focus_history_id = history,
    active = function(w) return state.active == w end,
})

defineKind("workspace", {
    name = function(ws) return ws.name end,
    addressable_name = function(ws) return ws.name end,
    id = function(ws) return ws.id end, -- nil unless the workspace is a numbered one
    monitor = function(ws) return handle.monitor(ws.monitor) end,
    windows = function(ws) return #windowsOn(ws) end, -- a count; get_windows() has the list
    special = function(ws) return ws.special end,
    visible = function(ws) return ws.monitor.active_workspace == ws or ws.monitor.active_special_workspace == ws end,
    active = function(ws) return ws.monitor.active_workspace == ws end,
    is_empty = function(ws) return #windowsOn(ws) == 0 end,
    tiled_layout = function(ws) return ws.tiled_layout or "dwindle" end,
    get_windows = function(ws) return function() return handles("window", windowsOn(ws)) end end,
})

defineKind("monitor", {
    id = function(m) return m.id end,
    name = function(m) return m.name end,
    description = function(m) return m.name end,
    -- the panel's pixels: not divided by the scale, not swapped by a rotation
    width = function(m) return m.width end,
    height = function(m) return m.height end,
    x = function(m) return m.x end,
    y = function(m) return m.y end,
    position = function(m) return { x = m.x, y = m.y } end,
    size = function(m) return { width = m.width, height = m.height } end,
    scale = function(m) return m.scale end,
    transform = function(m) return m.transform end,
    reserved = function(m) return { top = m.reserved.top, right = m.reserved.right, bottom = m.reserved.bottom, left = m.reserved.left } end,
    active_workspace = function(m) return handle.workspace(m.active_workspace) end,
    active_special_workspace = function(m) return handle.workspace(m.active_special_workspace) end,
    focused = function(m) return state.focusedMonitor == m end,
    enabled = function() return true end,
})

defineKind("layer", {
    address = function(l) return l.address or "0x0" end,
    namespace = function(l) return l.namespace end,
    mapped = function(l) return l.mapped ~= false end,
    keyboard_interactivity = function(l) return l.keyboard_interactivity or 0 end, -- 0 none, 1 exclusive, 2 on demand
    layer = function(l) return l.layer or 2 end,
    monitor = function(l) return handle.monitor(l.monitor or state.focusedMonitor) end,
    pid = function(l) return l.pid or 0 end,
    x = function(l) return l.x or 0 end,
    y = function(l) return l.y or 0 end,
    w = function(l) return l.w or 0 end,
    h = function(l) return l.h or 0 end,
})

-- Run a config callback the way CLuaCaller does: one that is already running is skipped.
local function call(fn, what, ...)
    for _, active in ipairs(running) do
        if active == fn then
            problem(what .. ": the callback is already running, Hyprland skips the recursive call")
            return
        end
    end
    if #running >= 32 then
        problem(what .. ": callbacks nested too deep, Hyprland skips the call")
        return
    end
    running[#running + 1] = fn
    local out = table.pack(pcall(fn, ...))
    running[#running] = nil
    if not out[1] then error(out[2], 0) end
    return table.unpack(out, 2, out.n)
end

local function emit(name, ...)
    local arity = API.events[name]
    if not arity then error("hl_mock.lua: no such event " .. tostring(name)) end
    assert(select("#", ...) <= arity, name .. " carries " .. arity .. " arguments")
    for _, sub in ipairs({ table.unpack(handlers[name] or {}) }) do
        if sub.active then call(sub.fn, "event " .. name, ...) end
    end
end

function M.workspace(name, monitor)
    local ws = state.workspaces[name]
    if not ws then
        ws = { name = name, special = name:match("^special:") ~= nil }
        ws.id = (not ws.special) and math.tointeger(tonumber(name)) or nil
        ws.monitor = unwrap(monitor) or state.focusedMonitor
        state.workspaces[name] = ws
    end
    return handle.workspace(ws)
end

function M.add_monitor(m)
    m.scale = m.scale or 1
    m.transform = m.transform or 0
    m.reserved = m.reserved or { top = 35, right = 0, bottom = 0, left = 0 }
    m.id = #state.monitors
    state.monitors[#state.monitors + 1] = m
    state.focusedMonitor = state.focusedMonitor or m
    m.active_workspace = unwrap(M.workspace(m.workspace, m))
    return handle.monitor(m)
end

local function removeFrom(list, item)
    for i, other in ipairs(list) do
        if other == item then table.remove(list, i) return true end
    end
    return false
end

-- Moving a Space to another display carries its floating windows over by the difference of the
-- two corners. Their size stays, and nothing keeps them on the screen.
local function carryOver(ws, to)
    local from = ws.monitor
    ws.monitor = to
    for _, w in ipairs(state.windows) do
        if w.workspace == ws and w.floating then
            w.at = { x = w.at.x - from.x + to.x, y = w.at.y - from.y + to.y }
        end
    end
    emit("workspace.move_to_monitor", handle.workspace(ws), handle.monitor(to))
end

local function sortedWorkspaces()
    local names = {}
    for name in pairs(state.workspaces) do names[#names + 1] = name end
    table.sort(names)
    local out = {}
    for i, name in ipairs(names) do out[i] = state.workspaces[name] end
    return out
end

-- A display goes: unplugged, or switched off by a rule. With none left Hyprland makes one up.
function M.unplug(m)
    m = unwrap(m)
    assert(removeFrom(state.monitors, m), "the display is not on")
    local backup = state.monitors[1]
    if not backup then
        backup = { name = "FALLBACK", workspace = "FALLBACK", x = 0, y = 0, width = 1920, height = 1080 }
        M.add_monitor(backup)
    end
    for _, ws in ipairs(sortedWorkspaces()) do
        if ws.monitor == m then
            ws.home = m.name
            carryOver(ws, backup)
        end
    end
    if state.focusedMonitor == m then state.focusedMonitor = backup end
    emit("monitor.removed", handle.monitor(m))
    emit("monitor.layout_changed")
end

-- It comes back, and so do the Spaces it had.
function M.plug(m)
    m = unwrap(m)
    state.monitors[#state.monitors + 1] = m
    for _, ws in ipairs(sortedWorkspaces()) do
        if ws.home == m.name or (ws.monitor.name == "FALLBACK" and ws.name ~= "FALLBACK") then
            ws.home = nil
            carryOver(ws, m)
        end
    end
    for i = #state.monitors, 1, -1 do
        if state.monitors[i].name == "FALLBACK" then table.remove(state.monitors, i) end
    end
    if state.focusedMonitor.name == "FALLBACK" then state.focusedMonitor = m end
    emit("monitor.added", handle.monitor(m))
    emit("monitor.layout_changed")
end

-- hl.monitor() rules are applied with the next frame, or by a reload. Only `disabled` is modelled.
local function applyMonitorRules()
    for _, m in ipairs({ table.unpack(state.monitors) }) do
        if (state.monitor_rules[m.name] or {}).disabled then
            state.disabled[#state.disabled + 1] = m
            M.unplug(m)
        end
    end
    for _, m in ipairs({ table.unpack(state.disabled) }) do
        if not (state.monitor_rules[m.name] or {}).disabled then
            removeFrom(state.disabled, m)
            M.plug(m)
        end
    end
end

local function raise(w)
    for i, other in ipairs(state.windows) do
        if other == w then table.remove(state.windows, i); break end
    end
    state.windows[#state.windows + 1] = w
end

local function focus(w)
    w = unwrap(w)
    if state.active == w then return end
    state.active = w
    if w then
        for i, other in ipairs(state.focus) do
            if other == w then table.remove(state.focus, i); break end
        end
        table.insert(state.focus, 1, w)
        state.focusedMonitor = w.workspace.monitor
    end
    emit("window.active", handle.window(w), 0)
end
M.focus = focus

-- opts: class, title, at, size, workspace, floating, focus=false, xwayland, fullscreen, content_type
function M.open(opts)
    state.nextAddr = state.nextAddr + 1
    local w = {
        address = string.format("0x%x", state.nextAddr), class = opts.class, initial_class = opts.class,
        title = opts.title or "", initial_title = opts.title or "",
        at = opts.at or { x = 100, y = 100 }, size = opts.size or { x = 800, y = 600 },
        workspace = opts.workspace and unwrap(M.workspace(opts.workspace)) or state.focusedMonitor.active_workspace,
        floating = opts.floating ~= false, hidden = false, mapped = true, pinned = false, xwayland = opts.xwayland == true,
        content_type = opts.content_type or "none",
        fullscreen = opts.fullscreen or 0, fullscreen_client = opts.fullscreen or 0, tags = {}, pid = 1000 + state.nextAddr % 1000,
    }
    state.windows[#state.windows + 1] = w
    emit("window.open", handle.window(w))
    if opts.focus ~= false then focus(w) end
    return handle.window(w)
end

function M.close(w)
    w = unwrap(w)
    emit("window.close", handle.window(w))
    for _, list in ipairs({ state.windows, state.focus }) do
        for i, other in ipairs(list) do
            if other == w then table.remove(list, i); break end
        end
    end
    w.closed = true
    if state.active == w then focus(state.focus[1]) end
end

-- What a window selector names. nil is "no selector": the focused window. A selector that
-- names nothing gives false: the dispatcher then does nothing (it does NOT fall back).
local function resolve(sel)
    if sel == nil then return state.active or false end
    if RAW[sel] then return (not RAW[sel].closed) and RAW[sel] or false end
    local addr = tostring(sel):match("^address:(.+)$")
    if not addr then
        problem("hl_mock.lua does not model the window selector " .. tostring(sel))
        return false
    end
    for _, w in ipairs(state.windows) do
        if w.address == addr then return w end
    end
    return false
end

local function activate(ws)
    if ws.special then
        ws.monitor.active_special_workspace = ws
        return
    end
    if ws.monitor.active_workspace ~= ws then
        ws.monitor.active_workspace = ws
        state.focusedMonitor = ws.monitor
        emit("workspace.active", handle.workspace(ws))
    end
end

-- --- dispatchers -----------------------------------------------------------------------------
-- What each one does here. Arguments are checked before, against hypr-api.json.

local function toggled(t, current)
    local action = type(t) == "table" and t.action or nil
    if action == "enable" or action == "on" then return true end
    if action == "disable" or action == "off" then return false end
    return not current
end

local function workspaceArg(v)
    if RAW[v] then return RAW[v] end
    return unwrap(M.workspace((tostring(v):gsub("^name:", ""))))
end

local REFUSED = { ok = false }
local D = {}

D["window.move"] = function(t, form)
    local w = resolve(t.window)
    if not w then return end
    if form == "x" then
        if w.fullscreen ~= 0 then problem("window.move on a fullscreen or maximized window is refused") return REFUSED end
        local x, y = tonumber(t.x), tonumber(t.y)
        if t.relative then x, y = w.at.x + x, w.at.y + y end
        w.at = { x = x, y = y }
    elseif form == "workspace" then
        local ws, old = workspaceArg(t.workspace), w.workspace
        if ws == old then return end
        w.workspace = ws
        -- To another display: at the same distance from its corner, whatever its size.
        w.at = { x = w.at.x - old.monitor.x + ws.monitor.x, y = w.at.y - old.monitor.y + ws.monitor.y }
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
        emit("window.move_to_workspace", handle.window(w), handle.workspace(ws))
    else
        problem("hl_mock.lua does not model window.move by " .. form)
    end
end

D["window.resize"] = function(t, form)
    if form ~= "x" then return end -- a mouse resize
    local w = resolve(t.window)
    if not w then return end
    if w.fullscreen ~= 0 then problem("window.resize on a fullscreen or maximized window is refused") return REFUSED end
    local x, y = tonumber(t.x), tonumber(t.y)
    if t.relative then x, y = w.size.x + x, w.size.y + y end
    if x < 1 or y < 1 then problem("window.resize: Hyprland refuses a size below 1 (\"Invalid size\")") return REFUSED end
    if w.min_size then x, y = math.max(x, w.min_size.x), math.max(y, w.min_size.y) end -- the app insists
    w.size = { x = x, y = y }
end

D["window.float"] = function(t)
    local w = resolve(type(t) == "table" and t.window or nil)
    if w then w.floating = toggled(t, w.floating) end
end

D["window.pin"] = function(t)
    local w = resolve(type(t) == "table" and t.window or nil)
    if not w then return end
    if not w.floating or w.fullscreen ~= 0 then
        problem("window.pin: Hyprland only pins a floating window that is not fullscreen")
        return REFUSED
    end
    w.pinned = toggled(t, w.pinned)
end

D["window.fullscreen"] = function(t)
    t = t or {}
    local w = resolve(t.window)
    if not w then return end
    local before, mode = w.fullscreen, (t.mode == "maximized" or t.mode == "1") and 1 or 2
    local off = t.action == "unset" or t.action ~= "set" and before == mode
    w.fullscreen = off and 0 or mode
    w.fullscreen_client = w.fullscreen
    if before ~= w.fullscreen then emit("window.fullscreen", handle.window(w)) end
end
D["window.fullscreen_state"] = function(t)
    local w = resolve(t.window)
    if not w then return end
    local before = w.fullscreen
    w.fullscreen, w.fullscreen_client = int(tonumber(t.internal)), int(tonumber(t.client))
    if before ~= w.fullscreen then emit("window.fullscreen", handle.window(w)) end
end

D["window.tag"] = function(t)
    local w = resolve(t.window)
    if not w then return end
    local op, tag = tostring(t.tag):match("^([+-]?)(.+)$")
    local had = false
    for i = #w.tags, 1, -1 do
        if w.tags[i] == tag then table.remove(w.tags, i); had = true end
    end
    if op == "+" or (op == "" and not had) then table.insert(w.tags, tag) end
end

D["window.close"] = function(t)
    local w = resolve(type(t) == "table" and t.window or nil)
    if w then M.close(w) end
end

D["window.alter_zorder"] = function(t)
    local w = resolve(t.window)
    if w then raise(w) end
end

D["focus"] = function(t, form)
    if form == "workspace" then
        activate(workspaceArg(t.workspace))
    elseif form == "window" then
        if t.window == nil then return end
        local w = resolve(t.window)
        if not w then return end
        activate(w.workspace)
        focus(w)
    else
        problem("hl_mock.lua does not model focus by " .. form)
    end
end

D["workspace.toggle_special"] = function(name)
    local ws = unwrap(M.workspace("special:" .. tostring(name or "")))
    local mon = state.focusedMonitor
    mon.active_special_workspace = (mon.active_special_workspace ~= ws) and ws or nil
end

D["reload_config"] = function() -- the config itself is not run again here
    state.reloads = state.reloads + 1
    state.monitor_rules = {}
    applyMonitorRules()
end

D["global"] = function(name) state.globals[#state.globals + 1] = name end
D["exec_cmd"] = function(cmd) state.commands[#state.commands + 1] = cmd end

-- CResolver::resolveKeycode: a number above 9, code:N, mouse:N, or a key name. (Whether the
-- keyboard layout has that key is decided on the laptop; here only the name is checked.)
local function keyResolves(key)
    key = tostring(key)
    if key:match("^%-?%d+$") and tonumber(key) > 9 then return true end   -- "0".."9" are key names
    if key:match("^code:%d+$") then return true end
    if key:match("^mouse:%d+$") then return tonumber(key:sub(7)) >= 272 end
    return KEYSYMS[key:lower()] == true
end

-- Recorded as "MODS+key -> where": a window selector, or "keyboard" (whatever has the keyboard)
-- when no window is named.
D["send_shortcut"] = function(t)
    if not keyResolves(t.key) then
        problem("send_shortcut: \"" .. tostring(t.key) .. "\" is not a key Hyprland can look up (\"key not found\")")
        return REFUSED
    end
    local where = t.window
    if RAW[where] then where = "address:" .. RAW[where].address end
    state.shortcuts[#state.shortcuts + 1] = tostring(t.mods) .. "+" .. tostring(t.key) .. " -> " .. (where or "keyboard")
end

D["submap"] = function(name) state.submap = name == "reset" and "" or name end

-- Known to Hyprland, nothing to do here.
D["send_key_state"] = function(t)
    if not keyResolves(t.key) then problem("send_key_state: \"" .. tostring(t.key) .. "\" is not a key Hyprland can look up") return REFUSED end
    state.shortcuts[#state.shortcuts + 1] = tostring(t.mods) .. "+" .. tostring(t.key) .. " " .. tostring(t.state)
        .. (t.window and " -> window" or "")
end

for _, name in ipairs({ "dpms", "exec_raw", "exit", "pass", "layout",
    "event", "force_renderer_reload", "force_idle", "no_op", "release_input_capture",
    "window.pseudo", "window.center", "window.clear_tags", "window.toggle_swallow", "window.bring_to_top",
    "window.set_prop", "window.deny_from_group", "window.drag", "window.kill", "window.signal" }) do
    D[name] = D[name] or function() end
end
for name in pairs(D) do assert(API.dispatchers[name], "dispatcher " .. name .. " is not in hypr-api.json") end

local DISPATCHER = { __name = "HL.Dispatcher" }
DISPATCHER.__index = DISPATCHER
function DISPATCHER.__call() problem("a HL.Dispatcher is not callable: pass it to hl.dispatch() or hl.bind()") end
function DISPATCHER:__tostring() return "HL.Dispatcher(" .. self.name .. ")" end
local FACTORY = setmetatable({}, { __mode = "k" }) -- the factory itself, to catch missing parentheses

-- How the C side reads one table field: nil when it treats the field as not given.
local function present(kind, v)
    if v == nil then return false end
    if kind == "number" then return isNumber(v) end
    if kind == "string" then return isString(v) end
    if kind == "window" or kind == "workspace" or kind == "monitor" then return RAW[v] ~= nil or isString(v) end
    return true -- boolean and toggle: lua_toboolean / anything
end

local function anyPresent(kinds, v)
    if type(kinds) ~= "table" then return present(kinds, v) end
    for _, kind in ipairs(kinds) do
        if present(kind, v) then return true end
    end
    return false
end

-- Build what hl.dsp.<name>(...) returns, or nil (with a problem) where Hyprland reports an
-- error and returns nothing.
local function makeDispatcher(name, spec, ...)
    local n, args = select("#", ...), { ... }
    local where = "hl.dsp." .. name
    if n > spec.max_args then
        problem(where .. " takes " .. spec.max_args .. " argument(s), got " .. n .. ": Hyprland returns nil")
        return nil
    end
    local t, form = args[1], nil
    if spec.positional then
        for i, kind in ipairs(spec.positional) do
            local optional = kind:sub(-1) == "?"
            local v = args[i]
            kind = kind:gsub("%?$", "")
            if v == nil then
                if not optional then problem(where .. ": argument " .. i .. " must be a " .. kind) return nil end
            elseif (kind == "string" and not isString(v)) or (kind == "number" and not isNumber(v)) then
                problem(where .. ": argument " .. i .. " must be a " .. kind .. ", got " .. type(v))
                return nil
            end
        end
    elseif type(t) == "table" then
        local fields = spec.fields or {}
        local ignored = set(spec.ignored_fields or {})
        for k, v in pairs(t) do
            local kind = fields[k]
            if not kind then
                if not ignored[k] then
                    problem(where .. " does not read '" .. tostring(k) .. "': the field is ignored")
                end
            elseif not anyPresent(kind, v) then
                problem(where .. ": '" .. k .. "' must be a " .. (type(kind) == "table" and table.concat(kind, " or ") or kind)
                    .. ", got " .. type(v) .. ": Hyprland reads it as not given")
            elseif kind == "boolean" and type(v) ~= "boolean" then
                problem(where .. ": '" .. k .. "' is read with lua_toboolean, so " .. tostring(v) .. " (a " .. type(v) .. ") counts as true")
            elseif kind == "toggle" and not TOGGLE_ACTIONS[tostring(v)] then
                problem(where .. ": action \"" .. tostring(v) .. "\" is not known to Hyprland, which toggles instead")
            end
        end
        for _, k in ipairs(spec.required or {}) do
            if not anyPresent(fields[k], t[k]) then
                problem(where .. ": '" .. k .. "' is required")
                return nil
            end
        end
        for k, allowed in pairs(spec.enums or {}) do
            if present("string", t[k]) and not set(allowed)[tostring(t[k])] then
                problem(where .. ": invalid " .. k .. " \"" .. tostring(t[k]) .. "\"")
                return nil
            end
        end
        for k, allowed in pairs(spec.runtime_enums or {}) do
            if present("string", t[k]) and not set(allowed)[tostring(t[k])] then
                problem(where .. ": " .. k .. " \"" .. tostring(t[k]) .. "\" is refused when the dispatcher runs")
            end
        end
        if spec.forms then
            local chosen
            for _, f in ipairs(spec.forms) do
                local ok = true
                for _, k in ipairs(f.needs) do
                    if not anyPresent(fields[k], t[k]) or (f.needs_true and not t[k]) then ok = false end
                end
                if ok then chosen = f; break end
            end
            if not chosen then
                problem(where .. ": unrecognized arguments (a field Hyprland needs is missing or nil)")
                return nil
            end
            form = chosen.needs[1]
            local used = set(chosen.needs)
            for _, k in ipairs(chosen.also or {}) do used[k] = true end
            if spec.takes_window and not chosen.no_window then used.window = true end
            for k in pairs(t) do
                if fields[k] and not used[k] then
                    problem(where .. ": '" .. k .. "' is ignored, because '" .. table.concat(chosen.needs, "' + '") .. "' is given")
                end
            end
        end
    elseif t == nil then
        if spec.table_required and not spec.nil_ok then
            problem(where .. ": expected a table")
            return nil
        end
        form = "mouse"
    else
        if spec.table_required then
            problem(where .. ": expected a table, got " .. type(t))
            return nil
        end
        problem(where .. ": the " .. type(t) .. " argument is not a table and is ignored")
    end
    local action = D[name]
    return setmetatable({ name = name, run = function()
        if not action then
            problem("hl_mock.lua does not model " .. where .. " yet")
            return { ok = true }
        end
        if spec.positional then return action(table.unpack(args, 1, n)) or { ok = true } end
        return action(type(t) == "table" and t or {}, form) or { ok = true }
    end }, DISPATCHER)
end

-- hl.dsp: a name Hyprland does not have is nil there, so calling it is a Lua error.
local function dispatcherTable(prefix)
    local known = {}
    for name in pairs(API.dispatchers) do
        if prefix == "" and not name:find(".", 1, true) then
            known[name] = "leaf"
        elseif prefix == "" then
            known[name:match("^[^.]+")] = "group"
        elseif name:sub(1, #prefix) == prefix then
            known[name:sub(#prefix + 1)] = "leaf"
        end
    end
    local cache = {}
    return setmetatable({}, { __index = function(_, k)
        if cache[k] then return cache[k] end
        if known[k] == "group" then
            cache[k] = dispatcherTable(k .. ".")
        elseif known[k] == "leaf" then
            local name = prefix .. k
            cache[k] = function(...) return makeDispatcher(name, API.dispatchers[name], ...) end
            FACTORY[cache[k]] = name
        else
            problem("unknown dispatcher hl.dsp." .. prefix .. tostring(k) .. ": calling it is a Lua error")
        end
        return cache[k]
    end })
end

-- Run what a bind, hl.dispatch() or a gesture was given.
local function runAction(what, d)
    if type(d) == "function" then
        if FACTORY[d] then
            problem(what .. ": got hl.dsp." .. FACTORY[d] .. " itself, missing parentheses?")
            return nil
        end
        call(d, what)
        return { ok = true }
    end
    if getmetatable(d) == DISPATCHER then return d.run() end
    problem(what .. ": expected a dispatcher or a function, got " .. type(d))
    return nil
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

-- parseKeyString + CBind::make: why Hyprland would refuse this key string, or nil.
local function bindKeyError(key)
    local parts = {}
    for part in (key .. "+"):gmatch("([^+]*)%+") do
        local p = part:gsub("^%s+", ""):gsub("%s+$", "")
        if p == "" then return "Empty key in key list" end
        for _, seen in ipairs(parts) do
            if seen:lower() == p:lower() then return "Repeated key in the key string" end
        end
        parts[#parts + 1] = p
    end
    local finishedMods, external, ordinary, sided = false, 0, 0, 0
    for _, p in ipairs(parts) do
        if MODIFIERS[p:upper()] then
            if finishedMods then return "Modifiers cannot appear after keys" end
            if p:upper():match("_[LR]$") then sided = sided + 1 end
        else
            finishedMods = true
            if p == "catchall" or p:match("^mouse:") or p:match("^switch:") or p == "mouse_down" or p == "mouse_up"
                or p == "mouse_left" or p == "mouse_right" then
                external = external + 1
            elseif p:match("^code:") then
                if not p:match("^code:%d+$") then return "Unknown key: " .. p end
                ordinary = ordinary + 1
            elseif KEYSYMS[p:lower()] then
                ordinary = ordinary + 1
            else
                return "Unknown key: " .. p
            end
        end
    end
    if external + ordinary + sided == 0 then return "A bind requires a trigger" end
    if external > 1 or (external > 0 and ordinary > 0) then return "External events cannot be combined with other keys" end
    return nil
end

-- addGesture(): the axis a direction belongs to, and the names Hyprland accepts for it.
local GESTURE_DIR = {
    swipe = "swipe", left = "left", l = "left", right = "right", r = "right", up = "up", u = "up", top = "up", t = "up",
    down = "down", d = "down", bottom = "down", b = "down", horizontal = "horizontal", horiz = "horizontal",
    vertical = "vertical", vert = "vertical", pinch = "pinch", pinchin = "pinchin", zoomin = "pinchin",
    pinchout = "pinchout", zoomout = "pinchout",
}
local GESTURE_AXIS = { up = "vertical", down = "vertical", vertical = "vertical", left = "horizontal", right = "horizontal",
    horizontal = "horizontal", swipe = "swipe", pinch = "pinch", pinchin = "pinch", pinchout = "pinch" }
for _, name in ipairs(API.gesture.directions) do assert(GESTURE_DIR[name], "gesture direction " .. name) end

local function checkFields(what, t, specs, skip)
    for k, v in pairs(t) do
        if not (skip and skip[k]) then
            local spec = specs[k]
            if type(k) ~= "string" or not spec then
                problem(what .. ": unknown field '" .. tostring(k) .. "'")
            else
                local err = valueError(spec, v)
                if err then problem(what .. ": field '" .. k .. "': " .. err) end
            end
        end
    end
end

local function ruleHandle()
    local rule = { enabled = true }
    function rule:set_enabled(v) self.enabled = v end
    function rule:is_enabled() return self.enabled end
    return rule
end

-- `reload`: Lua starts anew, windows and displays stay.
function M.reset(reload)
    state = reload and state or { windows = {}, focus = {}, monitors = {}, workspaces = {}, layers = {}, cursor = { x = 0, y = 0 },
        globals = {}, commands = {}, shortcuts = {}, nextAddr = 0x1000, config = {}, plugin_config = {},
        plugin_effects = {}, env = {}, dispatched = {},
        monitor_rules = {}, disabled = {}, workspace_rules = {}, reloads = 0, frame = false, submap = "" }
    binds, handlers, timers, gestures, problems, down, running, curves = {}, {}, {}, {}, {}, {}, {}, {}
    -- The tests read and set the state through this; `active` comes back as a window object.
    M.state = setmetatable({}, {
        __index = function(_, k)
            if k == "active" then return handle.window(state.active) end
            return state[k]
        end,
        __newindex = function(_, k, v) state[k] = v end,
    })
    M.problems, M.binds, M.gestures = problems, binds, gestures

    local hl = { dsp = dispatcherTable(""), plugin = {}, notification = {}, layout = {} }

    function hl.plugin.load(path)
        if not isString(path) or tostring(path) == "" then problem("hl.plugin.load: path must be a non-empty string") end
    end

    function hl.config(t)
        if type(t) ~= "table" then problem("hl.config: argument must be a table") return end
        local function walk(prefix, tbl)
            for k, v in pairs(tbl) do
                if type(k) == "string" then
                    local full = prefix == "" and k or (prefix .. "." .. k)
                    local spec = API.config[full] or state.plugin_config[full]
                    if not spec and type(v) == "table" then
                        walk(full, v)
                    elseif not spec then
                        problem("hl.config: unknown config key '" .. full .. "'")
                    else
                        local err = spec ~= true and valueError(spec, v)
                        if err then
                            problem("hl.config: error setting '" .. full .. "': " .. err)
                        else
                            state.config[full] = v
                            state.frame = true
                        end
                    end
                end
            end
        end
        walk("", t)
    end

    -- Unknown key: nil and a message, without a config error. The mock has no defaults.
    function hl.get_config(key)
        if not isString(key) then problem("hl.get_config: bad type for arg 1") return nil end
        key = tostring(key)
        if not (API.config[key] or state.plugin_config[key]) then key = key:gsub(":", ".") end
        if not (API.config[key] or state.plugin_config[key]) then return nil, "unknown config key '" .. key .. "'" end
        if state.config[key] == nil then problem("hl_mock.lua does not know the default of " .. key) end
        return state.config[key]
    end

    function hl.device(t)
        if type(t) ~= "table" then problem("hl.device: argument must be a table") return end
        if not isString(t.name) then problem("hl.device: 'name' field is required and must be a string") return end
        checkFields("hl.device", t, API.device_fields, { name = true })
    end

    function hl.monitor(t)
        if type(t) ~= "table" then problem("hl.monitor: argument must be a table") return end
        if not isString(t.output) then problem("hl.monitor: 'output' field is required and must be a string") return end
        checkFields("hl.monitor", t, API.monitor_fields, { output = true })
        local rule = state.monitor_rules[t.output] or {} -- merged into an earlier rule of that name
        for k, v in pairs(t) do rule[k] = v end
        state.monitor_rules[t.output] = rule
    end

    local MATCH = set(API.rule_match_props)
    local function rule(what, effects, plugin)
        return function(t)
            if type(t) ~= "table" then problem(what .. ": argument must be a table") return end
            if type(t.match) == "table" then
                for k, v in pairs(t.match) do
                    if type(k) == "string" then
                        if type(v) ~= "boolean" and not isString(v) then
                            problem(what .. ": match value for '" .. k .. "' must be string, bool, or number")
                        elseif not MATCH[k] then
                            problem(what .. ": unknown match property '" .. k .. "'")
                        end
                    end
                end
            end
            local skip = { name = true, enabled = true, match = true }
            for k in pairs(plugin) do skip[k] = true end
            checkFields(what, t, effects, skip)
            return ruleHandle()
        end
    end
    hl.window_rule = rule("hl.window_rule", API.window_rule_effects, state.plugin_effects)
    hl.layer_rule = rule("hl.layer_rule", API.layer_rule_effects, {})

    function hl.workspace_rule(t)
        if type(t) ~= "table" then problem("hl.workspace_rule: argument must be a table") return end
        if not isString(t.workspace) then problem("hl.workspace_rule: 'workspace' field is required and must be a string") return end
        if t.layout_opts ~= nil and type(t.layout_opts) ~= "table" then problem("hl.workspace_rule: field 'layout_opts' must be a table") end
        checkFields("hl.workspace_rule", t, API.workspace_rule_fields, { workspace = true, enabled = true, layout_opts = true })
        state.workspace_rules[#state.workspace_rules + 1] = t
        return ruleHandle()
    end

    function hl.env(name, value, dbus)
        if not isString(name) or tostring(name) == "" then problem("hl.env: name must be a non-empty string") return end
        if not isString(value) then problem("hl.env: second argument (value) must be a string, got " .. type(value)) return end
        if dbus ~= nil and type(dbus) ~= "boolean" then problem("hl.env: third argument (dbus) must be a boolean") return end
        state.env[tostring(name)] = tostring(value)
    end

    function hl.permission() end
    function hl.clear_crashed_lockscreen() end
    function hl.exec_scheduled_prop_refresh_immediately() end
    function hl.version() return API.hyprland_version end
    function hl.get_loaded_plugins() return {} end
    function hl.get_current_submap() return state.submap end
    function hl.define_submap(name, reset, fn)
        if fn == nil then fn = reset end
        if not isString(name) or tostring(name) == "" then problem("hl.define_submap: name must be a non-empty string") return end
        if type(fn) ~= "function" then problem("hl.define_submap: the last argument must be a function") return end
        local before = defining
        defining = name
        fn()
        defining = before
    end

    function hl.curve(name, t)
        if not isString(name) then problem("hl.curve: first argument (name) must be a string") return end
        if type(t) ~= "table" then problem("hl.curve: second argument must be a table") return end
        if t.type == "bezier" then
            local p = t.points
            if type(p) ~= "table" or #p ~= 2 then problem("hl.curve(\"" .. name .. "\"): \"points\" must contain exactly 2 points") return end
            for i = 1, 2 do
                if type(p[i]) ~= "table" or #p[i] ~= 2 or not isNumber(p[i][1]) or not isNumber(p[i][2]) then
                    problem("hl.curve(\"" .. name .. "\"): point " .. i .. " must be a table of 2 numbers")
                    return
                end
            end
        elseif t.type ~= "spring" then
            problem("hl.curve(\"" .. name .. "\"): unknown curve type \"" .. tostring(t.type) .. "\"")
            return
        end
        curves[t.type .. ":" .. name] = true
    end

    local LEAVES = set(API.animation_leaves)
    function hl.animation(t)
        if type(t) ~= "table" then problem("hl.animation: expected a table") return end
        if not isString(t.leaf) or not LEAVES[tostring(t.leaf)] then
            problem("hl.animation: no such animation leaf \"" .. tostring(t.leaf) .. "\"")
            return
        end
        local what = "hl.animation(\"" .. t.leaf .. "\")"
        local err = t.enabled ~= nil and valueError({ type = "bool" }, t.enabled)
        if err then problem(what .. ": " .. err) return end
        if t.enabled == false or t.enabled == 0 then return end
        if not isNumber(t.speed) or tonumber(t.speed) <= 0 or tonumber(t.speed) > 100 then
            problem(what .. ": speed must be greater than 0 and at most 100")
            return
        end
        if t.bezier ~= nil then
            if not (curves["bezier:" .. tostring(t.bezier)] or t.bezier == "default" or t.bezier == "linear") then
                problem(what .. ": no such bezier \"" .. tostring(t.bezier) .. "\"")
            end
        elseif t.spring ~= nil then
            if not curves["spring:" .. tostring(t.spring)] then problem(what .. ": no such spring \"" .. tostring(t.spring) .. "\"") end
        else
            problem(what .. ": bezier or spring is required")
        end
        if t.style ~= nil and not isString(t.style) then problem(what .. ": field \"style\" must be a string") end
    end

    local GESTURE_FIELDS = set(API.gesture.fields)
    local GESTURE_ACTIONS = set(API.gesture.actions)
    function hl.gesture(g)
        if type(g) ~= "table" then problem("hl.gesture: expected a table") return end
        for k in pairs(g) do
            if not GESTURE_FIELDS[k] then problem("hl.gesture does not read '" .. tostring(k) .. "'") end
        end
        local err = valueError({ type = "int", min = 2, max = 9 }, g.fingers)
        if g.fingers == nil or err then problem("hl.gesture: fingers: " .. tostring(err or "is required")) return end
        local dir = isString(g.direction) and GESTURE_DIR[tostring(g.direction):lower()]
        if not dir then problem("hl.gesture: invalid direction \"" .. tostring(g.direction) .. "\"") return end
        local action = g.action
        if type(action) == "table" then
            if not (action.start or action.update or action["end"] or action.finish) then
                problem("hl.gesture: action callback table must define at least one of start, update, end, or finish")
                return
            end
        elseif type(action) ~= "function" and not (isString(action) and GESTURE_ACTIONS[tostring(action)]) then
            problem("hl.gesture: unknown action \"" .. tostring(action) .. "\"")
            return
        end
        if g.mods ~= nil and not isString(g.mods) then problem("hl.gesture: field \"mods\" must be a string") return end
        if g.scale ~= nil then
            err = valueError({ type = "float", min = -10, max = 10 }, g.scale)
            if err or math.abs(tonumber(g.scale)) < 0.1 then problem("hl.gesture: field \"scale\": must be between 0.1 and 10 either side of zero") return end
        end
        local mask, axis = modMask(g.mods), GESTURE_AXIS[dir]
        for _, other in pairs(gestures) do
            if other.fingers == g.fingers and other.mask == mask and (other.dir == axis or other.dir == dir
                or ((axis == "vertical" or axis == "horizontal") and other.dir == "swipe")) then
                problem("hl.gesture: " .. g.fingers .. " fingers " .. dir .. " will be overshadowed by the previous " .. other.dir .. " gesture")
                return
            end
        end
        gestures[table.concat({ g.fingers, g.direction, g.mods or "" }, "/")] = { fingers = g.fingers, dir = dir, mask = mask, action = action }
    end

    function hl.on(name, fn)
        if not API.events[name] then problem("hl.on: unknown event \"" .. tostring(name) .. "\"") return nil end
        if type(fn) ~= "function" then problem("hl.on(\"" .. name .. "\"): the handler must be a function, got " .. type(fn)) return nil end
        local sub = { fn = fn, active = true }
        handlers[name] = handlers[name] or {}
        table.insert(handlers[name], sub)
        return { remove = function() sub.active = false end, is_active = function() return sub.active end }
    end

    local BIND_OPTIONS = {}
    for kind, names in pairs(API.bind_options) do
        for _, name in ipairs(names) do BIND_OPTIONS[name] = kind end
    end
    function hl.bind(key, fn, opts)
        if not isString(key) then problem("hl.bind: bad argument 1: expected string, got " .. type(key)) return nil end
        local err = bindKeyError(tostring(key))
        if err then problem("hl.bind(\"" .. key .. "\"): " .. err) return nil end
        if type(fn) == "function" and FACTORY[fn] then
            problem("hl.bind(\"" .. key .. "\"): got hl.dsp." .. FACTORY[fn] .. " itself, missing parentheses?")
            return nil
        elseif type(fn) ~= "function" and getmetatable(fn) ~= DISPATCHER then
            problem("hl.bind(\"" .. key .. "\"): expected a dispatcher or a function, got " .. type(fn))
            return nil
        end
        if opts ~= nil and type(opts) ~= "table" then problem("hl.bind(\"" .. key .. "\"): options must be a table") end
        opts = type(opts) == "table" and opts or {}
        for k, v in pairs(opts) do
            local kind = BIND_OPTIONS[k]
            if not kind then
                problem("hl.bind(\"" .. key .. "\") does not read the option '" .. tostring(k) .. "'")
            elseif kind == "boolean" and type(v) ~= "boolean" then
                problem("hl.bind(\"" .. key .. "\"): option '" .. k .. "' is read with lua_toboolean, so " .. tostring(v) .. " counts as true")
            elseif kind == "string" and not isString(v) then
                problem("hl.bind(\"" .. key .. "\"): opts." .. k .. " must be a string")
            end
        end
        local release = opts.release or opts.click
        if opts.click and opts.drag then problem("hl.bind(\"" .. key .. "\"): click and drag are exclusive") return nil end
        if (opts.long_press or release) and opts.repeating then
            problem("hl.bind(\"" .. key .. "\"): long_press / release is incompatible with repeat")
            return nil
        end
        if opts.mouse and (opts.repeating or release or opts.locked) then problem("hl.bind(\"" .. key .. "\"): mouse is exclusive") return nil end
        if tostring(key) == "catchall" and not defining then problem("hl.bind: catchall keybinds are only allowed in submaps") return nil end
        local bind = { key = key, id = normalize(key), displayKey = displayKey(key), fn = fn, opts = opts, enabled = true, submap = defining or "" }
        function bind.set_enabled(b, v)
            if type(v) ~= "boolean" then error("bad argument #2 to 'set_enabled' (boolean expected, got " .. type(v) .. ")", 2) end
            b.enabled = v
        end
        function bind.is_enabled(b) return b.enabled end
        binds[#binds + 1] = bind
        return bind
    end

    function hl.unbind(key)
        if not isString(key) then problem("hl.unbind: expected a key string, got " .. type(key)) return end
        local id = displayKey(tostring(key))
        for i = #binds, 1, -1 do
            if id == "all" or binds[i].displayKey == id then table.remove(binds, i) end
        end
    end

    function hl.dispatch(d) return runAction("hl.dispatch", d) end

    function hl.exec_cmd(cmd, rules)
        if not isString(cmd) then problem("hl.exec_cmd: bad argument 1: expected string, got " .. type(cmd)) return end
        if rules ~= nil and type(rules) ~= "table" then problem("hl.exec_cmd: the rules must be a table") end
        state.commands[#state.commands + 1] = cmd
    end

    function hl.timer(fn, opts)
        if type(fn) ~= "function" then problem("hl.timer: the first argument must be a function") return nil end
        if type(opts) ~= "table" then problem("hl.timer: the second argument must be a table { timeout, type }") return nil end
        for k in pairs(opts) do
            if k ~= "timeout" and k ~= "type" then problem("hl.timer does not read the option '" .. tostring(k) .. "'") end
        end
        if not isNumber(opts.timeout) then problem("hl.timer: opts.timeout must be a number (ms)") return nil end
        if int(tonumber(opts.timeout)) <= 0 then problem("hl.timer: opts.timeout must be > 0 (whole milliseconds)") return nil end
        if opts.type ~= "repeat" and opts.type ~= "oneshot" then problem("hl.timer: opts.type must be \"repeat\" or \"oneshot\"") return nil end
        local t = { fn = fn, timeout = int(tonumber(opts.timeout)), type = opts.type, enabled = true, elapsed = 0 }
        local function self(h, method)
            if h ~= t.handle then error("calling '" .. method .. "' on bad self (use timer:" .. method .. "())", 3) end
        end
        t.handle = {}
        function t.handle.set_enabled(h, v)
            self(h, "set_enabled")
            if type(v) ~= "boolean" then error("bad argument #2 to 'set_enabled' (boolean expected, got " .. type(v) .. ")", 2) end
            if t.dead then
                if v then problem("timer:set_enabled(true) on a one-shot timer that already fired does nothing: create a new timer") end
                return
            end
            if v and not t.enabled then t.elapsed = 0 end
            t.enabled = v
        end
        function t.handle.is_enabled(h)
            self(h, "is_enabled")
            if t.dead then return nil end
            return t.enabled
        end
        function t.handle.set_timeout(h, v)
            self(h, "set_timeout")
            if not isNumber(v) or tonumber(v) < 1 then error("bad argument #2 to 'set_timeout' (a number of at least 1 expected)", 2) end
            t.timeout, t.elapsed = int(tonumber(v)), 0
        end
        timers[#timers + 1] = t
        return t.handle
    end

    function hl.is_key_down(key)
        if type(key) == "number" then
            if key < 9 then error("invalid keycode") end
            return down[key] == true
        end
        if not isString(key) or not KEYSYMS[tostring(key):lower()] then
            problem("hl.is_key_down: unknown key name \"" .. tostring(key) .. "\": Hyprland returns nothing")
            return nil
        end
        return down[key] == true
    end

    local WINDOW_FILTERS = set({ "monitor", "workspace", "floating", "mapped", "class", "title", "tag" })
    function hl.get_windows(filters)
        local out = {}
        if filters ~= nil and type(filters) ~= "table" then problem("hl.get_windows: the filters must be a table") filters = nil end
        for k in pairs(filters or {}) do
            if not WINDOW_FILTERS[k] then
                problem("hl.get_windows does not read the filter '" .. tostring(k) .. "'")
            elseif k ~= "floating" and k ~= "class" and k ~= "workspace" then
                problem("hl_mock.lua does not model the hl.get_windows filter '" .. k .. "' yet")
            end
        end
        for _, w in ipairs(state.windows) do
            local keep = true
            if filters then
                if filters.floating ~= nil and w.floating ~= filters.floating then keep = false end
                if filters.class ~= nil and w.class ~= filters.class then keep = false end
                if filters.workspace ~= nil and w.workspace ~= workspaceArg(filters.workspace) then keep = false end
            end
            if keep then out[#out + 1] = handle.window(w) end
        end
        return out
    end
    function hl.get_window(sel)
        if sel == nil then problem("hl.get_window: a selector is required") return nil end
        return handle.window(resolve(sel) or nil)
    end
    function hl.get_workspace_windows(ws)
        if ws == nil then problem("hl.get_workspace_windows: a workspace is required") return {} end
        return handles("window", windowsOn(workspaceArg(ws)))
    end
    function hl.get_active_window() return handle.window(state.active) end
    function hl.get_monitors(o) local l = copy(state.monitors)
        if o and o.all then for _, m in ipairs(state.disabled) do l[#l + 1] = m end end
        return handles("monitor", l) end
    function hl.get_active_monitor() return handle.monitor(state.focusedMonitor) end
    local function monitorAt(x, y)
        for _, m in ipairs(state.monitors) do
            local w, h = m.width / m.scale, m.height / m.scale
            if m.transform % 2 == 1 then w, h = h, w end
            if x >= m.x and x < m.x + w and y >= m.y and y < m.y + h then return m end
        end
    end
    function hl.get_monitor_at(x, y)
        if type(x) == "table" then x, y = x.x, x.y end
        if not isNumber(x) or not isNumber(y) then problem("hl.get_monitor_at: expected x and y, or { x, y }") return nil end
        return handle.monitor(monitorAt(tonumber(x), tonumber(y)))
    end
    function hl.get_monitor_at_cursor() return handle.monitor(monitorAt(state.cursor.x, state.cursor.y)) end
    local function monitorArg(mon) return mon ~= nil and unwrap(mon) or state.focusedMonitor end
    function hl.get_active_workspace(mon)
        local m = monitorArg(mon)
        return m and handle.workspace(m.active_workspace)
    end
    function hl.get_active_special_workspace(mon)
        local m = monitorArg(mon)
        return m and handle.workspace(m.active_special_workspace)
    end
    function hl.get_workspaces()
        local out = {}
        for _, ws in pairs(state.workspaces) do out[#out + 1] = handle.workspace(ws) end
        return out
    end
    function hl.get_layers(filter)
        local out = {}
        for _, l in ipairs(state.layers) do
            if not (type(filter) == "table" and filter.namespace and filter.namespace ~= l.namespace) then
                out[#out + 1] = handle.layer(l)
            end
        end
        return out
    end
    function hl.get_cursor_pos() return { x = state.cursor.x, y = state.cursor.y } end
    function hl.get_last_window() return handle.window(state.focus[2]) end

    -- Everything Hyprland has must exist here too; what is not written above says so when called.
    for _, name in ipairs(API.functions) do
        local ns, leaf = name:match("^(%w+)%.(.+)$")
        local tbl = ns and hl[ns] or hl
        leaf = leaf or name
        if tbl[leaf] == nil then
            tbl[leaf] = function() problem("hl_mock.lua does not model hl." .. name .. " yet") end
        end
    end
    local known = set(API.functions)
    for name, v in pairs(hl) do
        if type(v) == "function" then assert(known[name], "hl." .. name .. " is not in hypr-api.json") end
    end

    _G.hl = setmetatable(hl, { __index = function(_, k)
        if type(k) == "string" and k:sub(1, 1) ~= "_" then problem("unknown function hl." .. k) end
    end })
end

-- --- driving it ------------------------------------------------------------------------------

function M.emit(name, ...)
    assert(select("#", ...) == API.events[name] or name == "window.active", name .. " carries " .. tostring(API.events[name]) .. " arguments")
    return emit(name, ...)
end

-- Run every binding of a chord, like a key press. Returns whether the app gets it too: a binding
-- that is not non_consuming keeps the press from it, and then the release as well.
local kept = {}
function M.press(key, release)
    local id, n = normalize(key), 0
    if not release then kept[id] = nil end
    for _, b in ipairs({ table.unpack(binds) }) do
        if b.enabled and b.id == id and b.submap == state.submap and (b.opts.release or false) == (release or false) then
            n = n + 1
            if not release and not b.opts.non_consuming then kept[id] = true end
            runAction("bind " .. b.key, b.fn)
        end
    end
    assert(n > 0, "nothing is bound to " .. key)
    return not kept[id]
end

function M.key(code, pressed, sym)
    down[code] = pressed or nil
    if sym then down[sym] = pressed or nil end
    emit("input.keyboard.key", code, 0, pressed and 1 or 0)
end

-- A real key press: the event, then every binding of the key's name (what it types without
-- Shift on the layout under test, may be nil) and of its place ("code:N").
function M.type(mods, code, sym)
    M.key(code, true, sym)
    local ids = { [normalize(mods .. " + code:" .. code)] = true }
    if sym then ids[normalize(mods .. " + " .. sym)] = true end
    ids["catchall"] = state.submap ~= "" or nil
    for _, b in ipairs({ table.unpack(binds) }) do
        if b.enabled and ids[b.id] and b.submap == state.submap and not b.opts.release then runAction("bind " .. b.key, b.fn) end
    end
    M.key(code, false, sym)
end

-- A layer surface (a panel) maps and unmaps.
function M.open_layer(l)
    state.layers[#state.layers + 1] = l
    emit("layer.opened", handle.layer(l))
    return handle.layer(l)
end

function M.close_layer(l)
    l = unwrap(l)
    for i, other in ipairs(state.layers) do
        if other == l then table.remove(state.layers, i) break end
    end
    l.mapped = false
    emit("layer.closed", handle.layer(l))
end

function M.gesture(id)
    local g = assert(gestures[id], "no gesture " .. id)
    assert(type(g.action) == "function", "gesture " .. id .. " is not a Lua callback")
    call(g.action, "gesture " .. id)
end

local function nextFrame()
    local first = state.monitors[1]
    if state.frame and first and first.name ~= "FALLBACK" then applyMonitorRules() end -- no display, no frame
    state.frame = false
end

-- Let `ms` milliseconds pass. A one-shot timer is gone once it fired.
function M.advance(ms)
    nextFrame()
    for _ = 1, ms, 5 do
        for _, t in ipairs({ table.unpack(timers) }) do
            if t.enabled and not t.dead then
                t.elapsed = t.elapsed + 5
                if t.elapsed >= t.timeout then
                    t.elapsed = 0
                    if t.type == "oneshot" then t.dead, t.enabled = true, false end
                    call(t.fn, "timer")
                    nextFrame()
                end
            end
        end
        for i = #timers, 1, -1 do
            if timers[i].dead then table.remove(timers, i) end
        end
    end
end

return M
