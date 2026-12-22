#!/usr/bin/env bash
# Instant Screen QR Code Scanner (Cmd+Option+Q): scan any QR code on screen -> clipboard.
set -euo pipefail

for tool in grim slurp zbarimg wl-copy; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        notify-send -a "QR Scanner" -t 3500 "QR Scanner Unavailable" "Missing program: $tool" >/dev/null 2>&1 || true
        exit 1
    fi
done

RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
GEOM="$(slurp -b '#0e131188' -c '#a7c080ff' -w 2 2>/dev/null || true)"
[ -z "$GEOM" ] && exit 0

TMP="$(mktemp "$RUNTIME/screen-qr-XXXXXX.png")"
trap 'rm -f "$TMP"' EXIT

grim -g "$GEOM" "$TMP"
DECODED="$(zbarimg --quiet --raw "$TMP" 2>/dev/null | head -n 1 || true)"

if [ -z "$DECODED" ]; then
    notify-send -a "QR Scanner" -t 2500 "No QR Code Found" "Select the full QR code including its white border." >/dev/null 2>&1 || true
    exit 0
fi

printf '%s' "$DECODED" | wl-copy --type "text/plain;charset=utf-8"
SND="$HOME/.local/share/quickintosh/sounds/complete.wav"
if [ -r "$SND" ]; then
    (pw-play --volume 0.55 "$SND" >/dev/null 2>&1 || paplay "$SND" >/dev/null 2>&1 || true) &
fi
notify-send -a "QR Scanner" -t 3500 "QR Code Copied" "$DECODED" >/dev/null 2>&1 || true
