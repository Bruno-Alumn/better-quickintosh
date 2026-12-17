#!/usr/bin/env bash
# Dynamic macOS menu generator for the Audio Output menu bar extra.
set -euo pipefail

SWITCHER="$HOME/.config/quickintosh/hypr/switch-audio-output.sh"
SETSINK="$HOME/.config/quickintosh/menubar.d/scripts/audio-set-sink.sh"

python3 - "$SWITCHER" "$SETSINK" << 'PYEOF'
import json, os, subprocess, sys

switcher, setsink = sys.argv[1], sys.argv[2]

def run(cmd):
    try:
        return subprocess.check_output(cmd, text=True, stderr=subprocess.DEVNULL, timeout=1.5).strip()
    except Exception:
        return ""

cur_sink = run(["pactl", "get-default-sink"])
muted_out = run(["pactl", "get-sink-mute", "@DEFAULT_SINK@"])
is_muted = "yes" in muted_out.lower()
vol_out = run(["pactl", "get-sink-volume", "@DEFAULT_SINK@"])
vol_pct = ""
for tok in vol_out.split():
    if tok.endswith("%"):
        vol_pct = tok
        break

sinks_raw = run([switcher, "--list"])
sink_names = [s.strip() for s in sinks_raw.splitlines() if s.strip()]

# Map sink name -> human description
descs = {}
try:
    j = json.loads(run(["pactl", "-f", "json", "list", "sinks"]) or "[]")
    for s in j:
        name = s.get("name", "")
        desc = (s.get("description") or name).strip()
        if name == "effect_input.hp_envy_bo_speakers":
            desc = "HP ENVY B&O Speakers"
        descs[name] = desc
except Exception:
    pass

items = []
detail = "Muted" if is_muted else (vol_pct or "")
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
    items.append({"type": "info", "label": "No active audio outputs"})

items.append({"type": "separator"})
if len(sink_names) > 1:
    items.append({
        "type": "item",
        "label": "Cycle Next Output",
        "command": [switcher]
    })

items.append({
    "type": "item",
    "label": "Unmute Audio" if is_muted else "Mute Audio",
    "checked": is_muted,
    "command": ["pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle"]
})

items.append({"type": "separator"})
qs_bin = next((p for p in [
    os.path.expanduser("~/.local/share/quickintosh/bin/quickshell"),
] if os.path.isfile(p)), None)
if not qs_bin:
    import glob
    matches = sorted(glob.glob("/nix/store/*-quickshell-wrapped-*/bin/quickshell"))
    qs_bin = matches[0] if matches else "quickshell"
items.append({
    "type": "item",
    "label": "Sound Settings…",
    "command": [
        qs_bin,
        "-p",
        os.path.expanduser("~/.local/share/quickintosh/overlay-quickintosh-source-custom/settings.qml"),
        "--no-duplicate"
    ]
})

print(json.dumps(items))
PYEOF
