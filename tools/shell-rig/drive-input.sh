#!/usr/bin/env bash
i(){ local r; r=$(ipc call "$@"); [ -n "$r" ] && echo "  $* -> ${r:0:200}"; }
export SWAYSOCK=$(ls $XDG_RUNTIME_DIR/sway-ipc.* | head -1); K(){ command -v wtype >/dev/null && wtype "$@" 2>/dev/null; }
sleep .5; gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications --method org.freedesktop.Notifications.Notify "Mail" 0 "" "Hello there" "A test message" "[]" "{}" 8000; sleep 1; shot n1
i notificationBanners state; i rice notifications; sleep .8; shot n2; i rice closePanels
i rice spotlight; sleep .8; K "12*4+1"; sleep .8; shot s1; K -M ctrl a -m ctrl; K "5 km in miles"; sleep .8; shot s2; K -M ctrl a -m ctrl; K "qt"; sleep 1; shot s3; K -k Escape; K -k Escape; sleep .4; i rice state
for m in $(ipc call menubarExtras list | grep -oE '"id":"[^"]+"' | cut -d'"' -f4 | head -8); do i menubarExtras open $m; sleep .4; shot "x-$m"; i menubarExtras close; done
i rice theme; sleep .8; i rice controlCenter; sleep .8; shot l1; swaymsg output HEADLESS-2 unplug >/dev/null 2>&1; sleep .8; shot l2; i rice state; i rice closePanels
i nightShift schedule sun; i rice launchpad; sleep .8; shot l3; i rice closePanels
i lock lock; sleep 1.5; shot k1; i lock state; i lock isLocked
