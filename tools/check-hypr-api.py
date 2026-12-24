#!/usr/bin/env python3
"""Check every use of Hyprland's Lua API and of hyprctl, in every file of the repo, against
the API of the Hyprland release the laptop runs (recorded in tools/hypr-api.json).

    tools/check-hypr-api.py              every tracked and every new file of the repo
    tools/check-hypr-api.py --list FILE  the files named in FILE, one per line, relative to the repo
    tools/check-hypr-api.py FILE...      only these files

Prints `file:line: what is wrong`, exits 1 if there is anything to print.

The config under hypr/ is also run against tools/tests/hl_mock.lua, which sees values this
cannot. This one reads text, so it reaches what never runs offline: the Lua that QML, Python,
Rust and shell files put together for `hyprctl eval` and `hyprctl dispatch`, and code paths
no test walks. It checks
  - hl.<function> and hl.dsp.<dispatcher> names, hl.on("<event>") names
  - the fields of a table written out in a dispatcher call: unknown ones, missing required
    ones, values of an enumerated field, fields of two forms mixed, too many arguments
  - the keys of hl.config, hl.window_rule, hl.layer_rule, hl.workspace_rule, hl.monitor,
    hl.device and hl.gesture tables, and the options of hl.bind
  - fields read from a window, monitor, workspace or layer object, where the variable
    visibly holds one (`local w = hl.get_active_window()`, `for _, w in ipairs(hl.get_windows())`,
    the argument of an hl.on handler)
  - hyprctl sub-commands, and that `hyprctl dispatch` / Quickshell's Hyprland.dispatch get
    the Lua form (`hl.dsp.focus({...})`), not the old `workspace 2` one

Nothing here is a guess about Hyprland: a name it does not know is not in the JSON, which
tools/hypr-api-extract.py writes from the Hyprland sources.
"""
import ast
import json
import pathlib
import re
import subprocess
import sys

REPO = pathlib.Path(__file__).resolve().parent.parent
API = json.loads((REPO / "tools/hypr-api.json").read_text())
VERSION = API["hyprland_version"]

# Files that name wrong API on purpose (the checks' own test cases) or are the record itself.
SKIP = {"tools/hypr-api.json", "tools/hypr-api-extract.py", "tools/check-hypr-api.py", "tools/tests/test_hl_mock.lua",
        "tools/tests/test_tools.py"}
SKIP_DIRS = ("tailclip/target/", "rust/target/", "rust-ambientd/target/", "build/", ".git/")

# hyprctl commands that a plugin registers. They exist only while that plugin is loaded, and
# nothing in the Hyprland sources can confirm them.
PLUGIN_HYPRCTL = {"hyprglass"}

FUNCTIONS = set(API["functions"])
FUNCTION_SPACES = {name.rsplit(".", 1)[0] for name in FUNCTIONS if "." in name}
DISPATCHERS = API["dispatchers"]
DISPATCHER_SPACES = {".".join(name.split(".")[:n]) for name in DISPATCHERS for n in range(1, name.count(".") + 1)}
EVENTS = API["events"]
OBJECTS = {kind: set(fields) for kind, fields in API["objects"].items()}
CONFIG = set(API["config"])
CONFIG_PREFIXES = {".".join(key.split(".")[:n]) for key in CONFIG for n in range(1, key.count(".") + 1)}
HYPRCTL = API["hyprctl"]
TOGGLE = set(API["toggle_actions"])

# The object a field of an object holds.
INNER = {
    "window": {"workspace": "workspace", "monitor": "monitor"},
    "workspace": {"monitor": "monitor", "last_window": "window", "fullscreen_window": "window"},
    "monitor": {"active_workspace": "workspace", "active_special_workspace": "workspace"},
    "layer": {"monitor": "monitor"},
}
for _kind, _fields in INNER.items():
    assert set(_fields) <= OBJECTS[_kind], (_kind, set(_fields) - OBJECTS[_kind])

# What a query returns: one object, or a list of them.
RETURNS = {
    "get_active_window": "window", "get_window": "window", "get_last_window": "window", "get_urgent_window": "window",
    "get_active_monitor": "monitor", "get_monitor": "monitor", "get_monitor_at": "monitor", "get_monitor_at_cursor": "monitor",
    "get_active_workspace": "workspace", "get_workspace": "workspace", "get_active_special_workspace": "workspace",
    "get_last_workspace": "workspace",
}
LISTS = {"get_windows": "window", "get_workspace_windows": "window", "get_monitors": "monitor",
         "get_workspaces": "workspace", "get_layers": "layer"}
assert set(RETURNS) | set(LISTS) <= FUNCTIONS

# The objects an event hands its handler, by position.
EVENT_ARGS = {"window.move_to_workspace": ["window", "workspace"], "workspace.special_active": ["workspace", "monitor"],
              "workspace.move_to_monitor": ["workspace", "monitor"], "monitor.layout_changed": []}
EVENT_DOMAINS = {"window": "window", "workspace": "workspace", "monitor": "monitor", "layer": "layer"}

# hl.<function>({ ... }): the keys such a table may have.
TABLE_KEYS = {
    "window_rule": set(API["window_rule_effects"]) | {"name", "enabled", "match"},
    "layer_rule": set(API["layer_rule_effects"]) | {"name", "enabled", "match"},
    "workspace_rule": set(API["workspace_rule_fields"]) | {"workspace", "enabled", "layout_opts"},
    "monitor": set(API["monitor_fields"]) | {"output"},
    "device": set(API["device_fields"]) | {"name"},
    "gesture": set(API["gesture"]["fields"]),
}
BIND_OPTIONS = {name for names in API["bind_options"].values() for name in names}
MATCH_PROPS = set(API["rule_match_props"])

NAME = re.compile(r"(?<![\w.$/\\-])hl\.([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)")
KEY = re.compile(r"([A-Za-z_]\w*)\s*=(?!=)")
LITERAL = re.compile(r"""\s*\\?"([^"\\'+{}$%]*)\\?"\s*""")
PLAIN = re.compile(r"""\s*(?:\\?"[^"\\'+{}$%]*\\?"|-?\d+(?:\.\d+)?|true|false)\s*""")


def bracketed(text, start, lua):
    """text[start] opens a bracket. Returns (inside, masked) up to its partner, or None.

    `masked` is `inside` with the contents of strings blanked, so that brackets, commas and
    `key =` in it are Lua structure. In a Lua file that is ordinary lexing. Elsewhere the
    Lua sits inside a string of the host language, cut up by the host's own quotes; there
    every double quote switches, escaped or not: in 'f({ a = "x' + y + '" })' and in
    "f({ a = \\"" + y + "\\" })" alike that hides exactly the values and the host's code.
    """
    depth, quote, masked, i = 0, None, [], start
    end = min(len(text), start + 6000)
    while i < end:
        c = text[i]
        if quote:
            if lua and c == "\\":
                masked.append("  ")
                i += 2
                continue
            if c == quote:
                quote = None
            masked.append(c if c in '"\'\n' else " ")
            i += 1
            continue
        if lua:
            long = re.match(r"(--)?\[(=*)\[", text[i:i + 12])
            if long:
                close = text.find("]" + long.group(2) + "]", i)
                close = end if close < 0 else close + len(long.group(2)) + 2
                masked.append(re.sub(r"[^\n]", " ", text[i:close]))
                i = close
                continue
            if text.startswith("--", i):
                close = text.find("\n", i)
                close = end if close < 0 else close
                masked.append(" " * (close - i))
                i = close
                continue
        if c == '"' or (lua and c == "'"):
            quote = c
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                return text[start + 1:i], "".join(masked)[1:]
        masked.append(c)
        i += 1
    return None


def split_top(inside, masked, sep=","):
    """Cut at the separators that are not inside a bracket. Returns [(text, masked)]."""
    parts, depth, last = [], 0, 0
    for i, c in enumerate(masked):
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == sep and depth == 0:
            parts.append((inside[last:i], masked[last:i]))
            last = i + 1
    parts.append((inside[last:], masked[last:]))
    return [p for p in parts if p[1].strip()] if len(parts) > 1 or parts[0][1].strip() else []


def table_items(inside, masked):
    """The `key = value` items of a table constructor, given without its outer braces:
    [(key, value, masked value)]. An f-string doubles the braces; then the keys are one
    level down, so the level of the first key is the level of the table."""
    items, depth, level, i = [], 0, None, 0
    while i < len(masked):
        c = masked[i]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif (c.isalpha() or c == "_") and (i == 0 or not (masked[i - 1].isalnum() or masked[i - 1] in "_.:")):
            m = KEY.match(masked, i)
            if m and (level is None or depth == level):
                level = depth
                j, d = m.end(), depth
                while j < len(masked):
                    if masked[j] in "([{":
                        d += 1
                    elif masked[j] in ")]}":
                        d -= 1
                        if d < level:
                            break
                    elif masked[j] == "," and d == level:
                        break
                    j += 1
                items.append((m.group(1), inside[m.end():j], masked[m.end():j]))
                i = j
                continue
            i = (m.end() - 1) if m else i
            while i + 1 < len(masked) and (masked[i + 1].isalnum() or masked[i + 1] == "_"):
                i += 1
        i += 1
    return items


def inner_table(value, masked_value):
    """The inside of a value that is a table constructor, or None."""
    lead = len(masked_value) - len(masked_value.lstrip())
    if not masked_value.strip().startswith("{"):
        return None
    got = bracketed(masked_value, lead, False)
    if got is None:
        return None
    return value[lead + 1:lead + 1 + len(got[0])], got[0]


def in_comment(text, pos, lua):
    """Is text[pos] in a comment? A comment may name what does not exist ("x is not part of
    the API"). Lua: after `--` on its line. Elsewhere: a line that is nothing but a comment."""
    before = text[text.rfind("\n", 0, pos) + 1:pos]
    if lua:
        cut = before.find("--")
        return cut >= 0 and before.count('"', 0, cut) % 2 == 0 and before.count("'", 0, cut) % 2 == 0
    return re.match(r"\s*(//|#(?!!)|\*|/\*|<!--)", before) is not None


def without_docstrings(text):
    """Python source with its docstrings blanked out (same length): prose, like a comment."""
    try:
        tree = ast.parse(text)
    except (SyntaxError, ValueError):
        return text
    lines = text.split("\n")
    for node in ast.walk(tree):
        if not isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)) or ast.get_docstring(node, False) is None:
            continue
        doc = node.body[0]
        for n in range(doc.lineno - 1, doc.end_lineno):
            lines[n] = " " * len(lines[n])
    return "\n".join(lines)


class Checker:
    def __init__(self):
        self.findings = []
        self.files = 0
        self.uses = 0

    def report(self, path, text, pos, message):
        self.findings.append((str(path), text.count("\n", 0, pos) + 1, message))

    # --- hl.* names --------------------------------------------------------------------

    def check_file(self, path, text):
        self.files += 1
        lua = path.suffix == ".lua"
        for m in NAME.finditer(text):
            segs = m.group(1).split(".")
            if segs[0].startswith("_") or in_comment(text, m.start(), lua):
                continue  # the config's own additions to the table; words about the API
            self.uses += 1
            if segs[0] == "dsp":
                name = self.dispatcher(path, text, m, segs[1:])
                if name:
                    self.dispatcher_call(path, text, m.start() + len("hl.dsp.") + len(name), name, lua)
                continue
            if segs[0] == "plugin":
                continue  # hl.plugin.load, and whatever tables the loaded plugins add
            known = next((".".join(segs[:n]) for n in range(len(segs), 0, -1) if ".".join(segs[:n]) in FUNCTIONS), None)
            if not known:
                if ".".join(segs) not in FUNCTION_SPACES:
                    self.report(path, text, m.start(), f"hl.{m.group(1)}: Hyprland {VERSION} has no hl.{segs[0]}"
                                if segs[0] not in FUNCTIONS | FUNCTION_SPACES else f"hl.{m.group(1)}: no such function in Hyprland {VERSION}")
                continue
            after = m.start() + len("hl.") + len(known)
            call = bracketed(text, after, lua) if text[after:after + 1] == "(" else None
            if call is None:
                continue
            args = split_top(*call)
            if known == "on":
                self.event(path, text, after, args, lua)
            elif known == "config" and args:
                table = inner_table(*args[0])
                if table:
                    self.config(path, text, after, table, "", lua)
            elif known in TABLE_KEYS and args:
                self.keyed_table(path, text, after, known, args[0])
            elif known == "bind" and len(args) >= 3:
                table = inner_table(*args[2])
                for key, _, _ in table_items(*table) if table else []:
                    if key not in BIND_OPTIONS:
                        self.report(path, text, after, f"hl.bind: Hyprland {VERSION} has no bind option '{key}'")
        self.objects(path, text, lua)
        self.hyprctl(path, text)

    def dispatcher(self, path, text, m, rest):
        if not rest:
            return None
        for n in range(len(rest), 0, -1):
            name = ".".join(rest[:n])
            if name in DISPATCHERS:
                return name
        if ".".join(rest) not in DISPATCHER_SPACES:
            self.report(path, text, m.start(), f"hl.dsp.{'.'.join(rest)}: no such dispatcher in Hyprland {VERSION}")
        return None

    def dispatcher_call(self, path, text, pos, name, lua):
        if text[pos:pos + 1] != "(":
            return
        call = bracketed(text, pos, lua)
        if call is None:
            return
        spec, what = DISPATCHERS[name], f"hl.dsp.{name}"
        args = split_top(*call)
        fields = spec.get("fields", {})
        positional = spec.get("positional", [])
        if len(args) > spec["max_args"]:
            self.report(path, text, pos, f"{what} takes {spec['max_args'] or 'no'} argument{'s' if spec['max_args'] != 1 else ''}, got {len(args)}")
            return
        if not args:
            needs_one = spec.get("required") or (spec.get("table_required") and not spec.get("nil_ok")) \
                or (positional and not positional[0].endswith("?"))
            if needs_one:
                self.report(path, text, pos, f"{what}() needs an argument")
            return
        table = inner_table(*args[0])
        if table is None:
            string = re.fullmatch(r"""\s*(["']) *\1\s*""", args[0][1]) if lua else LITERAL.fullmatch(args[0][0])
            if string and not positional and spec.get("table_required"):
                self.report(path, text, pos, f"{what} takes a table, not a string")
            return
        if not fields:
            self.report(path, text, pos, f"{what} takes no table" + (f" (it takes a {positional[0].rstrip('?')})" if positional else ""))
            return
        items = table_items(*table)
        given = [key for key, _, _ in items]
        ignored = set(spec.get("ignored_fields", []))
        for key, value, _ in items:
            if key not in fields:
                if key not in ignored:
                    self.report(path, text, pos, f"{what}: Hyprland {VERSION} reads no field '{key}' (it reads: {', '.join(fields)})")
                continue
            literal = LITERAL.fullmatch(value)
            if not literal:
                continue
            allowed = TOGGLE if fields[key] == "toggle" else (spec.get("enums", {}).get(key) or spec.get("runtime_enums", {}).get(key))
            if allowed and literal.group(1) not in allowed:
                self.report(path, text, pos, f"{what}: {key} = \"{literal.group(1)}\" is not one of: {', '.join(sorted(a for a in allowed if a))}")
        for key in spec.get("required", []):
            if key not in given:
                self.report(path, text, pos, f"{what}: the field '{key}' is required")
        forms = spec.get("forms")
        if forms:
            form = next((f for f in forms if all(k in given for k in f["needs"])), None)
            if form is None:
                if not (spec.get("nil_ok") and not given):
                    self.report(path, text, pos, f"{what}: needs one of: " + "; ".join(" and ".join(f["needs"]) for f in forms))
                return
            taken = set(form["needs"]) | set(form.get("also", []))
            if spec.get("takes_window") and not form.get("no_window"):
                taken.add("window")  # the window to act on, with any form
            for key in given:
                if key in fields and key not in taken:
                    self.report(path, text, pos, f"{what}: '{key}' is not read together with {' and '.join(form['needs'])}")

    # --- hl.on, hl.config and the rule tables ----------------------------------------------

    def event(self, path, text, pos, args, lua):
        if not args:
            return
        name = LITERAL.fullmatch(args[0][0]) or (lua and re.fullmatch(r"\s*'([\w.]+)'\s*", args[0][0]))
        if not name:
            return
        name = name.group(1)
        if name not in EVENTS:
            self.report(path, text, pos, f"hl.on(\"{name}\"): no such event in Hyprland {VERSION}")

    def config(self, path, text, pos, table, prefix, lua):
        for key, value, masked in table_items(*table):
            full = prefix + key
            if full == "plugin" or full.startswith("plugin."):
                continue  # registered by plugins while they are loaded
            inner = inner_table(value, masked)
            if inner and full not in CONFIG:
                self.config(path, text, pos, inner, full + ".", lua)
            elif full in CONFIG:
                continue
            elif PLAIN.fullmatch(value) or (lua and re.fullmatch(r"\s*'[^']*'\s*", value)) or full not in CONFIG_PREFIXES:
                self.report(path, text, pos, f"hl.config: unknown config key '{full}' in Hyprland {VERSION}")

    def keyed_table(self, path, text, pos, fn, arg):
        table = inner_table(*arg)
        if not table:
            return
        for key, value, masked in table_items(*table):
            if key not in TABLE_KEYS[fn]:
                if fn == "window_rule" and key.startswith("hyprglass"):
                    continue
                self.report(path, text, pos, f"hl.{fn}: Hyprland {VERSION} has no '{key}' here")
            elif key == "match" and fn in ("window_rule", "layer_rule"):
                inner = inner_table(value, masked)
                for prop, _, _ in table_items(*inner) if inner else []:
                    if prop not in MATCH_PROPS:
                        self.report(path, text, pos, f"hl.{fn}: unknown match property '{prop}'")

    # --- fields of window, monitor, workspace and layer objects --------------------------

    def objects(self, path, text, lua):
        # hl.get_active_window().field
        for m in re.finditer(r"\bhl\.(get_\w+)\(", text):
            kind = RETURNS.get(m.group(1))
            call = bracketed(text, m.end() - 1, lua) if kind else None
            if call is not None:
                self.fields(path, text, m.end() + len(call[0]) + 1, kind)
        # A variable that visibly holds an object, for as long as its block lasts (by
        # indentation) or until the name is given another value.
        lines = text.split("\n")
        offsets, total = [], 0
        for line in lines:
            offsets.append(total)
            total += len(line) + 1
        for n, line in enumerate(lines):
            if "hl." not in line:
                continue
            declared = []  # (variable, kind, column where it starts to hold it, opens a block)
            for m in re.finditer(r"\bfor\s+\w+\s*,\s*(\w+)\s+in\s+i?pairs\(\s*hl\.(get_\w+)\(", line):
                if m.group(2) in LISTS:
                    declared.append((m.group(1), LISTS[m.group(2)], m.end(), True))
            for m in re.finditer(r"(?<![\w.])(\w+)\s*=\s*hl\.(get_\w+)\(", line):
                call = bracketed(text, offsets[n] + m.end() - 1, lua) if m.group(2) in RETURNS else None
                if call is None:
                    continue
                after = m.end() + len(call[0]) + 1
                if re.fullmatch(r"\s*;?\s*(--.*)?", line[after:]):  # the object itself, not `.field` or `or x`
                    declared.append((m.group(1), RETURNS[m.group(2)], after, False))
            for m in re.finditer(r"""hl\.on\(\s*\\?["']([\w.]+)\\?["']\s*,\s*function\s*\(([^)]*)\)""", line):
                domain = m.group(1).split(".")[0]
                kinds = EVENT_ARGS.get(m.group(1), [EVENT_DOMAINS[domain]] if domain in EVENT_DOMAINS else [])
                for var, kind in zip([v.strip() for v in m.group(2).split(",")], kinds):
                    if var and var != "_":
                        declared.append((var, kind, m.end(), True))
            indent = len(line) - len(line.lstrip())
            for var, kind, col, block in declared:
                use = re.compile(r"(?<![\w.:])" + re.escape(var) + r"\.")
                again = re.compile(r"(?:\blocal\s+(?:\w+\s*,\s*)*|\bfor\s+(?:\w+\s*,\s*)?|\bfunction\b[^(]*\((?:[^)]*,\s*)?|(?<![\w.]))"
                                   + re.escape(var) + r"\s*(?:=(?!=)|,|\)|\bin\b)")
                for k in range(n, min(len(lines), n + 400)):
                    piece = lines[k][col:] if k == n else lines[k]
                    if k > n and piece.strip():
                        depth = len(piece) - len(piece.lstrip())
                        if depth < indent or (block and depth == indent):
                            break
                    stop = again.search(piece)
                    for u in use.finditer(piece[:stop.start()] if stop else piece):
                        self.fields(path, text, offsets[k] + (col if k == n else 0) + u.end() - 1, kind)
                    if stop:
                        break

    def fields(self, path, text, pos, kind):
        """text[pos] is the '.' after an expression that holds an object of this kind."""
        while kind and text[pos:pos + 1] == ".":
            m = re.compile(r"\.([A-Za-z_]\w*)").match(text, pos)
            if not m:
                return
            self.uses += 1
            field = m.group(1)
            if field == "_":
                return  # the test mock's back door
            if field not in OBJECTS[kind]:
                self.report(path, text, pos, f"a {kind} has no field '{field}' in Hyprland {VERSION}")
                return
            kind, pos = INNER[kind].get(field), m.end()

    # --- hyprctl -------------------------------------------------------------------------

    def hyprctl(self, path, text):
        markdown = path.suffix in (".md", ".txt")
        if path.suffix == ".py":
            text = without_docstrings(text)
        for m in re.finditer(r"""(?<![\w/.-])(?:hyprctl|\$\{?HYPRCTL\}?)(?![\w.-])""", text):
            line_start = text.rfind("\n", 0, m.start()) + 1
            before = text[line_start:m.start()]
            rest = text[m.end():m.end() + 400]
            argv = re.match(r"""\\?["']\s*\)?\s*(?:,|\.args?\()""", rest) and re.search(r"""[\[(]\s*\\?["']$""", before)
            if argv:
                words = self.argv_words(rest)
            else:
                shell = re.match(r"""["']?[ \t]+(?=\S)""", rest)
                if not shell:
                    continue
                if markdown and before.count("`") % 2 == 0 and not self.fenced(text, m.start()):
                    continue
                if re.match(r"\s*(#|//|--|\*|/\*|\"\"\"|'''|<!--)", before) or re.search(r"(\s#\s|//\s|\s--\s)", before):
                    continue
                words = [w.strip("`,") for w in self.shell_words(rest[shell.end():])]
            self.hyprctl_words(path, text, m.start(), words, bool(argv), rest)

    @staticmethod
    def shell_words(rest):
        """The words of a command line, up to its end; a quoted word is one word. A backtick
        ends it too: the end of a command substitution, or of a code span in a document."""
        words, i = [], 0
        while i < len(rest) and rest[i] not in "\n|;&<>)`":
            if rest[i] in " \t":
                i += 1
                continue
            word = ""
            while i < len(rest) and rest[i] not in " \t\n|;&<>)`":
                if rest[i] in "\"'":
                    close = rest.find(rest[i], i + 1)
                    if close < 0 or "\n" in rest[i:close]:
                        return words + [word] if word else words  # the host language's own quote
                    word += rest[i + 1:close]
                    i = close + 1
                else:
                    word += rest[i]
                    i += 1
            words.append(word)
        return words

    @staticmethod
    def fenced(text, pos):
        return text.count("\n```", 0, pos) % 2 == 1

    @staticmethod
    def argv_words(rest):
        """The string literals that follow `hyprctl"` in an argument list, up to the first
        thing that is not one."""
        words, i = [], 0
        i = re.match(r"""\\?["']\s*\)?""", rest).end()
        while True:
            m = re.compile(r"""\s*(?:,|\.args?\(\s*\[?|\)\s*\.args?\(\s*\[?)\s*(?:r#*)?\\?(["'])(.*?)\\?\1#*\s*\)?""", re.S).match(rest, i)
            if not m:
                return words
            words.append(m.group(2))
            i = m.end()

    def hyprctl_words(self, path, text, pos, words, argv, rest):
        words = [w for w in words if w != ""]
        i = 0
        while i < len(words) and words[i].startswith("-"):
            i += 2 if words[i] in ("-i", "--instance") else 1
        if i >= len(words):
            return
        if "--batch" in words[:i]:
            for command in words[i].split(";") if argv else " ".join(words[i:]).split(";"):
                self.hyprctl_command(path, text, pos, command.split(), argv, rest)
            return
        self.hyprctl_command(path, text, pos, words[i:], argv, rest)

    def hyprctl_command(self, path, text, pos, words, argv, rest):
        words = [w for w in words if not w.startswith("-")] if words and words[0] != "eval" else words
        if not words:
            return
        command = words[0].split("/")[-1]
        if not re.fullmatch(r"[a-z][a-z-]*", command):
            return  # a variable, a label ("hyprctl error:"), prose
        known = command in HYPRCTL["exact"] or command in HYPRCTL["client"] or command in PLUGIN_HYPRCTL \
            or any(command.startswith(p) for p in HYPRCTL["prefix"])
        if not known:
            hint = {"keyword": " (set options with: hyprctl eval 'hl.config({...})')",
                    "setprop": " (use: hyprctl eval with hl.dsp.window.set_prop)"}.get(command, "")
            self.report(path, text, pos, f"hyprctl {command}: Hyprland {VERSION} has no such command{hint}")
        elif command == "dispatch" and len(words) > 1:
            first = words[1].lstrip("\"'\\ ")
            if re.match(r"[a-z]", first) and not first.startswith("hl."):
                self.report(path, text, pos, f"hyprctl dispatch {first}: with a Lua config this evaluates hl.dispatch({first} ...); "
                            "write the dispatcher as Lua, e.g. hyprctl dispatch 'hl.dsp.focus({ workspace = 2 })'")
        elif command == "getoption" and len(words) > 1 and re.fullmatch(r"[a-z_:.]+", words[1]):
            key = words[1].replace(":", ".").replace("-", "_")
            if key not in CONFIG and not key.startswith("plugin."):
                self.report(path, text, pos, f"hyprctl getoption {words[1]}: unknown option in Hyprland {VERSION}")

    def quickshell_dispatch(self, path, text):
        """Quickshell's Hyprland.dispatch(x) sends `dispatch x`: the same rule."""
        for m in re.finditer(r"""\bHyprland\.dispatch\(\s*(["'])([a-z][\w.]*)""", text):
            if not m.group(2).startswith("hl."):
                self.report(path, text, m.start(), f"Hyprland.dispatch(\"{m.group(2)} ...\"): with a Lua config this must be Lua, "
                            "e.g. Hyprland.dispatch('hl.dsp.focus({ workspace = 2 })')")


def repo_files(listing=None):
    if listing:
        names = pathlib.Path(listing).read_text(encoding="utf-8").split("\n")
    else:
        names = subprocess.run(["git", "-C", str(REPO), "ls-files", "-co", "--exclude-standard", "-z"],
                               capture_output=True, check=True).stdout.decode().split("\0")
    for name in sorted(set(filter(None, names))):
        if name not in SKIP and not name.startswith(SKIP_DIRS):
            yield REPO / name, pathlib.Path(name)


def main(argv):
    checker = Checker()
    if argv[:1] == ["--list"]:
        files = repo_files(argv[1])
    else:
        files = [(pathlib.Path(a), pathlib.Path(a)) for a in argv] if argv else repo_files()
    for full, shown in files:
        try:
            if not full.is_file() or full.stat().st_size > 2_000_000:
                continue
            text = full.read_bytes().decode("utf-8")
        except (OSError, UnicodeDecodeError):
            continue  # gone since the listing, or not text
        if "\0" in text or ("hl." not in text and "hyprctl" not in text and "HYPRCTL" not in text and "Hyprland.dispatch" not in text):
            continue
        checker.check_file(shown, text)
        checker.quickshell_dispatch(shown, text)
    for path, line, message in sorted(set(checker.findings)):
        print(f"{path}:{line}: {message}")
    if checker.findings:
        return 1
    print(f"{checker.files} files, {checker.uses} uses of the Hyprland {VERSION} API")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
