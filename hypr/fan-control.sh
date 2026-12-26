#!/usr/bin/env bash
# HP ENVY 13 Fan Curve & Set-Speed Controller CLI
# Usage:
#   fan-control.sh auto
#   fan-control.sh max
#   fan-control.sh unboost             (from max to the mode before it)
#   fan-control.sh <0..100>            (set manual fan speed %)
#   fan-control.sh curve <silent|balanced|performance>
#   fan-control.sh status
set -euo pipefail

CFG="$HOME/.config/quickintosh/fan-curve.json"
STATE="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/quickintosh-fan-state.json"

if [[ ! -f "$CFG" ]]; then
    echo "Missing $CFG" >&2
    exit 1
fi

# jq arguments and a filter for the configuration.
write_cfg() {
    local tmp
    # Same directory for an atomic rename; unique name because the menu bar, Tinycast and
    # power-profile.sh can all call this at once.
    tmp="$(mktemp "${CFG}.XXXXXX")"
    if jq "$@" "$CFG" > "$tmp" && [ -s "$tmp" ]; then
        chmod 644 "$tmp"
        mv -f "$tmp" "$CFG"
    else
        rm -f "$tmp"
        echo "Could not update $CFG" >&2
        return 1
    fi
}

update_cfg() { # mode, and a JSON number or "null"
    # What Cooler Boost interrupts comes back when it ends.
    write_cfg --arg m "$1" --argjson p "$2" '
        if $m != "max" then del(.before_boost)
        elif .mode != "max" then .before_boost = {mode, manual_percent} else . end
        | .mode = $m | .manual_percent = $p'
}

notify() {
    [ "${FANCTL_QUIET:-0}" = "1" ] && return 0
    notify-send "$@" >/dev/null 2>&1 || true
}

CMD="${1:-status}"
case "$CMD" in
    status)
        if [[ -f "$STATE" ]]; then
            cat "$STATE"
        else
            jq '{mode, manual_percent, ec_enabled: .ec.enabled}' "$CFG"
        fi
        ;;
    auto)
        update_cfg "auto" "null"
        notify -a "Fan Control" -t 2200 "Fan Mode · BIOS Auto" "Hardware automatic fan control restored."
        ;;
    max|boost)
        update_cfg "max" "100"
        notify -a "Fan Control" -t 2200 "Fan Mode · Cooler Boost (100%)" "Maximum HP hardware cooling engaged."
        ;;
    unboost) # back to the mode from before, also a curve of one's own
        write_cfg 'if .mode == "max" then .mode = (.before_boost.mode // "auto") | .manual_percent = .before_boost.manual_percent else . end | del(.before_boost)'
        notify -a "Fan Control" -t 2200 "Fan Mode · $(jq -r .mode "$CFG")" "Cooler Boost is off."
        ;;
    curve)
        CNAME="${2:-balanced}"
        case "$CNAME" in
            silent|balanced|performance)
                update_cfg "$CNAME" "null"
                notify -a "Fan Control" -t 2200 "Fan Curve · ${CNAME^}" "Active temperature curve switched to ${CNAME}."
                ;;
            *)
                echo "Unknown curve: $CNAME (use silent, balanced, or performance)" >&2
                exit 1
                ;;
        esac
        ;;
    silent|balanced|performance)
        update_cfg "$CMD" "null"
        notify -a "Fan Control" -t 2200 "Fan Curve · ${CMD^}" "Active temperature curve switched to ${CMD}."
        ;;
    *)
        if [[ "$CMD" =~ ^[0-9]{1,3}$ ]] && (( 10#$CMD <= 100 )); then
            CMD=$((10#$CMD)) # "08" is neither octal nor valid JSON
            update_cfg "manual" "$CMD"
            EC_ON=$(jq -r '.ec.enabled' "$CFG")
            if [[ "$EC_ON" == "true" ]]; then
                notify -a "Fan Control" -t 2200 "Fan Speed · ${CMD}%" "Manual EC fan speed locked to ${CMD}% (93°C safety override active)."
            else
                notify -a "Fan Control" -t 2800 "Fan Target · ${CMD}%" "Saved ${CMD}%. This laptop only offers automatic or maximum fan, so the closest one is used."
            fi
        else
            echo "Usage: $0 [auto|max|unboost|silent|balanced|performance|0..100|status]" >&2
            exit 1
        fi
        ;;
esac
