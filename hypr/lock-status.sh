#!/usr/bin/env bash
cap=$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null || echo "")
st=$(cat /sys/class/power_supply/BAT0/status 2>/dev/null || echo "")

# Live active keyboard layout from Hyprland (short code, fallback ES)
keymap="$(hyprctl devices -j 2>/dev/null | jq -r '[.keyboards[] | select(.main == true) | .active_keymap][0] // empty' 2>/dev/null || true)"
case "$keymap" in
    *Spanish*|*Español*) kb="ES" ;;
    *English*US*)        kb="US" ;;
    *English*UK*)        kb="UK" ;;
    *French*)            kb="FR" ;;
    *German*)            kb="DE" ;;
    "")                  kb="ES" ;;
    *)                   kb="$(printf '%.2s' "$keymap" | tr '[:lower:]' '[:upper:]')" ;;
esac

if [ "$st" = "Charging" ]; then
    chg="󱐋 "
else
    chg=""
fi

if [ -n "$cap" ]; then
    printf '<span weight="semibold">%s   ·   %s%s%%</span>\n' "$kb" "$chg" "$cap"
else
    printf '<span weight="semibold">%s</span>\n' "$kb"
fi
