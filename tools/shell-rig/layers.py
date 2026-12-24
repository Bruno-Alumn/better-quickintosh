#!/usr/bin/env python3
"""layers.py LOG: the layer surfaces a shell holds when nothing is open, from its log written with
WAYLAND_DEBUG=1. Each must be in BASELINE_LAYERS (hypr/macos-windows.lua), or our config takes it
for an open panel and turns off snapping and wallpaper clicks. Fails if one is not.
"""
import re
import sys
from pathlib import Path

live = {}
for line in open(sys.argv[1], errors="replace"):
    if m := re.search(r'get_layer_surface\(new id zwlr_layer_surface_v1[#@](\d+), .*?, (\d+), "([^"]*)"\)', line):
        live[m[1]] = m[3]
    elif m := re.search(r"zwlr_layer_surface_v1[#@](\d+)\.destroy\(\)", line):
        live.pop(m[1], None)
lua = (Path(__file__).resolve().parents[2] / "hypr/macos-windows.lua").read_text()
baseline = set(re.findall(r'\["([^"]+)"\] = true', lua[lua.index("local BASELINE_LAYERS"):].split("\n}", 1)[0]))
names = {n for n in live.values() if not n.startswith("quickintosh-hot-corner-")}
unknown = sorted(names - baseline)
print("layers when idle:", ", ".join(sorted(names)))
for name in unknown:
    print("FAIL  not in BASELINE_LAYERS:", name)
sys.exit(1 if unknown or not names else 0)
