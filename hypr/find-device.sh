# shellcheck shell=sh
# Which battery, backlight, camera and GPU this machine has. Sourced, not run:
#   . "${0%/*}/find-device.sh"; find_battery; echo "$BATTERY"
# Each function sets one variable and starts no process: the lock screen asks every few seconds.
# When nothing is found the variable holds the name on the HP ENVY 13, so callers still have to
# cope with a device that is not there. QI_SYS and QI_DEV point the tests at made-up trees.
QI_SYS="${QI_SYS:-/sys}"
QI_DEV="${QI_DEV:-/dev}"

# read_attr FILE: its first line in $ATTR, empty when it cannot be read.
read_attr() {
    ATTR=""
    { IFS= read -r ATTR < "$1"; } 2>/dev/null || :
}

# $BATTERY: directory of the battery that runs the machine. Mice and headsets are batteries of
# scope "Device".
find_battery() {
    qi_dir="${QI_POWER_SUPPLY_DIR:-$QI_SYS/class/power_supply}"
    for BATTERY in "$qi_dir"/*; do
        read_attr "$BATTERY/type"
        [ "$ATTR" = Battery ] || continue
        read_attr "$BATTERY/scope"
        [ "$ATTR" = Device ] || return 0
    done
    BATTERY="$qi_dir/BAT0"
}

# $BACKLIGHT: name for `brightnessctl -d`. The Intel panel when there is one: a second GPU can
# add a backlight that moves nothing. Else the order the kernel documentation gives for a GPU's own.
find_backlight() {
    BACKLIGHT=intel_backlight
    [ -e "$QI_SYS/class/backlight/$BACKLIGHT" ] && return 0
    for qi_type in raw platform firmware; do
        for qi_dir in "$QI_SYS"/class/backlight/*; do
            read_attr "$qi_dir/type"
            if [ "$ATTR" = "$qi_type" ]; then BACKLIGHT="${qi_dir##*/}"; return 0; fi
        done
    done
}

# $CAMERA: device file, $CAMERA_BUILTIN: 1 for the HP Wide Vision camera (05c8:03d3). That one
# wins over a USB webcam, whichever came first. Only index 0 of a camera gives pictures (the
# others carry metadata), and a virtual camera has no device behind it.
# shellcheck disable=SC2034 # read by the scripts that source this file
find_camera() {
    CAMERA=""; CAMERA_BUILTIN=0
    for qi_dir in "$QI_SYS"/class/video4linux/video*; do
        [ -e "$qi_dir/device" ] && [ -e "$QI_DEV/${qi_dir##*/}" ] || continue
        read_attr "$qi_dir/index"
        [ "$ATTR" = 0 ] || continue
        read_attr "$qi_dir/device/../idVendor"; qi_id="$ATTR"
        read_attr "$qi_dir/device/../idProduct"
        if [ "$qi_id:$ATTR" = 05c8:03d3 ]; then
            CAMERA="$QI_DEV/${qi_dir##*/}"; CAMERA_BUILTIN=1
            return 0
        fi
        [ -n "$CAMERA" ] || CAMERA="$QI_DEV/${qi_dir##*/}"
    done
    [ -n "$CAMERA" ] || CAMERA="$QI_DEV/video0"
}

# $RENDER_NODE: a GPU that encodes video through VA-API (Intel, then AMD). The numbers follow the
# order the drivers loaded in, so renderD128 can be the NVIDIA card.
# shellcheck disable=SC2034 # read by the scripts that source this file
find_render_node() {
    for qi_vendor in 0x8086 0x1002; do
        for qi_dir in "$QI_SYS"/class/drm/renderD*; do
            read_attr "$qi_dir/device/vendor"
            if [ "$ATTR" = "$qi_vendor" ]; then RENDER_NODE="$QI_DEV/dri/${qi_dir##*/}"; return 0; fi
        done
    done
    RENDER_NODE="$QI_DEV/dri/renderD128"
}
