#!/bin/sh
# Print the file that holds the CPU temperature, or nothing. Asked once, then only that file is
# read. $1 replaces /sys in the tests.
sys="${1:-/sys}"
usable() { read -r value 2>/dev/null < "$1" && [ "${value:-0}" -gt 0 ] 2>/dev/null; }
for zone in "$sys"/class/thermal/thermal_zone*; do
    read -r type 2>/dev/null < "$zone/type" || continue
    case "$type" in
        *[xX]86_[pP][kK][gG]_[tT][eE][mM][pP]* | *[cC][pP][uU]* | *[kK]10[tT][eE][mM][pP]* | *[cC][oO][rR][eE][tT][eE][mM][pP]*)
            usable "$zone/temp" && { echo "$zone/temp"; exit 0; } ;;
    esac
done
# AMD processors have no thermal zone, only a hwmon sensor.
for sensor in "$sys"/class/hwmon/hwmon*; do
    read -r name 2>/dev/null < "$sensor/name" || continue
    case "$name" in
        k10temp | zenpower | coretemp | cpu_thermal)
            usable "$sensor/temp1_input" && { echo "$sensor/temp1_input"; exit 0; } ;;
    esac
done
usable "$sys/class/thermal/thermal_zone0/temp" && echo "$sys/class/thermal/thermal_zone0/temp"
exit 0
