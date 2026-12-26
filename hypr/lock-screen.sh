#!/usr/bin/env bash
# Lock with hyprlock (Touch ID + password); fall back to the Quickintosh lock without it.
set -u
RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
HELPERD="$HOME/.local/bin/quickintosh-helperd"
QI_BIN="$HOME/.local/share/quickintosh/bin"
CACHE="$HOME/.cache/quickintosh"
HYPRLOCK="${QI_HYPRLOCK:-/usr/bin/hyprlock}" # overridden by tests
MAX_CRASHES=3 # in a row, each within a minute of its start

log() { echo "lock-screen: $*" >&2; logger -t quickintosh-lock -- "$*" 2>/dev/null || true; }

# Quickshell's own lock screen (upstream LockScreen.qml, not this script again). `rice-shell`
# exits 0 even when the shell is not running, so ask the shell whether it really locked.
shell_lock() {
    "$QI_BIN/rice-shell" action lock >/dev/null 2>&1 9>&-
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        case "$("$QI_BIN/quickintosh" ipc call lock isLocked 2>/dev/null 9>&-)" in *true*) return 0 ;; esac
        sleep 0.3 # it waits up to 1.5 s for the wallpaper
    done
    log "the Quickintosh lock did not start either"
    return 1
}

# Idle, lid and Ctrl+Cmd+Q can fire together: only the first caller gets the lock. The kernel
# drops it when this script ends, however it ends. Without a lock file, still lock the screen.
if { exec 9>"$RUNTIME/quickintosh-lock-screen.lock"; } 2>/dev/null && command -v flock >/dev/null 2>&1; then
    flock -n 9 || exit 0
fi
pgrep -x hyprlock >/dev/null 2>&1 && exit 0

if [ ! -x "$HYPRLOCK" ]; then
    log "$HYPRLOCK is missing, using the Quickintosh lock"
    shell_lock
    exit
fi

# Sync lockscreen wallpaper from Quickintosh shell-config.json
mkdir -p "$CACHE"
WP="$(jq -r '.wallpaper.lockscreenPath // .wallpaper.path // empty' "$HOME/.config/quickintosh/shell-config.json" 2>/dev/null || true)"
DEFAULT_WP="$HOME/Pictures/Wallpapers/misty-evergreen-1080p.jpg"
# hyprlock shows pictures only. Of a video or another format it gets the first frame, made once; the lock
# waits for that for a moment and otherwise keeps the picture it had.
still() {
    local name
    name="$CACHE/lock-still-$(printf '%s %s' "$1" "$(stat -c %Y "$1" 2>/dev/null)" | cksum | cut -d' ' -f1).png"
    if [ ! -s "$name" ]; then
        timeout 4 ffmpeg -v error -nostdin -i "$1" -frames:v 1 -vf "scale='min(3840,iw)':-2" -f image2 -c:v png -y "$name.new" </dev/null >/dev/null 2>&1 9>&- \
            && [ -s "$name.new" ] || { rm -f "$name.new"; return 1; }
        rm -f "$CACHE"/lock-still-*.png
        mv -f "$name.new" "$name"
    fi
    echo "$name"
}
if [ -n "$WP" ] && [ -f "$WP" ]; then
    shopt -s nocasematch
    case "$WP" in
        *.png | *.jpg | *.jpeg | *.jfif | *.webp | *.jxl | *.avif | *.bmp) ;;
        *) WP="$(still "$WP" || true)" ;;
    esac
    shopt -u nocasematch
fi
if [ -n "$WP" ] && [ -f "$WP" ]; then
    ln -sfn "$WP" "$CACHE/lock-wallpaper"
elif [ ! -e "$CACHE/lock-wallpaper" ] && [ -f "$DEFAULT_WP" ]; then
    ln -sfn "$DEFAULT_WP" "$CACHE/lock-wallpaper"
fi

# What Settings says about the lock screen, for the labels of hyprlock.
setting() { [ "$(jq -r "$2" "$HOME/.config/quickintosh/$1" 2>/dev/null)" = "$3" ]; }
flag() { if "${@:2}"; then touch "$RUNTIME/$1"; else rm -f "$RUNTIME/$1"; fi; }
flag quickintosh-lock-no-player setting shell-config.json .lockscreen.showMediaPlayer false
flag quickintosh-lock-no-network setting core/settings-preferences.json .profile.showLockNetwork false
rm -f "$RUNTIME/quickintosh-lock-message"
if setting shell-config.json .lockscreen.showOwnerMessage true; then
    # As Pango markup, where a bare & or < makes the whole label vanish.
    jq -r '.lockscreen.ownerMessage // "" | gsub("[[:cntrl:]]+"; " ") | @html' "$HOME/.config/quickintosh/shell-config.json" \
        > "$RUNTIME/quickintosh-lock-message" 2>/dev/null
fi

# Pre-seed Frame-0 Apple Wi-Fi and Battery icon symlinks so hyprlock shows live icons immediately
STATUS_SH="$HOME/.config/quickintosh/hypr/lock-status.sh"
if [ -x "$STATUS_SH" ]; then
    for kind in wifi bat; do
        icon="$("$STATUS_SH" "$kind-icon" 2>/dev/null || true)"
        # No battery: no icon, not the one of an earlier machine.
        if [ -n "$icon" ]; then ln -sfn "$icon" "$CACHE/lock-$kind-icon.png"; else rm -f "$CACHE/lock-$kind-icon.png"; fi
    done
fi

# The clock is hyprlock's own $TIME. It learns the time zone from where /etc/localtime points and
# ends with an uncaught C++ exception when that is no link: a clock in UTC is better than no lock.
if [ -z "${TZ:-}" ] && [ ! -L "${QI_LOCALTIME:-/etc/localtime}" ]; then export TZ=UTC; fi

trap 'rm -f "$RUNTIME/quickintosh-lock-active" "$RUNTIME/quickintosh-touchid-status"' EXIT
crashes=0
status=0
while :; do
    touch "$RUNTIME/quickintosh-lock-active"
    printf '<span weight="medium">Touch ID or Enter Password</span>\n' > "$RUNTIME/quickintosh-touchid-status"
    started=$SECONDS
    env -u LD_LIBRARY_PATH -u LD_PRELOAD "$HYPRLOCK" 9>&-
    rc=$?
    [ "$rc" -eq 0 ] && break
    # hyprlock died without unlocking. The compositor keeps the session locked with nothing to
    # type into, so start it again (needs misc:allow_session_lock_restore). If it keeps dying
    # (bad config, broken GPU driver), hand over to the shell's lock instead of looping.
    [ $((SECONDS - started)) -ge 60 ] && crashes=0
    crashes=$((crashes + 1))
    limit=$MAX_CRASHES
    # It never got as far as locking, so the desktop is exposed: only one more try.
    if [ -x "$HELPERD" ] && ! "$HELPERD" --session-locked >/dev/null 2>&1; then limit=2; fi
    log "hyprlock exited with $rc (crash $crashes of $limit)"
    if [ "$crashes" -ge "$limit" ]; then
        shell_lock || status=1
        break
    fi
    sleep 0.3
done
# quickintosh-ambientd does not look through the camera while the lock screen is up and tries
# again only every 30 s: ask now, or the room that changed meanwhile shows that long.
"$HOME/.local/bin/quickintosh-ambientd" --send sample >/dev/null 2>&1 || true
"$QI_BIN/hyprctl" eval 'hl.dispatch(hl.dsp.dpms({ action = "enable" }))' >/dev/null 2>&1 || true
exit "$status"
