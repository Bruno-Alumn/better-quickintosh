#!/usr/bin/env bash
# Lock with hyprlock (Touch ID + password); fall back to the Quickintosh lock without it.
set -u
RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
HELPERD="$HOME/.local/bin/quickintosh-helperd"
QI_BIN="$HOME/.local/share/quickintosh/bin"
CACHE="$HOME/.cache/quickintosh"

# Idle, lid and Ctrl+Cmd+Q can fire together: only the first caller gets the lock. The kernel
# drops it when this script ends, however it ends.
exec 9>"$RUNTIME/quickintosh-lock-screen.lock"
if command -v flock >/dev/null 2>&1; then
    flock -n 9 || exit 0
fi
pgrep -x hyprlock >/dev/null 2>&1 && exit 0

if [ ! -x /usr/bin/hyprlock ]; then
    exec "$QI_BIN/rice-shell" action lock 9>&-
fi

# Sync lockscreen wallpaper from Quickintosh shell-config.json
mkdir -p "$CACHE"
WP="$(jq -r '.wallpaper.lockscreenPath // .wallpaper.path // empty' "$HOME/.config/quickintosh/shell-config.json" 2>/dev/null || true)"
DEFAULT_WP="$HOME/Pictures/Wallpapers/misty-evergreen-1080p.jpg"
if [ -n "$WP" ] && [ -f "$WP" ]; then
    ln -sfn "$WP" "$CACHE/lock-wallpaper"
elif [ ! -e "$CACHE/lock-wallpaper" ] && [ -f "$DEFAULT_WP" ]; then
    ln -sfn "$DEFAULT_WP" "$CACHE/lock-wallpaper"
fi

# Pre-seed Frame-0 Apple Wi-Fi and Battery icon symlinks so hyprlock shows live icons immediately
STATUS_SH="$HOME/.config/quickintosh/hypr/lock-status.sh"
if [ -x "$STATUS_SH" ]; then
    for kind in wifi bat; do
        icon="$("$STATUS_SH" "$kind-icon" 2>/dev/null || true)"
        [ -n "$icon" ] && ln -sfn "$icon" "$CACHE/lock-$kind-icon.png"
    done
fi

trap 'rm -f "$RUNTIME/quickintosh-lock-active" "$RUNTIME/quickintosh-touchid-status"' EXIT
tries=0
while :; do
    touch "$RUNTIME/quickintosh-lock-active"
    printf '<span weight="medium">Touch ID or Enter Password</span>\n' > "$RUNTIME/quickintosh-touchid-status"
    env -u LD_LIBRARY_PATH -u LD_PRELOAD /usr/bin/hyprlock 9>&-
    rc=$?
    [ "$rc" -eq 0 ] && break
    # hyprlock died without unlocking. The compositor keeps the session locked with nothing to
    # type into, so start it again (needs misc:allow_session_lock_restore).
    tries=$((tries + 1))
    [ "$tries" -ge 5 ] && break
    if [ -x "$HELPERD" ] && ! "$HELPERD" --session-locked >/dev/null 2>&1; then
        # It never got as far as locking: one more try, then the shell's own lock.
        if [ "$tries" -ge 2 ]; then
            "$QI_BIN/rice-shell" action lock 9>&-
            break
        fi
    fi
    sleep 0.3
done
"$QI_BIN/hyprctl" eval 'hl.dispatch(hl.dsp.dpms({ action = "enable" }))' >/dev/null 2>&1 || true
