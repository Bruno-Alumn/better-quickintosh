#!/usr/bin/env bash
# arch.sh windows|shell: in a new, privileged Arch container, install what run.sh needs and run it.
# `shell` needs the sources of Quickintosh in upstream-src/ (tools/shell-rig/fetch-upstream.sh).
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
if [ "$1" = shell ]; then
    # shellcheck disable=SC2046
    pacman -S --noconfirm --needed $(cat "$repo/tools/shell-rig/packages") > "$tmp/pacman.log" 2>&1 || { tail -n 20 "$tmp/pacman.log"; exit 1; }
    export RIG="$tmp/shell"
    "$repo/tools/shell-rig/build.sh" "$repo/upstream-src"
fi
rc=0
# Not in the repository's directory: the paths of sockets have to be short.
OUT="$tmp/rig" "$repo/tools/hypr-rig/run.sh" "$1" || rc=$?
mkdir -p "$repo/build/hypr-rig"
find "$tmp/rig" -maxdepth 1 -type f -exec cp -t "$repo/build/hypr-rig" {} +
chmod -R a+rwX "$repo/build"
exit "$rc"
