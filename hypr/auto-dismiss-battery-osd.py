#!/usr/bin/env python3
"""Auto-dismiss Quickintosh's BatteryOSD (quickshell:batteryosd) after a few seconds.

Upstream BatteryOSD.qml opens the pill on AC plug/unplug and battery thresholds
without a hide timer; it only dismisses when clicked. This daemon watches
Hyprland's event socket and dismisses the pill cleanly after DISMISS_SECONDS.
"""
import fcntl
import json
import os
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

DISMISS_SECONDS = 3.5
WLRCTL = str(Path.home() / ".nix-profile/bin/wlrctl")
HYPRCTL = str(Path.home() / ".local/share/quickintosh/bin/hyprctl")


def find_battery_osd():
    try:
        out = subprocess.check_output([HYPRCTL, "layers", "-j"], text=True, timeout=3)
        data = json.loads(out)
    except Exception:
        return None
    for monitor in data.values():
        levels = monitor.get("levels", {})
        for entries in levels.values():
            for layer in entries:
                if layer.get("namespace") == "quickshell:batteryosd":
                    return layer
    return None


def dismiss_battery_osd():
    layer = find_battery_osd()
    if not layer:
        return
    try:
        pos = subprocess.check_output([HYPRCTL, "cursorpos"], text=True, timeout=2).strip()
        ox, oy = [int(v.strip()) for v in pos.split(",")]
    except Exception:
        return
    tx = int(layer["x"] + layer["w"] * 0.5)
    ty = int(layer["y"] + layer["h"] * 0.62)
    subprocess.run(
        [HYPRCTL, "eval", f"hl.dispatch(hl.dsp.cursor.move({{x={tx}, y={ty}}}))"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=2,
    )
    time.sleep(0.04)
    subprocess.run(
        [WLRCTL, "pointer", "click", "left"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=2,
    )
    time.sleep(0.04)
    subprocess.run(
        [HYPRCTL, "eval", f"hl.dispatch(hl.dsp.cursor.move({{x={ox}, y={oy}}}))"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=2,
    )


def main():
    runtime = os.environ.get("XDG_RUNTIME_DIR", "")
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    if not runtime or not sig:
        return 1

    lock_path = Path(runtime) / f"quickintosh-batteryosd-dismiss-{sig}.lock"
    lock_file = lock_path.open("w")
    try:
        fcntl.flock(lock_file, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return 0

    sock_path = Path(runtime) / "hypr" / sig / ".socket2.sock"
    timer_lock = threading.Lock()
    pending_timer = None

    def schedule_dismiss():
        nonlocal pending_timer
        with timer_lock:
            if pending_timer is not None:
                pending_timer.cancel()
            pending_timer = threading.Timer(DISMISS_SECONDS, dismiss_battery_osd)
            pending_timer.daemon = True
            pending_timer.start()

    def cancel_dismiss():
        nonlocal pending_timer
        with timer_lock:
            if pending_timer is not None:
                pending_timer.cancel()
                pending_timer = None

    if find_battery_osd():
        schedule_dismiss()

    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.connect(str(sock_path))
        buf = ""
        while True:
            chunk = s.recv(4096)
            if not chunk:
                break
            buf += chunk.decode("utf-8", "replace")
            while "\n" in buf:
                line, buf = buf.split("\n", 1)
                if line == "openlayer>>quickshell:batteryosd":
                    schedule_dismiss()
                elif line == "closelayer>>quickshell:batteryosd":
                    cancel_dismiss()
    return 0


if __name__ == "__main__":
    sys.exit(main())
