#!/usr/bin/env bash
# The song line of the lock screen. hyprlock runs this every few seconds: one playerctl call,
# and shell built-ins for the rest.
# Bash counts characters, not bytes, only under a UTF-8 locale.
export LC_ALL=C.UTF-8
[ ! -e "$XDG_RUNTIME_DIR/quickintosh-lock-no-player" ] || exit 0 # Settings > Lock Screen
PLAYERCTL="$HOME/.local/share/quickintosh/bin/playerctl"
TAB=$'\t'
# Every player, because the first one can be a paused browser tab while another one plays.
while IFS= read -r line; do
    case "$line" in "Playing$TAB"*) ;; *) continue ;; esac
    line="${line#*"$TAB"}"
    artist="${line%%"$TAB"*}"
    title="${line#*"$TAB"}"
    line="${artist:+${artist} — }${title}"
    # Shorten first, then escape: cutting afterwards could split an entity ("&am") and
    # hyprlock drops the whole label when the Pango markup is invalid.
    [ "${#line}" -gt 64 ] && line="${line:0:63}…"
    # "\&", because bash 5.2 reads a bare & in a replacement as "the match".
    line=${line//&/\&amp;}
    line=${line//</\&lt;}
    line=${line//>/\&gt;}
    [ -z "$line" ] || printf '<span weight="medium">♫  %s</span>\n' "$line"
    break
done < <("$PLAYERCTL" -a metadata --format "{{status}}$TAB{{artist}}$TAB{{title}}" 2>/dev/null)
