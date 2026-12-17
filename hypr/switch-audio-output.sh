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

if [ "${1:-}" = "--list" ]; then
    printf '%s\n' "${SINKS[@]}"
    exit 0
fi

if [ "${#SINKS[@]}" -eq 0 ]; then
    exit 0
fi

move_active_streams() {
    local target="$1"
    # Move only real application streams — never move PipeWire filter-chain/EQ
    # outputs (e.g. effect_output.hp_envy_bo_speakers), which are passive link-group
    # nodes and go silent if moved onto Bluetooth or back onto their own input.
    while IFS= read -r INPUT_ID; do
        [ -n "$INPUT_ID" ] && pactl move-sink-input "$INPUT_ID" "$target" >/dev/null 2>&1 || true
    done < <(pactl -f json list sink-inputs 2>/dev/null | jq -r '
        .[]
        | select(((.properties["node.name"] // "") | startswith("effect_output.")) | not)
        | select((.properties["node.passive"] // "") != "true")
        | select(.properties["node.link-group"] == null)
        | .index
    ' 2>/dev/null || true)
}

sink_description() {
    local target="$1"
    pactl list sinks 2>/dev/null | awk -v t="$target" '
        $1=="Name:" { found=($2==t) }
        found && $1=="Description:" { sub(/^.*Description: /,""); print; exit }
    '
}

CUR="$(pactl get-default-sink 2>/dev/null || true)"
if [ "${#SINKS[@]}" -eq 1 ]; then
    TARGET="${SINKS[0]}"
    pactl set-default-sink "$TARGET"
    move_active_streams "$TARGET"
    DESC="$(sink_description "$TARGET")"
    notify-send -a "Sound" -t 2200 "Audio Output" "${DESC:-$TARGET} (only active output)" >/dev/null 2>&1 || true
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
move_active_streams "$TARGET"

DESC="$(sink_description "$TARGET")"
notify-send -a "Sound" -t 2200 "Audio Output" "${DESC:-$TARGET}" >/dev/null 2>&1 || true
