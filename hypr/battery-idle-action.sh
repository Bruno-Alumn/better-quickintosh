#!/bin/sh
# Battery-only idle actions invoked by quickintosh-idled (ext-idle-notify-v1).
# Never dims, blanks, locks, or sleeps when plugged into AC (ADP1/online == 1).
set -eu

ACTION="${1:-}"
AC_FILE="/sys/class/power_supply/ADP1/online"
RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
PREV_BRIGHT="$RUNTIME/mac-idle-prev-brightness"
BRIGHTCTL="/usr/bin/brightnessctl"
HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"

on_ac() {
    [ -f "$RUNTIME/quickintosh-caffeine" ] && return 0
    [ -r "$AC_FILE" ] && [ "$(cat "$AC_FILE" 2>/dev/null || echo 0)" = "1" ]
}

case "$ACTION" in
    dim)
        on_ac && exit 0
        CUR="$("$BRIGHTCTL" -c backlight -m 2>/dev/null | head -n1 | cut -d, -f4 | tr -d '%')"
        if [ -n "$CUR" ] && [ "$CUR" -gt 22 ]; then
            printf '%s\n' "$CUR" > "$PREV_BRIGHT"
            "$BRIGHTCTL" -c backlight set 20% >/dev/null 2>&1 || true
        fi
        ;;
    undim)
        if [ -r "$PREV_BRIGHT" ]; then
            PREV="$(cat "$PREV_BRIGHT" 2>/dev/null || true)"
            rm -f "$PREV_BRIGHT"
            [ -n "$PREV" ] && "$BRIGHTCTL" -c backlight set "${PREV}%" >/dev/null 2>&1 || true
        fi
        ;;
    lock)
        on_ac && exit 0
        if ! pgrep -x hyprlock >/dev/null 2>&1; then
            "$HOME/.config/quickintosh/hypr/lock-screen.sh" >/dev/null 2>&1 &
        fi
        HELPERD="$HOME/.local/bin/quickintosh-helperd"
        LOCKED=0
        for _ in 1 2 3 4 5 6 7 8 9 10; do
            if ([ -x "$HELPERD" ] && "$HELPERD" --session-locked >/dev/null 2>&1) || pgrep -x hyprlock >/dev/null 2>&1; then
                LOCKED=1
                break
            fi
            sleep 0.25
        done
        if [ "$LOCKED" = "1" ]; then
            "$HYPRCTL" eval 'hl.dispatch(hl.dsp.dpms({ action = "disable" }))' >/dev/null 2>&1 || true
        fi
        ;;
    wake)
        "$HYPRCTL" eval 'hl.dispatch(hl.dsp.dpms({ action = "enable" }))' >/dev/null 2>&1 || true
        if [ -r "$PREV_BRIGHT" ]; then
            PREV="$(cat "$PREV_BRIGHT" 2>/dev/null || true)"
            rm -f "$PREV_BRIGHT"
            [ -n "$PREV" ] && "$BRIGHTCTL" -c backlight set "${PREV}%" >/dev/null 2>&1 || true
        fi
        ;;
    sleep)
        on_ac && exit 0
        systemctl suspend-then-hibernate >/dev/null 2>&1 || true
        ;;
esac
