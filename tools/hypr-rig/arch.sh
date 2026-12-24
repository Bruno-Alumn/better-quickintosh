#!/usr/bin/env bash
# arch.sh: in a new, privileged Arch container, install what run.sh needs and run it.
# ARCH_DATE=2026/12/23 takes the packages of that day: the plugin is made for one Hyprland. Raise it
# together with HYPRLAND in the plugin's Makefile.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
if [ -n "${ARCH_DATE:-}" ]; then
    # shellcheck disable=SC2016
    echo "Server=https://archive.archlinux.org/repos/$ARCH_DATE/"'$repo/os/$arch' > /etc/pacman.d/mirrorlist
fi
tmp="$(mktemp -d)"
pacman -Syyuu --noconfirm --needed base-devel hyprland mesa seatd dbus grim python python-gobject gtk4 \
    gtk4-layer-shell ttf-dejavu pciutils > "$tmp/pacman.log" 2>&1 || { tail -n 20 "$tmp/pacman.log"; exit 1; }
rc=0
# Not in the repository's directory: the paths of sockets have to be short.
OUT="$tmp/rig" "$repo/tools/hypr-rig/run.sh" || rc=$?
mkdir -p "$repo/build/hypr-rig"
find "$tmp/rig" -maxdepth 1 -type f -exec cp -t "$repo/build/hypr-rig" {} +
chmod -R a+rwX "$repo/build"
exit "$rc"
