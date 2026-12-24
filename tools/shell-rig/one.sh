#!/usr/bin/env bash
# one.sh TREE DRIVE: start the shell of $RIG/TREE in a compositor of its own and run drive-DRIVE.sh.
# Leaves log, ipc, and pictures in $RIG/out/TREE-DRIVE. Fails if the shell does not start or dies.
T=$1; HERE="$(cd "$(dirname "$0")" && pwd)"; RIG="${RIG:-/work}"; R="$RIG/out/$T-$2"; RC=0
rm -rf "$R"; mkdir -p "$R/x" "$R/home/.config" "$R/home/.cache" "$R/home/.local/share" "$R/home/.local/state"; chmod 700 "$R/x"
[ ! -d "$RIG/home-skel" ] || cp -R "$RIG/home-skel/." "$R/home/"
export HOME="$R/home" XDG_RUNTIME_DIR="$R/x" LANG=C.UTF-8 WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
    LIBSEAT_BACKEND=noop WLR_HEADLESS_OUTPUTS=2
unset HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY DISPLAY
printf 'output HEADLESS-1 resolution 1920x1080 scale %s\noutput HEADLESS-2 resolution 1280x800\n' "${SCALE:-1}" > "$R/sway.conf"
sway -c "$R/sway.conf" > "$R/sway.log" 2>&1 & SW=$!
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
dbus-daemon --session --address="$DBUS_SESSION_BUS_ADDRESS" --nofork > "$R/dbus.log" 2>&1 & DB=$!
for ((k = 0; k < 100; k++)); do [ -S "$XDG_RUNTIME_DIR/wayland-1" ] && break; sleep .1; done
export WAYLAND_DISPLAY=wayland-1 QT_QPA_PLATFORM=wayland QT_QUICK_BACKEND=software QT_NO_XDG_DESKTOP_PORTAL=1 \
    QML_IMPORT_PATH="$RIG/prefix/lib/qt-6/qml"
[ -z "${RIG_LAYERS:-}" ] || export WAYLAND_DEBUG=1
qs -p "$RIG/$T/shell.qml" > "$R/log" 2>&1 & P=$!
ipc() { WAYLAND_DEBUG=0 timeout 5 qs -p "$RIG/$T/shell.qml" ipc "$@" 2>&1; }
shot() { timeout 5 grim "$R/$1.png"; }
i() { local r; r="$(ipc call "$@")"; [ -z "$r" ] || echo "  $* -> ${r:0:200}"; }
# want PATTERN WHAT...: the answer to an IPC call must match.
want() {
    local pattern="$1" r; shift
    r="$(ipc call "$@")"
    if grep -qE -- "$pattern" <<< "$r"; then echo "  $* ok"; else echo "  $*: no '$pattern' in: ${r:0:300}"; RC=1; fi
}
ready=0
for ((k = 0; k < 120; k++)); do
    sleep .5
    kill -0 "$P" 2>/dev/null || break
    case "$(ipc call rice status)" in *ready*) ready=1; break ;; esac
done
if [ "$ready" = 1 ]; then
    echo "$T-$2: ready after $((k / 2)) s"
    ipc show > "$R/ipc"
    # shellcheck source=/dev/null
    . "$HERE/drive-$2.sh"
    kill -0 "$P" 2>/dev/null || { echo "$T-$2: the shell DIED"; RC=1; }
else
    echo "$T-$2: the shell does NOT start"; tail -n 25 "$R/log"; RC=1
fi
kill "$P" 2>/dev/null; wait "$P" 2>/dev/null
if grep -aq 'has crashed' "$R/log"; then echo "$T-$2: CRASHED"; RC=1; fi
kill "$SW" "$DB" 2>/dev/null
exit "$RC"
