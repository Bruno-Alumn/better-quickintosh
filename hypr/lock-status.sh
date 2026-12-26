#!/usr/bin/env bash
# Authentic macOS Lock Screen top-right status helpers (Official Apple SF Symbols + SF Pro labels)
# Usage: lock-status.sh [kb|pct|wifi-icon|bat-icon]
# hyprlock runs this on a timer for as long as the screen is locked: except for `kb`, use only
# shell built-ins, so that a tick stays one process.
ICON_DIR="$HOME/.local/share/quickintosh/apple-icons"
. "${BASH_SOURCE[0]%/*}/find-device.sh"

case "${1:-kb}" in
    kb)
        HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"
        [ -x "$HYPRCTL" ] || HYPRCTL="$(command -v hyprctl || echo hyprctl)"
        devices="$("$HYPRCTL" devices -j 2>/dev/null || true)"
        # "layout" holds the XKB codes of all layouts ("es,us"). A keyboard without an active one
        # prints a bare `none`, which is not JSON.
        kb="$(jq -r '
            first(.keyboards[] | select(.main == true))
            | (((.layout // "") | split(","))[.active_layout_index // 0] // "") as $code
            | (.active_keymap // "") as $name
            | if $code == "gb" then "UK"
              elif ($code | test("^[a-z]{2}")) then $code[0:2] | ascii_upcase
              elif $name | test("English.*UK") then "UK"
              elif $name | test("English.*US") then "US"
              elif $name | test("Spanish") then "ES"
              elif $name | test("German") then "DE"
              else $name[0:2] | ascii_upcase end
        ' <<< "${devices//: none,/: null,}" 2>/dev/null || true)"
        case "$kb" in [A-Z][A-Z]) ;; *) kb="ES" ;; esac
        printf '<span weight="semibold">%s</span>\n' "$kb"
        ;;
    pct)
        find_battery
        read_attr "$BATTERY/capacity"
        [ -z "$ATTR" ] || printf '<span weight="medium">%s%%</span>\n' "$ATTR"
        ;;
    wifi-icon)
        [ ! -e "${XDG_RUNTIME_DIR:-/nowhere}/quickintosh-lock-no-network" ] || exit 0 # Settings > Appearance
        icon=wifi-off
        for iface in "$QI_SYS"/class/net/wl*; do
            read_attr "$iface/operstate"
            if [ "$ATTR" = up ]; then icon=wifi-on; break; fi
        done
        printf '%s/%s.png\n' "$ICON_DIR" "$icon"
        ;;
    bat-icon)
        # Nothing at all without a battery: lock-screen.sh then shows no icon.
        find_battery
        read_attr "$BATTERY/capacity"
        cap="$ATTR"
        case "$cap" in ''|*[!0-9]*) exit 0 ;; esac
        read_attr "$BATTERY/status"
        if [ "$ATTR" = "Charging" ]; then icon=battery-charging
        elif [ "$cap" -ge 88 ]; then icon=battery-100
        elif [ "$cap" -ge 63 ]; then icon=battery-75
        elif [ "$cap" -ge 38 ]; then icon=battery-50
        elif [ "$cap" -ge 13 ]; then icon=battery-25
        else                         icon=battery-0
        fi
        printf '%s/%s.png\n' "$ICON_DIR" "$icon"
        ;;
esac
