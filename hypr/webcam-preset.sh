#!/usr/bin/env bash
# HP ENVY 13 Wide Vision HD Camera (/dev/video0) hardware UVC studio presets (50Hz Spain anti-flicker)
set -euo pipefail

DEV="/dev/video0"
MODE="${1:-studio}"

if [[ ! -e "$DEV" ]]; then
    notify-send -a "Camera" -t 2500 "Webcam Not Found" "No /dev/video0 device detected."
    exit 1
fi

case "$MODE" in
    studio)
        v4l2-ctl -d "$DEV" \
            -c power_line_frequency=1 \
            -c white_balance_automatic=1 \
            -c brightness=134 \
            -c contrast=36 \
            -c saturation=70 \
            -c gamma=122 \
            -c gain=4 \
            -c sharpness=4 \
            -c backlight_compensation=1 \
            -c auto_exposure=3 \
            -c exposure_dynamic_framerate=1
        notify-send -a "Camera" -t 2200 "Webcam · Studio Daylight" "Crisp contrast, 50Hz anti-flicker & backlight compensation active."
        ;;
    lowlight)
        v4l2-ctl -d "$DEV" \
            -c power_line_frequency=1 \
            -c white_balance_automatic=1 \
            -c brightness=152 \
            -c contrast=34 \
            -c saturation=66 \
            -c gamma=138 \
            -c gain=7 \
            -c sharpness=3 \
            -c backlight_compensation=2 \
            -c auto_exposure=3 \
            -c exposure_dynamic_framerate=1
        notify-send -a "Camera" -t 2200 "Webcam · Low-Light Boost" "High-gamma exposure & gain boost enabled for dim rooms."
        ;;
    warm)
        v4l2-ctl -d "$DEV" \
            -c power_line_frequency=1 \
            -c white_balance_automatic=0 \
            -c white_balance_temperature=4600 \
            -c brightness=134 \
            -c contrast=35 \
            -c saturation=72 \
            -c gamma=124 \
            -c gain=4 \
            -c sharpness=4 \
            -c backlight_compensation=1 \
            -c auto_exposure=3 \
            -c exposure_dynamic_framerate=1
        notify-send -a "Camera" -t 2200 "Webcam · Warm Key Light" "4600K warm studio white balance locked."
        ;;
    reset|auto)
        v4l2-ctl -d "$DEV" \
            -c power_line_frequency=1 \
            -c white_balance_automatic=1 \
            -c brightness=128 \
            -c contrast=32 \
            -c saturation=64 \
            -c gamma=120 \
            -c gain=4 \
            -c sharpness=2 \
            -c backlight_compensation=1 \
            -c auto_exposure=3 \
            -c exposure_dynamic_framerate=1
        notify-send -a "Camera" -t 2200 "Webcam · Auto Reset" "Restored balanced defaults with 50Hz anti-flicker."
        ;;
    *)
        echo "Usage: $0 [studio|lowlight|warm|reset]"
        exit 1
        ;;
esac
