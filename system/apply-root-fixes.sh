#!/usr/bin/env bash
# Root-only fixes from the 2026-12-17 review. Run once on the laptop:
#   sudo ~/src/better-quickintosh/system/apply-root-fixes.sh
# Idempotent. Every file it replaces is copied to /root/better-quickintosh-backup/.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }

HERE="$(cd "$(dirname "$0")" && pwd)"
BK="/root/better-quickintosh-backup/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BK"
save() { [ -e "$1" ] && cp -a --parents "$1" "$BK/" || true; }

echo "==> 1. Stop loading ec_sys with write support"
# Raw EC writes were opened to the wheel group (and /sys/kernel/debug to all
# users) by apply-hardware-unlock.sh. EC fan control is disabled in
# fan-curve.json anyway; helperd uses hp-wmi.
for f in /etc/modprobe.d/99-ec-sys.conf /etc/modules-load.d/ec_sys.conf; do
    if [ -e "$f" ]; then save "$f"; rm -f "$f"; echo "    removed $f"; fi
done
chmod 0700 /sys/kernel/debug 2>/dev/null || true
modprobe -r ec_sys 2>/dev/null && echo "    ec_sys unloaded" || echo "    ec_sys busy/not loaded (gone after reboot)"

echo "==> 2. Stop 02-mx250-runtimepm.conf overriding the battery profile"
# Both files together: the battery ASPM setting moved from 02 to 01.
for f in 01-battery.conf 02-mx250-runtimepm.conf; do
    save "/etc/tlp.d/$f"
    install -Dm644 "$HERE/etc/tlp.d/$f" "/etc/tlp.d/$f"
done
command -v tlp >/dev/null && tlp start >/dev/null && echo "    TLP reapplied"

echo
echo "Done. Backups: $BK"
echo "On battery, EPP should now read 'power':"
echo "    cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference"
