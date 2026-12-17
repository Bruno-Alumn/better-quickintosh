#!/usr/bin/env python3
"""Lock the session with hyprlock before suspend (lid close / sleep) via logind."""
import fcntl
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

import gi

gi.require_version("Gio", "2.0")
gi.require_version("GLib", "2.0")
from gi.repository import Gio, GLib

LOCK_SCRIPT = str(Path.home() / ".config/quickintosh/hypr/lock-screen.sh")
HYPRCTL = str(Path.home() / ".local/share/quickintosh/bin/hyprctl")


class SuspendLocker:
    def __init__(self):
        self.loop = GLib.MainLoop()
        self.bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
        self.inhibitor_fd = None

    def acquire_inhibitor(self):
        if self.inhibitor_fd is not None:
            return
        try:
            res, fd_list = self.bus.call_with_unix_fd_list_sync(
                "org.freedesktop.login1",
                "/org/freedesktop/login1",
                "org.freedesktop.login1.Manager",
                "Inhibit",
                GLib.Variant(
                    "(ssss)",
                    ("sleep", "Quickintosh Lock", "Lock screen before suspend", "delay"),
                ),
                GLib.VariantType("(h)"),
                Gio.DBusCallFlags.NONE,
                5000,
                None,
                None,
            )
            fd_idx = res.unpack()[0]
            self.inhibitor_fd = fd_list.steal_fds()[fd_idx]
        except Exception:
            self.inhibitor_fd = None

    def release_inhibitor(self):
        if self.inhibitor_fd is not None:
            try:
                os.close(self.inhibitor_fd)
            except OSError:
                pass
            self.inhibitor_fd = None

    def on_prepare_for_sleep(self, _conn, _sender, _path, _iface, _sig, params):
        going_to_sleep = params.unpack()[0]
        if going_to_sleep:
            if subprocess.run(["pgrep", "-x", "hyprlock"], stdout=subprocess.DEVNULL).returncode != 0:
                subprocess.Popen(
                    [LOCK_SCRIPT],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                for _ in range(15):
                    time.sleep(0.08)
                    if subprocess.run(["pgrep", "-x", "hyprlock"], stdout=subprocess.DEVNULL).returncode == 0:
                        time.sleep(0.15)
                        break
            self.release_inhibitor()
        else:
            self.acquire_inhibitor()
            subprocess.run(
                [HYPRCTL, "eval", 'hl.dispatch(hl.dsp.dpms({ action = "enable" }))'],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )

    def shutdown(self, *_args):
        self.release_inhibitor()
        self.loop.quit()

    def run(self):
        self.acquire_inhibitor()
        self.bus.signal_subscribe(
            "org.freedesktop.login1",
            "org.freedesktop.login1.Manager",
            "PrepareForSleep",
            "/org/freedesktop/login1",
            None,
            Gio.DBusSignalFlags.NONE,
            self.on_prepare_for_sleep,
        )
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGINT, self.shutdown)
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, self.shutdown)
        self.loop.run()


def main():
    runtime = os.environ.get("XDG_RUNTIME_DIR", "")
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    if not runtime or not sig:
        return 1
    lock_path = Path(runtime) / f"quickintosh-suspend-lock-{sig}.lock"
    lock_file = lock_path.open("w")
    try:
        fcntl.flock(lock_file, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return 0
    SuspendLocker().run()
    return 0


if __name__ == "__main__":
    sys.exit(main())
