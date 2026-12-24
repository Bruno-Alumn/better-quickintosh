#!/usr/bin/env bash
i(){ local r; r=$(ipc call "$@"); [ -n "$r" ] && echo "  $* -> ${r:0:160}"; }
sleep 1; shot 00-desktop
for f in controlCenter notifications spotlight launchpad clipboard emoji wallpaper widgets about session settings theme ai keepAwake dnd nightlight widgetGallery\ desktop; do i rice $f; sleep .7; shot "$(echo $f|tr ' ' _)"; i rice closePanels; sleep .3; kill -0 $P 2>/dev/null || { echo "DIED at $f"; break; }; done
i switcher next; sleep .3; shot switcher; i switcher cancel; i workspaces open; sleep .8; shot workspaces; i workspaces close
i capture hub; sleep .5; shot capture; i capture cancel; i actionRing show; sleep .5; shot ring; i actionRing close
i batteryOSD testShow; sleep .4; shot battery; i rice state; i panels state; i dock state
