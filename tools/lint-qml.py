#!/usr/bin/env python3
"""Find QML mistakes that Quickshell does not report, or that take the whole shell down.

    lint-qml.py [DIR]     (default: overlay/)

  * `property color onAccent: ...` beside a property or signal `accent`: QML takes the binding
    for a signal handler, and the property silently keeps its default. Use an alias.
  * `font.pixelSize: 12.5`: the property is an int. A literal is a load error for the whole
    file; inside an expression the fraction is dropped. Use a whole number or Math.round().
  * `property var status` beside `function status(d)` in the same object: the property hides
    the function, and every caller gets "Property 'status' ... is not a function" at run time.
  * the same property, handler or `id` twice in one object (`Component.onCompleted: ...` far apart in a
    long file): "Property value set multiple times", and the file does not load.
  * JavaScript that Qt's engine does not have (Qt 6.11 and 6.12): `list.flatMap(...)` and other
    newer methods fail when they are called, `a ||= b` keeps the file from loading.
  * a symbolic link: deploy.sh copies regular files only and would skip it without a word.

Prints "file:line: message" and exits 1 if there are any.
"""
import os
import re
import sys

HANDLER_NAME = re.compile(r"\bproperty\s+(?!alias\b)[\w.<>]+\s+on([A-Z]\w*)\s*:")
PIXEL_SIZE = re.compile(r"\bfont\s*(?:\.\s*|\{[^{}]*?\b)pixelSize\s*:\s*([^;}\n]*)")
FRACTION = re.compile(r"(?<![\w.])\d*\.\d*[1-9]")
ROUNDED = re.compile(r"\bMath\.(?:round|floor|ceil|trunc)\b")
PROPERTY_DECL = re.compile(r"\bproperty\s+[\w.<>]+\s+(\w+)")
FUNCTION_DECL = re.compile(r"\bfunction\s+(\w+)\s*\(")
ONCE = re.compile(r"(?:^|[;{}])[ \t]*((?:[A-Z]\w*\.)?[a-z]\w*(?:\.\w+)*)[ \t]*:", re.M)
OBJECT = re.compile(r"(?<![\w.])(?:\w+\.)?[A-Z]\w*(?:\s+on\s+[\w.]+)?\s*$"
                    r"|(?:^|[;{}\n])[ \t]*(?!(?:else|try|do|finally)\b)[a-z]\w*[ \t]*$") # what stands before the brace of one
MISSING_JS = re.compile(r"\.(flat|flatMap|toSorted|toReversed|findLast|findLastIndex|replaceAll|matchAll|trimStart|trimEnd|"
                        r"fromEntries|hasOwn|groupBy|allSettled)\s*\(|(\?\?|\|\||&&)=")
TOKEN = re.compile(r"""//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'""", re.S)


def blank(match):
    """Hide a comment or string, keeping every offset and line number."""
    return re.sub(r"[^\n]", " ", match.group(0))


def scopes(code, objects=None):
    """For every offset, a number for the pair of braces it is directly inside. `objects` gets those of QML objects."""
    out, stack, last = [], [0], 0
    for at, ch in enumerate(code):
        if ch == "{":
            last += 1
            stack.append(last)
            if objects is not None and OBJECT.search(code[max(0, at - 120):at]):
                objects.add(last)
        elif ch == "}" and len(stack) > 1:
            stack.pop()
        out.append(stack[-1])
    return out


def lint(text):
    """[(line, message)] for one QML or JavaScript file."""
    code = TOKEN.sub(blank, text)
    found = [(m.start(), f"Qt's JavaScript has no '{m.group(1) or m.group(2) + '='}'") for m in MISSING_JS.finditer(code)]
    objects = set()
    scope = scopes(code, objects)
    properties = {(scope[m.start()], m.group(1)) for m in PROPERTY_DECL.finditer(code)}
    for m in FUNCTION_DECL.finditer(code):
        if (scope[m.start()], m.group(1)) in properties:
            found.append((m.start(), f"function '{m.group(1)}' is hidden by the property of the same name"))
    once = set()
    for m in ONCE.finditer(code):
        key = (scope[m.start(1)], m.group(1))
        if key[0] not in objects:
            continue # the names in a JavaScript object, a label
        if code[:m.start(1)].rstrip()[-1:] == "?":
            continue # a ? b : c over two lines
        if key in once:
            found.append((m.start(1), f"'{m.group(1)}' is set twice in one object"))
        once.add(key)
    for m in HANDLER_NAME.finditer(code):
        name = m.group(1)[0].lower() + m.group(1)[1:]
        if re.search(rf"\bproperty\s+[\w.<>]+\s+{name}\b|\bsignal\s+{name}\b", code):
            found.append((m.start(), f"'on{m.group(1)}' is read as a handler of '{name}': use a property alias"))
    for m in PIXEL_SIZE.finditer(code):
        if FRACTION.search(m.group(1)) and not ROUNDED.search(m.group(1)):
            found.append((m.start(1), f"font.pixelSize is an int: {m.group(1).strip()}"))
    return sorted((code.count("\n", 0, pos) + 1, msg) for pos, msg in found)


def main(argv):
    only_js = "--missing-js" in argv # for files of others, whose other traps are not ours to find
    argv = [a for a in argv if a != "--missing-js"]
    root = argv[1] if len(argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "overlay")
    root = os.path.relpath(root)
    count, bad = 0, 0
    for folder, dirs, files in os.walk(root):
        for name in sorted(dirs + files):
            path = os.path.join(folder, name)
            if only_js and (os.path.basename(folder) == "intelligence" and name.endswith(".js")):
                continue # runs in a browser
            if os.path.islink(path):
                if only_js:
                    continue
                bad += 1
                print(f"{path}: symbolic link; deploy.sh installs regular files only")
            elif name.endswith((".qml", ".js")) and os.path.isfile(path):
                count += 1
                with open(path, encoding="utf-8") as fh:
                    for line, msg in lint(fh.read()):
                        if only_js and "Qt's JavaScript" not in msg:
                            continue
                        bad += 1
                        print(f"{path}:{line}: {msg}")
    if not count:
        print(f"no QML files in {root}")
        return 1
    if not bad:
        print(count)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
