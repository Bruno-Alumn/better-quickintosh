#!/usr/bin/env bash
# HP ENVY 13 Seamless macOS Energy Mode controller (zero display-modeset flicker).
# Integrates Intel RAPL power caps (via quickintosh-helperd) + hp-wmi fan curve + Quickintosh Battery Menu.
# Display stays smoothly at 60 Hz like 60 Hz MacBooks; optional manual 40hz/60hz subcommands remain available.
set -euo pipefail

HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"
FANCTL="$HOME/.config/quickintosh/hypr/fan-control.sh"
STATE_FILE="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/quickintosh-power-mode"
CMD="${1:-toggle}"
ARG="${2:-}"

current_profile() {
    local v="balanced"
    if [ -r "$STATE_FILE" ]; then
        v="$(tr -d '[:space:]' < "$STATE_FILE" 2>/dev/null || echo balanced)"
    else
        echo "balanced" > "$STATE_FILE" 2>/dev/null || true
    fi
    case "$v" in
        eco|power-saver) echo "power-saver" ;;
        performance)     echo "performance" ;;
        *)               echo "balanced" ;;
    esac
}

apply_profile() {
    local target="$1"
    local quiet="${2:-0}"
    case "$target" in
        power-saver|eco|battery)
            [ -x "$FANCTL" ] && FANCTL_QUIET=1 "$FANCTL" silent >/dev/null 2>&1 || true
            echo "power-saver" > "$STATE_FILE"
            if [ "$quiet" != "1" ]; then
                notify-send -a "Battery" -t 2200 "Low Power Mode" "Reduced CPU power cap & silent fan curve active" >/dev/null 2>&1 || true
            fi
            ;;
        balanced|auto|automatic)
            [ -x "$FANCTL" ] && FANCTL_QUIET=1 "$FANCTL" balanced >/dev/null 2>&1 || true
            echo "balanced" > "$STATE_FILE"
            if [ "$quiet" != "1" ]; then
                notify-send -a "Battery" -t 2200 "Automatic Mode" "Balanced power & thermals active" >/dev/null 2>&1 || true
            fi
            ;;
        performance|high)
            [ -x "$FANCTL" ] && FANCTL_QUIET=1 "$FANCTL" performance >/dev/null 2>&1 || true
            echo "performance" > "$STATE_FILE"
            if [ "$quiet" != "1" ]; then
                notify-send -a "Battery" -t 2200 "High Power Mode" "Full CPU performance & active cooling enabled" >/dev/null 2>&1 || true
            fi
            ;;
        40|40hz)
            local cur_scale
            cur_scale="$("$HYPRCTL" monitors -j 2>/dev/null | jq -r '.[] | select(.name=="eDP-1") | .scale' 2>/dev/null | head -n1 || true)"
            [ -n "$cur_scale" ] && [ "$cur_scale" != "null" ] || cur_scale="1.2"
            "$HYPRCTL" eval "hl.monitor({ output = \"eDP-1\", mode = \"1920x1080@40.022\", position = \"0x0\", scale = $cur_scale })" >/dev/null 2>&1 || true
            ;;
        60|60hz)
            local cur_scale
            cur_scale="$("$HYPRCTL" monitors -j 2>/dev/null | jq -r '.[] | select(.name=="eDP-1") | .scale' 2>/dev/null | head -n1 || true)"
            [ -n "$cur_scale" ] && [ "$cur_scale" != "null" ] || cur_scale="1.2"
            "$HYPRCTL" eval "hl.monitor({ output = \"eDP-1\", mode = \"1920x1080@60.033\", position = \"0x0\", scale = $cur_scale })" >/dev/null 2>&1 || true
            ;;
    esac
}

case "$CMD" in
    get|status)
        current_profile
        ;;
    set)
        apply_profile "${ARG:-balanced}" 1
        ;;
    power-saver|eco|battery)
        apply_profile power-saver 0
        ;;
    balanced|auto|automatic)
        apply_profile balanced 0
        ;;
    performance|high)
        apply_profile performance 0
        ;;
    40|40hz)
        apply_profile 40hz 0
        ;;
    60|60hz)
        apply_profile 60hz 0
        ;;
    toggle)
        if [ "$(current_profile)" = "power-saver" ]; then
            apply_profile balanced 0
        else
            apply_profile power-saver 0
        fi
        ;;
esac
