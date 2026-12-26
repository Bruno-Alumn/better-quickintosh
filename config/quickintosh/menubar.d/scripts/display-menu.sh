#!/usr/bin/env bash
# Dynamic macOS menu generator for the Display & Energy menu bar extra.
set -euo pipefail

python3 - << 'PYEOF'
import json, os, subprocess

home = os.path.expanduser("~")
hyprctl = os.path.join(home, ".local/share/quickintosh/bin/hyprctl")
power_sh = os.path.join(home, ".config/quickintosh/hypr/power-profile.sh")
boost_sh = os.path.join(home, ".config/quickintosh/hypr/fan-boost.sh")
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
builtin = False
others = []
try:
    mons = json.loads(run([hyprctl, "monitors", "-j"]) or "[]")
    if mons:
        # The 40/60 Hz items act on the built-in panel, so describe that one.
        m = next((x for x in mons if str(x.get("name", "")).startswith("eDP")), mons[0])
        res_str = f"{m.get('width', 1920)}×{m.get('height', 1080)}"
        hz = float(m.get("refreshRate", 60.0))
        builtin = str(m.get("name", "")).startswith("eDP")
        others = [x for x in mons if x is not m]
except Exception:
    pass

is_40 = hz < 50.0
hz_label = f"{round(hz)} Hz"

# Power profile
# power-profile.sh keeps it in this file; ask the script only when there is none yet.
try:
    with open(os.path.join(runtime, "quickintosh-power-mode"), encoding="utf-8") as fh:
        profile = {"eco": "power-saver"}.get(mode := fh.read().strip(), mode)
except OSError:
    profile = run([power_sh, "get"]) or "balanced"

# Fan / thermal status
temp_detail = ""
fan_max = False
try:
    st_path = os.path.join(runtime, "quickintosh-fan-state.json")
    if os.path.exists(st_path):
        with open(st_path, encoding="utf-8") as fh:
            st = json.load(fh)
        t = st.get("temp_c")
        mode = st.get("mode", "")
        if isinstance(t, (int, float)):
            temp_detail = f"{round(t)}°C"
        fan_max = (mode == "max")
except Exception:
    pass

# Just chosen, and not applied by the daemon yet.
try:
    with open(os.path.join(home, ".config/quickintosh/fan-curve.json"), encoding="utf-8") as fh:
        fan_max = fan_max or json.load(fh).get("mode") == "max"
except Exception:
    pass

caffeine_path = os.path.join(runtime, "quickintosh-caffeine")
session = {}
try:
    with open(os.path.join(home, ".config/quickintosh/shell-config.json"), encoding="utf-8") as fh:
        session = json.load(fh).get("session") or {}
except Exception:
    pass
caffeine_on = os.path.exists(caffeine_path) or bool(session.get("keepAwake"))
qi_cli = os.path.join(home, ".local/share/quickintosh/bin/quickintosh")

items = [{"type": "header", "label": "Display", "detail": f"{res_str} · {hz_label}"}]
if builtin:  # not with the lid closed on an external display
    items += [{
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
    }]
for other in others:
    name = " ".join(str(other.get("model") or other.get("name") or "Display").split())
    items.append({"type": "info", "label": f"{name}: {other.get('width', 0)}×{other.get('height', 0)} · {round(float(other.get('refreshRate') or 0))} Hz"})
items += [
    {
        "type": "item",
        "label": "Night Shift: Sunset to Sunrise",
        "checked": session.get("nightShiftSchedule") == "sun",
        "command": [qi_cli, "ipc", "call", "nightShift", "schedule", "toggle"]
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
        "command": [boost_sh, "off" if fan_max else "max"]
    },
    {
        "type": "item",
        "label": "Keep Awake (Prevent Sleep)",
        "checked": caffeine_on,
        "command": [
            "sh", "-c",
            '"$1" ipc call rice keepAwake >/dev/null 2>&1 && exit 0; '
            'if [ -f "$2" ]; then rm -f "$2"; else : > "$2"; fi',
            "sh", qi_cli, caffeine_path,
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
