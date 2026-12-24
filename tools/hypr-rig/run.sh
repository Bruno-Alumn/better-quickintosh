#!/usr/bin/env bash
# run.sh windows|shell: build the plugin, start Hyprland with hypr/ and the plugin on a virtual graphics card, and
# drive it with a virtual keyboard and mouse (drive-$1.py). See README.md for what it needs.
# `shell` runs our shell too, from $RIG (tools/shell-rig/build.sh).
# Logs and pictures go to $OUT (default: a new directory).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; repo="$(cd "$here/../.." && pwd)"
out="${OUT:-$(mktemp -d)}"; echo "output: $out"
mkdir -p "$out/x" "$out/home/.config/hypr" "$out/home/.local/lib/quickintosh-plugins" \
    "$out/home/.config/quickintosh" "$out/home/.local/state/quickintosh-arch/rice"
make -C "$repo/plugin/macos-topbar-ceiling" test all check-hooks check-load
[ -n "${RIG_NO_PLUGIN:-}" ] || cp "$repo/build/macos-topbar-ceiling-v3.so" "$out/home/.local/lib/quickintosh-plugins/"
cp -R "$repo/hypr" "$out/home/.config/quickintosh/hypr"
echo quickintosh > "$out/home/.local/state/quickintosh-arch/rice/active-shell"
# The config runs this file of the shell's glass settings; here it sets the size of the display.
mkdir -p "$out/home/.local/state/quickintosh/settings"
echo 'hl.monitor({ output = "", mode = "1920x1080", position = "auto", scale = 1 })' \
    > "$out/home/.local/state/quickintosh/settings/native-glass-config.lua"

card=""
for c in /sys/class/drm/card?; do
    if [ -d "$c-Virtual-1" ] || [ -d "$c-Virtual-2" ]; then
        case "$(readlink -f "$c")" in */vkms/*) card="/dev/dri/${c##*/}" ;; esac
    fi
done
[ -n "$card" ] || { echo "no virtual graphics card: modprobe vkms (and vgem, for its render node)" >&2; exit 2; }

export HOME="$out/home" XDG_RUNTIME_DIR="$out/x" LANG=C.UTF-8 LIBSEAT_BACKEND=seatd SEATD_VTBOUND=0 \
    AQ_DRM_DEVICES="$card" LIBGL_ALWAYS_SOFTWARE=1 GSK_RENDERER=cairo
unset WAYLAND_DISPLAY DISPLAY HYPRLAND_INSTANCE_SIGNATURE
chmod 700 "$XDG_RUNTIME_DIR"
pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true' EXIT
seatd -g root > "$out/seatd.log" 2>&1 & pids+=($!)
for ((k = 0; k < 50; k++)); do [ -S /run/seatd.sock ] && break; sleep .1; done
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
dbus-daemon --session --address="$DBUS_SESSION_BUS_ADDRESS" --nofork > "$out/dbus.log" 2>&1 & pids+=($!)
root=(); [ "$(id -u)" != 0 ] || root=(--i-am-really-stupid)
Hyprland "${root[@]}" --config "$HOME/.config/quickintosh/hypr/hyprland.lua" > "$out/hyprland.out" 2>&1 & hypr=$!; pids+=("$hypr")
for ((k = 0; k < 60; k++)); do
    # shellcheck disable=SC2012
    sig="$(ls "$XDG_RUNTIME_DIR/hypr" 2>/dev/null | head -n1 || true)"
    [ -z "$sig" ] || ! HYPRLAND_INSTANCE_SIGNATURE="$sig" hyprctl version > "$out/version" 2>&1 || break
    kill -0 "$hypr" 2>/dev/null || break
    sleep .25
done
export HYPRLAND_INSTANCE_SIGNATURE="$sig"
rc=0
if [ -n "$sig" ] && kill -0 "$hypr" 2>/dev/null; then
    # shellcheck disable=SC2012
    WAYLAND_DISPLAY="$(cd "$XDG_RUNTIME_DIR" && ls -d wayland-? | head -n1)"; export WAYLAND_DISPLAY
    if [ "$1" = shell ]; then
        cp -R "$RIG/home-skel/." "$HOME/"
        QT_QPA_PLATFORM=wayland QT_QUICK_BACKEND=software QT_NO_XDG_DESKTOP_PORTAL=1 QML_IMPORT_PATH="$RIG/prefix/lib/qt-6/qml" \
            qs -p "$RIG/newours/shell.qml" > "$out/shell.log" 2>&1 & pids+=("$!")
    fi
    python3 "$here/drive-$1.py" "$out" || rc=1
    kill -0 "$hypr" 2>/dev/null || { echo "Hyprland DIED"; rc=1; }
else
    echo "Hyprland does NOT start"; rc=1
fi
cp "$XDG_RUNTIME_DIR/hypr/$sig/hyprland.log" "$out/hyprland.log" 2>/dev/null || true
cat "$HOME"/.cache/hyprland/hyprlandCrashReport*.txt > "$out/crash.txt" 2>/dev/null || rm -f "$out/crash.txt"
[ "$rc" = 0 ] || { tail -n 25 "$out/hyprland.out"; grep -aE 'ERR|CRIT' "$out/hyprland.log" | tail -n 25 || true; }
exit "$rc"
