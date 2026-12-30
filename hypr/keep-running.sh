#!/bin/sh
# keep-running.sh NAME: run ~/.local/bin/NAME and start it again when it crashes or is killed.
# quickintosh-helperd locks the screen before sleep: without it the laptop would wake up unlocked.
# Exit 0 is meant (SIGTERM, a logout, another copy that already runs) and ends this script too.
set -u
bin="$HOME/.local/bin/$1"
log="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/$1.log"
session="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hypr/${HYPRLAND_INSTANCE_SIGNATURE:-}"
wait=1
while [ -x "$bin" ]; do
    started=$(date +%s)
    "$bin"
    rc=$?
    [ "$rc" -eq 0 ] && exit 0
    # After a logout there is nothing to keep running.
    [ -d "$session" ] || exit 0
    [ -f "$log" ] && [ "$(wc -c <"$log")" -gt 65536 ] && mv -f "$log" "$log.old"
    echo "$(date '+%F %T') $1 ended with $rc, starting it again in $wait s" >>"$log"
    # One that lasted a minute starts at once; one that cannot run is tried less and less often.
    [ $(( $(date +%s) - started )) -ge 60 ] && wait=1
    sleep "$wait"
    wait=$((wait * 2))
    [ "$wait" -gt 60 ] && wait=60
done
