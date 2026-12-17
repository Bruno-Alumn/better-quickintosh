#!/bin/sh
# HP ENVY 13-aq1xxx user-space hardware tuning (runs on Hyprland startup/reload).
# 1. HP Wide Vision HD Camera (05c8:03d3): 50 Hz European anti-flicker, backlight comp, natural sharpness/color.
if [ -c /dev/video0 ] && command -v v4l2-ctl >/dev/null 2>&1; then
    v4l2-ctl -d /dev/video0 \
        --set-ctrl=power_line_frequency=1 \
        --set-ctrl=backlight_compensation=1 \
        --set-ctrl=sharpness=3 \
        --set-ctrl=saturation=68 \
        --set-ctrl=white_balance_automatic=1 \
        --set-ctrl=auto_exposure=3 >/dev/null 2>&1 || true
fi
