#!/usr/bin/env bash
# Check the repo without the laptop: runs on macOS (bash 3.2) and Linux, installs nothing and
# writes only to a temporary directory.
#   tools/verify-offline.sh [shell|python|json|lua|api|qml|native|rules ...]     (default: all)
# Exits 1 if a check fails. A check whose tool is missing is reported as SKIP; with
# VERIFY_STRICT=1 that is a failure too.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
REPO="$PWD"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
export PYTHONDONTWRITEBYTECODE=1

PASS=0; FAIL=0; SKIP=0
ok()   { PASS=$((PASS + 1)); printf 'ok    %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1"; if [ -n "${2:-}" ]; then printf '%s\n' "$2" | sed 's/^/        /'; fi; }
skip() {
    if [ "${VERIFY_STRICT:-0}" = 1 ]; then bad "$1 (tool missing)"; else SKIP=$((SKIP + 1)); printf 'SKIP  %s\n' "$1"; fi
}
have() { command -v "$1" >/dev/null 2>&1; }

# Files of the working tree, new ones included, without build output. ("find" is the fallback
# for a copy without .git, such as the one sync-to-laptop.sh makes.)
list_files() {
    if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        git ls-files --cached --others --exclude-standard
    else
        find . -type f ! -path '*/target/*' ! -path '*/.git/*' ! -path '*/__pycache__/*' | sed 's|^\./||'
    fi | sort -u | while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done
}
list_files > "$TMP/files"

check_shell() {
    local f line out n=0 errors="" sh_errors="" scripts=()
    while IFS= read -r f; do
        IFS= read -r line < "$f" 2>/dev/null || line=""
        case "$line" in
            '#!'*bash*) out="$(bash -n "$f" 2>&1)" || errors="$errors$out"$'\n' ;;
            '#!'*/sh | '#!'*/sh' '* | '#!'*'env sh' | '#!'*/dash)
                # dash also catches bashisms that a bash-based /bin/sh lets through.
                if have dash; then out="$(dash -n "$f" 2>&1)"; else out="$(sh -n "$f" 2>&1)"; fi || errors="$errors$f: $out"$'\n' ;;
            *) case "$f" in *.sh) out="$(bash -n "$f" 2>&1)" || errors="$errors$out"$'\n' ;; *) continue ;; esac ;;
        esac
        n=$((n + 1)); scripts+=("$f")
    done < <(grep -vE '\.(png|jpg|jpeg|svg|wav|icns|ttf|otf|so|gz|zip)$' "$TMP/files")
    if [ -z "$errors" ]; then ok "shell syntax ($n scripts)"; else bad "shell syntax" "$errors"; fi
    if have shellcheck; then
        if sh_errors="$(shellcheck -S error -f gcc "${scripts[@]}" 2>&1)"; then ok "shellcheck (errors only)"; else bad "shellcheck" "$sh_errors"; fi
    else
        skip "shellcheck"
    fi
}

check_python() {
    have python3 || { skip "python"; return; }
    local out
    if out="$(python3 - "$TMP/files" <<'PY' 2>&1
import ast, sys, warnings
warnings.simplefilter("ignore")
count, bad = 0, 0
for path in open(sys.argv[1], encoding="utf-8").read().splitlines():
    with open(path, "rb") as fh:
        data = fh.read() if path.endswith(".py") else fh.read(80)
        if not path.endswith(".py"):
            if not (data.startswith(b"#!") and b"python" in data.split(b"\n")[0]):
                continue
            data += fh.read()
    count += 1
    try:
        ast.parse(data, path)
    except (SyntaxError, ValueError) as e:
        bad += 1
        print(f"{path}: {e}")
print(count)
sys.exit(bool(bad))
PY
)"; then ok "python syntax ($out files)"; else bad "python syntax" "$out"; fi
    if out="$(python3 tools/tests/run.py 2>&1)"; then
        ok "python unit tests ($(printf '%s\n' "$out" | sed -n 's/^Ran \([0-9]*\) tests$/\1/p') tests)"
    else
        bad "python unit tests" "$out"
    fi
}

check_json() {
    have python3 || { skip "json"; return; }
    local out
    if out="$(python3 - "$TMP/files" <<'PY' 2>&1
import json, sys
count, bad = 0, 0


def unique(pairs):
    keys = [k for k, _ in pairs]
    dup = {k for k in keys if keys.count(k) > 1}
    if dup:
        raise ValueError(f"duplicate keys: {', '.join(sorted(dup))}")
    return dict(pairs)


for path in open(sys.argv[1], encoding="utf-8").read().splitlines():
    if path.endswith(".json"):
        count += 1
        try:
            with open(path, encoding="utf-8") as fh:
                json.load(fh, object_pairs_hook=unique)
        except ValueError as e:
            bad += 1
            print(f"{path}: {e}")
print(count)
sys.exit(bool(bad))
PY
)"; then ok "json ($out files)"; else bad "json" "$out"; fi
    mkdir -p "$TMP/menubar"
    if out="$(HOME="$TMP/menubar" bash scripts/quickintosh-menubar validate "$REPO"/config/quickintosh/menubar.d/*.json 2>&1)"; then
        ok "menu bar manifests"
    else
        bad "menu bar manifests" "$out"
    fi
}

check_lua() {
    local lua="" c f out errors="" n=0 home="$TMP/home"
    # Hyprland 0.57 embeds Lua 5.5. An older 5.x still checks almost everything; 5.1 and
    # LuaJIT reject valid syntax.
    for c in lua5.5 lua lua5.4 lua54; do
        if have "$c" && "$c" -e 'assert(tonumber(_VERSION:match("%d%.%d")) >= 5.4)' >/dev/null 2>&1; then lua="$c"; break; fi
    done
    [ -n "$lua" ] || { skip "lua (needs Lua 5.4 or newer)"; return; }
    while IFS= read -r f; do
        n=$((n + 1))
        out="$(LUA_FILE="$f" "$lua" -e 'assert(loadfile(os.getenv("LUA_FILE")))' 2>&1)" || errors="$errors$out"$'\n'
    done < <(grep '\.lua$' "$TMP/files")
    if [ -z "$errors" ]; then ok "lua syntax ($n files, $("$lua" -e 'io.write(_VERSION)'))"; else bad "lua syntax" "$errors"; return; fi

    # The fake Hyprland API must refuse what the real one refuses, or the next check proves nothing.
    if out="$("$lua" tools/tests/test_hl_mock.lua "$REPO" 2>&1)"; then ok "$out"; else bad "hl_mock.lua against Hyprland's rules" "$out"; return; fi

    # The real config, in a throwaway home, against that fake API.
    mkdir -p "$home/.config/quickintosh" "$home/.config/hypr" "$home/.local/state/quickintosh-arch/rice" "$home/run"
    cp -R hypr "$home/.config/quickintosh/hypr"
    echo quickintosh > "$home/.local/state/quickintosh-arch/rice/active-shell"
    if out="$(env -i PATH="$PATH" HOME="$home" XDG_RUNTIME_DIR="$home/run" "$lua" tools/tests/test_hypr.lua "$REPO" "$home" 2>&1)"; then
        ok "$out"
    else
        bad "hypr config tests" "$out"
    fi
}

# Every hl.* call, dispatcher table, event name and hyprctl command in every file of the repo,
# against the API of the Hyprland release the laptop runs (tools/hypr-api.json). This reaches
# the Lua that QML, Python, Rust and shell files build as strings, which nothing runs offline.
check_api() {
    have python3 || { skip "hyprland api"; return; }
    local out
    if out="$(python3 tools/check-hypr-api.py --list "$TMP/files" 2>&1)"; then ok "hyprland api ($out)"; else bad "hyprland api" "$out"; fi
}

check_qml() {
    have python3 || { skip "qml"; return; }
    local out
    if out="$(python3 tools/lint-qml.py overlay 2>&1)"; then ok "qml lint ($out files)"; else bad "qml lint" "$out"; fi
}

# The C and C++ tests that need no Linux headers. They build in the temporary directory.
check_native() {
    local out d
    have make && { have gcc || have cc; } || { skip "native tests"; return; }
    for d in c plugin/macos-topbar-ceiling; do
        if out="$(make -C "$d" test BUILD="$TMP/build" 2>&1)"; then ok "make -C $d test"; else bad "make -C $d test" "$out"; fi
    done
}

# Rules from AGENTS.md that a grep can enforce.
check_rules() {
    local out f
    # 4: no user name in paths, no shared state in /tmp. /tmp/infinite-desktop-* is the
    # protocol of the upstream infinite-desktop scripts.
    out="$(grep -E '^(hypr|scripts|config|system|tools|overlay|rust|rust-ambientd|c)/' "$TMP/files" |
        grep -vE '^tools/(verify-offline\.sh|tests/)' | tr '\n' '\0' | xargs -0 grep -nIE '/home/hotpe' 2>/dev/null)"
    if [ -z "$out" ]; then ok "no hardcoded home directory"; else bad "hardcoded home directory (AGENTS.md 4)" "$out"; fi
    out="$(grep -E '^(hypr|scripts|config|system|tools)/' "$TMP/files" |
        grep -vE '^tools/(verify-offline\.sh|tests/)' | tr '\n' '\0' | xargs -0 grep -nIE '(^|[^A-Za-z0-9_.])/tmp(/|["}]|$)' 2>/dev/null |
        grep -v '/tmp/infinite-desktop-')"
    if [ -z "$out" ]; then ok "no shared state in /tmp"; else bad "raw /tmp paths (AGENTS.md 4)" "$out"; fi

    # 5: no pinned store path beyond those in the committed version.
    if git rev-parse HEAD >/dev/null 2>&1; then
        out="$(while IFS= read -r f; do
            grep -ohIE '/nix/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+' "$f" 2>/dev/null | sort -u > "$TMP/now"
            [ -s "$TMP/now" ] || continue
            git show "HEAD:$f" 2>/dev/null | grep -oE '/nix/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+' | sort -u > "$TMP/before"
            comm -23 "$TMP/now" "$TMP/before" | sed "s|^|$f: |"
        done < <(grep -v '^tools/tests/' "$TMP/files"))"
        if [ -z "$out" ]; then ok "no new /nix/store paths"; else bad "new /nix/store paths (AGENTS.md 5)" "$out"; fi
    fi

    # 6: thermals and battery. TLP 1.11 calls the battery profile _ON_BAL and still reads _ON_BAT
    # as the same parameter, so either spelling in 02 replaces what 01 sets.
    out="$(grep -HnE '^[A-Z_0-9]+_ON_(BAT|BAL)=' system/etc/tlp.d/02-mx250-runtimepm.conf
        grep -rnE '^[^#]*ec_sys.*write_support=1' system 2>/dev/null)"
    if [ -z "$out" ]; then ok "TLP battery settings and EC access"; else bad "TLP/EC rule (AGENTS.md 6)" "$out"; fi

    # 7: only quickintosh-ambientd runs or kills hyprsunset.
    out="$(grep -E '^(hypr|scripts|config|tools|overlay)/' "$TMP/files" | grep -vE '^tools/(verify-offline\.sh|tests/)' | tr '\n' '\0' |
        xargs -0 grep -nIE '(pkill|killall|exec|setsid|Popen|run)[^#]*hyprsunset' 2>/dev/null)"
    if [ -z "$out" ]; then ok "hyprsunset has one owner"; else bad "hyprsunset is started or killed outside ambientd (AGENTS.md 7)" "$out"; fi

    # 8: polkit-1 repeats system-auth's auth lines with authtok_err=die on pam_unix, so that a
    # dismissed dialog is not counted by pam_faillock. The copy must follow the original.
    pam_auth() { grep -E '^-?auth[[:space:]]' "$1" | grep -v pam_fprintd | tr -s '[:blank:]' ' ' | sed 's/ $//'; }
    out="$(diff <(pam_auth system/etc/pam.d/system-auth) <(pam_auth system/etc/pam.d/polkit-1 | sed 's/ authtok_err=die//') 2>&1)"
    if [ -z "$out" ] && grep -q 'authtok_err=die.*pam_unix' system/etc/pam.d/polkit-1; then ok "polkit PAM follows system-auth"
    else bad "system/etc/pam.d/polkit-1 no longer matches system-auth (AGENTS.md 8)" "$out"; fi

    # 9: the lock screen stays light and safe. Each cmd[update:N] is a process per N ms while locked
    # (0 is "never"), and hyprlock's SIGUSR2 handler takes locks, so a signal can hang the lock.
    out="$(grep -nE '^[^#]*cmd\[update:' hypr/hyprlock.conf | awk '{ n = $0; sub(/.*cmd\[update:/, "", n); if (n + 0 > 0 && n + 0 < 500) print }'
        grep -E '^(hypr|scripts|tools|rust|overlay)/' "$TMP/files" | grep -vE '^tools/(verify-offline\.sh|tests/)' | tr '\n' '\0' |
            xargs -0 grep -nIE '^[^#]*(kill|signal)[^/#]*USR2' 2>/dev/null)"
    if [ -z "$out" ]; then ok "lock screen labels: no fast timers, no SIGUSR2"; else bad "lock screen labels (AGENTS.md 9)" "$out"; fi

    # Device names are looked up in one place.
    out="$(grep -E '^hypr/.*\.(sh|conf)$' "$TMP/files" | grep -v '^hypr/find-device\.sh$' | tr '\n' '\0' |
        xargs -0 grep -nE '/dev/video[0-9]|renderD[0-9]|power_supply/(BAT|A)|(-d|=) *"?intel_backlight' 2>/dev/null | grep -v 'battery-idle-action.sh:[0-9]*:BACKLIGHT=')"
    if [ -z "$out" ]; then ok "device names come from hypr/find-device.sh"; else bad "written-down device names (use hypr/find-device.sh)" "$out"; fi

    # `silent = true` is not a Hyprland 0.57 option: the move opens the special workspace.
    out="$(grep '^hypr/' "$TMP/files" | tr '\n' '\0' | xargs -0 grep -nE 'silent *= *true' 2>/dev/null)"
    if [ -z "$out" ]; then ok "window moves use follow = false"; else bad "window.move ignores silent = true" "$out"; fi
}

[ $# -gt 0 ] || set -- shell python json lua api qml native rules
# Several groups run side by side, each in a process of its own. Their reports come in order.
if [ $# -gt 1 ]; then
    i=0; pids=()
    for group in "$@"; do
        i=$((i + 1))
        bash "$REPO/tools/verify-offline.sh" "$group" > "$TMP/group-$i" 2>&1 &
        pids+=("$!")
    done
    i=0
    for group in "$@"; do
        i=$((i + 1))
        wait "${pids[$((i - 1))]}"; rc=$?
        sed '$d' "$TMP/group-$i" | sed '$d'
        # shellcheck disable=SC2046
        set -- $(sed -n '$s/^\([0-9]*\) passed, \([0-9]*\) failed, \([0-9]*\) skipped$/\1 \2 \3/p' "$TMP/group-$i")
        if [ $# -eq 3 ] && { [ "$rc" = 0 ] || [ "$2" -gt 0 ]; }; then
            PASS=$((PASS + $1)); FAIL=$((FAIL + $2)); SKIP=$((SKIP + $3))
        else
            bad "group $group stopped early (exit $rc)" "$(cat "$TMP/group-$i")"
        fi
    done
    printf '\n%d passed, %d failed, %d skipped\n' "$PASS" "$FAIL" "$SKIP"
    [ "$FAIL" -eq 0 ]
    exit
fi
for group in "$@"; do
    case "$group" in
        shell|python|json|lua|api|qml|native|rules) "check_$group" ;;
        *) echo "usage: $0 [shell|python|json|lua|api|qml|native|rules ...]" >&2; exit 2 ;;
    esac
done
printf '\n%d passed, %d failed, %d skipped\n' "$PASS" "$FAIL" "$SKIP"
[ "$FAIL" -eq 0 ]
