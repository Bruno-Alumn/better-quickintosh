#!/usr/bin/env python3
"""base.py UPSTREAM OUT: build upstream's shell with its own build.py, outside Nix.

Programs come from /usr, the icon theme is two drawings, and packages that Nix would link in are
left out: good enough to load every QML file and open every panel, not to judge how icons look.
"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

up, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
SVG = '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><rect width="16" height="16" fill="#68a"/></svg>'
shutil.rmtree(out, ignore_errors=True)
icons = out.with_name(out.name + "-icons")
shutil.rmtree(icons, ignore_errors=True)
for name in ("mimes/scalable/text-x-generic.svg", "places/24/folder.svg"):
    for theme in ("MacTahoe", "MacTahoe-light", "MacTahoe-dark"):
        path = icons / theme / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(SVG)
tokens = set()
for path in (up / "shell/src").rglob("*"):
    if path.is_file() and not path.is_symlink():
        data = path.read_bytes()
        if b"\0" not in data:
            tokens |= {t.decode() for t in re.findall(rb"@@(\w+)@@", data)}
gaming = up / "modules/quickintosh/gaming"
values = {
    "programs": {name: "/usr" for name in tokens} | {"updateTool": str(out / "update.py")},
    "gamingSource": str(gaming),
    "gaming": {"python": "/usr/bin/python3", "gio": "/usr/bin/gio", "toxcore": "/usr/lib/libtoxcore.so"},
    "links": {"assets/icons_desktop": str(icons)},
}
with tempfile.NamedTemporaryFile("w", suffix=".json") as f:
    json.dump(values, f)
    f.flush()
    subprocess.run([sys.executable, "build.py", str(out), f.name], cwd=up / "shell", check=True)
shutil.copy(up / "arch/update.py", out / "update.py")  # Settings does not start without it
shutil.copytree(up / "defaults", out / "quickintosh-defaults", dirs_exist_ok=True)
shutil.copy(up / "profiles/current-desktop/profile.json", out / "quickintosh-defaults/appearance.json")
print(f"{out}: {sum(1 for p in out.rglob('*.qml'))} QML files, program names {len(tokens)}")
