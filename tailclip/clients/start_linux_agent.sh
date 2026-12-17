#!/bin/sh
# Single-instance Wayland launcher for TailClip Linux clipboard & file sync daemon.
set -eu
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
LOCK="${XDG_RUNTIME_DIR:-/tmp}/tailclip-linux-agent.lock"
exec flock -n "$LOCK" /usr/bin/python3 "$SCRIPT_DIR/linux_agent.py"
