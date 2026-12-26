#!/usr/bin/env bash
# HP ENVY 13 "Cooler Boost" switch: maximum fan <-> what it was before.
# quickintosh-helperd owns the hp-wmi fan. This only changes the mode it applies: writing
# pwm1_enable from here as well made the two overwrite each other.
set -euo pipefail

FANCTL="$HOME/.config/quickintosh/hypr/fan-control.sh"
CFG="$HOME/.config/quickintosh/fan-curve.json"

current_mode() { jq -r '.mode // "auto"' "$CFG" 2>/dev/null || echo auto; }

MODE="${1:-toggle}"
if [ "$MODE" = toggle ]; then
    if [ "$(current_mode)" = max ]; then MODE=auto; else MODE=max; fi
fi

case "$MODE" in
    max|boost|on) exec "$FANCTL" max ;;
    auto|off)
        # The mode from before: the energy mode sets it, and it decides the power limits as well.
        [ "$(current_mode)" = max ] || exit 0
        exec "$FANCTL" "$(jq -r '.before_boost // {} | if .mode == "manual" then .manual_percent // "auto" else .mode // "auto" end' "$CFG" 2>/dev/null || echo auto)"
        ;;
    status)
        if [ "$(current_mode)" = max ]; then echo "Max Boost"; else echo "Quiet Auto"; fi
        ;;
    *)
        echo "Usage: $0 [toggle|max|auto|status]" >&2
        exit 2
        ;;
esac
