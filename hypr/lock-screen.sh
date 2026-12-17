#!/usr/bin/env bash
set -u
if pgrep -x hyprlock >/dev/null 2>&1; then
    exit 0
fi

# Sync lockscreen wallpaper from Quickintosh shell-config.json
mkdir -p /home/hotpe/.cache/quickintosh
WP="$(jq -r '.wallpaper.lockscreenPath // .wallpaper.path // empty' /home/hotpe/.config/quickintosh/shell-config.json 2>/dev/null || true)"
if [ -n "$WP" ] && [ -f "$WP" ]; then
    ln -sf "$WP" /home/hotpe/.cache/quickintosh/lock-wallpaper
elif [ ! -e /home/hotpe/.cache/quickintosh/lock-wallpaper ] && [ -f /home/hotpe/Pictures/Wallpapers/misty-evergreen-1080p.jpg ]; then
    ln -sf /home/hotpe/Pictures/Wallpapers/misty-evergreen-1080p.jpg /home/hotpe/.cache/quickintosh/lock-wallpaper
fi

if [ -x /usr/bin/hyprlock ]; then
    touch /tmp/quickintosh-lock-active
    printf '<span weight="medium">Touch ID or Enter Password</span>\n' > /tmp/quickintosh-touchid-status
    trap 'rm -f /tmp/quickintosh-lock-active /tmp/quickintosh-touchid-status' EXIT
    env -u LD_LIBRARY_PATH -u LD_PRELOAD /usr/bin/hyprlock
    /home/hotpe/.local/share/quickintosh/bin/hyprctl eval 'hl.dispatch(hl.dsp.dpms({ action = "enable" }))' >/dev/null 2>&1 || true
else
    /home/hotpe/.local/share/quickintosh/bin/rice-shell action lock
fi
