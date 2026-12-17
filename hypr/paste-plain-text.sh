#!/usr/bin/env bash
# macOS Cmd+Shift+V: strip rich/HTML formatting from clipboard and paste plain UTF-8 text (terminal-aware!).
set -euo pipefail
WL_PASTE="$(command -v wl-paste || echo /nix/store/5biz40pc9n1r463bqnky55vjp42bxg76-wl-clipboard-2.3.0/bin/wl-paste)"
WL_COPY="$(command -v wl-copy || echo /nix/store/5biz40pc9n1r463bqnky55vjp42bxg76-wl-clipboard-2.3.0/bin/wl-copy)"
WTYPE="$(command -v wtype || echo /home/hotpe/.nix-profile/bin/wtype)"
HYPRCTL="/home/hotpe/.local/share/quickintosh/bin/hyprctl"

TXT="$("$WL_PASTE" --no-newline --type text/plain 2>/dev/null || "$WL_PASTE" --no-newline 2>/dev/null || true)"
[ -z "$TXT" ] && exit 0

printf '%s' "$TXT" | "$WL_COPY" --type "text/plain;charset=utf-8"
sleep 0.04
if [ -x "$WTYPE" ]; then
    CLS="$("$HYPRCTL" activewindow -j 2>/dev/null | jq -r '.class // ""' || true)"
    case "$CLS" in
        com.mitchellh.ghostty|kitty|Alacritty|foot|org.wezfurlong.wezterm|konsole|org.gnome.Terminal)
            "$WTYPE" -M ctrl -M shift -k v -m shift -m ctrl
            ;;
        *)
            "$WTYPE" -M ctrl -k v -m ctrl
            ;;
    esac
fi
