#!/usr/bin/env bash
# Instant Wayland Screen Recorder Toggle (Cmd+Shift+6): Intel VA-API hardware-encoded MP4.
# First press: select region (or fullscreen via "full" arg) and start recording.
# Second press: stop recording cleanly, copy MP4 to clipboard, and notify.
set -euo pipefail

WFREC="$(command -v wf-recorder || echo /nix/store/hscg0rk41ccfynim4v9g3m2rrv8892y0-wf-recorder-0.6.0/bin/wf-recorder)"
SLURP="$(command -v slurp || echo /nix/store/m97iqv281jf4lcwfs6hsixjb3pmnhaqz-slurp-1.5.0/bin/slurp)"
WL_COPY="$(command -v wl-copy || echo /nix/store/5biz40pc9n1r463bqnky55vjp42bxg76-wl-clipboard-2.3.0/bin/wl-copy)"
PAPLAY="$(command -v paplay || echo /nix/store/zj0y80bzx43np3lr4374fxy69sbh9gn2-pulseaudio-17.0/bin/paplay)"
OUT_DIR="$HOME/Videos/Screencasts"
STATE="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/quickintosh-rec-file"

# If already recording -> stop cleanly (remove $STATE BEFORE SIGINT so fallback branch never re-fires!)
if pgrep -x wf-recorder >/dev/null 2>&1; then
    FILE="$(cat "$STATE" 2>/dev/null || true)"
    rm -f "$STATE"
    pkill -INT -x wf-recorder 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -x wf-recorder >/dev/null 2>&1 || break
        sleep 0.1
    done
    [ -x "$PAPLAY" ] && [ -r /usr/share/sounds/freedesktop/stereo/complete.oga ] && "$PAPLAY" /usr/share/sounds/freedesktop/stereo/complete.oga >/dev/null 2>&1 &
    if [ -n "$FILE" ] && [ -s "$FILE" ]; then
        printf 'file://%s\r\n' "$FILE" | "$WL_COPY" --type text/uri-list 2>/dev/null || true
        notify-send -a "Screen Recorder" -t 3500 "Recording Saved & Copied" "$(basename "$FILE") (~/Videos/Screencasts)" >/dev/null 2>&1 || true
    else
        notify-send -a "Screen Recorder" -t 2500 "Recording Stopped" "Saved to ~/Videos/Screencasts" >/dev/null 2>&1 || true
    fi
    exit 0
fi

mkdir -p "$OUT_DIR"
FILE="$OUT_DIR/Screencast_$(date +%Y%m%d_%H%M%S).mp4"
MODE="${1:-region}"

GEOM_ARGS=()
if [ "$MODE" = "region" ]; then
    GEOM="$("$SLURP" -b '#0e131188' -c '#ff453aff' -w 2 2>/dev/null || true)"
    [ -z "$GEOM" ] && exit 0
    GEOM_ARGS=(-g "$GEOM")
fi

echo "$FILE" > "$STATE"
notify-send -a "Screen Recorder" -t 2200 "Recording Started" "Press Cmd+Shift+6 again to stop." >/dev/null 2>&1 || true

# Prefer Intel VA-API hardware encoder (zero CPU lag); ONLY fall back to libx264 if VA-API failed to start (not on user stop!)
"$WFREC" "${GEOM_ARGS[@]}" -c h264_vaapi -d /dev/dri/renderD128 -f "$FILE" >/dev/null 2>&1 || true
if [ -f "$STATE" ] && [ ! -s "$FILE" ]; then
    "$WFREC" "${GEOM_ARGS[@]}" -c libx264 -p preset=ultrafast -f "$FILE" >/dev/null 2>&1 || true
fi
rm -f "$STATE"
