#!/usr/bin/env python3
"""Record the part of Hyprland's Lua and hyprctl API that this repo is checked against.

    tools/hypr-api-extract.py HYPRLAND_SRC [KEYSYMS_H]            print the JSON
    tools/hypr-api-extract.py HYPRLAND_SRC [KEYSYMS_H] --write    rewrite tools/hypr-api.json
    tools/hypr-api-extract.py HYPRLAND_SRC [KEYSYMS_H] --check    fail if tools/hypr-api.json is out of date

HYPRLAND_SRC is a checkout of the Hyprland version the laptop runs:
    git clone --depth 1 --branch v0.57.2 https://github.com/hyprwm/Hyprland
KEYSYMS_H is libxkbcommon's include/xkbcommon/xkbcommon-keysyms.h (the key names hl.bind accepts,
/usr/include/xkbcommon/ on the laptop). Without it the names already in the JSON are kept.

The offline checks (tools/tests/hl_mock.lua, tools/check-hypr-api.py) read only the JSON, so
they need no Hyprland source. Run this again after a Hyprland upgrade and read the diff.

Names, argument counts, field names and types, value ranges and event arities are taken from
the C++ by pattern. What a pattern cannot see (which fields exclude each other, which strings a
field accepts) is written down in RULES below, each entry next to the function it was read from;
RULES may only name things the patterns found, so a renamed field fails here instead of silently.
"""
import json
import pathlib
import re
import sys

LUA = "src/config/lua"
DISPATCHERS = LUA + "/bindings/LuaBindingsDispatchers.cpp"

# Read from the hl* factory functions in LuaBindingsDispatchers.cpp.
#   forms:  tried in this order; the first whose `needs` are all present wins and reads only
#           `needs` + `also` (+ window when the dispatcher takes one); none matching is an error
#   needs_true: these must be true, not just present (`if (next && *next)`)
#   enums:  a string outside the list is an error ("invalid mode ...")
#   required: read with tableOpt* but checked afterwards
#   runtime_enums: accepted by the factory, refused when the dispatcher runs
DIRECTION = ["left", "l", "right", "r", "up", "u", "t", "down", "d", "b"]  # parseDirectionStr
RULES = {
    "window.move": {  # hlWindowMove
        "forms": [
            {"needs": ["direction"], "also": ["group_aware"]},
            {"needs": ["x", "y"], "also": ["relative"]},
            {"needs": ["workspace"], "also": ["follow"]},
            {"needs": ["monitor"], "also": ["follow"]},
            {"needs": ["into_group"]},
            {"needs": ["into_or_create_group"]},
            {"needs": ["out_of_group"]},
        ],
        "enums": {"direction": DIRECTION, "into_group": DIRECTION, "into_or_create_group": DIRECTION},
        # `exact` was the old name of the default (absolute) mode; this repo still passes it.
        "ignored_fields": ["exact"],
    },
    "window.resize": {  # hlWindowResize
        "forms": [
            {"needs": ["x", "y"], "also": ["relative"]},
            {"needs": ["keep_aspect_ratio"], "no_window": True},
        ],
        "ignored_fields": ["exact"],
    },
    "window.swap": {  # hlWindowSwap
        "forms": [
            {"needs": ["direction"]},
            {"needs": ["target"]},
            {"needs": ["with"]},
            {"needs": ["other"]},
            {"needs": ["next"], "needs_true": True},
            {"needs": ["prev"], "needs_true": True},
        ],
        "enums": {"direction": DIRECTION},
    },
    "focus": {  # hlFocus
        "forms": [
            {"needs": ["direction"]},
            {"needs": ["monitor"]},
            {"needs": ["workspace"], "also": ["on_current_monitor"]},
            {"needs": ["window"]},
            {"needs": ["urgent_or_last"], "needs_true": True},
            {"needs": ["last"], "needs_true": True},
        ],
        "enums": {"direction": DIRECTION},
    },
    "window.fullscreen": {  # hlWindowFullscreen
        "enums": {"mode": ["fullscreen", "0", "maximized", "1"], "action": ["toggle", "set", "unset"]},
    },
    "window.fullscreen_state": {  # hlWindowFullscreenState
        "required": ["internal", "client"],
        "enums": {"action": ["toggle", "set", "unset"]},
    },
    "send_key_state": {"enums": {"state": ["down", "up", "repeat"]}},  # hlSendKeyState
    "window.alter_zorder": {"runtime_enums": {"mode": ["top", "bottom"]}},  # Actions::alterZOrder
}

# Internal::parseToggleStr: anything else is read as "toggle" without an error.
TOGGLE = ["", "toggle", "enable", "on", "disable", "off"]

# hyprctl handles these itself, they never reach Hyprland (hyprctl/src/main.cpp).
HYPRCTL_CLIENT = ["instances", "hyprpaper", "hyprsunset"]

TYPE = {
    "Str": "string", "Num": "number", "Bool": "boolean", "WorkspaceSelector": "workspace",
    "MonitorSelector": "monitor", "WindowSelector": "window",
    "string": "string", "number": "number", "integer": "integer", "boolean": "boolean",
}
VALUE_TYPE = {
    "Bool": "bool", "Int": "int", "Float": "float", "String": "string", "Color": "color",
    "Gradient": "gradient", "CssGap": "css_gap", "Vec2": "vec2", "FontWeight": "font_weight",
    "ExpressionVec2": "expression_vec2",
}


def fail(msg):
    sys.exit("hypr-api-extract: " + msg)


def block(text, start):
    """The {...} block that opens at or after `start`."""
    i = text.index("{", start)
    depth, j = 0, i
    while True:
        c = text[j]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return text[i:j + 1]
        j += 1


def number(s):
    s = s.strip().rstrip("fF")
    if s.endswith("."):
        s += "0"
    try:
        v = float(s)
    except ValueError:
        return None
    return int(v) if v == int(v) and "." not in s and "e" not in s.lower() else v


def split_args(s):
    out, depth, cur = [], 0, ""
    for c in s:
        if c in "({":
            depth += 1
        elif c in ")}":
            depth -= 1
        if c == "," and depth == 0:
            out.append(cur.strip())
            cur = ""
        else:
            cur += c
    if cur.strip():
        out.append(cur.strip())
    return out


class Source:
    def __init__(self, root):
        self.root = pathlib.Path(root)
        if not (self.root / DISPATCHERS).is_file():
            fail("%s is not a Hyprland source tree with the Lua config" % root)

    def read(self, rel):
        return (self.root / rel).read_text()

    def version(self):
        return (self.root / "VERSION").read_text().strip()

    # hl.* functions and dispatchers, from the register*Bindings() functions.
    def registrations(self):
        found = []
        for path in sorted((self.root / LUA).rglob("*.cpp")):
            text = path.read_text()
            for m in re.finditer(r"void (?:[\w:]+::)?register\w+\(lua_State\* L[^)]*\)\s*\{", text):
                stack = [[]]
                for line in block(text, m.start()).splitlines():
                    if "lua_newtable(L)" in line:
                        stack.append([])
                    for r in re.finditer(r'set(?:Mgr|Dispatcher)?Fn\(L, (?:mgr, )?"(\w+)", (\w+)(?:, (\d+))?\)', line):
                        stack[-1].append((r[1], r[2], r[3]))
                    r = re.search(r'lua_setfield\(L, -2, "(\w+)"\)', line)
                    if r and len(stack) > 1:
                        inner = stack.pop()
                        stack[-1] += [(r[1] + "." + n, f, a) for n, f, a in inner]
                while len(stack) > 1:  # the table that becomes the global `hl`
                    inner = stack.pop()
                    stack[-1] += inner
                found += stack[0]
        return found

    def dispatcher(self, text, cfunc, max_args):
        m = re.search(r"static int\s+%s\(lua_State\* L\) \{" % cfunc, text)
        if not m:
            fail("dispatcher factory %s not found" % cfunc)
        body = block(text, m.start())
        fields, required = {}, []

        def add(name, kind):
            kinds = fields.setdefault(name, [])
            if kind not in kinds:
                kinds.append(kind)

        for r in re.finditer(r'Internal::tableOpt(\w+?)\(L, 1, "(\w+)"', body):
            add(r[2], TYPE[r[1]])
        for r in re.finditer(r'Internal::requireTableField(\w+?)\(L, 1, "(\w+)"', body):
            add(r[2], TYPE[r[1]])
            required.append(r[2])
        if "Internal::tableToggleAction(L, 1)" in body:
            add("action", "toggle")
        takes_window = "Internal::pushWindowUpval(L, 1)" in body
        if takes_window:
            add("window", "window")
        positional = []
        for r in re.finditer(r"Check::(\w+)\(L, (\d)\)", body):
            positional.append(TYPE[r[1]])
        if not positional and "lua_tostring(L, 1)" in body:
            positional.append("string?")
        if "lua_isnoneornil(L, 2)" in body:
            positional.append("any?")
        out = {"max_args": int(max_args)}
        if positional:
            out["positional"] = positional
        if fields:
            out["fields"] = {k: v[0] if len(v) == 1 else v for k, v in fields.items()}
        if required:
            out["required"] = required
        if re.search(r"if \(!lua_istable\(L, 1\)\)\s*return Internal::configError", body):
            out["table_required"] = True
            if "lua_gettop(L) == 0 || lua_isnil(L, 1)" in body:
                out["nil_ok"] = True  # an earlier branch takes "no argument"
        if takes_window:
            out["takes_window"] = True
        return out

    def events(self):
        text = self.read(LUA + "/LuaEventHandler.cpp")
        arity = {}
        for m in re.finditer(r'dispatch\("([a-z_.]+)", (\d)', text):
            if arity.setdefault(m[1], int(m[2])) != int(m[2]):
                fail("event %s is dispatched with two argument counts" % m[1])
        known = block(text, text.index("EVENTS = {", text.index("CLuaEventHandler::knownEvents()")))
        names = re.findall(r'"([a-z_.]+)"', known)
        if sorted(names) != sorted(arity):
            fail("event list and dispatch() calls differ: %s" % sorted(set(names) ^ set(arity)))
        return {n: arity[n] for n in names}

    def object_fields(self, name):
        text = self.read("%s/objects/%s.cpp" % (LUA, name))
        fields = []
        for m in re.finditer(r'key == "(\w+)"', text):
            if m[1] not in fields:
                fields.append(m[1])
        if not fields:
            fail("no fields found in " + name)
        return fields

    def value(self, kind, args):
        """{type, min?, max?} of `new CLuaConfig<kind>(<args>)`."""
        out = {"type": VALUE_TYPE[kind]}
        parts = split_args(args)
        if kind in ("Int", "Float") and len(parts) >= 3:
            lo, hi = number(parts[1]), number(parts[2])
            if lo is not None:
                out["min"] = lo
            if hi is not None:
                out["max"] = hi
        return out

    def desc_table(self, rel, name):
        text = self.read(rel)
        body = block(text, text.index(name + "[] = "))
        out = {}
        for m in re.finditer(r'\{"(\w+)",\s*\[\]\(\)\s*->\s*ILuaConfigValue\*\s*\{\s*return new CLuaConfig(\w+)\((.*?)\);\s*\}', body):
            out[m[1]] = self.value(m[2], m[3])
        if not out:
            fail("table %s is empty" % name)
        return out

    def config_values(self):
        text = self.read("src/config/values/ConfigValues.cpp")
        starts = [m.start() for m in re.finditer(r"\bMS<\w+>\(", text)]
        out = {}
        for i, start in enumerate(starts):
            entry = text[start:starts[i + 1] if i + 1 < len(starts) else text.index("};", start)]
            m = re.match(r'MS<(\w+)>\(\s*"([^"]+)"', entry)
            if not m:
                fail("cannot read config value at offset %d" % start)
            value = {"type": VALUE_TYPE[m[1]]}
            lo = re.search(r"\.min\s*=\s*(-?[\d.]+)", entry)
            hi = re.search(r"\.max\s*=\s*(-?[\d.]+)", entry)
            if lo:
                value["min"] = number(lo[1])
            if hi:
                value["max"] = number(hi[1])
            if ".map" in entry:
                names = re.findall(r'\{"([^"]+)",\s*-?\d+\}', entry[entry.index(".map"):])
                if not names:
                    fail("no names in the map of " + m[2])
                value["map"] = names
            out[m[2].replace(":", ".").replace("-", "_")] = value  # CConfigManager::luaConfigValueName
        out["autogenerated"] = {"type": "int"}  # CConfigManager::CConfigManager
        return out

    def bind_options(self):
        text = self.read(LUA + "/bindings/LuaBindingsToplevel.cpp")
        body = block(text, text.index("static int hlBind("))
        return {
            "boolean": re.findall(r'getBool\("(\w+)"\)', body),
            "string": re.findall(r'readOptString\("(\w+)"\)', body),
            "table": re.findall(r'lua_getfield\(L, optsIdx, "(\w+)"\)', body),
        }

    def hyprctl(self):
        text = self.read("src/ipc/s1/Commands.cpp")
        out = {"exact": [], "prefix": [], "client": HYPRCTL_CLIENT}
        for m in re.finditer(r'(?:legacyCommand\("([\w-]+)",\s*COMMAND_MATCH_(\w+)|\.name\s*=\s*"([\w-]+)",\s*\.match\s*=\s*COMMAND_MATCH_(\w+))', text):
            name, how = (m[1], m[2]) if m[1] else (m[3], m[4])
            out[how.lower()].append(name)
        if "dispatch" not in out["prefix"] or "clients" not in out["exact"]:
            fail("hyprctl command table not understood")
        return out

    def gesture(self):
        text = self.read(LUA + "/bindings/LuaBindingsConfigRules.cpp")
        body = block(text, text.index("static int hlGesture("))
        fields = []
        for name in re.findall(r'(?:parseTableField\(L, 1, |lua_getfield\(L, 1, |GET_ACTION_STRING\(\w+, )"(\w+)"', body):
            if name not in fields:
                fields.append(name)
        tp = self.read("src/managers/input/trackpad/TrackpadGestures.cpp")
        directions = re.findall(r'lc == "(\w+)"', block(tp, tp.index("CTrackpadGestures::dirForString")))
        actions = re.findall(r'action == "(\w+)"', body)
        if "pinchin" not in directions or "workspace" not in actions or "fingers" not in fields:
            fail("hl.gesture not understood")
        return {"fields": fields, "directions": directions, "actions": actions}

    def match_props(self):
        text = self.read("src/desktop/rule/Rule.cpp")
        names = re.findall(r'\{RULE_PROP_\w+,\s*"(\w+)"\}', text)
        if "class" not in names or "namespace" not in names:
            fail("rule match properties not understood")
        return names

    def animation_leaves(self):
        text = self.read("src/config/shared/animation/AnimationTree.cpp")
        names = re.findall(r'createNode\("(\w+)"', text)
        if "global" not in names:
            fail("animation tree not understood")
        return names

    def modifiers(self):
        text = self.read("src/keybinds/Resolver.cpp") + self.read("src/keybinds/Bind.cpp")
        names = []
        for n in re.findall(r'"((?:SHIFT|CAPS|CTRL|CONTROL|ALT|MOD[1-5]|SUPER|WIN|LOGO|META)(?:_[LR])?)"', text):
            if n not in names:
                names.append(n)
        return names


def keysyms(header, target):
    """Lower-case key names, as one string: Hyprland looks names up ignoring case."""
    if header is None:
        if not target.is_file():
            fail("no KEYSYMS_H given and no %s to keep the key names of" % target)
        return json.loads(target.read_text())["keysyms"]
    names = set(n.lower() for n in re.findall(r"^#define XKB_KEY_(\w+)\s", pathlib.Path(header).read_text(), re.M))
    if not {"return", "masculine", "xf86monbrightnessup"} <= names:
        fail("%s does not look like xkbcommon-keysyms.h" % header)
    return " ".join(sorted(names))


def extract(root, header, target):
    src = Source(root)
    dsp_text = src.read(DISPATCHERS)
    functions, dispatchers = [], {}
    for name, cfunc, max_args in src.registrations():
        if name.startswith("dsp."):
            dispatchers[name[4:]] = src.dispatcher(dsp_text, cfunc, max_args)
        else:
            functions.append(name)
    for name, rule in RULES.items():
        d = dispatchers.get(name) or fail("RULES names an unknown dispatcher " + name)
        known = set(d.get("fields", {}))
        named = set(rule.get("required", [])) | set(rule.get("enums", {})) | set(rule.get("runtime_enums", {}))
        for form in rule.get("forms", []):
            named |= set(form["needs"]) | set(form.get("also", []))
        if named - known:
            fail("RULES for %s names fields the source does not read: %s" % (name, sorted(named - known)))
        if "forms" in rule:
            covered = set()
            for form in rule["forms"]:
                covered |= set(form["needs"]) | set(form.get("also", []))
            left = known - covered - {"window"}
            if left:
                fail("RULES for %s has no form for: %s" % (name, sorted(left)))
        d.update(rule)
        if "required" in rule:
            d["required"] = sorted(set(d.get("required", [])) | set(rule["required"]))
    objects = {
        "window": src.object_fields("LuaWindow"),
        "monitor": src.object_fields("LuaMonitor"),
        "workspace": src.object_fields("LuaWorkspace"),
        "layer": src.object_fields("LuaLayerSurface"),
        "timer": src.object_fields("LuaTimer"),
        "event_subscription": src.object_fields("LuaEventSubscription"),
        "keybind": src.object_fields("LuaKeybind"),
        "window_rule": src.object_fields("LuaWindowRule"),
        "layer_rule": src.object_fields("LuaLayerRule"),
        "workspace_rule": src.object_fields("LuaWorkspaceRule"),
    }
    rules_cpp = LUA + "/bindings/LuaBindingsConfigRules.cpp"
    return {
        "hyprland_version": src.version(),
        "note": "Generated by tools/hypr-api-extract.py from the Hyprland sources. Do not edit by hand.",
        "functions": sorted(functions),
        "dispatchers": dict(sorted(dispatchers.items())),
        "toggle_actions": TOGGLE,
        "events": src.events(),
        "objects": objects,
        "bind_options": src.bind_options(),
        "modifiers": src.modifiers(),
        "config": src.config_values(),
        "device_fields": src.desc_table(rules_cpp, "DEVICE_FIELDS"),
        "monitor_fields": src.desc_table(rules_cpp, "MONITOR_FIELDS"),
        "window_rule_effects": src.desc_table(LUA + "/bindings/LuaBindingsInternal.hpp", "WINDOW_RULE_EFFECT_DESCS"),
        "layer_rule_effects": src.desc_table(rules_cpp, "LAYER_RULE_EFFECT_DESCS"),
        "workspace_rule_fields": src.desc_table(rules_cpp, "WORKSPACE_RULE_FIELDS"),
        "rule_match_props": src.match_props(),
        "gesture": src.gesture(),
        "animation_leaves": src.animation_leaves(),
        "hyprctl": src.hyprctl(),
        "keysyms": keysyms(header, target),
    }


def main(argv):
    if len(argv) < 2 or argv[1].startswith("-"):
        sys.exit(__doc__)
    target = pathlib.Path(__file__).resolve().parent / "hypr-api.json"
    header = argv[2] if len(argv) > 2 and not argv[2].startswith("-") else None
    text = json.dumps(extract(argv[1], header, target), indent=1) + "\n"
    if "--write" in argv:
        target.write_text(text)
        print("wrote", target)
    elif "--check" in argv:
        if not target.is_file() or target.read_text() != text:
            sys.exit("tools/hypr-api.json does not match %s: run this with --write and read the diff" % argv[1])
        print("tools/hypr-api.json matches", argv[1])
    else:
        sys.stdout.write(text)


if __name__ == "__main__":
    main(sys.argv)
