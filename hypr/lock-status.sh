#!/usr/bin/env bash
# Authentic macOS Lock Screen top-right status helpers (Apple icons + SF Pro labels)
# Usage: lock-status.sh [kb|pct|wifi-icon|bat-icon]
HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"
[ -x "$HYPRCTL" ] || HYPRCTL="$(command -v hyprctl || echo hyprctl)"
ICON_DIR="$HOME/.local/share/quickintosh/lock-icons"
MODE="${1:-kb}"

case "$MODE" in
    kb)
        keymap="$("$HYPRCTL" devices -j 2>/dev/null | jq -r '[.keyboards[] | select(.main == true) | .active_keymap][0] // empty' 2>/dev/null || true)"
        case "$keymap" in
            *Spanish*|*Español*) kb="ES" ;;
            *English*US*)        kb="US" ;;
            *English*UK*)        kb="UK" ;;
            *French*)            kb="FR" ;;
            *German*)            kb="DE" ;;
            "")                  kb="ES" ;;
            *)                   kb="$(printf '%.2s' "$keymap" | tr '[:lower:]' '[:upper:]')" ;;
        esac
        printf '<span weight="semibold">%s</span>\n' "$kb"
        ;;
    pct)
        cap=$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null || echo "")
        [ -n "$cap" ] && printf '<span weight="medium">%s%%</span>\n' "$cap"
        ;;
    wifi-icon)
        wifi_up=0
        for iface in /sys/class/net/wl*; do
            [ -e "$iface/operstate" ] || continue
            if [ "$(cat "$iface/operstate" 2>/dev/null)" = "up" ]; then
                wifi_up=1
            fi
            break
        done
        if [ "$wifi_up" = "1" ]; then
            printf '%s/wifi-on.png\n' "$ICON_DIR"
        else
            printf '%s/wifi-off.png\n' "$ICON_DIR"
        fi
        ;;
    bat-icon)
        cap=$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null || echo "100")
        st=$(cat /sys/class/power_supply/BAT0/status 2>/dev/null || echo "")
        ac=$(cat /sys/class/power_supply/ADP1/online 2>/dev/null || echo "0")
        if   [ "$cap" -ge 95 ]; then lvl="100"
        elif [ "$cap" -ge 85 ]; then lvl="090"
        elif [ "$cap" -ge 75 ]; then lvl="080"
        elif [ "$cap" -ge 65 ]; then lvl="070"
        elif [ "$cap" -ge 55 ]; then lvl="060"
        elif [ "$cap" -ge 45 ]; then lvl="050"
        elif [ "$cap" -ge 35 ]; then lvl="040"
        elif [ "$cap" -ge 25 ]; then lvl="030"
        elif [ "$cap" -ge 15 ]; then lvl="020"
        elif [ "$cap" -ge 5 ];  then lvl="010"
        else                         lvl="000"
        fi
        if [ "$st" = "Charging" ] || [ "$ac" = "1" ]; then
            printf '%s/battery-%s-charging.png\n' "$ICON_DIR" "$lvl"
        else
            printf '%s/battery-%s.png\n' "$ICON_DIR" "$lvl"
        fi
        ;;
esac
