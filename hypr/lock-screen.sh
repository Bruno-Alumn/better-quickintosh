#!/usr/bin/env bash
set -u
if pgrep -x hyprlock >/dev/null 2>&1; then
    exit 0
fi

# Sync lockscreen wallpaper from Quickintosh shell-config.json
mkdir -p "$HOME/.cache/quickintosh"
WP="$(jq -r '.wallpaper.lockscreenPath // .wallpaper.path // empty' "$HOME/.config/quickintosh/shell-config.json" 2>/dev/null || true)"
if [ -n "$WP" ] && [ -f "$WP" ]; then
    ln -sf "$WP" "$HOME/.cache/quickintosh/lock-wallpaper"
elif [ ! -e "$HOME/.cache/quickintosh/lock-wallpaper" ] && [ -f "$HOME/Pictures/Wallpapers/misty-evergreen-1080p.jpg" ]; then
    ln -sf "$HOME/Pictures/Wallpapers/misty-evergreen-1080p.jpg" "$HOME/.cache/quickintosh/lock-wallpaper"
fi

if [ -x /usr/bin/hyprlock ]; then
    # Pre-seed Frame-0 Apple Wi-Fi and Battery icon symlinks so hyprlock shows live icons immediately
    STATUS_SH="$HOME/.config/quickintosh/hypr/lock-status.sh"
    if [ -x "$STATUS_SH" ]; then
        ln -sf "$("$STATUS_SH" wifi-icon)" "$HOME/.cache/quickintosh/lock-wifi-icon.png" 2>/dev/null || true
        ln -sf "$("$STATUS_SH" bat-icon)" "$HOME/.cache/quickintosh/lock-bat-icon.png" 2>/dev/null || true
    fi
    RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    touch "$RUNTIME/quickintosh-lock-active"
    printf '<span weight="medium">Touch ID or Enter Password</span>\n' > "$RUNTIME/quickintosh-touchid-status"
    trap 'rm -f "$RUNTIME/quickintosh-lock-active" "$RUNTIME/quickintosh-touchid-status"' EXIT
    env -u LD_LIBRARY_PATH -u LD_PRELOAD /usr/bin/hyprlock
    "$HOME/.local/share/quickintosh/bin/hyprctl" eval 'hl.dispatch(hl.dsp.dpms({ action = "enable" }))' >/dev/null 2>&1 || true
else
    "$HOME/.local/share/quickintosh/bin/rice-shell" action lock
fi
