# Running the shell without the laptop

Starts the whole shell in a headless compositor, with `overlay/` over the Quickintosh it is made
for, next to upstream's own shell, and compares the two. The `shell` job on GitHub does this for every
push; the same job runs once a week against the newest Quickintosh, to say early when the overlay
needs a port.

    tools/shell-rig/fetch-upstream.sh ~/upstream        # sources of the commit in upstream-commit
    RIG=/work tools/shell-rig/run.sh ~/upstream         # about a minute

It fails when the shell does not start, dies or crashes, when a panel or an IPC call does not answer as
it should, when our files bring errors that upstream alone does not have, when IPC is missing that
upstream has or this repository calls, and when a layer that is always there is not in
`BASELINE_LAYERS`. Logs and pictures of every panel are in `$RIG/out/TREE-DRIVE`.

Needs Arch Linux (arm64 or x86_64, not emulated: Qt's garbage collector crashes under QEMU) with the
packages listed in `packages`, plus sway, wtype and libcap. Sway's file capability has to go in a container
(`setcap -r /usr/bin/sway`).

It also looks for settings that nothing reads (`settings.py`) and for JavaScript that Qt does not have.

It also runs the assistant against a made-up AI service (`tools/shell-rig/assistant/test_assistant.py`), which needs no display:
`QS=/path/to/quickshell python3 tools/shell-rig/assistant/test_assistant.py /work/newours`.

`keys/tst_keys.qml` goes through controls with Tab and the keys, with Qt's own `qmltestrunner`.

Out of reach here: Hyprland and its glass, unlocking, sound, real icons, and all hardware.

- `build.sh` makes both trees; `base.py` builds upstream's shell without Nix. `one.sh TREE DRIVE` runs one shell through one of the
  `drive-*.sh`; `compare.py` and `layers.py` judge the logs.
- To port the overlay to a newer Quickintosh: put its commit into `upstream-commit`, and work until
  `run.sh` passes. The one of 0.6.2 and before was made for `08550599` (2026-12-15).
