#!/usr/bin/env bash
# Instant Screen QR Code Scanner (Cmd+Shift+Q): scan any QR code on screen -> clipboard.
set -euo pipefail

GRIM="$(command -v grim || echo /nix/store/j46b9y2gj3dyw2mma1hl2wcbz3b6llws-grim-1.5.0/bin/grim)"
SLURP="$(command -v slurp || echo /nix/store/m97iqv281jf4lcwfs6hsixjb3pmnhaqz-slurp-1.5.0/bin/slurp)"
ZBAR="$(command -v zbarimg || echo /nix/store/lpg1kzqmbrwp7xx0rbv9b7iqam4lx0kf-zbar-0.23.93/bin/zbarimg)"
WL_COPY="$(command -v wl-copy || echo /nix/store/5biz40pc9n1r463bqnky55vjp42bxg76-wl-clipboard-2.3.0/bin/wl-copy)"
PAPLAY="$(command -v paplay || echo /nix/store/zj0y80bzx43np3lr4374fxy69sbh9gn2-pulseaudio-17.0/bin/paplay)"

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
[ -x "$PAPLAY" ] && [ -r /usr/share/sounds/freedesktop/stereo/complete.oga ] && "$PAPLAY" /usr/share/sounds/freedesktop/stereo/complete.oga >/dev/null 2>&1 &
notify-send -a "QR Scanner" -t 3500 "QR Code Copied" "$DECODED" >/dev/null 2>&1 || true
