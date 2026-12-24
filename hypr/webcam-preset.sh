#!/usr/bin/env bash
# HP ENVY 13 Wide Vision HD Camera hardware UVC studio presets (50Hz Spain anti-flicker)
set -euo pipefail

. "${BASH_SOURCE[0]%/*}/find-device.sh"
find_camera
MODE="${1:-studio}"

notify() { notify-send -a "Camera" "$@" >/dev/null 2>&1 || true; }
if [[ ! -e "$CAMERA" ]]; then
    notify -t 2500 "Webcam Not Found" "No camera detected."
    exit 1
fi
if ! command -v v4l2-ctl >/dev/null 2>&1; then
    notify -t 3500 "Webcam Settings Unavailable" "Install v4l-utils to use the camera presets."
    exit 1
fi

# set_controls NAME=VALUE...: v4l2-ctl refuses the whole list for one control the camera does not
# have. Another webcam then gets them one by one, as many as it knows.
set_controls() {
    local c all=() done=0
    for c in "$@"; do all+=(-c "$c"); done
    v4l2-ctl -d "$CAMERA" "${all[@]}" >/dev/null 2>&1 && return 0
    for c in "$@"; do v4l2-ctl -d "$CAMERA" -c "$c" >/dev/null 2>&1 && done=1; done
    [ "$done" = 1 ] && return 0
    notify -t 2500 "Webcam Settings Not Changed" "The camera refused them. Is another app using it?"
    exit 1
}

case "$MODE" in
    studio)
        set_controls \
            power_line_frequency=1 \
            white_balance_automatic=1 \
            brightness=134 \
            contrast=36 \
            saturation=70 \
            gamma=122 \
            gain=4 \
            sharpness=4 \
            backlight_compensation=1 \
            auto_exposure=3 \
            exposure_dynamic_framerate=1
        notify -t 2200 "Webcam · Studio Daylight" "Crisp contrast, 50Hz anti-flicker & backlight compensation active."
        ;;
    lowlight)
        set_controls \
            power_line_frequency=1 \
            white_balance_automatic=1 \
            brightness=152 \
            contrast=34 \
            saturation=66 \
            gamma=138 \
            gain=7 \
            sharpness=3 \
            backlight_compensation=2 \
            auto_exposure=3 \
            exposure_dynamic_framerate=1
        notify -t 2200 "Webcam · Low-Light Boost" "High-gamma exposure & gain boost enabled for dim rooms."
        ;;
    warm)
        set_controls \
            power_line_frequency=1 \
            white_balance_automatic=0 \
            white_balance_temperature=4600 \
            brightness=134 \
            contrast=35 \
            saturation=72 \
            gamma=124 \
            gain=4 \
            sharpness=4 \
            backlight_compensation=1 \
            auto_exposure=3 \
            exposure_dynamic_framerate=1
        notify -t 2200 "Webcam · Warm Key Light" "4600K warm studio white balance locked."
        ;;
    reset|auto)
        set_controls \
            power_line_frequency=1 \
            white_balance_automatic=1 \
            brightness=128 \
            contrast=32 \
            saturation=64 \
            gamma=120 \
            gain=4 \
            sharpness=2 \
            backlight_compensation=1 \
            auto_exposure=3 \
            exposure_dynamic_framerate=1
        notify -t 2200 "Webcam · Auto Reset" "Restored balanced defaults with 50Hz anti-flicker."
        ;;
    *)
        echo "Usage: $0 [studio|lowlight|warm|reset]"
        exit 1
        ;;
esac
