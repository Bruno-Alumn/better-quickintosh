#!/usr/bin/env bash
# glass.sh UPSTREAM OUT.so: HyprGlass, the Hyprland plugin that draws the glass, with the changes of Quickintosh.
# The steps are those of modules/quickintosh/compositor/hyprglass.nix, which also names the commit and the patches.
set -euo pipefail
comp="$(cd "$1/modules/quickintosh/compositor" && pwd)"; out="$2"; src="$(mktemp -d)"
trap 'rm -rf "$src"' EXIT
nix="$(grep -A1 'src = if modern' "$comp/hyprglass.nix")"
rev="$(grep -oE 'rev="[0-9a-f]{40}"' <<< "$nix" | head -n1 | cut -d'"' -f2)"
cd "$src"
git init -q
for k in 1 2 3; do git fetch -q --depth 1 https://github.com/hyprnux/hyprglass "$rev" && break; sleep "$k"; done
git checkout -q FETCH_HEAD
sed -n 's/.*patches = if modern then \[\([^]]*\)\].*/\1/p' "$comp/hyprglass.nix" | tr ' ' '\n' | grep patch |
    while read -r p; do patch -s -p1 < "$comp/$p"; done
shader="$(grep -rlF 'if (cornerSdf > 0.0) discard;' src | head -n1)"
sed -i -f "$comp/window-edge-aa.sed" "$shader"
cp "$comp/window-glass-animation.hpp" src/WindowGlassAnimation.hpp
sed -i 's/-std=c++23/-std=c++26/' Makefile
sed -i 's/ConfigKeys::ENABLED, true/ConfigKeys::ENABLED, false/' src/PluginConfig.cpp
# Upstream's own Hyprland tells a window where its workspace is cut off while workspaces slide. The one of Arch does not.
sed -i '/ctx\.m_windowWorkspaceClip/d' src/GlassDecoration.cpp
export CPATH; CPATH="$(pkg-config --variable=includedir hyprland)/hyprland/protocols"
make -s -j"$(nproc)" CXX=g++ HYPRGLASS_VERSION=1.1.0 > build.log 2>&1 || { tail -n 40 build.log >&2; exit 1; }
cp hyprglass.so "$out"
