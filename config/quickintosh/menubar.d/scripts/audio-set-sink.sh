#!/usr/bin/env bash
# Switch default PipeWire sink to an explicit target and move real application streams safely.
set -euo pipefail

TARGET="${1:-}"
QUIET="${2:-}"
[ -n "$TARGET" ] || exit 1

if ! pactl set-default-sink "$TARGET" 2>/dev/null; then
    # Unplugged or disconnected while the menu was open.
    [ "$QUIET" = "--quiet" ] || notify-send -a "Sound" -t 2500 "Audio Output Unavailable" "The device is no longer connected." >/dev/null 2>&1 || true
    exit 1
fi

while IFS= read -r INPUT_ID; do
    [ -n "$INPUT_ID" ] && pactl move-sink-input "$INPUT_ID" "$TARGET" >/dev/null 2>&1 || true
done < <(pactl -f json list sink-inputs 2>/dev/null | jq -r '
    .[]
    | select(((.properties["node.name"] // "") | startswith("effect_output.")) | not)
    | select((.properties["node.passive"] // "") != "true")
    | select(.properties["node.link-group"] == null)
    | .index
' 2>/dev/null || true)

if [ "$QUIET" != "--quiet" ]; then
    DESC="$(pactl -f json list sinks 2>/dev/null | jq -r --arg t "$TARGET" 'first(.[] | select(.name == $t) | .description) // empty' 2>/dev/null || true)"
    [ "$TARGET" = "effect_input.hp_envy_bo_speakers" ] && DESC="HP ENVY B&O Speakers"
    notify-send -a "Sound" -t 1800 "Audio Output" "${DESC:-$TARGET}" >/dev/null 2>&1 || true
fi
