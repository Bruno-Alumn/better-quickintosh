#!/usr/bin/env bash
# Bash counts characters, not bytes, only under a UTF-8 locale.
export LC_ALL=C.UTF-8
PLAYERCTL="$HOME/.local/share/quickintosh/bin/playerctl"
st=$("$PLAYERCTL" status 2>/dev/null || true)
if [ "$st" = "Playing" ]; then
    artist=$("$PLAYERCTL" metadata artist 2>/dev/null || true)
    title=$("$PLAYERCTL" metadata title 2>/dev/null || true)
    line="${artist:+${artist} — }${title}"
    line="${line//$'\n'/ }"
    # Shorten first, then escape: cutting afterwards could split an entity ("&am") and
    # hyprlock drops the whole label when the Pango markup is invalid.
    [ "${#line}" -gt 64 ] && line="${line:0:63}…"
    line=$(printf '%s' "$line" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
    if [ -n "$line" ]; then
        printf '<span weight="medium">♫  %s</span>\n' "$line"
    fi
fi
