#!/usr/bin/env bash
# arch.sh windows|shell|lock: in a new, privileged Arch container, install what run.sh needs and run it.
# All but `windows` need the sources of Quickintosh in upstream-src/ (tools/shell-rig/fetch-upstream.sh).
# ARCH_DATE=2026/12/23 takes the packages of that day: the plugin is made for one Hyprland. Raise it
# together with HYPRLAND in the plugin's Makefile.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
if [ -n "${ARCH_DATE:-}" ]; then
    # shellcheck disable=SC2016
    echo "Server=https://archive.archlinux.org/repos/$ARCH_DATE/"'$repo/os/$arch' > /etc/pacman.d/mirrorlist
fi
tmp="$(mktemp -d)"
chmod 755 "$tmp"
# The session is one of an ordinary user, as on the laptop: the lock of the shell refuses to work for root.
useradd -m -G video,render,input,seat rig 2>/dev/null || useradd -m rig
# get PACMAN-ARGUMENTS: the archive sometimes does not answer for a minute or two, so try again before giving up.
# What has arrived is kept from one try to the next.
get() {
    local pause
    for pause in 5 15 30 60 90 0; do
        pacman --noconfirm --needed "$@" > "$tmp/pacman.log" 2>&1 && return 0
        sleep "$pause"
    done
    tail -n 20 "$tmp/pacman.log"; return 1
}
get -Syyuu base-devel hyprland mesa seatd dbus grim python python-gobject gtk4 \
    gtk4-layer-shell ttf-dejavu pciutils xorg-xwayland
if [ "$1" != windows ]; then
    # shellcheck disable=SC2046
    get -S $(cat "$repo/tools/shell-rig/packages") noto-fonts-emoji git imagemagick
    export RIG="$tmp/shell"
    "$repo/tools/shell-rig/build.sh" "$repo/upstream-src" & build=$!
    "$repo/tools/hypr-rig/glass.sh" "$repo/upstream-src" "$tmp/hyprglass.so" & glass=$!
    # Upstream's own plugins, which its launcher loads: the glass, and one that tells the shell where a window is that flies into the Dock.
    # shellcheck disable=SC2046
    g++ -std=c++26 -shared -fPIC -O1 $(pkg-config --cflags hyprland pixman-1 libdrm) \
        "$repo/upstream-src/modules/quickintosh/window-manager/window-frame.cpp" -o "$tmp/window-frames.so"
    wait "$build"; wait "$glass"
    mv "$tmp/window-frames.so" "$tmp/hyprglass.so" "$RIG/"
    cp "$repo/upstream-src/modules/quickintosh/compositor/load-plugin.py" "$RIG/"
fi
[ "$1" != shell ] || get -S pipewire wireplumber pipewire-pulse python-dbusmock networkmanager upower bluez-utils wl-clipboard libnotify
if [ "$1" = shell ]; then echo "rig ALL=(root) NOPASSWD: ALL" > /etc/sudoers.d/rig; fi # for machine.py
if [ "$1" = lock ]; then
    get -S hyprlock rust
    CARGO_TARGET_DIR="$tmp/target" cargo build -q --locked --manifest-path "$repo/rust/Cargo.toml" -p quickintosh-idled -p quickintosh-helperd
    export DAEMONS="$tmp/target/debug" RIG_PASSWORD=letmein
    echo "rig:$RIG_PASSWORD" | chpasswd
    # What Quickintosh's installer adds for that lock, without the fingerprint.
    echo "auth include system-auth" > /etc/pam.d/quickintosh-lock
fi
rc=0
# Not in the repository's directory: the paths of sockets have to be short.
install -d -o rig "$tmp/rig" "$repo/build"
[ ! -d "$tmp/shell" ] || chown -R rig "$tmp/shell"
# Devices of its own: the permissions of the ones of the host stay as they are.
mknod "$tmp/uinput" c 10 223 && chown rig "$tmp/uinput"
for d in /dev/dri/*; do
    [ ! -c "$d" ] || getent group "$(stat -c %g "$d")" > /dev/null || groupadd -g "$(stat -c %g "$d")" "gpu$(stat -c %g "$d")"
    [ ! -c "$d" ] || usermod -aG "$(stat -c %G "$d")" rig
done
SEATD_VTBOUND=0 seatd -u rig > "$tmp/seatd.log" 2>&1 & seatd=$!
OUT="$tmp/rig" BQ_UINPUT="$tmp/uinput" runuser -u rig -- "$repo/tools/hypr-rig/run.sh" "$1" || rc=$?
kill "$seatd" || true
mkdir -p "$repo/build/hypr-rig"
find "$tmp/rig" -maxdepth 1 -type f -exec cp -t "$repo/build/hypr-rig" {} +
chmod -R a+rwX "$repo/build"
exit "$rc"
