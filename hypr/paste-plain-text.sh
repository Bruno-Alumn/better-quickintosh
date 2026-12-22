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
# What has the keyboard: "panel" (Spotlight, Tinycast, a Control Center field: a layer, in
# front of the active window), "terminal" or "window". macos-keys.lua passes it, because
# `hyprctl activewindow` still names the window behind a panel. Run by hand, ask Hyprland.
TARGET="${1:-}"
if [ -z "$TARGET" ]; then
    CLS="$("$HYPRCTL" activewindow -j 2>/dev/null | jq -r '.class // ""' || true)"
    case "$CLS" in
        com.mitchellh.ghostty|kitty|Alacritty|foot|org.wezfurlong.wezterm|konsole|org.gnome.Terminal) TARGET=terminal ;;
        *) TARGET=window ;;
    esac
fi
case "$TARGET" in
    terminal)
        MODS="CTRL + SHIFT"
        KEYS=(-M ctrl -M shift -k v -m shift -m ctrl) ;;
    *)
        MODS="CTRL"
        KEYS=(-M ctrl -k v -m ctrl) ;;
esac
if ! { [ -x "$WTYPE" ] && "$WTYPE" "${KEYS[@]}"; }; then
    # No wtype: let the compositor send the shortcut, as macos-keys.lua does. Naming a window
    # moves the keyboard to it for the key, so a panel must get the shortcut without one.
    if [ "$TARGET" = panel ]; then
        "$HYPRCTL" eval "hl.dispatch(hl.dsp.send_shortcut({ mods = \"$MODS\", key = \"v\" }))" >/dev/null 2>&1 || true
    else
        "$HYPRCTL" eval "local w = hl.get_active_window(); if w then hl.dispatch(hl.dsp.send_shortcut({ mods = \"$MODS\", key = \"v\", window = \"address:\" .. w.address })) end" >/dev/null 2>&1 || true
    fi
fi
