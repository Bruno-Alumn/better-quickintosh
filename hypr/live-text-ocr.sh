#!/usr/bin/env bash
# macOS Live Text Anywhere (Cmd+Shift+O): OCR any screen region (EN+ES) -> Universal TailClip Clipboard.
set -euo pipefail

export LC_ALL=C.UTF-8 # character-safe text handling

for tool in grim slurp tesseract wl-copy; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        notify-send -a "Live Text OCR" -t 3500 "Live Text Unavailable" "Missing program: $tool" >/dev/null 2>&1 || true
        exit 1
    fi
done

RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
GEOM="$(slurp -b '#0e131188' -c '#a7c080ff' -w 2 2>/dev/null || true)"
[ -z "$GEOM" ] && exit 0

TMP="$(mktemp "$RUNTIME/live-text-ocr-XXXXXX.png")"
trap 'rm -f "$TMP"' EXIT

grim -g "$GEOM" "$TMP"
# Use the languages that are installed; one missing language file makes tesseract fail outright.
LANGS="$(tesseract --list-langs 2>/dev/null | grep -xE 'eng|spa' | paste -sd+ - || true)"
TEXT="$(tesseract "$TMP" stdout -l "${LANGS:-eng}" --psm 6 2>/dev/null | sed -e 's/[[:space:]]*$//' | awk 'NF{p=1} p' || true)"

if [ -z "$TEXT" ]; then
    notify-send -a "Live Text OCR" -t 2500 "No Text Detected" "Try selecting a sharper or larger region." >/dev/null 2>&1 || true
    exit 0
fi

printf '%s' "$TEXT" | wl-copy --type "text/plain;charset=utf-8"
SND="$HOME/.local/share/quickintosh/sounds/complete.wav"
if [ -r "$SND" ]; then
    (pw-play --volume 0.55 "$SND" >/dev/null 2>&1 || paplay "$SND" >/dev/null 2>&1 || true) &
fi

PREVIEW="${TEXT//$'\n'/ }"
[ "${#PREVIEW}" -gt 120 ] && PREVIEW="${PREVIEW:0:119}…"
notify-send -a "Live Text OCR" -t 3500 "Copied Text to Clipboard" "$PREVIEW" >/dev/null 2>&1 || true
