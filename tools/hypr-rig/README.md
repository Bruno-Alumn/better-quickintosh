# Running the desktop without the laptop

Starts a real Hyprland with `hypr/` and the plugin on a virtual graphics card, and uses it with a
virtual keyboard and mouse: windows open, are minimized, hidden, snapped, dragged and zoomed, a display is
plugged in and pulled out, the config is reloaded. There are three rounds: `windows` with a stand-in for
the menu bar, with Wayland and X11 apps; `shell` with our whole shell: its panels, shortcuts, Dock, Cmd+Tab,
Mission Control, Settings and full screen; `lock` with our idle daemon and hyprlock: locking, a wrong and a right
password, a lock that crashes or does not start, and dimming, locking and sleeping when nobody is there. The
`hyprland` job on GitHub does them all for every push, with the Arch packages of one day (`ARCH_DATE` in the workflow), and once a week with today's:
that one fails when Arch has a newer Hyprland than the plugin is made for.

It has found what no other check could: the plugin gave back a reference too many, and Hyprland crashed
when a window opened; Hyprland disconnected the shell when a window closed behind its glass.

    tools/shell-rig/fetch-upstream.sh upstream-src      # not for `windows`
    sudo modprobe -a vkms vgem uinput
    docker run --rm --privileged --net=host -v /dev:/dev -v /run/udev:/run/udev:ro -v "$PWD:/repo" \
        -e ARCH_DATE=2026/12/23 archlinux:latest bash /repo/tools/hypr-rig/arch.sh windows   # or: shell, lock

Needs an x86_64 Linux: Hyprland cannot hook functions on others. **Not on a computer in use**: the
virtual keyboard and mouse type into that session as well.

- `run.sh` builds and starts everything, `drive-*.py` do the checks with the
  hands and eyes of `person.py`, `window.py` and `bar.py` are the windows and the stand-in, `player.py` is an app
  that plays music, `capture.py` asks for a picture of a window that is gone. Logs, pictures and Hyprland's crash report are in `$OUT`.
- `machine.py` stands in for the laptop in the `shell` round, on a system bus of its own: Wi-Fi with four networks
  (`nm_mock.py`, which knows the password; as root, because `nmcli` gives a password to nobody else),
  Bluetooth headphones and a mouse, a battery at 62 % (python-dbusmock), and the real PipeWire with outputs that lead nowhere.
- The session belongs to an ordinary user, `rig`: the lock of the shell refuses to work for root. OpenGL is
  drawn by the processor (llvmpipe), slowly but with glass and all other effects.
- For `lock`, the backlight and `systemctl` are stand-ins that write down what they were asked.
- `glass.sh` builds HyprGlass for Arch's Hyprland, which lacks one change of Quickintosh's own: the glass is not cut
  off while workspaces slide. The pictures `PANEL-window-LOOK.png` show each panel as `glass`, `dark` and `light`.
- `RIG_NO_PLUGIN=1` runs it without the plugin: does Hyprland itself do that?

- `WAYLAND_DEBUG=client` in front of `qs` in `run.sh` puts everything the shell and Hyprland say to each other
  into `shell.log`: who gets which key, and what a "fatal error" was about.

Out of reach here: the real graphics cards and their speed, the trackpad, the lid, the fingerprint reader, real sleep.
