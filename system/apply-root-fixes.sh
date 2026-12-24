#!/usr/bin/env bash
# Root-only fixes from the 2026-12-17 review, a polkit check and the polkit PAM file. Run on the laptop:
#   sudo ~/src/better-quickintosh/system/apply-root-fixes.sh
# Idempotent. Every file it replaces is copied to /root/better-quickintosh-backup/.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${BQ_ROOT:-}" # the offline tests point this at a made-up root
BK="$ROOT/root/better-quickintosh-backup/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BK"
# Stops the script if the copy fails: never replace a file without a backup.
save() {
    [ -e "$ROOT$1" ] || return 0
    mkdir -p "$BK$(dirname "$1")"
    cp -a "$ROOT$1" "$BK$1"
}
# put SOURCE FILE: written beside FILE, then renamed over it, so that a full disk or a power cut
# leaves the old file and never half of the new one.
put() {
    mkdir -p "$(dirname "$ROOT$2")"
    if install -m644 "$1" "$ROOT$2.bq-new" && mv -f "$ROOT$2.bq-new" "$ROOT$2"; then return 0; fi
    rm -f "$ROOT$2.bq-new"
    echo "    FAILED to write $2; the old file is still in place" >&2
    return 1
}

echo "==> 1. Stop loading ec_sys with write support"
# Raw EC writes were opened to the wheel group (and /sys/kernel/debug to all
# users) by apply-hardware-unlock.sh. EC fan control is disabled in
# fan-curve.json anyway; helperd uses hp-wmi.
for f in /etc/modprobe.d/99-ec-sys.conf /etc/modules-load.d/ec_sys.conf; do
    if [ -e "$ROOT$f" ]; then save "$f"; rm -f "$ROOT$f"; echo "    removed $f"; fi
done
chmod 0700 "$ROOT/sys/kernel/debug" 2>/dev/null || true
modprobe -r ec_sys 2>/dev/null && echo "    ec_sys unloaded" || echo "    ec_sys busy/not loaded (gone after reboot)"

echo "==> 2. Stop 02-mx250-runtimepm.conf overriding the battery profile"
# Both files together: the battery ASPM setting moved from 02 to 01.
# TLP 1.11 calls these settings *_ON_BAL and still reads *_ON_BAT, so any version will do. 02 names
# the PCI addresses of the MX250: on a machine without it they belong to something else. (Where
# an earlier 02 is installed it is replaced in any case, or it would go on overriding 01.)
if ! command -v tlp >/dev/null; then
    echo "    SKIPPED: TLP is not installed"
else
    for f in 01-battery.conf 02-mx250-runtimepm.conf; do
        if [ "$f" = 02-mx250-runtimepm.conf ] && [ ! -e "$ROOT/etc/tlp.d/$f" ] &&
            [ "$(cat "$ROOT/sys/bus/pci/devices/0000:02:00.0/vendor" 2>/dev/null)" != 0x10de ]; then
            echo "    SKIPPED $f: no NVIDIA card at 02:00.0"
            continue
        fi
        if cmp -s "$HERE/etc/tlp.d/$f" "$ROOT/etc/tlp.d/$f"; then echo "    ok: $f is already installed"; continue; fi
        save "/etc/tlp.d/$f"
        put "$HERE/etc/tlp.d/$f" "/etc/tlp.d/$f"
        echo "    installed $f"
    done
fi
if ! command -v tlp >/dev/null; then :
elif tlp start >/dev/null; then echo "    TLP reapplied"
else echo "    'tlp start' FAILED; see: tlp-stat -c"; fi

echo "==> 3. polkit authentication helper (only checked, nothing is changed)"
# polkit 127+ can run the helper from a systemd socket instead of setuid root. An agent needs one
# of the two; with neither, every password and Touch ID dialog fails at once.
HELPER=/usr/lib/polkit-1/polkit-agent-helper-1
if systemctl is-active --quiet polkit-agent-helper.socket 2>/dev/null; then
    echo "    ok: polkit-agent-helper.socket (127+)"
    echo "    If a dialog refuses a correct password: journalctl -b -u 'polkit-agent-helper@*'"
elif [ -u "$HELPER" ]; then
    echo "    ok: setuid helper"
elif systemctl cat polkit-agent-helper.socket >/dev/null 2>&1; then
    echo "    NOT WORKING: the helper is not setuid and its socket is off. To fix it:"
    echo "        systemctl enable --now polkit-agent-helper.socket"
else
    echo "    NOT WORKING: $HELPER is not setuid root. To fix it: reinstall polkit"
fi

echo "==> 4. A dismissed polkit dialog must not count as a wrong password"
# See the comment in etc/pam.d/polkit-1. The file is only installed over the two files it was
# written against: the polkit-1 this repo had before, and Arch's system-auth. Anything else is
# left alone. Only polkit dialogs read it; sudo and the login screen do not.
pam_lines() { grep -vE '^[[:space:]]*(#|$)' "$1" | tr -s '[:blank:]' ' ' | sed 's/ $//'; }
PAM_NEW="$HERE/etc/pam.d/polkit-1"
PAM_OLD='auth sufficient pam_fprintd.so max-tries=5 timeout=15
auth include system-auth
account include system-auth
password include system-auth
session include system-auth'
if [ ! -e "$ROOT/etc/pam.d/polkit-1" ] || [ ! -e "$ROOT/etc/pam.d/system-auth" ]; then
    echo "    SKIPPED: /etc/pam.d/polkit-1 or system-auth is missing"
elif cmp -s "$PAM_NEW" "$ROOT/etc/pam.d/polkit-1"; then
    echo "    ok: already installed"
elif [ "$(pam_lines "$ROOT/etc/pam.d/system-auth" | grep -E '^-?auth ')" != "$(pam_lines "$HERE/etc/pam.d/system-auth" | grep -E '^-?auth ')" ]; then
    echo "    SKIPPED: /etc/pam.d/system-auth differs from the one this was written against"
elif [ "$(pam_lines "$ROOT/etc/pam.d/polkit-1")" != "$PAM_OLD" ]; then
    echo "    SKIPPED: /etc/pam.d/polkit-1 is not the file this replaces"
else
    save /etc/pam.d/polkit-1
    put "$PAM_NEW" /etc/pam.d/polkit-1
    echo "    installed. To check: pkexec true, press Esc, wait 20 s; 'faillock --user <you>' stays empty."
    echo "    To undo: cp $BK/etc/pam.d/polkit-1 /etc/pam.d/polkit-1"
fi

echo
echo "Done. Backups: $BK"
echo "On battery, EPP should now read 'power':"
echo "    cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference"
