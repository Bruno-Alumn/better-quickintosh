#!/bin/sh
# Single-instance launcher for the native Rust Sequoia snap-zone glass overlay.
# sequoia-snap-rs exits 0 when the compositor goes away and non-zero on a Wayland
# error; restart it on errors (at most 5 times in a row), logging to the runtime dir.
set -u
pgrep -x sequoia-snap-rs >/dev/null 2>&1 && exit 0
LOG="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/sequoia-snap-rs.log"
# Keep one previous log instead of appending for the whole session.
[ -f "$LOG" ] && [ "$(wc -c <"$LOG")" -gt 262144 ] && mv -f "$LOG" "$LOG.old"
tries=0
while [ "$tries" -lt 5 ]; do
    started=$(date +%s)
    "$HOME/.local/bin/sequoia-snap-rs" 2>>"$LOG"
    rc=$?
    echo "$(date '+%F %T') sequoia-snap-rs exited with $rc" >>"$LOG"
    [ "$rc" -eq 0 ] && exit 0
    # A run that lasted a minute or more resets the counter.
    [ $(( $(date +%s) - started )) -ge 60 ] && tries=0
    tries=$((tries + 1))
    sleep 1
done
