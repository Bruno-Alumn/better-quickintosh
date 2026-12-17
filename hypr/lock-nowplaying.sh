#!/usr/bin/env bash
PLAYERCTL="/home/hotpe/.local/share/quickintosh/bin/playerctl"
st=$("$PLAYERCTL" status 2>/dev/null || true)
if [ "$st" = "Playing" ]; then
    artist=$("$PLAYERCTL" metadata artist 2>/dev/null || true)
    title=$("$PLAYERCTL" metadata title 2>/dev/null || true)
    line="${artist:+${artist} — }${title}"
    line=$(printf '%s' "$line" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g' | cut -c1-64)
    if [ -n "$line" ]; then
        printf '<span weight="medium">♫  %s</span>\n' "$line"
    fi
fi
