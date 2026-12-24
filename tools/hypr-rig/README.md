# Running the window handling without the laptop

Starts a real Hyprland with `hypr/` and the plugin on a virtual graphics card, and uses it with a
virtual keyboard and mouse: windows open, are minimized, hidden, snapped, dragged and zoomed, a display is
plugged in and pulled out, the config is reloaded. The `hyprland` job on GitHub does this for every
push, with the Arch packages of one day (`ARCH_DATE` in the workflow), and once a week with today's:
that one fails when Arch has a newer Hyprland than the plugin is made for.

It has found what no other check could: the plugin gave back a reference too many, and Hyprland crashed
when a window opened.

    sudo modprobe -a vkms vgem uinput
    docker run --rm --privileged --net=host -v /dev:/dev -v /run/udev:/run/udev:ro -v "$PWD:/repo" \
        -e ARCH_DATE=2026/12/23 archlinux:latest bash /repo/tools/hypr-rig/arch.sh

Needs an x86_64 Linux: Hyprland cannot hook functions on others. **Not on a computer in use**: the
virtual keyboard and mouse type into that session as well.

- `run.sh` builds and starts everything, `drive.py` does the checks, `window.py` and `bar.py` are the
  windows and the menu bar. Logs, pictures and Hyprland's crash report are in `$OUT`.
- `RIG_NO_PLUGIN=1` runs it without the plugin: does Hyprland itself do that?

Out of reach here: the shell (see `tools/shell-rig/`), glass, the trackpad, the lid, and real graphics.
