#!/bin/sh
# Single-instance launcher for the native Rust Sequoia snap-zone glass overlay.
set -eu
pgrep -x sequoia-snap-rs >/dev/null 2>&1 && exit 0
exec "$HOME/.local/bin/sequoia-snap-rs"
