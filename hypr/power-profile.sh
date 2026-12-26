#!/usr/bin/env bash
# HP ENVY 13 Seamless macOS Energy Mode controller (zero display-modeset flicker).
# Integrates Intel RAPL power caps (via quickintosh-helperd) + hp-wmi fan curve + Quickintosh Battery Menu.
# Display stays smoothly at 60 Hz like 60 Hz MacBooks; optional manual 40hz/60hz subcommands remain available.
set -euo pipefail

HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"
FANCTL="$HOME/.config/quickintosh/hypr/fan-control.sh"
FANCFG="$HOME/.config/quickintosh/fan-curve.json"
STATE_FILE="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/quickintosh-power-mode"
CMD="${1:-toggle}"
ARG="${2:-}"

current_profile() {
    local v="balanced"
    if [ -r "$STATE_FILE" ]; then
        v="$(tr -d '[:space:]' < "$STATE_FILE" 2>/dev/null || echo balanced)"
    else
        # After a restart: the fan mode is what stays, and what the power limits follow.
        case "$(jq -r 'if .mode == "max" then .before_boost.mode else .mode end // "" | ascii_downcase' "$FANCFG" 2>/dev/null || true)" in
            silent)      v="power-saver" ;;
            performance) v="performance" ;;
        esac
        # Not over a mode that was set in this moment.
        (set -C; echo "$v" > "$STATE_FILE") 2>/dev/null || true
    fi
    case "$v" in
        eco|power-saver) echo "power-saver" ;;
        performance)     echo "performance" ;;
        *)               echo "balanced" ;;
    esac
}

# Change only the refresh rate of the built-in panel: keep its place in a multi-monitor
# layout, its scale and its rotation. $1 is the rate asked for: the panel's own mode nearest to
# it is used (60.03 and 40.02 Hz on the HP ENVY 13), at the resolution it has now.
set_refresh() {
    local rule
    rule="$("$HYPRCTL" monitors -j 2>/dev/null | jq -r --argjson hz "$1" '
        first(.[] | select(.name | test("^(eDP|LVDS|DSI)")))
        | "\(.width)x\(.height)@" as $size
        | ([.availableModes[]? | select(startswith($size)) | rtrimstr("Hz")
            | {mode: ., off: ((split("@")[1] | tonumber) - $hz | fabs)}]
           | sort_by(.off) | first // empty | select(.off < 5) | .mode) as $mode
        | "output = \"\(.name)\", mode = \"\($mode)\", position = \"\(.x)x\(.y)\", scale = \(.scale), transform = \(.transform // 0)"
    ' 2>/dev/null || true)"
    if [ -z "$rule" ]; then
        echo "power-profile: the built-in display is off or has no $1 Hz mode" >&2
        return 1
    fi
    "$HYPRCTL" eval "hl.monitor({ $rule })" >/dev/null 2>&1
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
        40|40hz) set_refresh 40 ;;
        60|60hz) set_refresh 60 ;;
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
    *)
        echo "Usage: $0 [toggle|status|power-saver|balanced|performance|40hz|60hz|set <profile>]" >&2
        exit 2
        ;;
esac
