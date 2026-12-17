#!/usr/bin/env bash
# Install repo -> live system (user-level parts only; root parts live in system/).
#   tools/deploy.sh overlay|hypr|rust|units|c|all
# Run on the laptop from the repo checkout. Backs up whatever it replaces.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OV="$HOME/.local/share/quickintosh/overlay-quickintosh-source-custom"
HY="$HOME/.config/quickintosh/hypr"
BK="$HOME/.local/state/better-quickintosh/backup/$(date +%Y%m%d-%H%M%S)"
TARGET_DIR="${CARGO_TARGET_DIR:-$HOME/src/bq-target}"

backup() { mkdir -p "$BK/$(dirname "$2")"; [ -e "$1" ] && cp -a "$1" "$BK/$2" || true; }

deploy_overlay() {
    ( cd "$REPO/overlay" && find . -type f ) | while read -r f; do
        if ! cmp -s "$REPO/overlay/$f" "$OV/$f"; then
            backup "$OV/$f" "overlay/$f"
            install -Dm644 "$REPO/overlay/$f" "$OV/$f"
            echo "overlay: $f"
        fi
    done
}

deploy_hypr() {
    for f in "$REPO"/hypr/*; do
        n="$(basename "$f")"
        [ -f "$f" ] || continue
        case "$n" in hyprlock.conf) dst="$HOME/.config/hypr/hyprlock.conf" ;; *) dst="$HY/$n" ;; esac
        if ! cmp -s "$f" "$dst"; then
            backup "$dst" "hypr/$n"
            install -Dm"$( [ -x "$f" ] && echo 755 || echo 644 )" "$f" "$dst"
            echo "hypr: $n"
        fi
    done
}

deploy_rust() {
    ( cd "$REPO/rust" && CARGO_TARGET_DIR="$TARGET_DIR" cargo build --release )
    ( cd "$REPO/rust-ambientd" && CARGO_TARGET_DIR="$TARGET_DIR" cargo build --release )
    for b in quickintosh-helperd quickintosh-idled quickintosh-ambientd sequoia-snap-rs tinycast-rs tailclip-rs; do
        if ! cmp -s "$TARGET_DIR/release/$b" "$HOME/.local/bin/$b"; then
            backup "$HOME/.local/bin/$b" "bin/$b"
            install -m755 "$TARGET_DIR/release/$b" "$HOME/.local/bin/$b.new"
            mv -f "$HOME/.local/bin/$b.new" "$HOME/.local/bin/$b"
            echo "bin: $b (restart it to take effect)"
        fi
    done
}

deploy_c() { make -C "$REPO/c" install; }

deploy_units() {
    local d="$HOME/.config/systemd/user" changed=0
    for f in "$REPO"/config/systemd-user/*.service; do
        n="$(basename "$f")"
        if ! cmp -s "$f" "$d/$n"; then
            backup "$d/$n" "systemd-user/$n"
            install -Dm644 "$f" "$d/$n"
            echo "unit: $n"; changed=1
        fi
    done
    [ "$changed" = 1 ] && systemctl --user daemon-reload || true
}

# Quickshell hot-reloads on file change, but on this config the reload leaves
# duplicate panels (two menu bars / hot corners). A full restart is clean.
restart_shell() {
    if [ "${QUICKINTOSH_SESSION:-}" = 1 ]; then
        "$HOME/.local/share/quickintosh/bin/rice-shell" restart && echo "shell: restarted"
    else
        echo "shell: run 'rice-shell restart' from inside the session"
    fi
}

# Hyprland does not re-read the Lua config by itself.
reload_hypr() { hyprctl reload >/dev/null && echo "hyprland: reloaded"; }

case "${1:-all}" in
    overlay) deploy_overlay; restart_shell ;;
    hypr) deploy_hypr; reload_hypr ;;
    rust) deploy_rust ;;
    units) deploy_units ;;
    c) deploy_c ;;
    all) deploy_overlay; restart_shell; deploy_units; deploy_rust; deploy_hypr; reload_hypr; deploy_c ;;
    *) echo "usage: $0 overlay|hypr|rust|units|c|all" >&2; exit 2 ;;
esac
[ -d "$BK" ] && echo "backups: $BK"
