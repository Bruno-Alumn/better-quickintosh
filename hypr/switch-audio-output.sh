#!/usr/bin/env bash
# Smart macOS-style audio output cycler (HP ENVY B&O Speakers <-> connected Bluetooth / USB / active HDMI).
set -euo pipefail
# pactl translates its text output; the parsing below needs the C strings.
export LC_ALL=C.UTF-8 LANGUAGE=

# Selectable outputs: hardware sinks (ALSA, Bluetooth) plus the B&O EQ, which stands in for the
# raw speaker. Skips virtual sinks and HDMI/DisplayPort outputs with nothing plugged in.
# USB and Bluetooth devices may have no ports at all, so a missing port means available.
mapfile -t SINKS < <(pactl -f json list sinks 2>/dev/null | jq -r '
    "effect_input.hp_envy_bo_speakers" as $bo
    | (any(.[]; .name == $bo)) as $has_bo
    | ( .[]
        | select(.name | test("^(alsa_output|bluez_output)[.]"))
        | select(($has_bo and (.name | test("HiFi__Speaker__sink"))) | not)
        | . as $s
        | (first((.ports // [])[] | select(.name == $s.active_port)) // {}) as $port
        | select(($port.availability // "availability unknown") != "not available")
        | .name ),
      (if $has_bo then $bo else empty end)
' 2>/dev/null || true)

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
    pactl -f json list sinks 2>/dev/null |
        jq -r --arg t "$1" 'first(.[] | select(.name == $t) | .description) // empty' 2>/dev/null || true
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
