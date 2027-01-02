#!/usr/bin/env bash
# Authentic macOS Lock Screen top-right status helpers (Official Apple SF Symbols + SF Pro labels)
# Usage: lock-status.sh [kb|date|pct|wifi-icon|bat-icon]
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
        case "$kb" in [A-Z][A-Z]) ;; *) exit 0 ;; esac # unknown: no name rather than a wrong one
        printf '<span weight="semibold">%s</span>\n' "$kb"
        ;;
    date)
        # Not by LC_TIME: a language of Settings need not be one that the system has a locale for.
        read_attr "${XDG_RUNTIME_DIR:-/nowhere}/quickintosh-lock-language"
        LC_ALL=C printf -v today '%(%w %-d %-m %A %B)T' -1 2>/dev/null || today="$(LC_ALL=C date +'%w %-d %-m %A %B')"
        read -r weekday day month english_day english_month <<< "$today"
        case "$ATTR" in
            es)
                days=(domingo lunes martes miércoles jueves viernes sábado)
                months=(enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre)
                text="${days[weekday]}, $day de ${months[month - 1]}"
                ;;
            pt)
                days=(domingo segunda-feira terça-feira quarta-feira quinta-feira sexta-feira sábado)
                months=(janeiro fevereiro março abril maio junho julho agosto setembro outubro novembro dezembro)
                text="${days[weekday]}, $day de ${months[month - 1]}"
                ;;
            *) text="$english_day, $english_month $day" ;;
        esac
        printf '<span weight="semibold" letter_spacing="256">%s</span>\n' "$text"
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
