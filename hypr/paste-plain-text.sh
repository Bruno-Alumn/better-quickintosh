#!/usr/bin/env bash
# macOS Cmd+Shift+V ("Paste and Match Style"): paste clipboard text as plain UTF-8
# without destroying copied images or permanently stripping rich clipboard formatting.
set -euo pipefail
WL_PASTE="$(command -v wl-paste || echo wl-paste)"
WL_COPY="$(command -v wl-copy || echo wl-copy)"
WTYPE="$(command -v wtype || echo "$HOME/.nix-profile/bin/wtype")"
HYPRCTL="$HOME/.local/share/quickintosh/bin/hyprctl"

TYPES="$("$WL_PASTE" --list-types 2>/dev/null || true)"
# Never fall back to untyped wl-paste (that would turn a copied PNG screenshot into binary garbage!).
if ! printf '%s\n' "$TYPES" | grep -qE '^(text/plain|UTF8_STRING|STRING|TEXT)'; then
    exit 0
fi

TXT="$("$WL_PASTE" --no-newline --type "text/plain;charset=utf-8" 2>/dev/null || "$WL_PASTE" --no-newline --type text/plain 2>/dev/null || true)"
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
