#!/usr/bin/env bash
# Check the running session on the laptop after a deploy. Run it there, from this checkout, in
# a terminal of the session or over SSH:
#   tools/smoke-live.sh            look only: nothing is changed, started or restarted
#   tools/smoke-live.sh --active   also reload the Hyprland config and read the errors of that
#                                  very reload, and step the backlight once and back
# One line per check. Exits 1 if a check failed. SKIP is for what cannot be looked at from
# here (a tool that is not installed); with SMOKE_STRICT=1 that is a failure too.
#
# Looking means: hyprctl queries, /proc, /sys, `systemctl --user is-active`, `loginctl
# show-session` and one D-Bus question to fprintd (which wakes it, as every login does).
# The offline tests point SMOKE_PROC and SMOKE_SYS at a made-up /proc and /sys.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"

ACTIVE=0
case "$#:${1:-}" in
    0:) ;;
    1:--active) ACTIVE=1 ;;
    *) echo "usage: $0 [--active]" >&2; exit 2 ;;
esac

PROC="${SMOKE_PROC:-/proc}"
SYS="${SMOKE_SYS:-/sys}"
ME="$(id -u)"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$ME}"
RT="$XDG_RUNTIME_DIR"
OV="$HOME/.local/share/quickintosh/overlay-quickintosh-source-custom"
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

# --- the Hyprland session ---------------------------------------------------------------

LIVE=0
HYPR_PID=""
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

check_hyprland() {
    local out want n errors
    if [ "$LIVE" != 1 ]; then
        bad "Hyprland session" "no running Hyprland of this user answers (hyprctl: ${HYPRCTL:-not found})"
        return
    fi
    ok "Hyprland session answers ($HYPRLAND_INSTANCE_SIGNATURE)"

    want="$(sed -n 's/.*"hyprland_version": *"\([^"]*\)".*/\1/p' "$REPO/tools/hypr-api.json" 2>/dev/null | head -n1)"
    out="$(hc version | sed -n 's/^Hyprland \([0-9][0-9.]*\) .*/\1/p' | head -n1)"
    if [ -z "$want" ]; then
        skip "Hyprland version (tools/hypr-api.json is not here)"
    elif [ "$out" = "$want" ]; then
        ok "Hyprland $out: the release the plugin and the offline API checks are for"
    else
        bad "Hyprland version" "running ${out:-an unknown version}; the plugin and tools/hypr-api.json are for $want"
    fi

    # `hyprctl configerrors` is emptied by every later `hyprctl dispatch` or `eval`, and the
    # shell sends those all day: only a reload and the question in one request is an answer.
    if [ "$ACTIVE" = 1 ]; then
        out="$(hc --batch 'reload ; configerrors')"
        errors="$(printf '%s\n' "$out" | tail -n +2 | grep -v '^[[:space:]]*$')"
        if [ "$(printf '%s\n' "$out" | head -n1)" != ok ]; then
            bad "config reload" "${out:-hyprctl did not answer}"
        elif [ -z "$errors" ]; then
            ok "the config reloads without errors"
        else
            bad "config errors after a reload" "$errors"
        fi
    else
        errors="$(hc configerrors | grep -v '^[[:space:]]*$')"
        if [ -z "$errors" ]; then
            ok "no config errors listed (the list empties at every hyprctl dispatch/eval; --active reloads and asks at once)"
        else
            bad "config errors" "$errors"
        fi
    fi

    # Emergency mode is a config that registered no binding: Hyprland then adds three of its own.
    n="$(hc binds | grep -c '^bind$')"
    if [ "${n:-0}" -ge 100 ]; then
        ok "key bindings are registered ($n)"
    else
        bad "key bindings" "only ${n:-0} registered: the config did not load (emergency mode?)"
    fi

    # lock-screen.sh restarts a crashed hyprlock; Hyprland refuses that without this option.
    out="$(hc getoption misc:allow_session_lock_restore | head -n1)"
    case "$out" in
        "int: 1" | "bool: true") ok "a crashed hyprlock may be started again (misc:allow_session_lock_restore)" ;;
        *) bad "misc:allow_session_lock_restore" "hyprctl getoption says: ${out:-nothing}" ;;
    esac

    want="$(sed -n 's/.*return {"macos-topbar-ceiling",.*"\([0-9][0-9.]*\)"};.*/\1/p' \
        "$REPO/plugin/macos-topbar-ceiling/macos_topbar_ceiling.cpp" 2>/dev/null | head -n1)"
    out="$(hc plugin list | awk '/^Plugin macos-topbar-ceiling / { found = 1 } found && /Version:/ { print $2; exit }')"
    if [ -z "$out" ]; then
        bad "plugin macos-topbar-ceiling" "not loaded (hyprctl plugin list)"
    elif [ -z "$want" ]; then
        skip "plugin version: $out is loaded, the source to compare it with is not here"
    elif [ "$out" = "$want" ]; then
        ok "plugin macos-topbar-ceiling $out is loaded"
    else
        bad "plugin macos-topbar-ceiling" "loaded: $out, this checkout builds $want (deploy.sh plugin, then log out and in)"
    fi
}

# The compositor must sit in a local graphical login session: that is what gives it, and all
# it starts, the seat (logind and polkit refuse brightness and Touch ID to anything else).
check_session() {
    local scope id props
    [ "$LIVE" = 1 ] || return 0
    HYPR_PID="$(head -n1 "$RT/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.lock" 2>/dev/null || true)"
    case "$HYPR_PID" in '' | *[!0-9]*) HYPR_PID="" ;; esac
    if [ -z "$HYPR_PID" ] || [ ! -r "$PROC/$HYPR_PID/cgroup" ]; then
        bad "compositor process" "no live pid in $RT/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.lock"
        HYPR_PID=""
        return
    fi
    scope="$(sed -n 's|.*/\(session-[^/]*\)\.scope.*|\1|p' "$PROC/$HYPR_PID/cgroup" | head -n1)"
    if [ -z "$scope" ]; then
        bad "the compositor runs in a login session" "its cgroup is $(tr '\n' ' ' < "$PROC/$HYPR_PID/cgroup")"
        return
    fi
    id="${scope#session-}"
    if ! have loginctl; then skip "login session $id is graphical and on seat0 (no loginctl)"; return; fi
    props="$(limited loginctl show-session "$id" -p Type -p Seat -p Remote 2>/dev/null | sort | tr '\n' ' ')"
    case "$props" in
        "Remote=no Seat=seat0 Type=wayland ") ok "the compositor runs in login session $id (wayland, seat0, local)" ;;
        *) bad "the compositor's login session $id" "wanted Remote=no Seat=seat0 Type=wayland, got: ${props:-nothing}" ;;
    esac
}

# --- processes ------------------------------------------------------------------------

# "pid<TAB>name<TAB>arguments" for this user's processes. The kernel cuts a process name to
# 15 characters (quickintosh-hel), so the name is taken from argv[0].
TABLE=""
process_table() {
    local d args arg0
    for d in "$PROC"/[0-9]*; do
        [ -O "$d" ] && [ -r "$d/cmdline" ] || continue
        args="$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null)" || continue
        [ -n "$args" ] || continue
        arg0="${args%% *}"
        printf '%s\t%s\t%s\n' "${d##*/}" "${arg0##*/}" "$args"
    done
}
# pids_of NAME [TEXT]: processes of that name (with TEXT among the arguments).
pids_of() {
    printf '%s\n' "$TABLE" | awk -F'\t' -v name="$1" -v text="${2:-}" '$2 == name && (text == "" || index($3, text)) { print $1 }'
}

# once LABEL PIDS WHERE: exactly one process, and (WHERE=session) in the cgroup of the
# compositor. A daemon started from an SSH login lands in that login's scope instead: no
# seat, and gone when the SSH session ends.
once() {
    local label="$1" pids="$2" where="$3" n pid
    n="$(printf '%s\n' "$pids" | grep -c .)"
    if [ "$n" != 1 ]; then
        bad "$label runs exactly once" "$n running$([ "$n" = 0 ] || printf ': pid %s' "$(printf '%s' "$pids" | tr '\n' ' ')")"
        return
    fi
    pid="$pids"
    if [ "$where" != session ]; then ok "$label runs exactly once (pid $pid)"; return; fi
    if [ -z "$HYPR_PID" ] || [ ! -r "$PROC/$pid/cgroup" ]; then
        bad "$label runs in the graphical session" "runs once (pid $pid), but the compositor's cgroup is unknown"
    elif cmp -s "$PROC/$HYPR_PID/cgroup" "$PROC/$pid/cgroup"; then
        ok "$label runs exactly once, in the graphical session (pid $pid)"
    else
        bad "$label runs in the graphical session" "pid $pid is in $(tr '\n' ' ' < "$PROC/$pid/cgroup")"
    fi
}

check_processes() {
    local d shell
    if [ ! -d "$PROC" ]; then skip "processes (no $PROC)"; return; fi
    TABLE="$(process_table)"
    shell="$(pids_of quickshell "$OV")"
    [ -n "$shell" ] || shell="$(pids_of .quickshell-wrapped "$OV")"
    once "Quickshell" "$shell" session
    for d in quickintosh-helperd quickintosh-ambientd sequoia-snap-rs tinycast-rs; do
        once "$d" "$(pids_of "$d")" session
    done
    # Only quickintosh-ambientd may start it (AGENTS.md 7); two of them fight over the colours.
    shell="$(pids_of hyprsunset)"
    [ -n "$shell" ] || shell="$(pids_of .hyprsunset-wrapped)"
    once "hyprsunset" "$shell" session
    # A systemd user service: its own cgroup, with the session environment imported.
    once "quickintosh-idled" "$(pids_of quickintosh-idled)" unit
}

check_units() {
    local state
    if ! have systemctl; then skip "systemd user units (no systemctl)"; return; fi
    state="$(limited systemctl --user is-active quickintosh-idled.service 2>/dev/null)"
    if [ "$state" = active ]; then ok "quickintosh-idled.service is active"; else bad "quickintosh-idled.service" "is-active says: ${state:-nothing}"; fi
    # Started by D-Bus at the first screen share or file dialog: not running yet is fine.
    state="$(limited systemctl --user is-active quickintosh-portal-hyprland.service 2>/dev/null)"
    case "$state" in
        active) ok "quickintosh-portal-hyprland.service is active" ;;
        inactive) ok "quickintosh-portal-hyprland.service has not been needed yet (inactive, not failed)" ;;
        *) bad "quickintosh-portal-hyprland.service" "is-active says: ${state:-nothing}" ;;
    esac
    state="$(limited systemctl --user list-units --state=failed --no-legend --plain 'quickintosh-*' 2>/dev/null | grep -v '^[[:space:]]*$')"
    if [ -z "$state" ]; then ok "no quickintosh-* user unit has failed"; else bad "failed user units" "$state"; fi
}

# --- runtime files ----------------------------------------------------------------------

# state_file LABEL PATH dir|socket|file private|ours
# ours: this user's, and nobody else may write it. private: nobody else may touch it at all.
state_file() {
    local label="$1" p="$2" kind="$3" privacy="$4" line mode
    case "$kind" in
        dir) [ -d "$p" ] ;;
        socket) [ -S "$p" ] ;;
        *) [ -f "$p" ] ;;
    esac || { bad "$label" "$p is missing or not a $kind"; return; }
    line="$(ls -ldn "$p" 2>/dev/null)"
    mode="${line:0:10}"
    if [ "$(printf '%s\n' "$line" | awk '{ print $3 }')" != "$ME" ]; then
        bad "$label" "$p belongs to another user: $line"
    elif [ "$privacy" = private ] && [ "${mode:4:6}" != "------" ]; then
        bad "$label" "$p is open to other users: $mode"
    elif [ "${mode:5:1}${mode:8:1}" != "--" ]; then
        bad "$label" "$p is writable by other users: $mode"
    else
        ok "$label ($mode)"
    fi
}

check_state_files() {
    state_file "runtime directory" "$RT" dir private
    state_file "brightness socket of helperd" "$RT/quickintosh-brightness.sock" socket ours
    state_file "helperd lock" "$RT/quickintosh-helperd.lock" file ours
    state_file "fan state of helperd" "$RT/quickintosh-fan-state.json" file ours
    state_file "Tinycast IPC directory" "$RT/quickintosh-ipc" dir private
    state_file "ambientd directory" "$RT/quickintosh-ambient" dir private
    state_file "ambientd command socket" "$RT/quickintosh-ambient/cmd.sock" socket ours
    state_file "ambientd state" "$RT/quickintosh-ambient/state.json" file ours
    state_file "idled lock" "$RT/quickintosh-idled.lock" file ours
    if [ "$LIVE" = 1 ]; then
        state_file "hyprsunset socket" "$RT/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.hyprsunset.sock" socket ours
    fi
}

# --- power, fan, fingerprint -------------------------------------------------------------

check_hardware() {
    local f v pwm
    # AGENTS.md 6: PL1 at most 25 W on this 15 W chassis. helperd never sets less than 9 W;
    # far below that the machine crawls. PL2 at most 35 W.
    f="$SYS/class/powercap/intel-rapl:0/constraint_0_power_limit_uw"
    v="$(cat "$f" 2>/dev/null)"
    case "$v" in
        '' | *[!0-9]*) bad "RAPL long-term limit (PL1)" "cannot read a number from $f" ;;
        *) if [ "$v" -ge 5000000 ] && [ "$v" -le 25000000 ]; then ok "RAPL PL1 is $((v / 1000000)) W (5..25 W)"
           else bad "RAPL long-term limit (PL1)" "$v uW is outside 5..25 W"; fi ;;
    esac
    f="$SYS/class/powercap/intel-rapl:0/constraint_1_power_limit_uw"
    v="$(cat "$f" 2>/dev/null)"
    case "$v" in
        '' | *[!0-9]*) bad "RAPL short-term limit (PL2)" "cannot read a number from $f" ;;
        *) if [ "$v" -ge 5000000 ] && [ "$v" -le 35000000 ]; then ok "RAPL PL2 is $((v / 1000000)) W (5..35 W)"
           else bad "RAPL short-term limit (PL2)" "$v uW is outside 5..35 W"; fi ;;
    esac

    # hp-wmi knows 0 (full speed) and 2 (the BIOS decides). 1 would be a fixed speed nobody sets.
    pwm=""
    for f in "$SYS"/devices/platform/hp-wmi/hwmon/*/pwm1_enable; do
        [ -e "$f" ] && pwm="$f"
    done
    v="$(cat "$pwm" 2>/dev/null)"
    case "$v" in
        0) ok "fan mode: full speed (hp-wmi pwm1_enable 0)" ;;
        2) ok "fan mode: BIOS automatic (hp-wmi pwm1_enable 2)" ;;
        *) bad "fan mode" "hp-wmi pwm1_enable is '${v:-unreadable}' (${pwm:-no $SYS/devices/platform/hp-wmi/hwmon/*/pwm1_enable}); want 0 or 2" ;;
    esac

    # AGENTS.md 6: the embedded controller stays read-only.
    v="$(cat "$SYS/module/ec_sys/parameters/write_support" 2>/dev/null)"
    if [ "$v" = Y ]; then bad "EC write access" "ec_sys is loaded with write_support=1"; else ok "the embedded controller is not writable (ec_sys write_support)"; fi
}

check_fingerprint() {
    local out
    if ! have busctl; then skip "fprintd (no busctl)"; return; fi
    out="$(limited busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Manager \
        net.reactivated.Fprint.Manager GetDefaultDevice 2>&1)"
    case "$out" in
        'o "/net/reactivated/Fprint/Device/'*) ok "fprintd answers and has a reader" ;;
        *) bad "fprintd" "${out:-no answer within 10 s}" ;;
    esac
}

# --- checks that change something, and put it back ----------------------------------------

backlight() { cat "$SYS/class/backlight/intel_backlight/brightness" 2>/dev/null; }

# wait_backlight NOT_THIS: until the backlight is no longer NOT_THIS (helperd goes through logind).
wait_backlight() {
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        [ "$(backlight)" != "$1" ] && return 0
        sleep 0.1
    done
    return 1
}

check_brightness_round_trip() {
    local send="$HOME/.local/bin/brightness-send" before max mid after first second
    [ -x "$send" ] || { bad "brightness step" "$send is not installed"; return; }
    before="$(backlight)"
    max="$(cat "$SYS/class/backlight/intel_backlight/max_brightness" 2>/dev/null)"
    case "$before:$max" in *[!0-9:]* | :* | *:) bad "brightness step" "cannot read the backlight under $SYS/class/backlight/intel_backlight"; return ;; esac
    # At full brightness there is no step up: go down and back instead.
    if [ "$before" -ge "$max" ]; then first=-1; second=+1; else first=+1; second=-1; fi
    "$send" "$first" || { bad "brightness step" "brightness-send $first failed (helperd's socket?)"; return; }
    if ! wait_backlight "$before"; then
        bad "brightness step" "brightness-send $first changed nothing within 2 s (backlight stays $before of $max)"
        return
    fi
    mid="$(backlight)"
    "$send" "$second" || { bad "brightness step back" "brightness-send $second failed; the backlight is at $mid, it was $before"; return; }
    wait_backlight "$mid" || true
    after="$(backlight)"
    # The curve rounds: one step there and one back may land a hair beside the start.
    if [ "$((after > before ? after - before : before - after))" -le "$((max / 100 + 1))" ]; then
        ok "brightness: one step ($before -> $mid) and back ($after)"
    else
        bad "brightness step back" "was $before, stepped to $mid, came back to $after (of $max)"
    fi
}

find_session
check_hyprland
check_session
check_processes
check_units
check_state_files
check_hardware
check_fingerprint
if [ "$ACTIVE" = 1 ]; then check_brightness_round_trip; fi
printf '\n%d passed, %d failed, %d skipped\n' "$PASS" "$FAIL" "$SKIP"
[ "$FAIL" -eq 0 ]
