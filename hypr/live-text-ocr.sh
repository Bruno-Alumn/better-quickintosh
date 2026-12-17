#!/usr/bin/env bash
# macOS Live Text Anywhere (Cmd+Shift+O): OCR any screen region (EN+ES) -> Universal TailClip Clipboard.
set -euo pipefail

GRIM="$(command -v grim || echo /nix/store/j46b9y2gj3dyw2mma1hl2wcbz3b6llws-grim-1.5.0/bin/grim)"
SLURP="$(command -v slurp || echo /nix/store/m97iqv281jf4lcwfs6hsixjb3pmnhaqz-slurp-1.5.0/bin/slurp)"
TESS="$(command -v tesseract || echo /nix/store/h0v9ryp6b883vlfsl2nqlhfqwmyipqm4-tesseract-5.5.3/bin/tesseract)"
WL_COPY="$(command -v wl-copy || echo /nix/store/5biz40pc9n1r463bqnky55vjp42bxg76-wl-clipboard-2.3.0/bin/wl-copy)"
PAPLAY="$(command -v paplay || echo /nix/store/zj0y80bzx43np3lr4374fxy69sbh9gn2-pulseaudio-17.0/bin/paplay)"

GEOM="$("$SLURP" -b '#0e131188' -c '#a7c080ff' -w 2 2>/dev/null || true)"
[ -z "$GEOM" ] && exit 0

TMP="$(mktemp /tmp/live-text-ocr-XXXXXX.png)"
trap 'rm -f "$TMP"' EXIT

"$GRIM" -g "$GEOM" "$TMP"
TEXT="$("$TESS" "$TMP" stdout -l eng+spa --psm 6 2>/dev/null | sed -e 's/[[:space:]]*$//' | awk 'NF{p=1} p' || true)"

if [ -z "$TEXT" ]; then
    notify-send -a "Live Text OCR" -t 2500 "No Text Detected" "Try selecting a sharper or larger region." >/dev/null 2>&1 || true
    exit 0
fi

printf '%s' "$TEXT" | "$WL_COPY" --type "text/plain;charset=utf-8"
[ -x "$PAPLAY" ] && [ -r /usr/share/sounds/freedesktop/stereo/complete.oga ] && "$PAPLAY" /usr/share/sounds/freedesktop/stereo/complete.oga >/dev/null 2>&1 &

PREVIEW="$(printf '%s' "$TEXT" | tr '\n' ' ' | cut -c1-120)"
notify-send -a "Live Text OCR" -t 3500 "Copied Text to Clipboard" "$PREVIEW" >/dev/null 2>&1 || true
