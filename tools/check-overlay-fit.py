#!/usr/bin/env python3
"""Does overlay/ fit the Quickintosh it is laid over?

    tools/check-overlay-fit.py TREE [OVERLAY]

TREE is a Quickintosh shell directory (the live overlay directory, or `shell` in the installed
bundle). Our files replace some of its files, and each release of Quickintosh moves things: a type
that is gone or a module that was renamed keeps the whole shell from starting. This looks at the
two laid over each other for what makes QML refuse to load:

  - a qmldir that names a file that is not there
  - an `import qs.some.module` without such a directory
  - a type that a file of TREE uses and our qmldir no longer lists
  - a type of a file of ours that is used and that the qmldir beside it does not list

Trouble that TREE has without our files is its own and not reported. Nothing is run or changed.
Prints one line per problem; exits 1 if there are any. Properties and functions that changed
inside a type are out of reach here: only a running shell finds those.
"""
import functools
import os
import re
import sys
from pathlib import Path

SKIP = {"assets", "share", "node_modules", "__pycache__", ".git"}
ENTRY = re.compile(r"^\s*(?:singleton\s+|internal\s+)*([A-Z]\w*)\s+(?:\d+\.\d+\s+)?(\S+\.(?:qml|js|mjs))\s*$", re.M)
IMPORT = re.compile(r"^\s*import\s+qs\.([\w.]+)", re.M)
TYPE = re.compile(r"\b[A-Z]\w*\b")
COMMENT = re.compile(r"/\*(?:[^*]|\*(?!/))*\*/|(?m:^)[ \t]*//[^\n]*")


@functools.lru_cache(maxsize=None)
def read(path):
    return path.read_text(encoding="utf-8", errors="replace")


def kinds(path):
    return {kind for kind, _ in ENTRY.findall(read(path))}


def files(root):
    """Relative path -> file, for the QML and the qmldir files. Follows links: the live tree is made of them."""
    found = {}
    for folder, dirs, names in os.walk(root, followlinks=True):
        dirs[:] = [d for d in dirs if d not in SKIP]
        for name in names:
            if name == "qmldir" or name.endswith((".qml", ".js", ".mjs")):
                path = Path(folder, name)
                if path.exists():
                    found[os.path.relpath(path, root)] = path
    return found


def problems(tree):
    """The reasons why this set of files does not load."""
    out = set()
    folders = {os.path.dirname(p) for p in tree}
    folders |= {str(up) for f in list(folders) for up in Path(f).parents}
    for name, path in tree.items():
        if name.endswith(".js"):
            continue
        text = read(path)
        here = os.path.dirname(name)
        if os.path.basename(name) == "qmldir":
            for kind, target in ENTRY.findall(text):
                if os.path.normpath(os.path.join(here, target)) not in tree:
                    out.add(f"{name}: {kind} is {target}, which is not there")
        else:
            for module in IMPORT.findall(text):
                if module.replace(".", "/") not in folders:
                    out.add(f"{name}: imports qs.{module}, which is not there")
    return out


def lost_types(base, ours):
    """Types that our qmldir files drop although a file of the base, which stays, uses them."""
    out = set()
    for name in ours:
        if os.path.basename(name) != "qmldir" or name not in base:
            continue
        lost = kinds(base[name]) - kinds(ours[name])
        if not lost:
            continue
        here = os.path.dirname(name)
        module = re.compile(rf"^\s*import\s+qs\.{re.escape(here.replace('/', '.'))}(?![\w.])", re.M)
        users = {}
        for user, path in base.items():
            if user in ours or not user.endswith(".qml"):
                continue
            if os.path.dirname(user) != here and not module.search(read(path)):
                continue
            for kind in lost & set(TYPE.findall(read(path))):
                # Only now worth a closer look: is it more than a word in a comment?
                if re.search(rf"\b{kind}\b", COMMENT.sub("", read(path))):
                    users.setdefault(kind, []).append(user)
        for kind, by in users.items():
            more = f" and {len(by) - 1} more" if len(by) > 1 else ""
            out.add(f"{name}: {kind} is missing, used by {min(by)}{more}")
    return out


def unlisted_types(tree, ours):
    """Files of ours that another one uses as a type, although the qmldir of their folder leaves them out.
    With a qmldir, QML looks at nothing else, not even for a file beside it."""
    out = set()
    for name in ours:
        here, kind = os.path.dirname(name), os.path.basename(name)[:-4]
        listing = tree.get(os.path.join(here, "qmldir"))
        if not name.endswith(".qml") or not kind[0].isupper() or not listing or kind in kinds(listing):
            continue
        module = re.compile(rf"^\s*import\s+qs\.{re.escape(here.replace('/', '.'))}(?![\w.])", re.M)
        for user, path in sorted(tree.items()):
            if user == name or not user.endswith(".qml") or kind not in read(path):
                continue
            if os.path.dirname(user) != here and not module.search(read(path)):
                continue
            if re.search(rf"\b{kind}\b\s*[.{{]", COMMENT.sub("", read(path))):
                out.add(f"{here}/qmldir: {kind} is missing, used by {user}")
                break
    return out


def check(root, overlay):
    base, ours = files(root), files(overlay)
    # In a live tree the files we installed earlier are not Quickintosh's own.
    both = {**base, **ours}
    return sorted((problems(both) - problems(base)) | lost_types(base, ours) | unlisted_types(both, ours))


def main(argv):
    if len(argv) not in (2, 3) or not Path(argv[1]).is_dir():
        print(__doc__.split("\n\n")[1].strip(), file=sys.stderr)
        return 2
    overlay = argv[2] if len(argv) == 3 else Path(__file__).resolve().parents[1] / "overlay"
    found = check(argv[1], overlay)
    for line in found:
        print(line)
    return int(bool(found))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
