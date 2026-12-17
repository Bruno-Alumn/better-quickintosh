#!/usr/bin/env bash
# HP ENVY 13 Fan Curve & Set-Speed Controller CLI
# Usage:
#   fan-control.sh auto
#   fan-control.sh max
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

update_cfg() {
    local mode="$1"
    local pct="$2" # JSON number or "null"
    local tmp="${CFG}.tmp"
    jq --arg m "$mode" --argjson p "$pct" '.mode = $m | .manual_percent = $p' "$CFG" > "$tmp" && mv "$tmp" "$CFG"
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
        if [[ "$CMD" =~ ^[0-9]+$ ]] && (( CMD >= 0 && CMD <= 100 )); then
            update_cfg "manual" "$CMD"
            EC_ON=$(jq -r '.ec.enabled' "$CFG")
            if [[ "$EC_ON" == "true" ]]; then
                notify -a "Fan Control" -t 2200 "Fan Speed · ${CMD}%" "Manual EC fan speed locked to ${CMD}% (93°C safety override active)."
            else
                notify -a "Fan Control" -t 2800 "Fan Target · ${CMD}%" "Saved ${CMD}% target (run apply-hardware-unlock.sh to unlock granular EC PWM; hp-wmi active now)."
            fi
        else
            echo "Usage: $0 [auto|max|silent|balanced|performance|0..100|status]" >&2
            exit 1
        fi
        ;;
esac
