#!/usr/bin/env bash
# run.sh windows|shell|lock: build the plugin, start Hyprland with hypr/ and the plugin on a virtual graphics card, and
# drive it with a virtual keyboard and mouse (drive-$1.py). See README.md for what it needs.
# All but `windows` run our shell too, from $RIG (tools/shell-rig/build.sh). `lock` needs our daemons in $DAEMONS,
# hyprlock, and the password of this user in $RIG_PASSWORD.
# Logs and pictures go to $OUT (default: a new directory).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; repo="$(cd "$here/../.." && pwd)"
out="${OUT:-$(mktemp -d)}"; echo "output: $out"
mkdir -p "$out/home/.config/hypr" "$out/home/.local/lib/quickintosh-plugins" \
    "$out/home/.config/quickintosh" "$out/home/.local/state/quickintosh-arch/rice"
# Short: the path of Hyprland's event socket in it has a random number, and must stay below 108 characters.
run="$(mktemp -d)"
make -C "$repo/plugin/macos-topbar-ceiling" test all check-hooks check-load
[ -n "${RIG_NO_PLUGIN:-}" ] || cp "$repo/build/macos-topbar-ceiling-v3.so" "$out/home/.local/lib/quickintosh-plugins/"
cp -R "$repo/hypr" "$out/home/.config/quickintosh/hypr"
echo quickintosh > "$out/home/.local/state/quickintosh-arch/rice/active-shell"
# The same day on every day: the menu bar items stand beside the date, and "Wed" is wider than "Sat".
echo "{\"topbar\": {\"clockFormat\": \"'Sat 26 Dec' HH:mm\"}}" > "$out/home/.config/quickintosh/shell-config.json"
# The size of the display. In this copy, because the shell writes its own settings files and reloads the config.
echo 'hl.monitor({ output = "", mode = "1920x1080", position = "auto", scale = 1 })' \
    >> "$out/home/.config/quickintosh/hypr/hyprland.lua"
# Software rendering can delay key release; keep key repeat off even after hyprctl reload.
[ "$1" = shell ] && echo 'hl.config({ input = { repeat_rate = 0 } })' \
    >> "$out/home/.config/quickintosh/hypr/hyprland.lua"

if [ "$1" = lock ]; then
    bin="$out/home/.local/share/quickintosh/bin"
    mkdir -p "$bin" "$out/home/.local/bin" "$out/home/.config/hypr" "$out/stubs"
    cp "$DAEMONS/quickintosh-idled" "$DAEMONS/quickintosh-helperd" "$out/home/.local/bin/"
    cp "$repo/hypr/hyprlock.conf" "$out/home/.config/hypr/"
    ln -s "$(command -v hyprctl)" "$bin/hyprctl"
    printf '#!/bin/sh\nexec qs -p "%s/newours/shell.qml" "$@"\n' "$RIG" > "$bin/quickintosh"
    printf '#!/bin/sh\n[ "$*" = "action lock" ] && exec "%s/quickintosh" ipc call lock lock\n' "$bin" > "$bin/rice-shell"
    # A backlight, and a system that can be put to sleep, for battery-idle-action.sh.
    cat > "$out/stubs/brightnessctl" <<EOF
#!/bin/sh
for a; do case "\$a" in [0-9]*%) echo "\$a" > "$out/backlight" ;; esac; done
echo "intel_backlight,backlight,1,\$(cat "$out/backlight"),100"
EOF
    printf '#!/bin/sh\necho "$*" >> "%s/systemctl"\n' "$out" > "$out/stubs/systemctl"
    echo 70% > "$out/backlight"
    chmod +x "$bin/quickintosh" "$bin/rice-shell" "$out/stubs/"*
    export PATH="$out/stubs:$PATH"
fi

card=""
for c in /sys/class/drm/card?; do
    if [ -d "$c-Virtual-1" ] || [ -d "$c-Virtual-2" ]; then
        case "$(readlink -f "$c")" in */vkms/*) card="/dev/dri/${c##*/}" ;; esac
    fi
done
[ -n "$card" ] || { echo "no virtual graphics card: modprobe vkms (and vgem, for its render node)" >&2; exit 2; }

export HOME="$out/home" XDG_RUNTIME_DIR="$run" LANG=C.UTF-8 LIBSEAT_BACKEND=seatd \
    RICE_SHELL_STATE_DIR="$out/home/.local/state/quickintosh-arch/rice" AQ_DRM_DEVICES="$card" LIBGL_ALWAYS_SOFTWARE=1 GSK_RENDERER=cairo
unset WAYLAND_DISPLAY DISPLAY HYPRLAND_INSTANCE_SIGNATURE
chmod 700 "$XDG_RUNTIME_DIR"
pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true' EXIT
for ((k = 0; k < 50; k++)); do [ -S /run/seatd.sock ] && break; sleep .1; done
[ -w /run/seatd.sock ] || { echo "no seatd for this user" >&2; exit 2; }
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
dbus-daemon --session --address="$DBUS_SESSION_BUS_ADDRESS" --nofork > "$out/dbus.log" 2>&1 & pids+=($!)
Hyprland --config "$HOME/.config/quickintosh/hypr/hyprland.lua" > "$out/hyprland.out" 2>&1 & hypr=$!; pids+=("$hypr")
for ((k = 0; k < 60; k++)); do
    # shellcheck disable=SC2012
    sig="$(ls "$XDG_RUNTIME_DIR/hypr" 2>/dev/null | head -n1 || true)"
    [ -z "$sig" ] || ! HYPRLAND_INSTANCE_SIGNATURE="$sig" hyprctl version > "$out/version" 2>&1 || break
    kill -0 "$hypr" 2>/dev/null || break
    sleep .25
done
export HYPRLAND_INSTANCE_SIGNATURE="$sig"
# Which X11 display it opened, it tells only the programs it starts.
hyprctl eval "hl.exec_cmd('echo \$DISPLAY > $out/display')" > /dev/null 2>&1 || true
for ((k = 0; k < 20; k++)); do [ -s "$out/display" ] && break; sleep .1; done
DISPLAY="$(cat "$out/display" 2>/dev/null || true)"; export DISPLAY
rc=0
if [ -n "$sig" ] && kill -0 "$hypr" 2>/dev/null; then
    # shellcheck disable=SC2012
    WAYLAND_DISPLAY="$(cd "$XDG_RUNTIME_DIR" && ls -d wayland-? | head -n1)"; export WAYLAND_DISPLAY
    [ -S "$XDG_RUNTIME_DIR/hypr/$sig/.socket2.sock" ] || { echo "Hyprland has no event socket" >&2; exit 2; }
    if [ "$1" != windows ]; then
        cp -R "$RIG/home-skel/." "$HOME/"
        if [ "$1" = shell ]; then
            # The command of Quickintosh, which Settings asks about the shell.
            printf '#!/bin/sh\nexec qs -p "%s/newours/shell.qml" "$@"\n' "$RIG" > "$out/quickintosh"
            chmod +x "$out/quickintosh"
            export QUICKINTOSH_CLI="$out/quickintosh"
            mkdir -p "$HOME/.local/share/quickintosh/bin" # where hypr/ looks for it
            ln -sf "$out/quickintosh" "$HOME/.local/share/quickintosh/bin/"
            # Its own bus: nothing here may reach the services of the host.
            export DBUS_SYSTEM_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/system"
            python3 "$here/machine.py" > "$out/machine.out" 2> "$out/machine.err" & pids+=("$!")
            for ((k = 0; k < 150; k++)); do grep -qs ready "$out/machine.out" && break; sleep .1; done
            grep -qs ready "$out/machine.out" || { tail -n 20 "$out/machine.err" >&2; exit 2; }
        fi
        # An application, the one for text files, and what stands for Finder. xdg-open does not know quotes in Exec.
        mkdir -p "$HOME/.local/share/applications" "$HOME/Documents" "$HOME/.config" "$out/bin"
        for app in "Painter|Blue Painter|" "Editor|Rig Editor|text/plain;"; do
            IFS='|' read -r name title types <<< "$app"
            printf '[Desktop Entry]\nType=Application\nName=%s\nMimeType=%s\nStartupWMClass=rig.%s\nExec=%s/start-app.sh rig.%s %%f\n' \
                "$title" "$types" "$name" "$here" "$name" > "$HOME/.local/share/applications/rig.$name.desktop"
        done
        printf '[Default Applications]\ntext/plain=rig.Editor.desktop\n' > "$HOME/.config/mimeapps.list"
        echo report > "$HOME/Documents/Zebra Report.txt"
        printf '#!/bin/sh\necho "$@" >> "%s/finder.args"\n' "$out" > "$out/bin/nautilus"
        chmod +x "$out/bin/nautilus"
        export RIG_OUT="$out"
        mkdir -p "$HOME/Desktop/Projects" && touch "$HOME/Desktop/Notes.txt"
        python3 "$RIG/load-plugin.py" quickintosh-window-frames "$RIG/window-frames.so"
        python3 "$RIG/load-plugin.py" hyprglass "$RIG/hyprglass.so" "$RIG/newours/settingsapp/native_glass.py"
        PATH="$out/bin:$PATH" QUICKINTOSH_PLATFORM=arch QT_QPA_PLATFORM=wayland QT_NO_XDG_DESKTOP_PORTAL=1 QML_IMPORT_PATH="$RIG/prefix/lib/qt-6/qml" \
            qs -p "$RIG/newours/shell.qml" > "$out/shell.log" 2>&1 & pids+=("$!")
    fi
    python3 "$here/drive-$1.py" "$out" || rc=1
    kill -0 "$hypr" 2>/dev/null || { echo "Hyprland DIED"; rc=1; }
else
    echo "Hyprland does NOT start"; rc=1
fi
cp "$XDG_RUNTIME_DIR/hypr/$sig/hyprland.log" "$out/hyprland.log" 2>/dev/null || true
cat "$HOME"/.cache/hyprland/hyprlandCrashReport*.txt > "$out/crash.txt" 2>/dev/null || rm -f "$out/crash.txt"
[ "$rc" = 0 ] || { tail -n 25 "$out/hyprland.out"; grep -aE 'ERR|CRIT' "$out/hyprland.log" | tail -n 25 || true; }
exit "$rc"
