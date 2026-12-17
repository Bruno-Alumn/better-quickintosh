#!/usr/bin/env bash
# Smart macOS-style audio output cycler (HP ENVY B&O Speakers <-> connected Bluetooth / USB / active HDMI).
set -euo pipefail

HAS_BO=$(pactl list short sinks 2>/dev/null | awk '$2=="effect_input.hp_envy_bo_speakers"{print 1}' | head -n1 || true)

# Parse sinks and exclude virtual echo-cancel sink, raw speaker (when B&O EQ exists), and unplugged HDMI sinks
mapfile -t SINKS < <(pactl list sinks 2>/dev/null | awk -v has_bo="$HAS_BO" '
    /^Sink #/ { name=""; avail=1; is_hdmi=0 }
    /^\tName: / { name=$2; if (name ~ /HDMI|hdmi/) is_hdmi=1 }
    /^\t\t.*not available/ { if (is_hdmi) avail=0 }
    /^\tActive Port:/ {
        if (name != "" && name !~ /^echo_cancel_sink\./) {
            if (!(has_bo == "1" && name ~ /HiFi__Speaker__sink/)) {
                if (!is_hdmi || avail == 1) print name
            }
        }
    }
    END {
        if (has_bo == "1") print "effect_input.hp_envy_bo_speakers"
    }
' | awk '!seen[$0]++')

if [ "${#SINKS[@]}" -eq 0 ]; then
    exit 0
fi

CUR="$(pactl get-default-sink 2>/dev/null || true)"
if [ "${#SINKS[@]}" -eq 1 ]; then
    TARGET="${SINKS[0]}"
    pactl set-default-sink "$TARGET"
    notify-send -a "Sound" -t 2200 "Audio Output" "HP ENVY B&O Speakers (no external headphones/Bluetooth connected)" >/dev/null 2>&1 || true
    exit 0
fi

NEXT_IDX=0
for i in "${!SINKS[@]}"; do
    if [ "${SINKS[$i]}" = "$CUR" ]; then
        NEXT_IDX=$(( (i + 1) % ${#SINKS[@]} ))
        break
    fi
done

TARGET="${SINKS[$NEXT_IDX]}"
pactl set-default-sink "$TARGET"
for INPUT_ID in $(pactl list short sink-inputs 2>/dev/null | awk '{print $1}'); do
    pactl move-sink-input "$INPUT_ID" "$TARGET" >/dev/null 2>&1 || true
done

DESC="$(pactl list sinks 2>/dev/null | awk -v t="$TARGET" '$1=="Name:"{found=($2==t)} found && $1=="Description:"{sub(/^.*Description: /,""); print; exit}')"
notify-send -a "Sound" -t 2200 "Audio Output" "${DESC:-$TARGET}" >/dev/null 2>&1 || true
