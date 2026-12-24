#!/usr/bin/env bash
# one.sh TREE [DRIVE]: start the shell of /work/TREE in its own compositor and run the drive script
T=$1; R=${RIG_OUT:-/work/out}/run-$T; pkill -f "/work/$T/shell.qml"; rm -rf $R; mkdir -p $R/x $R/home; chmod 700 $R/x
export HOME=$R/home XDG_RUNTIME_DIR=$R/x LANG=C.UTF-8 WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 LIBSEAT_BACKEND=noop
cp -R /work/home-skel/. $HOME/; mkdir -p $HOME/.config $HOME/.cache $HOME/.local/{share,state}
echo "output HEADLESS-1 resolution 1920x1080 scale ${SCALE:-1}" > $R/sway.conf; [ -n "$TWO" ] && echo "output HEADLESS-2 resolution 1280x800" >> $R/sway.conf
[ -n "$TWO" ] && export WLR_HEADLESS_OUTPUTS=2
sway -c $R/sway.conf > $R/sway.log 2>&1 & SW=$!
export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
dbus-daemon --session --address=$DBUS_SESSION_BUS_ADDRESS --nofork > $R/dbus.log 2>&1 & DB=$!
for k in $(seq 100); do [ -S $XDG_RUNTIME_DIR/wayland-1 ] && break; sleep .1; done
export WAYLAND_DISPLAY=wayland-1 QT_QPA_PLATFORM=wayland QT_QUICK_BACKEND=software QT_NO_XDG_DESKTOP_PORTAL=1
qs -p /work/$T/shell.qml > ${RIG_OUT:-/work/out}/$T.log 2>&1 & P=$!
ipc(){ timeout 5 qs -p /work/$T/shell.qml ipc "$@" 2>&1; }
shot(){ timeout 5 grim $R/$1.png; }
for k in $(seq 40); do sleep .5; kill -0 $P 2>/dev/null || { echo "$T DIED"; break; }; case "$(ipc call rice status)" in *ready*) echo "$T ready after $((k/2)) s"; break;; esac; done
ipc show > ${RIG_OUT:-/work/out}/$T.ipc
[ -n "$2" ] && . $2
kill -0 $P 2>/dev/null && echo "$T alive at end"
kill $P 2>/dev/null; wait $P 2>/dev/null; echo "crashes: $(grep -ac 'has crashed' ${RIG_OUT:-/work/out}/$T.log)"; kill $SW $DB 2>/dev/null
