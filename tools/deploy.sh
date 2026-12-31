#!/usr/bin/env bash
# Install repo -> live system (user-level parts only; root parts live in system/).
#   tools/deploy.sh overlay|hypr|sounds|rust|units|scripts|c|config|all
#   tools/deploy.sh plugin         (test, build and install the Hyprland plugin; never part of `all`)
#   tools/deploy.sh restart-daemons [helperd|ambientd|snap|tinycast...]
#   tools/deploy.sh history        (what was deployed when, newest first; changes nothing)
#   tools/deploy.sh rollback [STAMP]   (undo the last deploy, or every deploy back to and
#                                   including STAMP from `history`; can itself be rolled back)
#                                   A shell, daemon or Hyprland config that does not start after
#                                   a deploy is put back at once, without asking.
#   tools/deploy.sh version        (which release is installed, and which one this checkout is)
#   tools/deploy.sh check          (offline checks only, changes nothing)
#   tools/deploy.sh preflight      (what this machine has and lacks, changes nothing)
# Run on the laptop from the repo checkout. Backs up whatever it replaces.
# Works the same from a terminal in the session and over SSH: it finds the running
# Hyprland by itself and starts everything through it, so nothing ends up in the SSH
# login's scope (no seat0, and killed or refused by logind/polkit).
# Env: DEPLOY_NO_RESTART=1  install new daemons without restarting them
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OV="$HOME/.local/share/quickintosh/overlay-quickintosh-source-custom"
HY="$HOME/.config/quickintosh/hypr"
STATE="$HOME/.local/state/better-quickintosh"
ACTION="${1:-all}"
VERSION="$(cat "$REPO/VERSION" 2>/dev/null || echo unknown)"
# A copy made by sync-to-laptop.sh has no .git.
COMMIT="$(git -C "$REPO" describe --always --dirty --exclude '*' 2>/dev/null || echo no-git)"
# One directory per deploy: two in the same second would overwrite each other's copies.
BK="$STATE/backup/$(date +%Y%m%d-%H%M%S)"
while [ -e "$BK" ]; do sleep 1; BK="$STATE/backup/$(date +%Y%m%d-%H%M%S)"; done
TARGET_DIR="${CARGO_TARGET_DIR:-$HOME/src/bq-target}"
# rustup's cargo is not on the PATH of a command run over SSH.
[ ! -d "$HOME/.cargo/bin" ] || PATH="$PATH:$HOME/.cargo/bin"

# Without an argument it installs everything: not into the Mac this is written on.
case "$ACTION" in
    history|version|check|preflight) ;;
    *) [ "$(uname)" = Linux ] || { echo "deploy.sh: run this on the laptop" >&2; exit 2; } ;;
esac

RC=0   # exit status: a step that failed without making the later steps pointless sets it to 1

# backup FILE NAME: keep FILE as $BK/NAME before it is replaced, and note it for `rollback`:
# "kept" with a copy, or "new" for a file that was not there. Call it before every install.
# Fails (and so stops the deploy) if the copy can't be made: never replace a file without one.
backup() {
    mkdir -p "$BK"
    [ -e "$BK/info" ] || printf '%s\t%s\t%s\n' "$ACTION" "$VERSION" "$COMMIT" > "$BK/info"
    # The first copy is the one from before this deploy.
    if [ -e "$BK/manifest" ] && cut -f2 "$BK/manifest" | grep -Fxq -- "$2"; then return 0; fi
    if [ -e "$1" ] || [ -L "$1" ]; then
        mkdir -p "$BK/$(dirname "$2")"
        cp -a "$1" "$BK/$2"
        printf 'kept\t%s\t%s\n' "$2" "$1" >> "$BK/manifest"
    else
        printf 'new\t%s\t%s\n' "$2" "$1" >> "$BK/manifest"
    fi
}

# swap_tree NEW: the directory NEW becomes the live shell directory. The old one moves to the backup
# as a whole, noted as "tree"; what the same deploy then does to files in it needs no undoing.
swap_tree() {
    mkdir -p "$BK"
    [ -e "$BK/info" ] || printf '%s\t%s\t%s\n' "$ACTION" "$VERSION" "$COMMIT" > "$BK/info"
    mv -- "$OV" "$BK/overlay-tree" || return 1
    printf 'tree\toverlay-tree\t%s\n' "$OV" >> "$BK/manifest"
    mv -- "$1" "$OV"
}

# take_back NAME...: put back what this deploy replaced under these backup names ("overlay/" is
# everything below it) and remove what it added. They leave the manifest: nothing of them is left
# to roll back. Fails if this deploy changed none of them.
take_back() {
    local want kind rel dst hit n=0
    [ -s "$BK/manifest" ] || return 1
    case " $* " in *" overlay/ "*)
        if grep -q $'^tree\t' "$BK/manifest"; then
            rm -rf -- "$OV.bq-old"
            mv -- "$OV" "$OV.bq-old" && mv -- "$BK/overlay-tree" "$OV" || return 1
            rm -rf -- "$OV.bq-old"
            awk -F '\t' '$1 != "tree" && $2 !~ /^overlay\//' "$BK/manifest" > "$BK/manifest.new"
            mv -f "$BK/manifest.new" "$BK/manifest"
            # The tree is back; so must be what else was asked for, if this deploy changed it.
            set -- $(printf '%s\n' "$@" | grep -vxF overlay/)
            [ $# = 0 ] || take_back "$@" || true
            return 0
        fi ;;
    esac
    : > "$BK/manifest.new"
    while IFS=$'\t' read -r kind rel dst; do
        hit=0
        for want in "$@"; do
            case "$want" in
                */) [ "${rel#"$want"}" = "$rel" ] || hit=1 ;;
                *) [ "$rel" != "$want" ] || hit=1 ;;
            esac
        done
        if [ "$hit" = 0 ]; then
            printf '%s\t%s\t%s\n' "$kind" "$rel" "$dst" >> "$BK/manifest.new"
        elif [ "$kind" = kept ]; then
            cp -a "$BK/$rel" "$dst.bq-new" && mv -f "$dst.bq-new" "$dst" || return 1
            n=$((n + 1))
        else
            rm -f -- "$dst"
            n=$((n + 1))
        fi
    done < "$BK/manifest"
    mv -f "$BK/manifest.new" "$BK/manifest"
    [ "$n" -gt 0 ]
}

# same SRC INSTALLED [MODE_OF]: identical content, and executable if MODE_OF is.
same() {
    cmp -s "$1" "$2" || return 1
    [ -z "${3:-}" ] || [ ! -x "$3" ] || [ -x "$2" ]
}

# The installed Quickintosh bundle (a generation directory holding the upstream
# originals of the shell and Hyprland files) - used to rebase stale /nix/store paths.
BUNDLE="$(jq -r .bundle "${XDG_STATE_HOME:-$HOME/.local/state}/quickintosh-arch/installation.json" 2>/dev/null || true)"
STAGE="$(mktemp -d)"
trap 'rm -rf -- "$STAGE"' EXIT

# stage SRC [UPSTREAM_REF] -> path of the file to install: SRC itself, or a copy whose
# /nix/store paths were rewritten for the installed bundle. Fails if one can't be resolved.
stage() {
    local src="$1" ref="${2:-}" out
    if ! grep -q /nix/store/ "$src"; then echo "$src"; return 0; fi
    out="$STAGE/$(printf '%s' "$src" | md5sum | cut -c1-12)-$(basename "$src")"
    python3 "$REPO/tools/rebase-store-paths.py" "$src" "$out" ${ref:+--ref "$ref"} >&2 || return 1
    chmod --reference="$src" "$out"
    echo "$out"
}

# The live overlay is a tree of links into the read-only /nix/store, and a whole directory can be
# one link. Turn such parents of overlay/$1 into real directories of links, or the file can't be
# written there.
unlink_overlay_parents() {
    local rel="$1" d="$OV" target
    while [ "$rel" != "${rel#*/}" ]; do
        d="$d/${rel%%/*}"; rel="${rel#*/}"
        [ -L "$d" ] || continue
        rm -rf -- "$d.bq-new"
        mkdir "$d.bq-new"
        if [ -d "$d" ]; then
            target="$(cd "$d" && pwd -P)"
            find "$target" -mindepth 1 -maxdepth 1 -exec ln -s {} "$d.bq-new/" \;
        fi
        rm -- "$d"
        mv -- "$d.bq-new" "$d"
        echo "overlay: ${d#"$OV"/}/ is now a real directory (was a link)"
    done
}

# new_tree: build the live shell directory again, from the installed Quickintosh. The live one keeps
# the files of the Quickintosh it was made from, whatever is installed since. Like the old one it is
# made of links into the /nix/store; what the bundle holds outside the store is copied, because the
# next update of Quickintosh may remove it.
new_tree() {
    local new="$OV.bq-new" entry real
    rm -rf -- "$new"
    mkdir "$new" || return 1
    while IFS= read -r -d '' entry; do
        real="$(cd "$(dirname "$entry")" && pwd -P)/$(basename "$entry")"
        if [ -L "$real" ]; then real="$(readlink -f "$real")" || return 1; fi
        case "$real" in
            /nix/store/*) ln -s "$real" "$new/$(basename "$entry")" || return 1 ;;
            *) cp -a "$real" "$new/$(basename "$entry")" && chmod -R u+w "$new/$(basename "$entry")" || return 1 ;;
        esac
    done < <(find "$BUNDLE/shell/" -mindepth 1 -maxdepth 1 -print0)
    swap_tree "$new" || return 1
    echo "overlay: the shell directory is built anew from the installed Quickintosh; the old one is in $BK/overlay-tree"
}

# Each Quickintosh release moves files that ours build on, and one missing type keeps the whole
# shell from starting. DEPLOY_ANY_BASE=1 installs anyway (a shell that does not start goes back).
overlay_fits() {
    local out
    [ -d "$OV" ] && [ "${DEPLOY_ANY_BASE:-0}" != 1 ] || return 0
    out="$(python3 "$REPO/tools/check-overlay-fit.py" "$OV" "$REPO/overlay" 2>&1)" && return 0
    RC=1
    if [ -n "$BUNDLE" ] && [ -d "$BUNDLE/shell" ]; then
        if python3 "$REPO/tools/check-overlay-fit.py" "$BUNDLE/shell" "$REPO/overlay" >/dev/null 2>&1; then
            if new_tree; then RC=0; return 0; fi
            echo "overlay: NOT installed, the new shell directory could not be built" >&2
            return 1
        fi
    fi
    echo "overlay: NOT installed, it does not fit the Quickintosh on this machine:" >&2
    printf '%s\n' "$out" | head -n 5 | sed 's/^/    /' >&2
    echo "    ($(printf '%s\n' "$out" | grep -c .) problems, see tools/check-overlay-fit.py $OV)" >&2
    echo "    Release 0.7.0 and later need the Quickintosh of 2026-12-23 or newer. Update Quickintosh and" >&2
    echo "    deploy again, or stay on the last release for the older one: git checkout v0.6.2" >&2
    return 1
}

OVERLAY_REFUSED=0
deploy_overlay() {
    overlay_fits || { OVERLAY_REFUSED=1; return 0; }
    ( cd "$REPO/overlay" && find . -type f ! -path '*/__pycache__/*' ) | while read -r f; do
        f="${f#./}"
        s="$(stage "$REPO/overlay/$f" "$BUNDLE/shell/$f")" || { echo "overlay: $f SKIPPED (store path)"; : > "$STAGE/skipped"; continue; }
        if ! cmp -s "$s" "$OV/$f"; then
            backup "$OV/$f" "overlay/$f"
            unlink_overlay_parents "$f"
            install -Dm644 "$s" "$OV/$f"
            echo "overlay: $f"
        fi
    done
    [ ! -e "$STAGE/skipped" ] || RC=1   # the loop is a process of its own
}

# The two programs that start the shell name the store paths of one Quickintosh, so they are made anew
# from the installed one. The names of the backups begin with "launch/".
deploy_launchers() {
    local root="$HOME/.local/share/quickintosh" out="$STAGE/launch" n dst
    [ "$OVERLAY_REFUSED" = 0 ] || return 0   # what starts the old shell files stays too
    if [ -z "$BUNDLE" ] || [ ! -e "$BUNDLE/runtime/bin/quickintosh" ]; then
        echo "launch: SKIPPED, no installed Quickintosh found" >&2
        return 0
    fi
    mkdir -p "$out"
    if ! python3 "$REPO/tools/make-launchers.py" "$BUNDLE" "$OV" "$out"; then
        echo "launch: NOT installed, the installed Quickintosh starts its shell in another way" >&2
        RC=1
        return 0
    fi
    for n in quickintosh-overlay launcher.py; do
        case "$n" in launcher.py) dst="$root/$n" ;; *) dst="$root/bin/$n" ;; esac
        same "$out/$n" "$dst" "$out/$n" && continue
        backup "$dst" "launch/$n"
        # Renamed into place: every volume key runs these.
        install -Dm755 "$out/$n" "$dst.bq-new"
        mv -f "$dst.bq-new" "$dst"
        echo "launch: $n"
    done
}

# --- the running session ------------------------------------------------------------------

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"
[ -x "$HYPRCTL" ] || HYPRCTL="$(command -v hyprctl || true)"
LIVE=0   # 1 when a Hyprland instance of this user answers

find_session() {
    local sock sig
    [ -n "$HYPRCTL" ] || return 0
    if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && "$HYPRCTL" version >/dev/null 2>&1; then
        LIVE=1
        return 0
    fi
    # Dead instances leave their directory behind, so ask each one, newest first.
    while IFS= read -r sock; do
        [ -n "$sock" ] || continue
        sig="$(basename "$(dirname "$sock")")"
        if HYPRLAND_INSTANCE_SIGNATURE="$sig" "$HYPRCTL" version >/dev/null 2>&1; then
            export HYPRLAND_INSTANCE_SIGNATURE="$sig"
            LIVE=1
            return 0
        fi
    done < <(ls -1t "$XDG_RUNTIME_DIR"/hypr/*/.socket.sock 2>/dev/null || true)
}

# Run a shell command as a child of Hyprland, i.e. in the graphical login's session scope.
in_session() {
    local out
    out="$("$HYPRCTL" eval "hl.exec_cmd([==[$1]==])" 2>&1)" || true
    [ "$out" = ok ] || { echo "hyprctl eval: $out" >&2; return 1; }
}

# PIDs of one of our daemons. The kernel cuts process names to 15 characters, so
# `pgrep -x quickintosh-helperd` never matches; confirm the full name from argv[0].
daemon_pids() {
    local pid arg0
    for pid in $(pgrep -u "$(id -u)" -x "$(printf '%.15s' "$1")" 2>/dev/null || true); do
        arg0="$(tr '\0' '\n' 2>/dev/null <"/proc/$pid/cmdline" | head -n1 || true)"
        if [ "${arg0##*/}" = "$1" ]; then echo "$pid"; fi
    done
}

# The daemons hold a lock file, so the old one must be gone before a new one starts.
stop_daemon() {
    local pids i
    pids="$(daemon_pids "$1")"
    [ -n "$pids" ] || return 0
    # shellcheck disable=SC2086
    kill $pids 2>/dev/null || true
    for ((i = 0; i < 50; i++)); do
        [ -n "$(daemon_pids "$1")" ] || return 0
        sleep 0.1
    done
    echo "daemon: $1 did not stop within 5 s, killing it" >&2
    # shellcheck disable=SC2046
    kill -KILL $(daemon_pids "$1") 2>/dev/null || true
    sleep 0.3
}

# start_daemon NAME COMMAND: start it in the session, then check that it stayed up and landed
# in the same scope as the compositor. Returns 1 if the program itself did not stay up, and 2 for
# a problem that another version of it would have too.
start_daemon() {
    local name="$1" pid="" i hypr_pid
    in_session "$2" || { echo "daemon: $name NOT started"; return 2; }
    for ((i = 0; i < 50; i++)); do
        pid="$(daemon_pids "$name" | head -n1)"
        [ -n "$pid" ] && break
        sleep 0.1
    done
    sleep 0.7
    if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
        echo "daemon: $name did NOT stay up"
        return 1
    fi
    hypr_pid="$(head -n1 "$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.lock" 2>/dev/null || true)"
    if [ -n "$hypr_pid" ] && [ -r "/proc/$hypr_pid/cgroup" ] && ! cmp -s "/proc/$hypr_pid/cgroup" "/proc/$pid/cgroup"; then
        echo "daemon: $name runs OUTSIDE the graphical session: $(cat "/proc/$pid/cgroup")"
        return 2
    fi
    echo "daemon: $name restarted (pid $pid, in session)"
}

# keep-running.sh starts a daemon again when it is killed: stop that first, and use it when it is there.
stop_supervisor() {
    pkill -u "$(id -u)" -f "/keep-running[.]sh $1\$" 2>/dev/null || true
}

supervised() {
    if [ -x "$HY/keep-running.sh" ]; then echo "$HY/keep-running.sh $1"; else echo "$HOME/.local/bin/$1"; fi
}

restart_daemon() {
    local bin="$HOME/.local/bin"
    case "$1" in
        helperd|quickintosh-helperd)
            stop_supervisor quickintosh-helperd
            stop_daemon quickintosh-helperd
            start_daemon quickintosh-helperd "$(supervised quickintosh-helperd)" ;;
        ambientd|quickintosh-ambientd)
            # It owns hyprsunset; never touch that process from here.
            stop_supervisor quickintosh-ambientd
            stop_daemon quickintosh-ambientd
            start_daemon quickintosh-ambientd "$(supervised quickintosh-ambientd)" ;;
        snap|sequoia-snap-rs)
            # Its supervisor restarts the overlay when it is killed: stop that first.
            pkill -u "$(id -u)" -f '/start-snap-overlay[.]sh$' 2>/dev/null || true
            stop_daemon sequoia-snap-rs
            start_daemon sequoia-snap-rs "$HY/start-snap-overlay.sh" ;;
        tinycast|tinycast-rs)
            stop_daemon tinycast-rs
            start_daemon tinycast-rs "$bin/tinycast-rs" ;;
        idled|quickintosh-idled)
            # A systemd user service with the session environment already imported.
            # "Enabled" counts too: right after a crash it is not active.
            if ! systemctl --user is-active --quiet quickintosh-idled.service &&
                ! systemctl --user is-enabled --quiet quickintosh-idled.service 2>/dev/null; then
                echo "daemon: quickintosh-idled is not running (systemctl --user enable --now quickintosh-idled)"
                return 0
            fi
            systemctl --user reset-failed quickintosh-idled.service 2>/dev/null || true
            systemctl --user restart quickintosh-idled.service || return 1
            sleep 1   # `restart` is content once the process exists
            if ! systemctl --user is-active --quiet quickintosh-idled.service; then
                echo "daemon: quickintosh-idled did NOT stay up"
                return 1
            fi
            echo "daemon: quickintosh-idled restarted (systemd)" ;;
        *) echo "daemon: unknown name '$1' (helperd, ambientd, snap, tinycast, idled)" >&2; return 2 ;;
    esac
}

# TailClip has its own installer and service: it is deliberately not in this list.
restart_daemons() {
    local rc=0 d
    if [ "$LIVE" != 1 ]; then
        echo "daemons: no running Hyprland session found; they start at the next login"
        return 0
    fi
    [ $# -gt 0 ] || set -- helperd ambientd snap
    for d in "$@"; do restart_daemon "$d" || rc=1; done
    return "$rc"
}

# Parse a Lua file without running it, with Hyprland's own Lua when possible: a syntax error
# in the live config means emergency mode, without a single key binding.
lua_syntax_ok() {
    local out lc
    if [ "$LIVE" = 1 ]; then
        out="$("$HYPRCTL" eval "assert(loadfile([==[$1]==]))" 2>&1)" || true
        [ "$out" = ok ] || { echo "$out" >&2; return 1; }
        return 0
    fi
    for lc in luac5.5 luac luac5.4; do
        if command -v "$lc" >/dev/null 2>&1; then "$lc" -p "$1"; return; fi
    done
    echo "hypr: no Lua compiler found, $(basename "$1") installed unchecked" >&2
}

HYPR_CHANGED=()   # "name<TAB>destination" of every file deploy_hypr replaced
deploy_hypr() {
    local f n dst s mode i
    local names=() dsts=() files=() modes=()
    for f in "$REPO"/hypr/*; do
        n="$(basename "$f")"
        [ -f "$f" ] || continue
        case "$n" in hyprlock.conf) dst="$HOME/.config/hypr/hyprlock.conf" ;; *) dst="$HY/$n" ;; esac
        s="$(stage "$f" "$BUNDLE/hypr/$n")" || { echo "hypr: $n names a store path that is not here; NO hypr file was installed" >&2; RC=1; return 0; }
        same "$s" "$dst" "$f" && continue
        case "$n" in
            *.lua) lua_syntax_ok "$s" ;;
            *.sh) bash -n "$s" ;;
        esac || { echo "hypr: $n has a syntax error; NOTHING was installed" >&2; return 1; }
        mode=644; [ -x "$f" ] && mode=755
        names+=("$n"); dsts+=("$dst"); files+=("$s"); modes+=("$mode")
    done
    # Install only once every file has passed: the Lua modules depend on each other.
    for ((i = 0; i < ${#names[@]}; i++)); do
        backup "${dsts[$i]}" "hypr/${names[$i]}"
        install -Dm"${modes[$i]}" "${files[$i]}" "${dsts[$i]}"
        HYPR_CHANGED+=("${names[$i]}"$'\t'"${dsts[$i]}")
        echo "hypr: ${names[$i]}"
    done
}

# can_build WHAT PROGRAM...: without the tools to build it, that part keeps its installed version.
can_build() {
    local what="$1" p
    shift
    for p in "$@"; do
        command -v "$p" >/dev/null 2>&1 && continue
        echo "$what: SKIPPED, $p is not installed" >&2
        RC=1
        return 1
    done
}

RUST_BUILT=0
build_rust() {
    can_build rust cargo || return 0
    ( cd "$REPO/rust" && CARGO_TARGET_DIR="$TARGET_DIR" cargo build --release )
    ( cd "$REPO/rust-ambientd" && CARGO_TARGET_DIR="$TARGET_DIR" cargo build --release )
    RUST_BUILT=1
}

CHANGED_DAEMONS=()
install_rust() {
    [ "$RUST_BUILT" = 1 ] || return 0
    # tailclip-rs is built for testing but not installed: TailClip has its own installer
    # (`tailclip-rs --install`) and is developed separately.
    for b in quickintosh-helperd quickintosh-idled quickintosh-ambientd sequoia-snap-rs tinycast-rs; do
        if ! cmp -s "$TARGET_DIR/release/$b" "$HOME/.local/bin/$b"; then
            backup "$HOME/.local/bin/$b" "bin/$b"
            install -Dm755 "$TARGET_DIR/release/$b" "$HOME/.local/bin/$b.new"
            mv -f "$HOME/.local/bin/$b.new" "$HOME/.local/bin/$b"
            CHANGED_DAEMONS+=("$b")
            echo "bin: $b"
        fi
    done
}

restart_changed_daemons() {
    local d
    # A daemon that runs already is not started again after a crash until keep-running.sh starts it.
    if grep -q "^keep-running[.]sh"$'\t' <<<"$(printf '%s\n' ${HYPR_CHANGED[@]+"${HYPR_CHANGED[@]}"})"; then
        for d in quickintosh-helperd quickintosh-ambientd; do
            [ -x "$HOME/.local/bin/$d" ] || continue
            grep -Fxq "$d" <<<"$(printf '%s\n' ${CHANGED_DAEMONS[@]+"${CHANGED_DAEMONS[@]}"})" || CHANGED_DAEMONS+=("$d")
        done
    fi
    [ "${#CHANGED_DAEMONS[@]}" -gt 0 ] || return 0
    if [ "${DEPLOY_NO_RESTART:-0}" = 1 ]; then
        echo "daemons: not restarted: ${CHANGED_DAEMONS[*]} (run: $0 restart-daemons)"
        return 0
    fi
    if [ "$LIVE" != 1 ]; then restart_daemons; return 0; fi
    local rc=0 one
    for d in "${CHANGED_DAEMONS[@]}"; do
        one=0
        restart_daemon "$d" || one=$?
        [ "$one" != 0 ] || continue
        rc=1
        # The new program does not run here: the old one did.
        [ "$one" = 1 ] && [ "$ACTION" != rollback ] && [ -e "$BK/bin/$d" ] && take_back "bin/$d" || continue
        if restart_daemon "$d"; then echo "daemon: $d is back on its previous version" >&2
        else echo "daemon: $d does not run in its previous version either" >&2; fi
    done
    return "$rc"
}

deploy_sounds() {
    local dst_dir="$HOME/.local/share/quickintosh/sounds"
    [ -d "$REPO/sounds" ] || return 0
    for f in "$REPO"/sounds/*; do
        [ -f "$f" ] || continue
        local n
        n="$(basename "$f")"
        if ! cmp -s "$f" "$dst_dir/$n"; then
            backup "$dst_dir/$n" "sounds/$n"
            install -Dm644 "$f" "$dst_dir/$n"
            echo "sound: $n"
        fi
    done
    local icon_dir="$HOME/.local/share/quickintosh/apple-icons"
    if [ -d "$REPO/assets/apple-icons" ]; then
        for f in "$REPO"/assets/apple-icons/*; do
            [ -f "$f" ] || continue
            local n
            n="$(basename "$f")"
            if ! cmp -s "$f" "$icon_dir/$n"; then
                backup "$icon_dir/$n" "apple-icons/$n"
                install -Dm644 "$f" "$icon_dir/$n"
                echo "apple-icon: $n"
            fi
        done
    fi
}

# The auth dialogs guard sudo and the keyring: install them only if their tests pass.
C_BUILT=0
build_c() {
    can_build c make cc pkg-config || return 0
    make -C "$REPO/c" test
    make -C "$REPO/c" all
    C_BUILT=1
}

install_c() {
    local b changed=0
    [ "$C_BUILT" = 1 ] || return 0
    for b in macos-polkit-agent macos-keyring-prompter brightness-send; do
        if cmp -s "$REPO/build/$b" "$HOME/.local/bin/$b"; then continue; fi
        backup "$HOME/.local/bin/$b" "bin/$b"
        # Rename into place: a running agent keeps its old copy.
        install -Dm755 "$REPO/build/$b" "$HOME/.local/bin/$b.new"
        mv -f "$HOME/.local/bin/$b.new" "$HOME/.local/bin/$b"
        echo "bin: $b"; changed=1
    done
    if [ "$changed" = 1 ]; then echo "c: a running polkit agent keeps the old version until the next login"; fi
}

# Not in `all`: the plugin hooks compositor internals and is pinned to one Hyprland version, so
# replacing it is a decision. The Makefile refuses other headers and renames into place;
# Hyprland loads the new file at the next login.
deploy_plugin() {
    local so="macos-topbar-ceiling-v3.so" hypr headers
    local src="$REPO/plugin/macos-topbar-ceiling" dst="$HOME/.local/lib/quickintosh-plugins/$so"
    # Against the installed Quickintosh's Hyprland, which has patches of its own.
    hypr="$(readlink -e "${BUNDLE:-/none}/runtime/bin/Hyprland" || true)"
    if [ -n "$hypr" ]; then
        # Nix puts a small program in front of the real one.
        export HYPRLAND_BIN="${hypr%/*}/.Hyprland-wrapped"
        [ -e "$HYPRLAND_BIN" ] || HYPRLAND_BIN="$hypr"
        if headers="$("$src/nix-headers.sh" "$hypr")"; then export PKG_CONFIG_PATH="$headers:${PKG_CONFIG_PATH:-}"; fi
    fi
    make -C "$src" test
    # Make does not see that the headers are those of another Hyprland now.
    rm -f "$REPO/build/$so"
    make -C "$src" all
    # A hook on a function this Hyprland build inlined installs fine and never runs.
    make -C "$src" check-hooks || echo "plugin: WARNING: see above, a hook will not work with this Hyprland" >&2
    # After a Hyprland upgrade an old build must refuse to load instead of crashing the compositor.
    make -C "$src" check-load || echo "plugin: WARNING: see above, this build may not refuse another Hyprland version" >&2
    if cmp -s "$REPO/build/$so" "$dst"; then echo "plugin: unchanged"; return 0; fi
    backup "$dst" "plugins/$so"
    make -C "$src" install
    echo "plugin: $so (loaded at next login)"
}

deploy_config() {
    install_cfg() {
        local src="$1" dst="$2" rel="$3" s
        [ -f "$src" ] || return 0
        s="$(stage "$src")" || { echo "config: $rel SKIPPED (store path)"; RC=1; return 0; }
        if ! cmp -s "$s" "$dst"; then
            backup "$dst" "config/$rel"
            install -Dm644 "$s" "$dst"
            echo "config: $rel"
        fi
    }
    seed_cfg() {
        local src="$1" dst="$2" rel="$3"
        [ -f "$src" ] || return 0
        if [ ! -e "$dst" ]; then
            install -Dm644 "$src" "$dst"
            echo "config: $rel (seeded)"
        fi
    }
    install_cfg "$REPO/config/ghostty.config" "$HOME/.config/ghostty/config" "ghostty/config"
    install_cfg "$REPO/config/ghostty-headerbar.css" "$HOME/.config/ghostty/headerbar.css" "ghostty/headerbar.css"
    install_cfg "$REPO/config/inputrc" "$HOME/.inputrc" "inputrc"
    # The shell switches these three between Light and Dark (Theme.applySystem). An update keeps the look.
    for f in gtk-3.0/gtk.css gtk-3.0/settings.ini gtk-4.0/settings.ini; do
        src="$REPO/config/$f"
        if grep -q 'MacTahoe-Light' "$HOME/.config/$f" 2>/dev/null; then
            src="$STAGE/light-${f//\//-}"
            sed -e 's/MacTahoe-Dark/MacTahoe-Light/' -e 's/MacTahoe-dark/MacTahoe-light/' \
                -e 's/^\(gtk-application-prefer-dark-theme\)=.*/\1=false/' "$REPO/config/$f" > "$src"
        fi
        install_cfg "$src" "$HOME/.config/$f" "$f"
    done
    for f in "$REPO"/config/pipewire/*.conf; do
        [ -f "$f" ] || continue
        install_cfg "$f" "$HOME/.config/pipewire/pipewire.conf.d/$(basename "$f")" "pipewire/$(basename "$f")"
    done
    for f in "$REPO"/config/wireplumber/*.conf; do
        [ -f "$f" ] || continue
        install_cfg "$f" "$HOME/.config/wireplumber/wireplumber.conf.d/$(basename "$f")" "wireplumber/$(basename "$f")"
    done
    # Mutable runtime preferences: seed defaults only so live userBias / fan mode aren't clobbered.
    seed_cfg "$REPO/config/quickintosh/ambient.json" "$HOME/.config/quickintosh/ambient.json" "quickintosh/ambient.json"
    seed_cfg "$REPO/config/quickintosh/fan-curve.json" "$HOME/.config/quickintosh/fan-curve.json" "quickintosh/fan-curve.json"
    seed_cfg "$REPO/config/quickintosh/macos-scroll-scale" "$HOME/.config/quickintosh/macos-scroll-scale" "quickintosh/macos-scroll-scale"
    deploy_menubar_plugins
}

deploy_menubar_plugins() {
    local src_dir="$REPO/config/quickintosh/menubar.d"
    local dst_dir="$HOME/.config/quickintosh/menubar.d"
    [ -d "$src_dir" ] || return 0
    ( cd "$src_dir" && find . -type f ! -path '*/__pycache__/*' ! -name '*.pyc' ) | while read -r f; do
        f="${f#./}"
        local src="$src_dir/$f" dst="$dst_dir/$f"
        if ! same "$src" "$dst" "$src"; then
            backup "$dst" "menubar.d/$f"
            install -Dm"$( [ -x "$src" ] && echo 755 || echo 644 )" "$src" "$dst"
            echo "menubar.d: $f"
        fi
    done
}

deploy_units() {
    local d="$HOME/.config/systemd/user" changed=0
    for f in "$REPO"/config/systemd-user/*.service; do
        n="$(basename "$f")"
        [ "$n" = tailclip-hub.service ] && continue   # written by `tailclip-rs --install`
        s="$(stage "$f")" || { echo "unit: $n SKIPPED (store path)"; RC=1; continue; }
        if ! cmp -s "$s" "$d/$n"; then
            backup "$d/$n" "systemd-user/$n"
            install -Dm644 "$s" "$d/$n"
            echo "unit: $n"; changed=1
        fi
    done
    [ "$changed" = 1 ] && systemctl --user daemon-reload || true
}

# Login wrapper (picked up by Quickintosh's launcher.py when executable) and CLI helpers.
deploy_scripts() {
    local wrap="$HOME/.local/lib/libinput-macos/hyprland-macos-scroll" hypr
    # Refuse to install a login wrapper that can't find Hyprland.
    hypr="$(QI_HYPR_DRY_RUN=1 sh "$REPO/scripts/hyprland-macos-scroll" | sed -n 's/^exec //p' | cut -d' ' -f1)"
    if [ -x "$hypr" ]; then
        if [ -d "$(dirname "$wrap")" ] && ! cmp -s "$REPO/scripts/hyprland-macos-scroll" "$wrap"; then
            backup "$wrap" "scripts/hyprland-macos-scroll"
            install -m755 "$REPO/scripts/hyprland-macos-scroll" "$wrap"
            echo "script: hyprland-macos-scroll (used at next login)"
        fi
    else
        echo "script: hyprland-macos-scroll SKIPPED (resolved Hyprland '$hypr' is not executable)"
    fi
    for s in tinycast quickintosh-menubar; do
        if [ -f "$REPO/scripts/$s" ] && ! cmp -s "$REPO/scripts/$s" "$HOME/.local/bin/$s"; then
            backup "$HOME/.local/bin/$s" "bin/$s"
            install -m755 "$REPO/scripts/$s" "$HOME/.local/bin/$s"
            echo "script: $s"
        fi
    done
    [ -f "$REPO/scripts/finder/Duplicate" ] || return 0
    # Cmd+D in the Finder: Nautilus runs the script for Ctrl+Alt+D, which macos-keys.lua sends.
    local dup="$HOME/.local/share/nautilus/scripts/Duplicate" keys="$HOME/.config/nautilus/scripts-accels"
    if ! same "$REPO/scripts/finder/Duplicate" "$dup" "$REPO/scripts/finder/Duplicate"; then
        backup "$dup" "finder/Duplicate"
        install -Dm755 "$REPO/scripts/finder/Duplicate" "$dup"
        echo "script: Duplicate (Finder)"
    fi
    if ! grep -q ' Duplicate$' "$keys" 2>/dev/null; then
        backup "$keys" "finder/scripts-accels"
        mkdir -p "$(dirname "$keys")"
        [ ! -s "$keys" ] || [ -z "$(tail -c1 "$keys")" ] || echo >> "$keys"
        echo '<Control><Alt>d Duplicate' >> "$keys"
        echo "script: Cmd+D in the Finder (once it starts again)"
    fi
}

# Quickshell hot-reloads on file change, but on this config the reload leaves
# duplicate panels (two menu bars / hot corners). A full restart is clean.
# IMPORTANT: When invoked over SSH (no active local seat0), dispatch through
# Hyprland (`hl.exec_cmd`) so Quickshell runs inside the local graphical
# `session-*.scope` (preserving seat0 Polkit/logind access for brightness, etc.).
shell_pid() { pgrep -f "$OV --no-duplicate" 2>/dev/null | head -n1 || true; }

# start_shell: restart it and wait until it answers. A Quickshell that cannot load its config
# exits within a second; one that stays alive has loaded it. Returns 0 = up, 1 = it does not
# start, 2 = it runs but gives no answer, 3 = the restart itself did not happen.
start_shell() {
    local old cur="" qs i
    old="$(shell_pid)"
    # A restart waits 90 seconds for a shell that cannot start, and the next one waits for it.
    pkill -f 'libexec/rice-shell/rice-shell\.py restart$' 2>/dev/null || true
    if [ -n "${SSH_CONNECTION:-}" ] || [ -z "${XDG_SEAT:-}" ]; then
        in_session "$HOME/.local/share/quickintosh/bin/rice-shell restart" || return 3
    else
        "$HOME/.local/share/quickintosh/bin/rice-shell" restart || return 3
    fi
    qs="$(ls -1 /nix/store/*-quickshell-wrapped-*/bin/quickshell 2>/dev/null | head -n1 || true)"
    for ((i = 0; i < ${DEPLOY_SHELL_WAIT:-40}; i++)); do
        sleep 0.5
        cur="$(shell_pid)"
        [ -n "$cur" ] && [ "$cur" != "$old" ] || continue
        if [ ! -x "$qs" ] || "$qs" ipc --pid "$cur" call rice status >/dev/null 2>&1; then
            # Ask the new one: the old one may still answer. Without the program to ask, being alive for a moment longer is the answer.
            sleep 1
            [ "$(shell_pid)" != "$cur" ] || return 0
        fi
    done
    [ -n "$cur" ] || return 1
    [ "$cur" != "$old" ] || return 3
    return 2
}

# The reason a config did not load, from the log Quickshell leaves.
shell_errors() {
    local qs log
    qs="$(ls -1 /nix/store/*-quickshell-wrapped-*/bin/quickshell 2>/dev/null | head -n1 || true)"
    log="$(ls -1t "$XDG_RUNTIME_DIR"/quickshell/by-id/*/log.qslog 2>/dev/null | head -n1 || true)"
    if [ -x "$qs" ] && [ -n "$log" ]; then
        "$qs" log "$log" 2>/dev/null | grep -A6 'Failed to load configuration' | head -n 8 || true
    fi
}

restart_shell() {
    local rc=0 pid
    if [ "$LIVE" != 1 ]; then
        echo "shell: no running Hyprland session found; it starts at the next login"
        return 0
    fi
    # Not a new session: "Lock at startup" has nothing to do here, whatever version the running shell is.
    : > "$XDG_RUNTIME_DIR/quickintosh-startup-lock-$HYPRLAND_INSTANCE_SIGNATURE" 2>/dev/null || true
    start_shell || rc=$?
    case "$rc" in
        0) echo "shell: restarted" ;;
        2) echo "shell: runs, but does not answer yet; if it stays that way: $0 rollback" >&2; RC=1 ;;
        3) echo "shell: restart FAILED, the files are installed" >&2; RC=1 ;;
        1)
            RC=1
            echo "shell: does NOT start" >&2
            shell_errors >&2
            if [ "$ACTION" != rollback ] && take_back overlay/ launch/; then
                if start_shell; then echo "shell: the previous files are back, and it runs" >&2
                else echo "shell: the previous files are back, but it does not run with them either" >&2; fi
            fi ;;
    esac
    # Dismiss any stale Quickshell crash-reporter dialog (.quickshell-wrapped with no -p arg)
    # that can be spawned during teardown when restarting a running shell.
    for pid in $(pgrep -f '/\.quickshell-wrapped$' 2>/dev/null || true); do
        [ -r "/proc/$pid/cmdline" ] || continue
        if ! tr '\0' ' ' < "/proc/$pid/cmdline" | grep -q ' -p '; then
            kill "$pid" 2>/dev/null || true
        fi
    done
}

# reload_errors FILE: reload the config and write the errors of exactly that load to FILE.
# Both are asked in ONE request. Every `hyprctl eval` and `hyprctl dispatch` empties Hyprland's
# error list (the syntax check above does, and the shell and the daemons dispatch all the time),
# so a `configerrors` call of its own can come back empty for a config that is broken.
reload_errors() {
    local out
    : > "$1"
    out="$("$HYPRCTL" --batch 'reload ; configerrors' 2>/dev/null)" || return 1
    [ "${out%%$'\n'*}" = ok ] || return 1
    printf '%s\n' "${out#ok}" | grep -v '^[[:space:]]*$' > "$1" || true
}

# added_errors OLD NEW: the errors in the file NEW that OLD does not hold, without their line
# numbers, which shift with every edit.
added_errors() {
    comm -13 <(sed 's/[0-9][0-9]*/N/g' "$1" | sort -u) <(sed 's/[0-9][0-9]*/N/g' "$2" | sort -u)
}

# hypr_files DIR: put DIR's copy of every file deploy_hypr replaced in its place. A file DIR does
# not hold was not there before the deploy, and goes.
hypr_files() {
    local entry n dst
    for entry in "${HYPR_CHANGED[@]}"; do
        n="${entry%%$'\t'*}"; dst="${entry#*$'\t'}"
        if [ -e "$1/$n" ]; then cp -a "$1/$n" "$dst"; else rm -f "$dst"; fi
    done
}

# Hyprland does not re-read the Lua config by itself. If the new config brings errors, put the
# previous files back: a broken one leaves the session without key bindings.
reload_hypr() {
    local new="$STAGE/errors-new" old="$STAGE/errors-old" entry
    if [ "$LIVE" != 1 ]; then
        echo "hyprland: no running session found; the config applies at the next login"
        return 0
    fi
    if ! reload_errors "$new"; then
        echo "hyprland: reload FAILED" >&2
        restore_hypr
        return 0
    fi
    if [ ! -s "$new" ]; then
        echo "hyprland: reloaded"
        return 0
    fi
    if [ "${#HYPR_CHANGED[@]}" -eq 0 ]; then
        echo "hyprland: reloaded; the config has errors, none of them from this deploy:"
        cat "$new"
        return 0
    fi
    # Back to the previous files first. Loading them is also the only way to learn which of the
    # errors they had too: those are no reason to refuse the new files.
    mkdir -p "$STAGE/hypr-new"
    for entry in "${HYPR_CHANGED[@]}"; do
        [ -e "${entry#*$'\t'}" ] || continue   # a rollback took it away
        cp -a "${entry#*$'\t'}" "$STAGE/hypr-new/${entry%%$'\t'*}"
    done
    hypr_files "$BK/hypr"
    if ! reload_errors "$old"; then
        "$HYPRCTL" reload >/dev/null || true
    elif [ -z "$(added_errors "$old" "$new")" ]; then
        hypr_files "$STAGE/hypr-new"
        if reload_errors "$new" && [ -z "$(added_errors "$old" "$new")" ]; then
            echo "hyprland: reloaded; errors that were there before:"
            cat "$new"
            return 0
        fi
        hypr_files "$BK/hypr"
        reload_errors "$old" || "$HYPRCTL" reload >/dev/null || true
    fi
    RC=1
    echo "hyprland: the new config has errors:" >&2
    cat "$new" >&2
    echo "hyprland: previous config restored" >&2
}

restore_hypr() {
    RC=1
    [ "${#HYPR_CHANGED[@]}" -gt 0 ] || return 0
    hypr_files "$BK/hypr"
    "$HYPRCTL" reload >/dev/null || true
    echo "hyprland: previous config restored" >&2
}

# --- versions and going back --------------------------------------------------------------

# $STATE/installed has one line per target: target, release, commit. `all` replaces the file; a
# single target only gets a line of its own when it differs from the rest.
record_install() {
    local target="$1" new="$STAGE/installed" note="" line
    [ "$RC" = 0 ] || note=$'\t'"incomplete"
    line="$target"$'\t'"$VERSION"$'\t'"$COMMIT$note"
    if [ "$target" = all ]; then
        echo "$line" > "$new"
    else
        awk -F '\t' -v t="$target" '$1 != t' "$STATE/installed" > "$new" 2>/dev/null || true
        grep -Fxq -- "all"$'\t'"${line#*$'\t'}" "$new" || echo "$line" >> "$new"
    fi
    cmp -s "$new" "$STATE/installed" && return 0
    backup "$STATE/installed" installed
    mkdir -p "$STATE"
    cp "$new" "$STATE/installed"
}

show_version() {
    echo "this checkout: $VERSION ($COMMIT)"
    if [ -s "$STATE/installed" ]; then
        awk -F '\t' '{ printf "installed:     %s (%s), %s%s\n", $2, $3, $1, ($4 == "" ? "" : ", " $4) }' "$STATE/installed"
    else
        echo "installed:     unknown (deployed before 0.1.0, or never)"
    fi
}

# Backups that `rollback` can use, oldest first. Those from before 0.1.0 have no manifest.
stamps() {
    local d
    for d in "$STATE"/backup/*/; do
        if [ -s "$d/manifest" ]; then basename "$d"; fi
    done | sort
}

show_history() {
    local s n=0
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        n=$((n + 1))
        printf '%s  %s  %s files\n' "$s" \
            "$(awk -F '\t' '{ printf "%-16s %s (%s)", $1, $2, $3 }' "$STATE/backup/$s/info")" \
            "$(grep -vc $'\tinstalled\t' "$STATE/backup/$s/manifest" || true)"
    done < <(stamps | sort -r)
    if [ "$n" = 0 ]; then echo "history: nothing that can be rolled back"; fi
}

# rollback [STAMP]: put back what was there before STAMP's deploy (default: the last one). The
# files it replaces are backed up like those of any deploy, so a second `rollback` undoes it.
rollback() {
    local from="${1:-}" plan="$STAGE/plan" kind rel dst src s missing=0 n=0 shell=0 login=0 units=0
    [ -n "$from" ] || from="$(stamps | tail -n1)"
    if [ -z "$from" ] || ! stamps | grep -Fxq -- "$from"; then
        echo "rollback: no deploy ${from:+'$from' }to go back from (see: $0 history)" >&2
        RC=1
        return 0
    fi
    # The oldest backup of a file is the state to go back to.
    while IFS= read -r s; do
        [[ "$s" < "$from" ]] || awk -F '\t' -v OFS='\t' -v s="$s" '{ print $1, $2, $3, s }' "$STATE/backup/$s/manifest"
    done < <(stamps) > "$plan.all"
    # A shell directory that was replaced as a whole goes first, and makes everything done to the
    # files of the newer one pointless.
    awk -F '\t' -v ov="$OV/" '
        NR == FNR { if ($1 == "tree" && at == "") { at = $4; print }; next }
        $1 == "tree" || (at != "" && $4 >= at && index($3, ov) == 1) { next }
        !seen[$3]++' "$plan.all" "$plan.all" > "$plan"
    # Look at everything before changing anything.
    while IFS=$'\t' read -r kind rel dst s; do
        if [ "$kind" != new ] && [ ! -e "$STATE/backup/$s/$rel" ]; then
            echo "rollback: the copy of $dst is gone ($STATE/backup/$s/$rel)" >&2
            missing=1
        fi
    done < "$plan"
    if [ "$missing" = 1 ]; then
        echo "rollback: NOTHING was changed" >&2
        RC=1
        return 0
    fi
    while IFS=$'\t' read -r kind rel dst s; do
        src="$STATE/backup/$s/$rel"
        if [ "$kind" = tree ]; then
            # The backup keeps its copy, like that of any file.
            rm -rf -- "$OV.bq-new"
            cp -a "$src" "$OV.bq-new"
            swap_tree "$OV.bq-new"
            echo "restored: $dst"
            shell=1
        elif [ "$kind" = new ]; then
            [ -e "$dst" ] || [ -L "$dst" ] || continue
            backup "$dst" "$rel"
            rm -f -- "$dst"
            echo "removed: $dst"
        else
            same "$src" "$dst" "$src" && continue
            backup "$dst" "$rel"
            case "$rel" in overlay/*) unlink_overlay_parents "${rel#overlay/}" ;; esac
            mkdir -p "$(dirname "$dst")"
            cp -a "$src" "$dst.bq-new"
            mv -f "$dst.bq-new" "$dst"
            [ "$rel" = installed ] || echo "restored: $dst"
        fi
        [ "$rel" = installed ] || n=$((n + 1))
        case "$rel" in
            overlay/*|launch/*|sounds/*|apple-icons/*|menubar.d/*) shell=1 ;;
            hypr/*) HYPR_CHANGED+=("${rel#hypr/}"$'\t'"$dst") ;;
            systemd-user/*) units=1 ;;
            bin/quickintosh-helperd|bin/quickintosh-idled|bin/quickintosh-ambientd|bin/sequoia-snap-rs|bin/tinycast-rs)
                if [ -e "$dst" ]; then CHANGED_DAEMONS+=("${rel#bin/}"); fi ;;
            plugins/*|scripts/*|bin/macos-*) login=1 ;;
        esac
    done < "$plan"
    echo "rollback: $n files are as they were before $from"
    if [ "$units" = 1 ]; then systemctl --user daemon-reload || RC=1; fi
    if [ "${#HYPR_CHANGED[@]}" -gt 0 ]; then reload_hypr; fi
    restart_changed_daemons || RC=1
    if [ "$shell" = 1 ]; then restart_shell; fi
    if [ "$login" = 1 ]; then echo "rollback: the plugin, login wrapper and auth dialogs change at the next login"; fi
}

find_session

case "$ACTION" in
    overlay) deploy_sounds; deploy_menubar_plugins; deploy_overlay; deploy_launchers; restart_shell ;;
    hypr) deploy_sounds; deploy_hypr; reload_hypr; restart_changed_daemons || RC=1 ;;
    sounds) deploy_sounds ;;
    rust) build_rust; install_rust; restart_changed_daemons || RC=1 ;;
    units) deploy_units ;;
    scripts) deploy_scripts ;;
    c) build_c; install_c ;;
    plugin) deploy_plugin ;;
    config) deploy_config ;;
    all)
        # Build first: a build that fails stops here, before a new shell meets old daemons.
        build_rust; build_c
        deploy_sounds; deploy_menubar_plugins; deploy_overlay; deploy_launchers; restart_shell; deploy_units; install_rust
        deploy_hypr; reload_hypr; deploy_scripts; install_c; deploy_config; restart_changed_daemons || RC=1 ;;
    history) show_history ;;
    rollback) shift; rollback "$@" ;;
    version) show_version ;;
    restart-daemons) shift; restart_daemons "$@" || RC=1 ;;
    check) "$REPO/tools/verify-offline.sh" || RC=1 ;;
    preflight) "$REPO/tools/preflight.sh" || RC=1 ;;
    *) echo "usage: $0 overlay|hypr|sounds|rust|units|scripts|c|plugin|config|all|history|rollback|version|restart-daemons|check|preflight" >&2; exit 2 ;;
esac
case "$ACTION" in overlay|hypr|sounds|rust|units|scripts|c|plugin|config|all) record_install "$ACTION" ;; esac
if [ -d "$BK" ]; then
    echo "backups: $BK"
    [ "$ACTION" = rollback ] || echo "to undo this deploy: $0 rollback"
fi
exit "$RC"
