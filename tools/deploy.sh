#!/usr/bin/env bash
# Install repo -> live system (user-level parts only; root parts live in system/).
#   tools/deploy.sh overlay|hypr|sounds|rust|units|scripts|c|config|all
# Run on the laptop from the repo checkout. Backs up whatever it replaces.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OV="$HOME/.local/share/quickintosh/overlay-quickintosh-source-custom"
HY="$HOME/.config/quickintosh/hypr"
BK="$HOME/.local/state/better-quickintosh/backup/$(date +%Y%m%d-%H%M%S)"
TARGET_DIR="${CARGO_TARGET_DIR:-$HOME/src/bq-target}"

backup() { mkdir -p "$BK/$(dirname "$2")"; [ -e "$1" ] && cp -a "$1" "$BK/$2" || true; }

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

deploy_overlay() {
    ( cd "$REPO/overlay" && find . -type f ) | while read -r f; do
        f="${f#./}"
        s="$(stage "$REPO/overlay/$f" "$BUNDLE/shell/$f")" || { echo "overlay: $f SKIPPED (store path)"; continue; }
        if ! cmp -s "$s" "$OV/$f"; then
            backup "$OV/$f" "overlay/$f"
            install -Dm644 "$s" "$OV/$f"
            echo "overlay: $f"
        fi
    done
}

deploy_hypr() {
    for f in "$REPO"/hypr/*; do
        n="$(basename "$f")"
        [ -f "$f" ] || continue
        case "$n" in hyprlock.conf) dst="$HOME/.config/hypr/hyprlock.conf" ;; *) dst="$HY/$n" ;; esac
        s="$(stage "$f" "$BUNDLE/hypr/$n")" || { echo "hypr: $n SKIPPED (store path)"; continue; }
        if ! cmp -s "$s" "$dst"; then
            backup "$dst" "hypr/$n"
            install -Dm"$( [ -x "$f" ] && echo 755 || echo 644 )" "$s" "$dst"
            echo "hypr: $n"
        fi
    done
}

deploy_rust() {
    ( cd "$REPO/rust" && CARGO_TARGET_DIR="$TARGET_DIR" cargo build --release )
    ( cd "$REPO/rust-ambientd" && CARGO_TARGET_DIR="$TARGET_DIR" cargo build --release )
    # tailclip-rs is built for testing but not installed: TailClip has its own installer
    # (`tailclip-rs --install`) and is developed separately.
    for b in quickintosh-helperd quickintosh-idled quickintosh-ambientd sequoia-snap-rs tinycast-rs; do
        if ! cmp -s "$TARGET_DIR/release/$b" "$HOME/.local/bin/$b"; then
            backup "$HOME/.local/bin/$b" "bin/$b"
            install -m755 "$TARGET_DIR/release/$b" "$HOME/.local/bin/$b.new"
            mv -f "$HOME/.local/bin/$b.new" "$HOME/.local/bin/$b"
            echo "bin: $b (restart it to take effect)"
        fi
    done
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

deploy_c() { make -C "$REPO/c" install; }

deploy_config() {
    install_cfg() {
        local src="$1" dst="$2" rel="$3" s
        [ -f "$src" ] || return 0
        s="$(stage "$src")" || { echo "config: $rel SKIPPED (store path)"; return 0; }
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
    install_cfg "$REPO/config/inputrc" "$HOME/.inputrc" "inputrc"
    install_cfg "$REPO/config/gtk-3.0/gtk.css" "$HOME/.config/gtk-3.0/gtk.css" "gtk-3.0/gtk.css"
    install_cfg "$REPO/config/gtk-3.0/settings.ini" "$HOME/.config/gtk-3.0/settings.ini" "gtk-3.0/settings.ini"
    install_cfg "$REPO/config/gtk-4.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini" "gtk-4.0/settings.ini"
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
        if ! cmp -s "$src" "$dst"; then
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
        s="$(stage "$f")" || { echo "unit: $n SKIPPED (store path)"; continue; }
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
}

# Quickshell hot-reloads on file change, but on this config the reload leaves
# duplicate panels (two menu bars / hot corners). A full restart is clean.
# IMPORTANT: When invoked over SSH (no active local seat0), dispatch through
# Hyprland (`hl.exec_cmd`) so Quickshell runs inside the local graphical
# `session-*.scope` (preserving seat0 Polkit/logind access for brightness, etc.).
restart_shell() {
    if [ "${QUICKINTOSH_SESSION:-}" = 1 ]; then
        if [ -n "${SSH_CONNECTION:-}" ] || [ -z "${XDG_SEAT:-}" ]; then
            local old_pid cur_pid qs
            old_pid="$(pgrep -f "$OV --no-duplicate" 2>/dev/null | head -n1 || true)"
            hyprctl eval "hl.exec_cmd(\"$HOME/.local/share/quickintosh/bin/rice-shell restart\")" >/dev/null
            qs="$(ls -1 /nix/store/*-quickshell-wrapped-*/bin/quickshell 2>/dev/null | head -n1 || true)"
            for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24; do
                sleep 0.5
                cur_pid="$(pgrep -f "$OV --no-duplicate" 2>/dev/null | head -n1 || true)"
                if [ -n "$cur_pid" ] && [ "$cur_pid" != "$old_pid" ] && [ -x "$qs" ] && "$qs" -p "$OV" ipc call rice status >/dev/null 2>&1; then
                    break
                fi
            done
            echo "shell: restarted (in-session via hyprctl)"
        else
            "$HOME/.local/share/quickintosh/bin/rice-shell" restart && echo "shell: restarted"
        fi
        # Dismiss any stale Quickshell crash-reporter dialog (.quickshell-wrapped with no -p arg)
        # that can be spawned during teardown when restarting a running shell.
        for pid in $(pgrep -f '/\.quickshell-wrapped$' 2>/dev/null || true); do
            [ -r "/proc/$pid/cmdline" ] || continue
            if ! tr '\0' ' ' < "/proc/$pid/cmdline" | grep -q ' -p '; then
                kill "$pid" 2>/dev/null || true
            fi
        done
    else
        echo "shell: run 'rice-shell restart' from inside the session"
    fi
}

# Hyprland does not re-read the Lua config by itself.
reload_hypr() { hyprctl reload >/dev/null && echo "hyprland: reloaded"; }

case "${1:-all}" in
    overlay) deploy_sounds; deploy_menubar_plugins; deploy_overlay; restart_shell ;;
    hypr) deploy_sounds; deploy_hypr; reload_hypr ;;
    sounds) deploy_sounds ;;
    rust) deploy_rust ;;
    units) deploy_units ;;
    scripts) deploy_scripts ;;
    c) deploy_c ;;
    config) deploy_config ;;
    all) deploy_sounds; deploy_menubar_plugins; deploy_overlay; restart_shell; deploy_units; deploy_rust; deploy_hypr; reload_hypr; deploy_scripts; deploy_c; deploy_config ;;
    *) echo "usage: $0 overlay|hypr|sounds|rust|units|scripts|c|config|all" >&2; exit 2 ;;
esac
if [ -d "$BK" ]; then echo "backups: $BK"; fi
