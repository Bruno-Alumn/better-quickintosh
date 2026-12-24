#!/usr/bin/env bash
# What this machine has and lacks, before a deploy. Run it on the laptop from this checkout:
#   tools/preflight.sh        (over SSH too; tools/smoke-live.sh is for after a deploy)
# It changes, starts and restarts nothing: it reads /proc, /sys and files, asks programs for their
# version, and asks fprintd two questions over D-Bus.
# FAIL: something a deploy or the desktop needs. note: something optional is absent, and what does
# not work without it. Exits 1 after a FAIL. SMOKE_PROC, SMOKE_SYS and SMOKE_ROOT point the
# offline tests at a made-up machine.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
[ $# -eq 0 ] || { echo "usage: $0" >&2; exit 2; }
. "$REPO/tools/check-lib.sh"
ROOT="${SMOKE_ROOT:-}"

NOTES=0
note() { NOTES=$((NOTES + 1)); printf 'note  %s\n' "$1"; }

check_versions() {
    local want have_version="" bin
    want="$(pinned_hyprland)"
    if [ "$LIVE" = 1 ]; then
        have_version="$(hc version | version_of)"
    else
        # No session: ask the program that the next login would start.
        bin="$(QI_HYPR_DRY_RUN=1 sh "$REPO/scripts/hyprland-macos-scroll" 2>/dev/null | sed -n 's/^exec \([^ ]*\).*/\1/p')"
        [ -x "$bin" ] && have_version="$(limited "$bin" --version 2>/dev/null | version_of)"
    fi
    if [ -z "$want" ]; then skip "Hyprland version (tools/hypr-api.json is not here)"
    elif [ -z "$have_version" ]; then bad "Hyprland" "neither a running session nor an installed Hyprland says its version"
    elif [ "$have_version" = "$want" ]; then ok "Hyprland $want: the release this repo is written for"
    else bad "Hyprland is $have_version, this repo is written for $want" "rebuild the plugin (deploy.sh plugin) and refresh tools/hypr-api.json (AGENTS.md 2) first"
    fi
}

# needs WHAT PROGRAM...: all of them, or a FAIL that names the missing ones.
needs() {
    local what="$1" p missing=""
    shift
    for p in "$@"; do have "$p" || missing="$missing $p"; done
    if [ -z "$missing" ]; then ok "$what: $*"; else bad "$what: missing$missing"; fi
}
# wants PROGRAM CONSEQUENCE
wants() { if have "$1"; then ok "$1"; else note "$1 is missing: $2"; fi; }

check_programs() {
    # As deploy.sh does: cargo installed by rustup is not on the PATH of an SSH command.
    PATH="$PATH:$HOME/.cargo/bin:$HOME/.local/share/quickintosh/bin"
    needs "deploy.sh runs" jq python3 cmp install md5sum
    needs "deploy.sh rust and c build" cargo make cc pkg-config
    needs "the desktop runs" notify-send pactl wl-copy wl-paste systemctl
    if [ -x /usr/bin/hyprlock ]; then ok "hyprlock"; else note "/usr/bin/hyprlock is missing: the Quickshell lock is used, without Touch ID"; fi
    wants brightnessctl "no idle dimming, and brightness keys need quickintosh-helperd"
    wants playerctl "no song on the lock screen"
    wants wtype "Paste and Match Style goes through Hyprland instead"
    wants v4l2-ctl "no camera presets (package v4l-utils)"
    wants wf-recorder "no screen recording"
    wants slurp "no recording of a region"
}

check_devices() {
    local d v mains=""
    find_battery
    read_attr "$BATTERY/capacity"
    if [ -n "$ATTR" ]; then ok "battery ${BATTERY##*/} ($ATTR%)"; else note "no battery: no percentage, no idle dimming, lock or sleep"; fi
    for d in "$SYS"/class/power_supply/*; do
        read_attr "$d/type"
        [ "$ATTR" = Mains ] && mains="${d##*/}"
    done
    if [ -n "$mains" ]; then ok "AC adapter $mains"; else note "no AC adapter is listed: the machine always counts as on battery"; fi
    find_backlight
    if [ -e "$SYS/class/backlight/$BACKLIGHT" ]; then ok "backlight $BACKLIGHT"; else note "no backlight: brightness keys and dimming do nothing"; fi
    find_camera
    if [ ! -e "$CAMERA" ]; then note "no camera: no True Tone and no automatic brightness"
    elif [ "$CAMERA_BUILTIN" = 1 ]; then ok "camera $CAMERA (HP Wide Vision)"
    else note "camera $CAMERA is not the HP Wide Vision one the presets are made for"; fi
    v=""
    for d in "$SYS"/class/thermal/thermal_zone*; do
        read_attr "$d/type"
        [ "$ATTR" = x86_pkg_temp ] && v="${d##*/}"
    done
    if [ -n "$v" ]; then ok "CPU temperature: x86_pkg_temp ($v)"; else note "no x86_pkg_temp thermal zone: the fan curve falls back to another sensor"; fi
    if [ -e "$SYS/class/powercap/intel-rapl:0/constraint_0_power_limit_uw" ]; then ok "Intel RAPL power limits"; else note "no Intel RAPL: power modes change only the fan"; fi
    v=""
    for d in "$SYS"/devices/platform/hp-wmi/hwmon/*/pwm1_enable; do [ -e "$d" ] && v=1; done
    if [ -n "$v" ]; then ok "fan control (hp-wmi)"; else note "no hp-wmi fan: fan modes do nothing"; fi
}

check_touch_id() {
    local out
    check_fingerprint_reader || return 0
    out="$(limited busctl --system call net.reactivated.Fprint "$FPRINT_DEVICE" \
        net.reactivated.Fprint.Device ListEnrolledFingers s "" 2>&1)"
    case "$out" in
        'as 0'* | *NoEnrolledPrints* | *"no fingerprints enrolled"*) note "no finger is enrolled: run fprintd-enroll" ;;
        'as '*) ok "enrolled: ${out#as [0-9]* }" ;;
        *) note "cannot tell whether a finger is enrolled: $out" ;;
    esac
}

check_system() {
    local v helper="$ROOT/usr/lib/polkit-1/polkit-agent-helper-1" link
    if have tlp; then
        v="$(limited tlp --version 2>/dev/null | grep -oE '[0-9]+[.][0-9.]*[0-9]' | head -n1)"
        [ -n "$v" ] || v="$(sed -n 's/.*TLPVER="\([0-9.]*\).*/\1/p' "$ROOT/usr/share/tlp/func.d/tlp-func-base" 2>/dev/null | head -n1)"
        if [ -z "$v" ]; then note "TLP is installed, its version is unknown"
        elif [ "$(printf '1.11\n%s\n' "$v" | sort -t. -k1,1n -k2,2n | head -n1)" = 1.11 ]; then
            ok "TLP $v: the *_ON_BAT names in system/etc/tlp.d can become *_ON_BAL (AGENTS.md 6)"
        else ok "TLP $v: needs the *_ON_BAT names that system/etc/tlp.d uses"; fi
    else
        note "TLP is not installed: no battery profile"
    fi

    # libpolkit-agent uses the socket when it exists, else the setuid helper (AGENTS.md 8).
    if [ -S "$ROOT/run/polkit/agent-helper.socket" ]; then ok "polkit helper: polkit-agent-helper.socket"
    elif [ -u "$helper" ]; then ok "polkit helper: setuid"
    else bad "polkit helper" "no socket and no setuid $helper: every password dialog will fail (see step 3 of system/apply-root-fixes.sh)"; fi

    # The lock screen clock needs the zone's name, which only the link holds.
    link="$(readlink "$ROOT/etc/localtime" 2>/dev/null)"
    case "$link" in
        */zoneinfo/*) ok "time zone ${link#*/zoneinfo/}" ;;
        *) note "/etc/localtime is not a link into zoneinfo: the lock screen clock shows UTC (timedatectl set-timezone)" ;;
    esac
}

check_shell_base() {
    local data="${XDG_STATE_HOME:-$HOME/.local/state}/quickintosh-arch/installation.json" live bundle out
    live="$HOME/.local/share/quickintosh/overlay-quickintosh-source-custom"
    have python3 || return 0
    if [ ! -d "$live" ]; then note "no live shell directory ($live): is Quickintosh installed?"; return; fi
    bundle="$(sed -n 's/.*"bundle": *"\([^"]*\)".*/\1/p' "$data" 2>/dev/null | head -n1)"
    if out="$(python3 "$REPO/tools/check-overlay-fit.py" "$live" "$REPO/overlay" 2>&1)"; then
        ok "the overlay fits the live shell directory"
        [ -n "$bundle" ] && [ -d "$bundle/shell" ] || return 0
        python3 "$REPO/tools/check-overlay-fit.py" "$bundle/shell" "$REPO/overlay" >/dev/null 2>&1 ||
            note "Quickintosh itself was updated to a version the overlay was not made for: keep the live shell directory as it is"
        return 0
    fi
    if [ -n "$bundle" ] && [ -d "$bundle/shell" ] &&
        python3 "$REPO/tools/check-overlay-fit.py" "$bundle/shell" "$REPO/overlay" >/dev/null 2>&1; then
        ok "the overlay fits the installed Quickintosh (the live shell directory is an older one: deploy.sh builds it anew)"
    else
        bad "the overlay does not fit the installed Quickintosh: update Quickintosh first (0.7.0 needs the one of 2026-12-23), or stay on v0.6.2" \
            "$(printf '%s\n' "$out" | head -n 5)"
    fi
}

find_session
check_versions
check_shell_base
check_programs
check_devices
check_touch_id
check_system
printf '\n%d passed, %d failed, %d notes, %d skipped\n' "$PASS" "$FAIL" "$NOTES" "$SKIP"
[ "$FAIL" -eq 0 ]
