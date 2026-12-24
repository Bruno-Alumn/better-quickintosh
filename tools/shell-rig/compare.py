#!/usr/bin/env python3
"""compare.py OUT: what our shell complains about and upstream's own does not, and the IPC it lost.

OUT holds the directories one.sh leaves (new-*, newours-*). Fails for errors in our code; other new
warnings are only printed, because some depend on timing.
"""
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SERIOUS = re.compile(r"\bERROR\b|TypeError|ReferenceError|SyntaxError|is not a type|is not installed|Unable to assign|"
                     r"Cannot (?:assign|read|call|find)|non-existent property|[Bb]inding loop|used before its declaration|Error decoding")
# The machine it runs on: no Hyprland, sound server, icons or network.
MACHINE = re.compile(r"File does not exist|Cannot load font|dropped operation|binary could not be found|apple-icons/|icons_desktop|pipewire|PulseAudio|DBus", re.I)


def complaints(path, tree):
    found = {}
    for line in re.sub(r"\x1b\[[0-9;]*m", "", path.read_text(errors="replace")).splitlines():
        if not re.search(r"^\s*(WARN|ERROR)|caused by|^\s+@", line) or MACHINE.search(line):
            continue
        line = re.sub(r"0x[0-9a-f]+", "0x", line).replace(f"/{tree}/", "/").replace(f"/{tree}-", "/")
        found.setdefault(re.sub(r":\d+(:\d+)?|\[\d+(:-?\d+)?\]", "", line), line.strip())
    return found


def ipc(out, tree):
    calls, target = set(), None
    for path in out.glob(f"{tree}-*/ipc"):
        for line in path.read_text().splitlines():
            if line.startswith("target "):
                target = line.split()[1]
            elif m := re.search(r"function (\w+)", line):
                calls.add((target, m[1]))
    return calls


def used():
    """(target, function) -> files, for the IPC calls written in this repository."""
    seen = {}
    call = re.compile(r"""(?:ipc call|\bcall) +"?([a-zA-Z]+)"? +"?([a-zA-Z]+)|"?ipc"?, *"call", *"([a-zA-Z]+)", *"([a-zA-Z]+)\"""")
    for top in ("hypr", "rust", "rust-ambientd", "scripts", "c", "overlay", "config"):
        for path in (REPO / top).rglob("*"):
            if path.suffix in (".lua", ".sh", ".rs", ".py", ".qml", ".js", ".conf", ".c", "") and path.is_file() and "target" not in path.parts:
                for m in call.finditer(path.read_text(errors="replace")):
                    a = [g for g in m.groups() if g]
                    seen.setdefault((a[0], a[1]), set()).add(str(path.relative_to(REPO)))
    return seen


def main(out):
    out, bad = Path(out), 0
    for ours in sorted(out.glob("newours-*/log")):
        name = ours.parent.name.split("-", 1)[1]
        if not (out / f"new-{name}/log").exists():
            continue
        theirs = complaints(out / f"new-{name}/log", "new")
        for key, line in complaints(ours, "newours").items():
            if key not in theirs:
                serious = bool(SERIOUS.search(line))
                bad += serious
                print(f"{'FAIL' if serious else 'note'}  {name}: {line[:300]}")
    base, have = ipc(out, "new"), ipc(out, "newours")
    for call in sorted(base - have):
        bad += 1
        print("FAIL  IPC that upstream has and ours lacks:", *call)
    targets = {t for t, _ in base | have}
    calls = {c: files for c, files in used().items() if c[0] in targets}
    for call, files in sorted(calls.items()):
        if call not in have:
            bad += 1
            print("FAIL  no such IPC:", *call, "used by", ", ".join(sorted(files)[:3]))
    print(f"shell: {len(have)} IPC functions, {len(calls)} different calls to them in this repository, {bad} problems")
    return bad == 0 and bool(have)


if __name__ == "__main__":
    sys.exit(0 if main(sys.argv[1]) else 1)
