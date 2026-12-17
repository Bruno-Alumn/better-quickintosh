#!/usr/bin/env bash
# Authentic macOS Lock Screen top-right status helpers (Official Apple SF Symbols + SF Pro labels)
# Usage: lock-status.sh [kb|pct|wifi-icon|bat-icon]
HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"
[ -x "$HYPRCTL" ] || HYPRCTL="$(command -v hyprctl || echo hyprctl)"
ICON_DIR="$HOME/.local/share/quickintosh/apple-icons"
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
        if [ "$st" = "Charging" ] || [ "$ac" = "1" ]; then
            printf '%s/battery-charging.png\n' "$ICON_DIR"
        elif [ "$cap" -ge 88 ]; then printf '%s/battery-100.png\n' "$ICON_DIR"
        elif [ "$cap" -ge 63 ]; then printf '%s/battery-75.png\n' "$ICON_DIR"
        elif [ "$cap" -ge 38 ]; then printf '%s/battery-50.png\n' "$ICON_DIR"
        elif [ "$cap" -ge 13 ]; then printf '%s/battery-25.png\n' "$ICON_DIR"
        else                         printf '%s/battery-0.png\n' "$ICON_DIR"
        fi
        ;;
esac
