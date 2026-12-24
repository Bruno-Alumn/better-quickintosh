# Running the desktop without the laptop

Starts a real Hyprland with `hypr/` and the plugin on a virtual graphics card, and uses it with a
virtual keyboard and mouse: windows open, are minimized, hidden, snapped, dragged and zoomed, a display is
plugged in and pulled out, the config is reloaded. There are two rounds: `windows` with a stand-in for
the menu bar, and `shell` with our whole shell: its panels, shortcuts, Dock, Cmd+Tab and lock screen. The
`hyprland` job on GitHub does both for every push, with the Arch packages of one day (`ARCH_DATE` in the workflow), and once a week with today's:
that one fails when Arch has a newer Hyprland than the plugin is made for.

It has found what no other check could: the plugin gave back a reference too many, and Hyprland crashed
when a window opened; Hyprland disconnected the shell when a window closed behind its glass.

    tools/shell-rig/fetch-upstream.sh upstream-src      # for `shell` only
    sudo modprobe -a vkms vgem uinput
    docker run --rm --privileged --net=host -v /dev:/dev -v /run/udev:/run/udev:ro -v "$PWD:/repo" \
        -e ARCH_DATE=2026/12/23 archlinux:latest bash /repo/tools/hypr-rig/arch.sh windows   # or: shell

Needs an x86_64 Linux: Hyprland cannot hook functions on others. **Not on a computer in use**: the
virtual keyboard and mouse type into that session as well.

- `run.sh` builds and starts everything, `drive-windows.py` and `drive-shell.py` do the checks with the
  hands and eyes of `person.py`, `window.py` and `bar.py` are the windows and the stand-in, `capture.py` asks
  for a picture of a window that is gone. Logs, pictures and Hyprland's crash report are in `$OUT`.
- `RIG_NO_PLUGIN=1` runs it without the plugin: does Hyprland itself do that?

- `WAYLAND_DEBUG=client` in front of `qs` in `run.sh` puts everything the shell and Hyprland say to each other
  into `shell.log`: who gets which key, and what a "fatal error" was about.

Out of reach here: the shell drawn by a graphics card and its glass, the trackpad, the lid, unlocking.
