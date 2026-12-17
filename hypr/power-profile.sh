#!/usr/bin/env bash
# HP ENVY 13 Adaptive Refresh Rate (60.033 Hz <-> 40.022 Hz) & macOS Power Mode controller.
# Integrates display refresh rate + hp-wmi fan curve + Quickintosh Battery Menu.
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
        power-saver|eco|battery|40|40hz)
            "$HYPRCTL" eval 'hl.monitor({ output = "eDP-1", mode = "1920x1080@40.022", position = "0x0", scale = 1.2 })' >/dev/null 2>&1 || true
            [ -x "$FANCTL" ] && "$FANCTL" silent >/dev/null 2>&1 || true
            echo "power-saver" > "$STATE_FILE"
            if [ "$quiet" != "1" ]; then
                notify-send -a "Battery" -t 2200 "Low Power Mode · 40 Hz" "40 Hz display refresh & silent fan curve active" >/dev/null 2>&1 || true
            fi
            ;;
        balanced|auto|automatic)
            "$HYPRCTL" eval 'hl.monitor({ output = "eDP-1", mode = "1920x1080@60.033", position = "0x0", scale = 1.2 })' >/dev/null 2>&1 || true
            [ -x "$FANCTL" ] && "$FANCTL" balanced >/dev/null 2>&1 || true
            echo "balanced" > "$STATE_FILE"
            if [ "$quiet" != "1" ]; then
                notify-send -a "Battery" -t 2200 "Automatic Mode · 60 Hz" "60 Hz refresh & balanced thermals active" >/dev/null 2>&1 || true
            fi
            ;;
        performance|high|60|60hz)
            "$HYPRCTL" eval 'hl.monitor({ output = "eDP-1", mode = "1920x1080@60.033", position = "0x0", scale = 1.2 })' >/dev/null 2>&1 || true
            [ -x "$FANCTL" ] && "$FANCTL" performance >/dev/null 2>&1 || true
            echo "performance" > "$STATE_FILE"
            if [ "$quiet" != "1" ]; then
                notify-send -a "Battery" -t 2200 "High Power Mode · 60 Hz" "Full 60 Hz refresh & performance cooling active" >/dev/null 2>&1 || true
            fi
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
    power-saver|eco|battery|40|40hz)
        apply_profile power-saver 0
        ;;
    balanced|auto|automatic)
        apply_profile balanced 0
        ;;
    performance|high|60|60hz)
        apply_profile performance 0
        ;;
    toggle)
        if [ "$(current_profile)" = "power-saver" ]; then
            apply_profile balanced 0
        else
            apply_profile power-saver 0
        fi
        ;;
esac
