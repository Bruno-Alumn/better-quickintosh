#!/usr/bin/env python3
"""Auto-scheduled macOS Night Shift (warm 4300K from 20:30 to 07:00, neutral daylight otherwise).

Single-instance, ~0% CPU (checks every 5 minutes), and respects manual overrides
until the next sunset/sunrise transition.
"""
import datetime
import fcntl
import os
import shutil
import subprocess
import time

LOCK_PATH = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "mac-auto-nightshift.lock")
HYPRSUNSET = shutil.which("hyprsunset") or "hyprsunset"  # from the Quickintosh bundle on PATH
NIGHT_TEMP = "4300"


def is_night(now: datetime.datetime) -> bool:
    mins = now.hour * 60 + now.minute
    return mins >= (20 * 60 + 30) or mins < (7 * 60)


def apply_mode(night: bool) -> None:
    if night:
        # Only launch if hyprsunset isn't already active
        r = subprocess.run(["pgrep", "-x", "hyprsunset"], stdout=subprocess.DEVNULL)
        if r.returncode != 0 and shutil.which(HYPRSUNSET):
            subprocess.Popen(
                [HYPRSUNSET, "-t", NIGHT_TEMP],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
    else:
        subprocess.run(["pkill", "-x", "hyprsunset"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def main() -> None:
    lock_file = open(LOCK_PATH, "w")
    try:
        fcntl.flock(lock_file, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return

    last_night = None
    while True:
        night = is_night(datetime.datetime.now())
        if night != last_night:
            apply_mode(night)
            last_night = night
        time.sleep(300)


if __name__ == "__main__":
    main()
