#!/usr/bin/env bash
# Instant Wayland Screen Recorder Toggle (Cmd+Shift+6).
# Uses Quickintosh's unified CaptureState recorder (menu-bar Stop pill + timer + Focus sync)
# when the shell is running, and coordinates via the shared wf-recorder.pid fallback otherwise.
set -euo pipefail

MODE="${1:-}"
QUICKINTOSH_BIN="$HOME/.local/share/quickintosh/bin/quickintosh"
PID_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/nixos-rice/wf-recorder.pid"
STATE="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/quickintosh-rec-file"

# Primary path: delegate default toggle to Quickintosh's unified CaptureState recorder so
# Cmd+Shift+5 and Cmd+Shift+6 share one wf-recorder instance, stop button, and timer.
if [ -z "$MODE" ] && [ -x "$QUICKINTOSH_BIN" ]; then
    if "$QUICKINTOSH_BIN" ipc call capture record >/dev/null 2>&1; then
        exit 0
    fi
fi

WFREC="$(command -v wf-recorder || echo wf-recorder)"
SLURP="$(command -v slurp || echo slurp)"
WL_COPY="$(command -v wl-copy || echo wl-copy)"
PAPLAY="$(command -v paplay || echo paplay)"
OUT_DIR="$HOME/Videos/Screencasts"

live_pid() {
    [ -r "$PID_FILE" ] || return 1
    local p
    p="$(tr -d '[:space:]' < "$PID_FILE" 2>/dev/null || true)"
    case "$p" in ''|*[!0-9]*) return 1 ;; esac
    # A stale file can name a recycled PID: only ever signal a recorder (Nix wraps it as
    # ".wf-recorder-wrapped", cut to 15 characters).
    case "$(cat "/proc/$p/comm" 2>/dev/null || true)" in
        *wf-recorder*) printf '%s\n' "$p" ;;
        *) return 1 ;;
    esac
}

# Stop an active recording by its tracked PID (never blindly pkill another recorder's process)
if REC_PID="$(live_pid)"; then
    FILE="$(cat "$STATE" 2>/dev/null || true)"
    rm -f "$STATE" "$PID_FILE"
    kill -INT "$REC_PID" 2>/dev/null || true
    # The MP4 index is written on exit; give long recordings time before using the file.
    for _ in $(seq 1 80); do
        kill -0 "$REC_PID" 2>/dev/null || break
        sleep 0.1
    done
    SND="$HOME/.local/share/quickintosh/sounds/record-stop.wav"
    if [ -r "$SND" ]; then
        (pw-play --volume 0.55 "$SND" >/dev/null 2>&1 || "$PAPLAY" "$SND" >/dev/null 2>&1 || true) &
    fi
    if [ -n "$FILE" ] && [ -s "$FILE" ]; then
        printf 'file://%s\r\n' "$FILE" | "$WL_COPY" --type text/uri-list 2>/dev/null || true
        notify-send -a "Screen Recorder" -t 3500 "Recording Saved & Copied" "$(basename "$FILE") (~/Videos/Screencasts)" >/dev/null 2>&1 || true
    else
        notify-send -a "Screen Recorder" -t 2500 "Recording Stopped" "Saved to ~/Videos/Screencasts" >/dev/null 2>&1 || true
    fi
    exit 0
fi

# Guard against starting a second encoder if an untracked wf-recorder is already running
if pgrep '^\.?wf-recorder' >/dev/null 2>&1; then
    notify-send -a "Screen Recorder" -t 2500 "Recording Already Active" "Stop the current recording before starting a new one." >/dev/null 2>&1 || true
    exit 0
fi

mkdir -p "$OUT_DIR" "$(dirname "$PID_FILE")"
FILE="$OUT_DIR/Screencast_$(date +%Y%m%d_%H%M%S).mp4"

. "${BASH_SOURCE[0]%/*}/find-device.sh"
find_render_node

GEOM_ARGS=()
if [ "${MODE:-region}" = "region" ]; then
    GEOM="$("$SLURP" -b '#0e131188' -c '#ff453aff' -w 2 2>/dev/null || true)"
    [ -z "$GEOM" ] && exit 0
    GEOM_ARGS=(-g "$GEOM")
else
    # With a second monitor wf-recorder asks on its terminal which one to record, and there is none.
    OUTPUT="$("$HOME/.local/share/quickintosh/bin/hyprctl" monitors -j 2>/dev/null | jq -r 'first(.[] | select(.focused)) | .name' 2>/dev/null || true)"
    [ -z "$OUTPUT" ] || GEOM_ARGS=(-o "$OUTPUT")
fi

echo "$FILE" > "$STATE"
START_SND="$HOME/.local/share/quickintosh/sounds/record-start.wav"
if [ -r "$START_SND" ]; then
    (pw-play --volume 0.55 "$START_SND" >/dev/null 2>&1 || "$PAPLAY" "$START_SND" >/dev/null 2>&1 || true) &
fi
# Prefer Intel VA-API hardware encoder; fall back to libx264 only if VA-API failed to start.
"$WFREC" ${GEOM_ARGS[@]+"${GEOM_ARGS[@]}"} -c h264_vaapi -d "$RENDER_NODE" -f "$FILE" >/dev/null 2>&1 &
WPID=$!
printf '%s\n' "$WPID" > "$PID_FILE"
wait "$WPID" || true
if [ -f "$STATE" ] && [ ! -s "$FILE" ]; then
    "$WFREC" ${GEOM_ARGS[@]+"${GEOM_ARGS[@]}"} -c libx264 -p preset=ultrafast -f "$FILE" >/dev/null 2>&1 &
    WPID=$!
    printf '%s\n' "$WPID" > "$PID_FILE"
    wait "$WPID" || true
fi
rm -f "$STATE" "$PID_FILE"
