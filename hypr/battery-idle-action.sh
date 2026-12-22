#!/bin/sh
# Battery-only idle actions invoked by quickintosh-idled (ext-idle-notify-v1).
# Never dims, blanks, locks, or sleeps when plugged into AC.
set -eu

ACTION="${1:-}"
POWER_DIR="${QI_POWER_SUPPLY_DIR:-/sys/class/power_supply}"
RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
PREV_BRIGHT="$RUNTIME/mac-idle-prev-brightness"
BRIGHTCTL="$(command -v brightnessctl || echo /usr/bin/brightnessctl)"
HELPERD="$HOME/.local/bin/quickintosh-helperd"
HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"

on_ac() {
    [ -f "$RUNTIME/quickintosh-caffeine" ] && return 0
    # Any mains adapter, whatever the firmware calls it (ADP1, AC, ACAD...).
    for supply in "$POWER_DIR"/*; do
        [ "$(cat "$supply/type" 2>/dev/null || true)" = "Mains" ] || continue
        [ "$(cat "$supply/online" 2>/dev/null || true)" = "1" ] && return 0
    done
    return 1
}

# Locked means the compositor says so. A hyprlock process that is still starting (or failed
# to lock) doesn't count, or the screen would go dark over an unlocked session.
session_locked() {
    if [ -x "$HELPERD" ]; then
        "$HELPERD" --session-locked >/dev/null 2>&1
    else
        pgrep -x hyprlock >/dev/null 2>&1
    fi
}

publish_automatic_brightness() {
    val="$1"
    dir="$RUNTIME/quickintosh-brightness"
    mkdir -p "$dir" 2>/dev/null || return 0
    now="$(date +%s 2>/dev/null || echo 0)"
    # Write in-place (preserving inode for QFileSystemWatcher) and mark automatic so
    # idle dim/undim updates the slider without flashing the manual brightness HUD.
    printf '{"available": true, "value": %s, "backend": "backlight", "automatic": true, "at": %s}\n' "$val" "$now" > "$dir/value.json" 2>/dev/null || true
}

restore_brightness() {
    [ -r "$PREV_BRIGHT" ] || return 0
    PREV="$(cat "$PREV_BRIGHT" 2>/dev/null || true)"
    rm -f "$PREV_BRIGHT"
    case "$PREV" in
        ''|*[!0-9]*) ;;
        *)
            if "$BRIGHTCTL" -c backlight set "${PREV}%" >/dev/null 2>&1; then
                publish_automatic_brightness "$PREV"
            fi
            ;;
    esac
}

case "$ACTION" in
    dim)
        on_ac && exit 0
        CUR="$("$BRIGHTCTL" -c backlight -m 2>/dev/null | head -n1 | cut -d, -f4 | tr -d '%')"
        case "$CUR" in ''|*[!0-9]*) exit 0 ;; esac
        if [ "$CUR" -gt 22 ]; then
            printf '%s\n' "$CUR" > "$PREV_BRIGHT"
            if "$BRIGHTCTL" -c backlight set 20% >/dev/null 2>&1; then
                publish_automatic_brightness 20
            fi
        fi
        ;;
    undim)
        restore_brightness
        ;;
    lock)
        on_ac && exit 0
        if ! session_locked; then
            "$HOME/.config/quickintosh/hypr/lock-screen.sh" >/dev/null 2>&1 &
        fi
        LOCKED=0
        for _ in 1 2 3 4 5 6 7 8 9 10; do
            if session_locked; then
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
        restore_brightness
        ;;
    sleep)
        on_ac && exit 0
        systemctl suspend-then-hibernate >/dev/null 2>&1 || true
        ;;
esac
