#!/bin/sh
# Idle actions invoked by quickintosh-idled (ext-idle-notify-v1): ACTION [power]
# Without "power" the action is one for battery, and does nothing when plugged into AC. With it, it
# is one the owner asked for on AC (Settings > Automatic Locking), and does nothing on battery.
set -eu

ACTION="${1:-}"
FOR="${2:-battery}"
POWER_DIR="${QI_POWER_SUPPLY_DIR:-/sys/class/power_supply}"
RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
PREV_BRIGHT="$RUNTIME/mac-idle-prev-brightness"
BRIGHTCTL="$(command -v brightnessctl || echo /usr/bin/brightnessctl)"
HELPERD="$HOME/.local/bin/quickintosh-helperd"
HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"
BACKLIGHT=intel_backlight
# This script locks the screen: a missing helper file must not stop it.
if [ -r "${0%/*}/find-device.sh" ]; then . "${0%/*}/find-device.sh"; find_backlight; fi

held_back() {
    [ -f "$RUNTIME/quickintosh-caffeine" ] && return 0
    if [ "$FOR" = power ]; then ! on_ac; else on_ac; fi
}

on_ac() {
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

PLAYERCTL="$HOME/.local/share/quickintosh/bin/playerctl"
limited() { if command -v timeout >/dev/null 2>&1; then timeout 3 "$@"; else "$@"; fi; }

# live_streams sink-inputs|source-outputs: the programs that play or record right now, one per
# line. The EQ and noise filters of PipeWire (node.link-group) are always there and do not count,
# nor do meters and visualizers, which record an output (stream.capture.sink, stream.monitor).
live_streams() {
    # shellcheck disable=SC2016 # $p is a jq variable
    LC_ALL=C.UTF-8 limited pactl -f json list "$1" 2>/dev/null | jq -r '
        .[] | select((.corked or .mute) | not) | .properties as $p
        | select($p["node.link-group"] == null and $p["node.passive"] != "true"
                 and $p["stream.capture.sink"] != "true" and $p["stream.monitor"] != "true")
        | $p["application.process.id"] // $p["application.name"] // empty' 2>/dev/null
}

# A call: one program both plays and records. An open microphone alone does not count, or a
# program that forgot to close it would keep the laptop from ever locking.
in_call() {
    recording="$(live_streams source-outputs)" || return 1
    [ -n "$recording" ] || return 1
    heard="$(live_streams sink-inputs)" || return 1
    [ -n "$heard" ] && printf '%s\n' "$recording" | grep -qxF -- "$heard"
}

# Music: a player says it is playing, and something is heard. Not every open stream, because many
# programs keep a silent one.
music_playing() {
    limited "$PLAYERCTL" -a status 2>/dev/null | grep -qx Playing && [ -n "$(live_streams sink-inputs)" ]
}

battery_critical() {
    command -v find_battery >/dev/null 2>&1 || return 1
    find_battery
    read_attr "$BATTERY/capacity"
    case "$ATTR" in ''|*[!0-9]*) return 1 ;; esac
    [ "$ATTR" -le 10 ]
}

# may_wait: exit code 75 means "not now, ask again later". Only a quickintosh-idled that sets
# QI_IDLE_RETRY does ask again; for an older one the stage would be lost. Never on a nearly empty battery.
may_wait() {
    [ "${QI_IDLE_RETRY:-0}" = 1 ] && command -v pactl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 &&
        ! battery_critical
}

suspend_now() {
    systemctl suspend-then-hibernate >/dev/null 2>&1 && return 0
    # Without a swap to hibernate to, logind offers plain suspend only.
    case "$(limited busctl --system call org.freedesktop.login1 /org/freedesktop/login1 \
        org.freedesktop.login1.Manager CanSuspendThenHibernate 2>/dev/null)" in
        *'"na"'*) systemctl suspend >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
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
            if "$BRIGHTCTL" -d "$BACKLIGHT" set "${PREV}%" >/dev/null 2>&1; then
                publish_automatic_brightness "$PREV"
            fi
            ;;
    esac
}

case "$ACTION" in
    dim)
        held_back && exit 0
        if may_wait && in_call; then exit 75; fi
        CUR="$("$BRIGHTCTL" -d "$BACKLIGHT" -m 2>/dev/null | head -n1 | cut -d, -f4 | tr -d '%')"
        case "$CUR" in ''|*[!0-9]*) exit 0 ;; esac
        if [ "$CUR" -gt 22 ]; then
            printf '%s\n' "$CUR" > "$PREV_BRIGHT"
            if "$BRIGHTCTL" -d "$BACKLIGHT" set 20% >/dev/null 2>&1; then
                publish_automatic_brightness 20
            fi
        fi
        ;;
    undim)
        restore_brightness
        ;;
    lock)
        held_back && exit 0
        if may_wait && in_call; then exit 75; fi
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
        held_back && exit 0
        if may_wait && { in_call || music_playing; }; then exit 75; fi
        # Refused, e.g. by a program that blocks sleep during an update: try again later.
        suspend_now || [ "${QI_IDLE_RETRY:-0}" != 1 ] || exit 75
        ;;
esac
