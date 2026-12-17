#!/usr/bin/env bash
# Dynamic macOS menu generator for the Display & Energy menu bar extra.
set -euo pipefail

python3 - << 'PYEOF'
import json, os, subprocess

home = os.path.expanduser("~")
hyprctl = os.path.join(home, ".local/share/quickintosh/bin/hyprctl")
power_sh = os.path.join(home, ".config/quickintosh/hypr/power-profile.sh")
fan_sh = os.path.join(home, ".config/quickintosh/hypr/fan-control.sh")
fan_boost_sh = os.path.join(home, ".config/quickintosh/hypr/fan-boost.sh")
tinycast = os.path.join(home, ".local/bin/tinycast")
runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"

def run(cmd):
    try:
        return subprocess.check_output(cmd, text=True, stderr=subprocess.DEVNULL, timeout=1.5).strip()
    except Exception:
        return ""

# Monitor resolution & refresh rate
res_str = "1920×1080"
hz = 60.0
try:
    mons = json.loads(run([hyprctl, "monitors", "-j"]) or "[]")
    if mons:
        m = mons[0]
        res_str = f"{m.get('width', 1920)}×{m.get('height', 1080)}"
        hz = float(m.get("refreshRate", 60.0))
except Exception:
    pass

is_40 = hz < 50.0
hz_label = f"{round(hz)} Hz"

# Power profile
profile = run([power_sh, "get"]) or "balanced"

# Fan / thermal status
temp_detail = ""
fan_max = False
try:
    st_path = os.path.join(runtime, "quickintosh-fan-state.json")
    if os.path.exists(st_path):
        st = json.load(open(st_path))
        t = st.get("temp_c")
        mode = st.get("mode", "")
        if isinstance(t, (int, float)):
            temp_detail = f"{round(t)}°C"
        fan_max = (mode == "max")
except Exception:
    pass

if not fan_max:
    fb = run([fan_boost_sh, "status"])
    if "Max" in fb:
        fan_max = True

caffeine_path = os.path.join(runtime, "quickintosh-caffeine")
caffeine_on = os.path.exists(caffeine_path)
if not caffeine_on:
    try:
        scfg = json.load(open(os.path.join(home, ".config/quickintosh/shell-config.json")))
        caffeine_on = bool(scfg.get("session", {}).get("keepAwake", False))
    except Exception:
        pass
qs_bin = (sorted(__import__("glob").glob("/nix/store/*-quickshell-wrapped-*/bin/quickshell")) or [""])[0]
shell_dir = os.path.join(home, ".local/share/quickintosh/overlay-quickintosh-source-custom")

items = [
    {"type": "header", "label": "Display", "detail": f"{res_str} · {hz_label}"},
    {
        "type": "item",
        "label": "60 Hz (Smooth)",
        "checked": not is_40,
        "command": [power_sh, "60hz"]
    },
    {
        "type": "item",
        "label": "40 Hz (Battery Saver)",
        "checked": is_40,
        "command": [power_sh, "40hz"]
    },
    {"type": "separator"},
    {"type": "header", "label": "Energy & Cooling", "detail": temp_detail},
    {
        "type": "item",
        "label": "Low Power Mode",
        "subtitle": "Quiet fan & reduced CPU power cap",
        "checked": (profile == "power-saver"),
        "command": [power_sh, "power-saver"]
    },
    {
        "type": "item",
        "label": "Automatic",
        "checked": (profile == "balanced"),
        "command": [power_sh, "balanced"]
    },
    {
        "type": "item",
        "label": "High Power Mode",
        "checked": (profile == "performance"),
        "command": [power_sh, "performance"]
    },
    {
        "type": "item",
        "label": "Cooler Boost (Max Fan)",
        "checked": fan_max,
        "command": [fan_sh, "auto" if fan_max else "max"]
    },
    {
        "type": "item",
        "label": "Keep Awake (Prevent Sleep)",
        "checked": caffeine_on,
        "command": [
            "sh", "-c",
            f'if [ -x "{qs_bin}" ] && "{qs_bin}" -p "{shell_dir}" ipc call rice keepAwake >/dev/null 2>&1; then exit 0; fi; '
            f'if [ -f "{caffeine_path}" ]; then rm -f "{caffeine_path}"; else : > "{caffeine_path}"; fi'
        ]
    },
    {"type": "separator"},
    {
        "type": "item",
        "label": "Quick Notes",
        "command": [tinycast, "notes"]
    },
    {
        "type": "item",
        "label": "Display Settings…",
        "settingsRoute": "displays"
    }
]

print(json.dumps(items))
PYEOF
