#!/usr/bin/env bash
# HP ENVY 13 hardware fan boost via hp-wmi hwmon (0 = Max Fan Cooler Boost, 2 = Quiet Auto)
set -euo pipefail

PWM_FILE=$(ls /sys/devices/platform/hp-wmi/hwmon/hwmon*/pwm1_enable 2>/dev/null | head -n1 || true)
if [[ -z "$PWM_FILE" ]]; then
    notify-send -a "Cooling" -t 2500 "HP Fan Control Unavailable" "hp-wmi pwm1_enable not found."
    exit 1
fi

CUR=$(cat "$PWM_FILE" 2>/dev/null || echo "2")
MODE="${1:-toggle}"

case "$MODE" in
    max|boost|on) TARGET="0" ;;
    auto|off)     TARGET="2" ;;
    toggle)
        if [[ "$CUR" == "0" ]]; then TARGET="2"; else TARGET="0"; fi
        ;;
    status)
        if [[ "$CUR" == "0" ]]; then echo "Max Boost"; else echo "Quiet Auto"; fi
        exit 0
        ;;
    *)
        echo "Usage: $0 [toggle|max|auto|status]"
        exit 1
        ;;
esac

if ! echo "$TARGET" > "$PWM_FILE" 2>/dev/null; then
    notify-send -u normal -a "Cooling" -t 3500 "Fan Control Needs One-Time Unlock" "Run: sudo /home/hotpe/.gemini/antigravity/scratch/quickintosh-rust/apply-hardware-unlock.sh"
    exit 1
fi

if [[ "$TARGET" == "0" ]]; then
    notify-send -a "Cooling" -t 2500 "Cooler Boost ON" "HP hardware fan set to Maximum Cooling."
else
    notify-send -a "Cooling" -t 2500 "Cooler Boost OFF" "HP hardware fan returned to Quiet Auto."
fi
