#!/usr/bin/env bash
# Shifted-exponential perceptual brightness curve:
#   frac(t) = min + (1 - min) * (exp(k * t) - 1) / (exp(k) - 1),  t in [0, 1]
# Starts with a clean ~1.2% increment at low brightness and grows smoothly to
# ~9.8% at high brightness across 24 steps (plus 1/3-step micro tuning).
# Usage: macos-brightness.sh [+steps | -steps]  (e.g. +1, -1, +0.33, -0.33)
set -euo pipefail

DELTA="${1:-+1}"
TOTAL_STEPS=24
K=2.2
MIN_FRAC=0.01
. "${BASH_SOURCE[0]%/*}/find-device.sh"
find_backlight
BRIGHTCTL="$(command -v brightnessctl || echo /usr/bin/brightnessctl)"

# No backlight (a desktop, a closed laptop on some firmware): nothing to do.
CUR=$("$BRIGHTCTL" -d "$BACKLIGHT" get 2>/dev/null) || exit 0
MAX=$("$BRIGHTCTL" -d "$BACKLIGHT" max 2>/dev/null) || exit 0

NEW=$(awk -v cur="$CUR" -v max="$MAX" -v d="$DELTA" -v n="$TOTAL_STEPS" -v k="$K" -v lo="$MIN_FRAC" '
BEGIN {
    min_raw = int(max * lo + 0.5)
    if (min_raw < 1) min_raw = 1
    if (cur <= 0) {
        if (d <= 0) { print 0; exit }
        if (d <= 1.05) { print min_raw; exit }
        cur = min_raw
        d = d - 1.0
    } else if (d < 0 && cur <= min_raw) {
        print 0; exit
    }
    ek = exp(k) - 1.0
    frac = (max > 0) ? (cur / max) : lo
    if (frac < lo) frac = lo
    if (frac > 1.0) frac = 1.0
    u = (frac - lo) / (1.0 - lo)
    t = log(1.0 + u * ek) / k
    t_new = t + (d / n)
    if (t_new < 0.0) t_new = 0.0
    if (t_new > 1.0) t_new = 1.0
    frac_new = lo + (1.0 - lo) * ((exp(k * t_new) - 1.0) / ek)
    raw = int(frac_new * max + 0.5)
    if (d > 0 && raw <= cur && cur < max) raw = cur + 1
    if (d < 0 && raw >= cur && cur > min_raw) raw = cur - 1
    if (raw < min_raw) raw = min_raw
    if (raw > max) raw = max
    print raw
}')

"$BRIGHTCTL" -q -d "$BACKLIGHT" set "$NEW"

PCT=$(awk -v c="$NEW" -v m="$MAX" 'BEGIN { if (m <= 0) print 50; else printf "%.3f", (c * 100.0) / m }')
NOW=$(date +%s.%N)

RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
DIR="$RUNTIME/quickintosh-brightness"
mkdir -p "$DIR"
# Write in-place (preserving inode) so Quickshell QFileSystemWatcher fires on every press.
printf '{"available": true, "value": %s, "backend": "backlight", "at": %s}\n' "$PCT" "$NOW" > "$DIR/value.json"
