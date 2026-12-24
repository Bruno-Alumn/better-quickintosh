# Running the shell without the laptop

Notes and scripts for starting the whole shell in a container and comparing it with
upstream's own shell. Used for the port to a new Quickintosh.

- Container: Arch Linux (arm64 or x86_64, native, not emulated: Qt's garbage collector
  crashes under QEMU) with `quickshell sway grim wtype dbus qt6-5compat qt6-multimedia
  qt6-quick3d qt6-quicktimeline qt6-graphs`, and upstream's
  `modules/quickintosh/rendering/native` built and copied to
  `/usr/lib/qt6/qml/Quickintosh/Render`. Sway's file capability has to go
  (`setcap -r /usr/bin/sway`).
- `/work/new` is upstream's built shell, `/work/newours` the same with `overlay/` over it,
  `/work/home-skel` a home directory to start with.
- `one.sh TREE [DRIVE]` starts `/work/TREE` in its own compositor and runs a drive script:
  `drive-panels.sh` opens every panel, `drive-input.sh` types, notifies, unplugs a monitor
  (`TWO=1`) and locks. Screenshots are in `/work/out/run-TREE`, the log in `/work/out/TREE.log`.
- `cmplog.py DIR` lists the warnings our shell has and upstream's does not (`new.log`,
  `newours.log`); `ipccheck.py DIR` the IPC calls of this repository that the shell lacks.

The port: base of the old overlay is upstream `08550599` (2026-12-15), the new one is
`9c4cdfa` (2026-12-23). Still to do: the Hyprland side (`modules/hyprland-lua`: `occupied.lua`,
`macos-shortcuts.lua`, upstream's own `macos-windows.lua` with `hl._quickintoshWM`), and a
deploy that builds the live shell directory from the installed bundle.
