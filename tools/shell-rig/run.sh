#!/usr/bin/env bash
# run.sh UPSTREAM: build upstream's shell, lay overlay/ over a copy, start both with two displays, open
# every panel, type, notify, unplug a display and lock, and compare what they say. About a minute.
# Runs in Arch (see README.md); everything goes to $RIG (default /work), pictures to $RIG/out.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; repo="$(cd "$here/../.." && pwd)"
export RIG="${RIG:-/work}" PATH="$PATH:/usr/lib/qt6/bin"; mkdir -p "$RIG"
up="$(cd "$1" && pwd)"
# There is no Hyprland here. Upstream shows its island only once hyprctl has answered or failed, and a
# missing program does neither: then only our island would run, with nothing to compare it to.
mkdir -p "$RIG/bin"; printf '#!/bin/sh\necho "no Hyprland here" >&2\nexit 1\n' > "$RIG/bin/hyprctl"
chmod +x "$RIG/bin/hyprctl"; export PATH="$RIG/bin:$PATH"
# Upstream's own QML module. Not from the system: an older one there would hide what is missing.
{
    cmake -S "$up/modules/quickintosh/rendering/native" -B "$RIG/render" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_TESTING=OFF -DCMAKE_INSTALL_PREFIX="$RIG/prefix" && cmake --build "$RIG/render" && cmake --install "$RIG/render"
} > "$RIG/render.log" 2>&1 || { tail -n 30 "$RIG/render.log"; exit 1; }
python3 "$here/base.py" "$up" "$RIG/new"
python3 "$repo/tools/check-overlay-fit.py" "$RIG/new" "$repo/overlay"
rm -rf "$RIG/newours" "$RIG/out" "$RIG/home-skel"
cp -a "$RIG/new" "$RIG/newours"
( cd "$repo/overlay" && tar cf - --exclude __pycache__ . ) | tar xf - -C "$RIG/newours"
# Programs of the Nix bundle: the ones of this machine.
grep -rlZE '/nix/store/[a-z0-9]{32}-' "$RIG/newours" --include='*.qml' --include='*.js' --include='*.py' |
    xargs -0r sed -i -E 's#/nix/store/[a-z0-9]{32}-[A-Za-z0-9._+=?-]+/#/usr/#g'
mkdir -p "$RIG/home-skel/.config/quickintosh" "$RIG/home-skel/.local/share/quickintosh"
cp -R "$repo/config/quickintosh/menubar.d" "$RIG/home-skel/.config/quickintosh/"
cp -R "$repo/sounds" "$RIG/home-skel/.local/share/quickintosh/"
rc=0
for drive in panels input; do
    bash "$here/one.sh" new "$drive" > "$RIG/new-$drive.txt" 2>&1 & theirs=$!
    bash "$here/one.sh" newours "$drive" || rc=1
    wait "$theirs" || { echo "note: upstream's own shell has trouble here:"; grep -E ' no |DIED|CRASHED|NOT' "$RIG/new-$drive.txt" || true; }
done
RIG_LAYERS=1 bash "$here/one.sh" newours idle || rc=1
python3 "$here/layers.py" "$RIG/out/newours-idle/log" || rc=1
python3 "$here/compare.py" "$RIG/out" || rc=1
exit "$rc"
