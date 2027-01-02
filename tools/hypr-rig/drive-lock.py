#!/usr/bin/env python3
"""drive-lock.py OUT: walk away from the laptop and come back. It must lock, stay locked whatever dies, and open again
with the password only."""
import json
import os
import signal
import subprocess
import time
from pathlib import Path

from person import OUT, Hands, ask, check, config_loads, finish, focused, shot, start, wait, window

HOME = os.environ["HOME"]
RUNTIME = os.environ["XDG_RUNTIME_DIR"]
SHELL = os.environ["RIG"] + "/newours/shell.qml"
LOCK = HOME + "/.config/quickintosh/hypr/lock-screen.sh"
PASSWORD = os.environ["RIG_PASSWORD"]
SUPPLY = OUT / "supply"


def ipc(*args):
    return subprocess.run(["qs", "-p", SHELL, "ipc", "call", "--", *args], capture_output=True, text=True, timeout=10).stdout.strip()


def locked():
    """What our daemons go by: Hyprland's own word."""
    return subprocess.run([HOME + "/.local/bin/quickintosh-helperd", "--session-locked"], capture_output=True).returncode == 0


def told():
    """What the shell goes by: hyprlock is another program."""
    return json.loads(ipc("rice", "state"))["locked"]


def lit():
    return all(m["dpmsStatus"] for m in ask("monitors"))


def hyprlocks():
    return subprocess.run(["pgrep", "-x", "hyprlock"], capture_output=True, text=True).stdout.split()


def from_the_copy():
    """hyprlock runs, with the configuration that lock-screen.sh made."""
    try:
        return any(b"quickintosh-hyprlock.conf" in Path(f"/proc/{pid}/cmdline").read_bytes() for pid in hyprlocks())
    except OSError:  # it ended meanwhile
        return False


def drawn():
    """The clock of hyprlock can be seen. Drawn by the processor that takes seconds, and keys typed before are lost."""
    try:
        head, _, pixels = subprocess.run(["grim", "-t", "ppm", "-"], capture_output=True, timeout=10).stdout.partition(b"\n255\n")
        width, height = map(int, head.split()[1:3])
        # Only where the clock stands: the desktop has nothing bright there, but a menu bar above and icons beside it.
        rows = range(height * 10 // 100, height * 30 // 100)
        return max(max(pixels[(y * width + width * 38 // 100) * 3:(y * width + width * 62 // 100) * 3]) for y in rows) > 150
    except (ValueError, IndexError, subprocess.TimeoutExpired):
        return False


def backlight():
    return (OUT / "backlight").read_text().strip()


def slept():
    return "suspend" in (OUT / "systemctl").read_text() if (OUT / "systemctl").exists() else False


def mains(online):
    for name, kind in (("ADP1", "Mains"), ("BAT0", "Battery")):
        (SUPPLY / name).mkdir(parents=True, exist_ok=True)
        (SUPPLY / name / "type").write_text(kind + "\n")
    (SUPPLY / "ADP1/online").write_text(f"{int(online)}\n")
    (SUPPLY / "BAT0/capacity").write_text("80\n")
    (SUPPLY / "BAT0/status").write_text("Discharging\n")


def password(text):
    for letter in text:
        hands.combo(letter)
    hands.combo("return")


def opens(what):
    wait(drawn, 15)
    time.sleep(0.6)
    password(PASSWORD)
    check(what, lambda: not locked() and not hyprlocks(), lambda: (locked(), hyprlocks()), 10)


mains(False)
check("the shell starts", lambda: wait(lambda: ipc("rice", "status") == "ready", 60))
config_loads()
screen = ask("monitors")[0]
hands = Hands(screen["width"] / screen["scale"], screen["height"] / screen["scale"])
start("rig.One")
check("it is not locked", lambda: not locked())

# --- the shortcut, and passwords
ipc("rice", "controlCenter")
check("Control Center is open", lambda: json.loads(ipc("rice", "state"))["controlCenter"])
hands.combo("ctrl+cmd+q")
check("Ctrl+Cmd+Q locks", locked, hyprlocks)
check("the shell knows", told)
check("and closes what was open", lambda: not json.loads(ipc("rice", "state"))["controlCenter"])
check("with hyprlock", hyprlocks)
check("it shows the time", drawn, seconds=15)
shot("locked")
password("wrong")
time.sleep(3)
check("a wrong password does not open it", locked)
shot("wrong")
opens("the right one does")
check("the shell knows that too", lambda: not told())
check("the window has the keyboard back", lambda: focused() == "rig.One", focused)

# --- the clock of the menu bar has 12 hours, and the shell speaks Spanish
settings = Path(HOME) / ".config/quickintosh/shell-config.json"
before = settings.read_text() if settings.exists() else "{}"
twelve = json.loads(before)
twelve.setdefault("topbar", {})["clockFormat"] = "ddd d MMM h:mm AP"
twelve.setdefault("general", {})["language"] = "es"
settings.write_text(json.dumps(twelve))
time.sleep(1)
hands.combo("ctrl+cmd+q")
check("it locks with a 12-hour clock", locked, hyprlocks)
check("from the copy of the configuration", from_the_copy, hyprlocks)
check("and shows the time", drawn, seconds=15)
shot("locked-12-hours")
opens("the password opens that one too")
settings.write_text(before)

# --- many ask at once: the lid, the idle time and the shortcut
several = [subprocess.Popen([LOCK]) for _ in range(4)]
check("four at once lock it", locked)
time.sleep(1)
check("once", lambda: len(hyprlocks()) == 1, hyprlocks)
# --- a lock screen that dies
first = hyprlocks()
os.kill(int(first[0]), signal.SIGKILL)
check("killed, it comes back", lambda: hyprlocks() and hyprlocks() != first, hyprlocks)
check("and it was locked all the time", locked)
time.sleep(1)
shot("back")
opens("it still opens with the password")
for p in several:
    p.wait(10)

# --- hyprlock broken: the shell's own lock has to do
broken = subprocess.Popen([LOCK], env={**os.environ, "QI_HYPRLOCK": "/usr/bin/false"})
check("without a working hyprlock the shell locks", lambda: wait(lambda: ipc("lock", "isLocked") == "true" and locked(), 8), lambda: ipc("lock", "isLocked"))
time.sleep(1.5)
shot("shell-lock")
hands.combo("cmd+q")
check("the window behind it is safe", lambda: window("rig.One"))
password("wrong")
time.sleep(3)
check("a wrong password does not open that one either", locked)
time.sleep(1)
password(PASSWORD)
check("the right one does it there too", lambda: wait(lambda: not locked(), 8), lambda: ipc("lock", "isLocked"))
broken.wait(20)

# --- left alone, on battery
idled = subprocess.Popen([HOME + "/.local/bin/quickintosh-idled"], stdout=(OUT / "idled.log").open("w"), stderr=subprocess.STDOUT,
                         env={**os.environ, "QI_IDLE_TIMEOUTS": "dim=2,lock=5,sleep=11", "QI_POWER_SUPPLY_DIR": str(SUPPLY)})
hands.move(300, 300)
check("left alone, it dims", lambda: backlight() == "20%", backlight)
check("not locked yet", lambda: not locked())
hands.move(320, 300)
check("a touch brings the light back", lambda: backlight() == "70%", backlight)
check("then it locks", lambda: wait(locked, 9))
check("and turns the screen off", lambda: not lit())
check("and goes to sleep", lambda: wait(slept, 9), lambda: (OUT / "systemctl").read_text())
hands.move(340, 300)
check("a touch turns the screen on", lit)
check("as bright as before", lambda: backlight() == "70%", backlight)
check("and it is locked", locked)
opens("until the password")

# --- the file of a lock that was killed is left behind
flag = Path(RUNTIME, "quickintosh-lock-active")
flag.touch()
check("the shell takes it for a lock", told)
# --- held back
mains(True)
hands.move(360, 300)
time.sleep(8)
check("on mains power it stays open", lambda: not locked() and backlight() == "70%", backlight)
mains(False)
caffeine = os.path.join(RUNTIME, "quickintosh-caffeine")
open(caffeine, "w").close()
hands.move(380, 300)
time.sleep(8)
check("with Caffeine too", lambda: not locked() and backlight() == "70%", backlight)
os.remove(caffeine)
check("and then asks Hyprland", lambda: not told(), seconds=25)
flag.unlink(missing_ok=True)
idled.terminate()
check("the idle service ends when told", lambda: idled.poll() is not None)
print((OUT / "idled.log").read_text())
hands.close()
finish("lock")
