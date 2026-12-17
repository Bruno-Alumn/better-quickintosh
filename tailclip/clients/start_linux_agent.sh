#!/bin/sh
# Single-instance Wayland launcher for TailClip Linux clipboard & file sync daemon.
set -eu
LOCK="${XDG_RUNTIME_DIR:-/tmp}/tailclip-linux-agent.lock"
exec flock -n "$LOCK" /usr/bin/python3 $HOME/.gemini/antigravity/scratch/tailclip/clients/linux_agent.py
