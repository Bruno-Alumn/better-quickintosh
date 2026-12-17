#!/usr/bin/env bash
# Instant Screen QR Code Scanner (Cmd+Option+Q): scan any QR code on screen -> clipboard.
set -euo pipefail

GRIM="$(command -v grim || echo grim)"
SLURP="$(command -v slurp || echo slurp)"
ZBAR="$(command -v zbarimg || echo zbarimg)"
WL_COPY="$(command -v wl-copy || echo wl-copy)"
PAPLAY="$(command -v paplay || echo paplay)"

GEOM="$("$SLURP" -b '#0e131188' -c '#a7c080ff' -w 2 2>/dev/null || true)"
[ -z "$GEOM" ] && exit 0

TMP="$(mktemp /tmp/screen-qr-XXXXXX.png)"
trap 'rm -f "$TMP"' EXIT

"$GRIM" -g "$GEOM" "$TMP"
DECODED="$("$ZBAR" --quiet --raw "$TMP" 2>/dev/null | head -n 1 || true)"

if [ -z "$DECODED" ]; then
    notify-send -a "QR Scanner" -t 2500 "No QR Code Found" "Select the full QR code including its white border." >/dev/null 2>&1 || true
    exit 0
fi

printf '%s' "$DECODED" | "$WL_COPY" --type "text/plain;charset=utf-8"
SND="$HOME/.local/share/quickintosh/sounds/complete.wav"
if [ -r "$SND" ]; then
    (pw-play --volume 0.55 "$SND" >/dev/null 2>&1 || "$PAPLAY" "$SND" >/dev/null 2>&1 || true) &
fi
notify-send -a "QR Scanner" -t 3500 "QR Code Copied" "$DECODED" >/dev/null 2>&1 || true
