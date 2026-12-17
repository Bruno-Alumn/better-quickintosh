#!/usr/bin/env bash
# Authentic macOS Lock Screen top-right status strip: Input Source · Wi-Fi · Battery
HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"
[ -x "$HYPRCTL" ] || HYPRCTL="$(command -v hyprctl || echo hyprctl)"

cap=$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null || echo "")
st=$(cat /sys/class/power_supply/BAT0/status 2>/dev/null || echo "")
ac=$(cat /sys/class/power_supply/ADP1/online 2>/dev/null || echo "0")

# Live active keyboard layout from Hyprland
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

# Wi-Fi link state (fast zero-fork sysfs check)
wifi_icon=""
for iface in /sys/class/net/wl*; do
    [ -e "$iface/operstate" ] || continue
    if [ "$(cat "$iface/operstate" 2>/dev/null)" = "up" ]; then
        wifi_icon="󰤨"
    else
        wifi_icon="󰤭"
    fi
    break
done

# Battery glyph matching macOS horizontal battery silhouette
bat_icon=""
if [ -n "$cap" ]; then
    if [ "$st" = "Charging" ] || [ "$ac" = "1" ]; then
        bat_icon="󰂄"
    elif [ "$cap" -ge 95 ]; then bat_icon="󰁹"
    elif [ "$cap" -ge 80 ]; then bat_icon="󰂁"
    elif [ "$cap" -ge 60 ]; then bat_icon="󰁿"
    elif [ "$cap" -ge 40 ]; then bat_icon="󰁽"
    elif [ "$cap" -ge 20 ]; then bat_icon="󰁻"
    else                         bat_icon="󰁺"
    fi
fi

parts="<span weight=\"semibold\">${kb}</span>"
if [ -n "$wifi_icon" ]; then
    parts="${parts}   <span font_family=\"JetBrainsMono Nerd Font Propo\" size=\"115%\">${wifi_icon}</span>"
fi
if [ -n "$cap" ]; then
    parts="${parts}   <span weight=\"medium\">${cap}%</span> <span font_family=\"JetBrainsMono Nerd Font Propo\" size=\"118%\">${bat_icon}</span>"
fi
printf '%s\n' "$parts"
