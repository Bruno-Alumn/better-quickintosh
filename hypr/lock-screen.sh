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

# Sync lockscreen wallpaper from Quickintosh shell-config.json
picture() {
    mkdir -p "$CACHE"
    WP="$(jq -r '.wallpaper.lockscreenPath // .wallpaper.path // empty' "$HOME/.config/quickintosh/shell-config.json" 2>/dev/null || true)"
    DEFAULT_WP="$HOME/Pictures/Wallpapers/misty-evergreen-1080p.jpg"
    # hyprlock shows pictures only. Of a video or another format it gets the first frame. That is never made while
    # the lock is waited for, however short it may take: a broken file or a slow disk would keep the desktop open.
    # The shell calls `lock-screen.sh --picture` when the wallpaper changes; a lock without it has the picture before.
    still() {
        echo "$CACHE/lock-still-$(printf '%s %s' "$1" "$(stat -c %Y "$1" 2>/dev/null)" | cksum | cut -d' ' -f1).png"
    }
    make_still() { # FILE STILL
        [ ! -s "$2" ] && [ ! -e "$2.failed" ] || return 0
        if timeout -k 2 30 ffmpeg -v error -nostdin -i "$1" -frames:v 1 -vf "scale='min(3840,iw)':-2" -f image2 -c:v png -y "$2.$$.new" </dev/null >/dev/null 2>&1 \
            && [ -s "$2.$$.new" ]; then
            mv -f "$2.$$.new" "$2"
            # The older ones, but not the one that a lock shows in this moment.
            for old in "$CACHE"/lock-still-*.png "$CACHE"/lock-still-*.failed; do
                [ "$old" = "$2" ] || [ "$old" = "$(readlink "$CACHE/lock-wallpaper")" ] || rm -f "$old"
            done
        else
            rm -f "$2.$$.new"
            command -v ffmpeg >/dev/null 2>&1 && touch "$2.failed"
        fi
    }
    if [ -n "$WP" ] && [ -f "$WP" ]; then
        shopt -s nocasematch
        case "$WP" in
            *.png | *.jpg | *.jpeg | *.jfif | *.webp | *.jxl | *.avif | *.bmp) ;;
            *)
                STILL="$(still "$WP")"
                if [ "${1:-}" = --picture ]; then
                    make_still "$WP" "$STILL"
                elif [ ! -s "$STILL" ]; then
                    make_still "$WP" "$STILL" </dev/null >/dev/null 2>&1 9>&- &
                fi
                if [ -s "$STILL" ]; then WP="$STILL"; else WP=""; fi
                ;;
        esac
        shopt -u nocasematch
    fi
    if [ -n "$WP" ] && [ -f "$WP" ]; then
        ln -sfn "$WP" "$CACHE/lock-wallpaper"
    elif [ ! -e "$CACHE/lock-wallpaper" ] && [ -f "$DEFAULT_WP" ]; then
        ln -sfn "$DEFAULT_WP" "$CACHE/lock-wallpaper"
    fi
}
if [ "${1:-}" = --picture ]; then
    picture --picture
    exit 0
fi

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

picture "${1:-}"

# What Settings says about the lock screen, for the labels of hyprlock.
setting() { [ "$(jq -r "$2" "$HOME/.config/quickintosh/$1" 2>/dev/null)" = "$3" ]; }
flag() { if "${@:2}"; then touch "$RUNTIME/$1"; else rm -f "$RUNTIME/$1"; fi; }
flag quickintosh-lock-no-player setting shell-config.json .lockscreen.showMediaPlayer false
flag quickintosh-lock-no-network setting core/settings-preferences.json .profile.showLockNetwork false
# The language of the shell, for the date, the texts below and the hints of quickintosh-helperd.
LANGUAGE_SET="$(jq -r '.general.language | strings' "$HOME/.config/quickintosh/shell-config.json" 2>/dev/null)"
case "${LANGUAGE_SET:-${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}}" in
    es*) LOCK_LANG=es ;;
    pt*) LOCK_LANG=pt ;;
    *) LOCK_LANG=en ;;
esac
echo "$LOCK_LANG" > "$RUNTIME/quickintosh-lock-language" 2>/dev/null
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

# $TIME has 24 hours, and $TIME12 is "09:41 PM". With a 12-hour clock in the menu bar, hyprlock gets a
# copy of its configuration whose clock says 9:41. The texts of the password field are translated in such a copy
# too. Without the copy, or after a crash, it uses its own file.
OWN_CONF=()
CHANGES=()
CONF="$HOME/.config/hypr/hyprlock.conf"
if [ "$(jq -r '.topbar.clockFormat | strings | test("H") | not' "$HOME/.config/quickintosh/shell-config.json" 2>/dev/null)" = true ]; then
    CHANGES+=(-e "s|^( *text = )(<span [^>]*>)[$]TIME</span>\$|\1cmd[update:2000] LC_ALL=C date +'\2%-I:%M</span>'|")
fi
READY="Touch ID or Enter Password"
translate() { # READY PASSWORD AGAIN
    READY="$1"
    CHANGES+=(-e "s|>Touch ID or Enter Password<|>$1<|" -e "s|>Enter Password<|>$2<|" -e "s|>Try Again \(|>$3 (|")
}
case "$LOCK_LANG" in
    es) translate "Touch ID o introducir contraseña" "Introducir contraseña" "Inténtalo de nuevo" ;;
    pt) translate "Touch ID ou digite a senha" "Digite a senha" "Tente novamente" ;;
esac
if [ "${#CHANGES[@]}" -gt 0 ] && sed -E "${CHANGES[@]}" "$CONF" > "$RUNTIME/quickintosh-hyprlock.conf" 2>/dev/null \
    && ! cmp -s "$CONF" "$RUNTIME/quickintosh-hyprlock.conf"; then
    OWN_CONF=(--config "$RUNTIME/quickintosh-hyprlock.conf")
fi

trap 'rm -f "$RUNTIME/quickintosh-hyprlock.conf" "$RUNTIME/quickintosh-lock-active" "$RUNTIME/quickintosh-touchid-status"' EXIT
crashes=0
status=0
while :; do
    touch "$RUNTIME/quickintosh-lock-active"
    printf '<span weight="medium">%s</span>\n' "$READY" > "$RUNTIME/quickintosh-touchid-status"
    started=$SECONDS
    env -u LD_LIBRARY_PATH -u LD_PRELOAD "$HYPRLOCK" ${OWN_CONF[@]+"${OWN_CONF[@]}"} 9>&-
    rc=$?
    [ "$rc" -eq 0 ] && break
    OWN_CONF=()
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
rm -f "$RUNTIME/quickintosh-lock-active" # the shell waits for this to go on
# quickintosh-ambientd does not look through the camera while the lock screen is up and tries
# again only every 30 s: ask now, or the room that changed meanwhile shows that long.
"$HOME/.local/bin/quickintosh-ambientd" --send sample >/dev/null 2>&1 || true
"$QI_BIN/hyprctl" eval 'hl.dispatch(hl.dsp.dpms({ action = "enable" }))' >/dev/null 2>&1 || true
exit "$status"
