#!/usr/bin/env bash
# Dynamic macOS menu generator for the Audio Output menu bar extra.
set -euo pipefail
# pactl translates "Mute: yes"; the parsing below needs the C strings.
export LC_ALL=C.UTF-8 LANGUAGE=

SWITCHER="$HOME/.config/quickintosh/hypr/switch-audio-output.sh"
SETSINK="$HOME/.config/quickintosh/menubar.d/scripts/audio-set-sink.sh"

python3 - "$SWITCHER" "$SETSINK" << 'PYEOF'
import json, subprocess, sys

switcher, setsink = sys.argv[1], sys.argv[2]

def run(cmd):
    try:
        return subprocess.check_output(cmd, text=True, stderr=subprocess.DEVNULL, timeout=1.5).strip()
    except Exception:
        return ""

# One JSON call gives names, descriptions, mute and volume of every sink.
cur_sink = run(["pactl", "get-default-sink"])
try:
    sinks = {s["name"]: s for s in json.loads(run(["pactl", "-f", "json", "list", "sinks"]) or "[]")}
except (ValueError, KeyError, TypeError):
    sinks = {}
cur = sinks.get(cur_sink, {})
is_muted = bool(cur.get("mute"))
vols = [v.get("value_percent", "").strip() for v in (cur.get("volume") or {}).values()]
vol_pct = max((v for v in vols if v.rstrip("%").isdigit()), key=lambda v: int(v.rstrip("%")), default="")

sink_names = [s.strip() for s in run([switcher, "--list"]).splitlines() if s.strip()]
descs = {name: (s.get("description") or name).strip() for name, s in sinks.items()}
descs["effect_input.hp_envy_bo_speakers"] = "HP ENVY B&O Speakers"

items = []
detail = "" if not sink_names else "Muted" if is_muted else vol_pct
items.append({"type": "header", "label": "Output Device", "detail": detail})

if sink_names:
    for s in sink_names:
        desc = descs.get(s, s)
        sub = "Built-in · B&O EQ Active" if s == "effect_input.hp_envy_bo_speakers" else ""
        items.append({
            "type": "item",
            "label": desc,
            "subtitle": sub,
            "checked": (s == cur_sink),
            "command": [setsink, s]
        })
else:
    items.append({"type": "info", "label": "No Sound Outputs"})

items.append({"type": "separator"})
if len(sink_names) > 1:
    items.append({
        "type": "item",
        "label": "Cycle Next Output",
        "command": [switcher]
    })

if sink_names:
    items.append({
        "type": "item",
        "label": "Mute",
        "checked": is_muted,
        "command": ["pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle"]
    })
    items.append({"type": "separator"})
items.append({
    "type": "item",
    "label": "Sound Settings…",
    "settingsRoute": "sound"
})

print(json.dumps(items))
PYEOF
