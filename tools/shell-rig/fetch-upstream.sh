#!/usr/bin/env bash
# fetch-upstream.sh DIR [COMMIT]: the parts of the Quickintosh sources that its shell is built from,
# without its wallpapers, system fonts and cursors. COMMIT is the one in upstream-commit (`main`: the newest).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
want="${2:-$(cat "$here/upstream-commit")}"
mkdir -p "$1"; cd "$1"
[ -d .git ] || { git init -q; git remote add origin https://github.com/Quickintosh/quickintosh; }
git config remote.origin.promisor true
git config remote.origin.partialclonefilter blob:none
git sparse-checkout set --no-cone /shell/ '!/shell/src/assets/wallpapers/' '!/shell/src/assets/fonts/SF*' '!/shell/src/assets/MacOS-Tahoe-Cursor/' /modules/quickintosh/gaming/ \
    /modules/quickintosh/rendering/native/ /defaults/ /profiles/current-desktop/ /upstream/SOURCES.json /arch/update.py \
    /modules/quickintosh/window-manager/window-frame.cpp /modules/quickintosh/compositor/
git rev-parse -q --verify "$want^{commit}" >/dev/null 2>&1 && [ "$want" != main ] ||
    { git fetch -q --depth 1 --filter=blob:none origin "$want"; want=FETCH_HEAD; }
git checkout -q --detach "$want"
git log -1 --format='upstream %h of %cs'
