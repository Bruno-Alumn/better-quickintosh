#!/usr/bin/env bash
# Copy the live sources on this machine into the repo (live -> repo).
# Use this to pick up edits made directly on the system; review with `git diff`.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$HOME/.gemini/antigravity/scratch"
OV="$HOME/.local/share/quickintosh/overlay-quickintosh-source-custom"
HY="$HOME/.config/quickintosh/hypr"
RS=(rsync -a --delete --exclude target --exclude __pycache__ --exclude '*.pyc')

mkdir -p "$REPO"/{plugin,rust,c,hypr,overlay,config,system}

"${RS[@]}" "$S/macos-topbar-ceiling/" "$REPO/plugin/macos-topbar-ceiling/"
"${RS[@]}" --exclude '*.sh' "$S/quickintosh-rust/" "$REPO/rust/"
"${RS[@]}" "$S/quickintosh-ambientd/" "$REPO/rust-ambientd/"
"${RS[@]}" "$S/macos-polkit-agent/" "$REPO/c/macos-polkit-agent/"
"${RS[@]}" "$S/macos-keyring-prompter/" "$REPO/c/macos-keyring-prompter/"
"${RS[@]}" --exclude hub-rust --exclude hub-python --exclude '*.zip' --exclude '*.tar.gz' \
    "$S/tailclip-bundle/" "$REPO/tailclip/"

# Overlay: only regular files (everything else is a symlink to upstream Quickintosh).
rm -rf "$REPO/overlay"; mkdir -p "$REPO/overlay"
( cd "$OV" && find . -type f ! -name '*.pyc' ! -path '*/__pycache__/*' -print0 ) |
    rsync -a --from0 --files-from=- "$OV/" "$REPO/overlay/"

"${RS[@]}" "$HY/" "$REPO/hypr/"
cp "$HOME/.config/hypr/hyprlock.conf" "$REPO/hypr/hyprlock.conf"

mkdir -p "$REPO/config/quickintosh" "$REPO/config/systemd-user"
for f in fan-curve.json ambient.json macos-scroll-scale; do
    [ -f "$HOME/.config/quickintosh/$f" ] && cp "$HOME/.config/quickintosh/$f" "$REPO/config/quickintosh/"
done
cp "$HOME/.config/ghostty/config" "$REPO/config/ghostty.config" 2>/dev/null || true
echo "imported into $REPO"
