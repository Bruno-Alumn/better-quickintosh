# shellcheck shell=bash disable=SC2034 # the scripts that source this file read the variables
# What tools/preflight.sh and tools/smoke-live.sh share. Sourced, not run; REPO is set.
# The offline tests point SMOKE_PROC and SMOKE_SYS at a made-up /proc and /sys.
PROC="${SMOKE_PROC:-/proc}"
SYS="${SMOKE_SYS:-/sys}"
export QI_SYS="$SYS"
. "$REPO/hypr/find-device.sh"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
RT="$XDG_RUNTIME_DIR"
HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"
[ -x "$HYPRCTL" ] || HYPRCTL="$(command -v hyprctl || true)"

PASS=0; FAIL=0; SKIP=0
ok()   { PASS=$((PASS + 1)); printf 'ok    %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1"; if [ -n "${2:-}" ]; then printf '%s\n' "$2" | sed 's/^/        /'; fi; }
skip() {
    if [ "${SMOKE_STRICT:-0}" = 1 ]; then bad "$1 (cannot be checked)"; else SKIP=$((SKIP + 1)); printf 'SKIP  %s\n' "$1"; fi
}
have() { command -v "$1" >/dev/null 2>&1; }
# Nothing may hang this script: a compositor or a bus that does not answer is a finding.
limited() { if have timeout; then timeout 10 "$@"; else "$@"; fi; }
hc() { [ -n "$HYPRCTL" ] && limited "$HYPRCTL" "$@" 2>/dev/null; }

LIVE=0   # 1 when a Hyprland instance of this user answers
find_session() {
    local sock sig
    [ -n "$HYPRCTL" ] || return 0
    if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && hc version >/dev/null; then LIVE=1; return 0; fi
    # Dead instances leave their directory behind, so ask each one, newest first.
    while IFS= read -r sock; do
        [ -n "$sock" ] || continue
        sig="$(basename "$(dirname "$sock")")"
        if HYPRLAND_INSTANCE_SIGNATURE="$sig" hc version >/dev/null; then
            export HYPRLAND_INSTANCE_SIGNATURE="$sig"
            LIVE=1
            return 0
        fi
    done < <(ls -1t "$RT"/hypr/*/.socket.sock 2>/dev/null || true)
}

# The Hyprland release that the plugin and the offline API checks are for.
pinned_hyprland() { sed -n 's/.*"hyprland_version": *"\([^"]*\)".*/\1/p' "$REPO/tools/hypr-api.json" 2>/dev/null | head -n1; }
# version_of < TEXT: the release in the line "Hyprland 0.57.2 built from ...".
version_of() { sed -n 's/^Hyprland \([0-9][0-9.]*\).*/\1/p' | head -n1; }

check_fingerprint_reader() {
    local out
    if ! have busctl; then skip "fprintd (no busctl)"; return 1; fi
    out="$(limited busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Manager \
        net.reactivated.Fprint.Manager GetDefaultDevice 2>&1)"
    case "$out" in
        'o "/net/reactivated/Fprint/Device/'*) ok "fprintd answers and has a reader" ;;
        *) bad "fprintd" "${out:-no answer within 10 s}"; return 1 ;;
    esac
    FPRINT_DEVICE="${out#o \"}"; FPRINT_DEVICE="${FPRINT_DEVICE%\"}"
}
