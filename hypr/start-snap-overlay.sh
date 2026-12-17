#!/bin/sh
# Single-instance launcher for native Rust Sequoia snap-zone glass overlay + Wayland IdleMonitor.
set -eu
pgrep -x sequoia-snap-rs >/dev/null 2>&1 && exit 0
exec /home/hotpe/.local/bin/sequoia-snap-rs
