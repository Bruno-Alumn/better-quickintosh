#!/usr/bin/env python3
"""settings.py TREE: every setting that a page of Settings writes must be read by something else.

TREE is the whole shell, upstream's with overlay/ over it. A name counts as read when it is a word anywhere
outside the pages and the two files that declare the settings, so this finds switches that do nothing at all,
not those that do too little."""
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
PAGES = ("ui/settings", "settingsapp")
DECLARED = ("services/ShellConfig.qml", "services/SettingsPreferences.qml")
WRITES = (re.compile(r"\b(?:ShellConfig\.options(?:\.\w+)*|SettingsPreferences\.\w+|\w+\.cfg|cfg)\.(\w+) ?= ?(?!=)"),
          re.compile(r"\b(?:pref|idleTime)\('[^']*',(?:'\w+',)?'(\w+)'"))
NO_PAGE = "settingsapp/SettingsRuntime.qml" # it does what the settings say
ELSEWHERE = {
    "streamHideScope": "scripts/toggle-stream-hide.sh of Quickintosh",
    "specialBackdropBlur": "what the switch goes back to", "specialBackdropOpacity": "what the switch goes back to",
}
TEXT = {".qml", ".js", ".py", ".lua", ".sh", ".rs", ".c", ".conf", ".json", ""}


def main(tree):
    written, words = {}, set()
    for root in [tree, *(REPO / d for d in ("hypr", "scripts", "rust", "rust-ambientd", "c", "tools"))]:
        for path in root.rglob("*"):
            relative = path.relative_to(root).as_posix()
            if path.suffix not in TEXT or not path.is_file() or "target/" in relative or path == Path(__file__).resolve() or "assets/" in relative or "tests/" in relative:
                continue
            text = path.read_text(encoding="utf-8", errors="replace")
            if root == tree and relative.startswith(PAGES) and relative != NO_PAGE:
                for pattern in WRITES:
                    for name in pattern.findall(text):
                        written.setdefault(name, relative)
            elif root != tree or relative not in DECLARED:
                words.update(re.findall(r"\w+", text))
    dead = {name: page for name, page in written.items() if name not in words and name not in ELSEWHERE}
    for name, page in sorted(dead.items()):
        print(f"{page}: nothing reads '{name}'")
    print(f"{len(written)} settings, {len(dead)} without effect")
    return 1 if dead or len(written) < 50 else 0


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]).resolve()))
