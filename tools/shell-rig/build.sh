#!/usr/bin/env bash
# build.sh UPSTREAM: $RIG/new is upstream's shell, $RIG/newours the same with overlay/ over it,
# $RIG/prefix its QML module and $RIG/home-skel what our files expect in the home directory.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; repo="$(cd "$here/../.." && pwd)"
export RIG="${RIG:-/work}" PATH="$PATH:/usr/lib/qt6/bin"; mkdir -p "$RIG"
up="$(cd "$1" && pwd)"
# Upstream's own QML module. Not from the system: an older one there would hide what is missing.
{
    cmake -S "$up/modules/quickintosh/rendering/native" -B "$RIG/render" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_TESTING=OFF -DCMAKE_INSTALL_PREFIX="$RIG/prefix" && cmake --build "$RIG/render" && cmake --install "$RIG/render"
} > "$RIG/render.log" 2>&1 || { tail -n 30 "$RIG/render.log"; exit 1; }
python3 "$here/base.py" "$up" "$RIG/new"
python3 "$repo/tools/check-overlay-fit.py" "$RIG/new" "$repo/overlay"
python3 "$repo/tools/check-translations.py" "$RIG/new"
rm -rf "$RIG/newours" "$RIG/home-skel"
cp -a "$RIG/new" "$RIG/newours"
( cd "$repo/overlay" && tar cf - --exclude __pycache__ . ) | tar xf - -C "$RIG/newours"
# Programs of the Nix bundle: the ones of this machine.
grep -rlZE '/nix/store/[a-z0-9]{32}-' "$RIG/newours" --include='*.qml' --include='*.js' --include='*.py' |
    xargs -0r sed -i -E 's#/nix/store/[a-z0-9]{32}-[A-Za-z0-9._+=?-]+/#/usr/#g'
mkdir -p "$RIG/home-skel/.config/quickintosh" "$RIG/home-skel/.local/share/quickintosh"
cp -R "$repo/config/quickintosh/menubar.d" "$RIG/home-skel/.config/quickintosh/"
cp -R "$repo/sounds" "$repo/assets/apple-icons" "$RIG/home-skel/.local/share/quickintosh/"
