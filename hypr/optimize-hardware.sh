#!/bin/sh
# User-space hardware tuning (runs on Hyprland startup/reload).
# 1. Camera: 50 Hz European anti-flicker. The picture settings are only for the HP Wide Vision HD
#    Camera (05c8:03d3): backlight comp, natural sharpness/color.
. "${0%/*}/find-device.sh"
find_camera
if [ -c "$CAMERA" ] && command -v v4l2-ctl >/dev/null 2>&1; then
    if [ "$CAMERA_BUILTIN" = 1 ]; then
        v4l2-ctl -d "$CAMERA" \
            --set-ctrl=power_line_frequency=1 \
            --set-ctrl=backlight_compensation=1 \
            --set-ctrl=sharpness=3 \
            --set-ctrl=saturation=68 \
            --set-ctrl=white_balance_automatic=1 \
            --set-ctrl=auto_exposure=3 >/dev/null 2>&1 || true
    else
        v4l2-ctl -d "$CAMERA" --set-ctrl=power_line_frequency=1 >/dev/null 2>&1 || true
    fi
fi
