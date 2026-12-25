#!/bin/sh
# nix-headers.sh /nix/store/...-hyprland-.../bin/Hyprland
#
# Prints a PKG_CONFIG_PATH with the headers of exactly that Hyprland and of the library versions it
# runs with, as far as the store has them. Two builds of one Hyprland version can have different
# patches, so "the" headers of 0.57.2 are not enough. What is missing, pkg-config names.
set -eu
hypr=${1%/bin/*}
own=$(nix-store -q --referrers "$hypr" | grep -e '-hyprland-.*-dev$' | head -n1)
[ -n "$own" ] || { echo "nix-headers: the store has no headers of $hypr" >&2; exit 1; }
# name-version of everything it runs with; the hash of a library and of its headers differ.
names=$(nix-store -qR "$hypr" | cut -c45- | sed 's/-\(lib\|out\|bin\)$//' | sort -u)
path="$own/share/pkgconfig:$own/lib/pkgconfig"
for dev in /nix/store/*-dev; do
    [ "$dev" != "$own" ] || continue
    name=${dev#/nix/store/*-}
    # Its .pc file wants packages the store may not have; the system's own GLib does as well.
    case "$name" in glib-*) continue ;; esac
    printf '%s\n' "$names" | grep -Fxq -- "${name%-dev}" || continue
    for dir in "$dev/lib/pkgconfig" "$dev/share/pkgconfig"; do
        [ ! -d "$dir" ] || path="$path:$dir"
    done
done
printf '%s\n' "$path"
