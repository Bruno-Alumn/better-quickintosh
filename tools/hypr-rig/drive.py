#!/usr/bin/env python3
"""drive.py OUT: use the Hyprland of this session the way a person does, and check what comes of it."""
import importlib.util
import json
import os
import pathlib
import signal
import subprocess
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
OUT = pathlib.Path(sys.argv[1])
BAR = 30
failed = []


def ctl(*args):
    return subprocess.run(["hyprctl", *args], capture_output=True, text=True, timeout=10).stdout.strip()


def ask(what):
    return json.loads(ctl("-j", what) or "null")


def lua(code):
    """Run it inside the config's own Lua state."""
    out = ctl("eval", code)
    if out != "ok":
        failed.append(f"{code}: {out}")
        print(f"FAIL  {code}: {out}")


def holds(expression):
    return ctl("eval", f"assert({expression})") == "ok"


def window(name):
    return next((c for c in ask("clients") if c["class"] == name), None)


def frame(name):
    w = window(name)
    return (*w["at"], *w["size"]) if w else None


def wait(test, seconds=4.0):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if test():
            return True
        time.sleep(0.05)
    return bool(test())


def check(what, test, found=lambda: ""):
    if wait(test):
        print(f"ok    {what}")
    else:
        failed.append(what)
        print(f"FAIL  {what}: {found()}")


def near(a, b, by=3):
    return a is not None and b is not None and all(abs(x - y) <= by for x, y in zip(a, b))


def still(name):
    """The frame of a window once it has stopped changing."""
    last = None
    for _ in range(40):
        now = frame(name)
        if now == last:
            return now
        last = now
        time.sleep(0.15)
    return last


def shot(name):
    subprocess.run(["grim", str(OUT / f"{name}.png")], timeout=10, capture_output=True)


def start(name, width=500, height=360):
    p = subprocess.Popen([sys.executable, str(HERE / "window.py"), name, str(width), str(height)],
                         stdout=subprocess.DEVNULL, stderr=(OUT / f"{name}.err").open("w"))
    check(f"{name} opens", lambda: window(name))
    still(name)
    return p


def focused():
    return (ask("activewindow") or {}).get("class")


def space(name):
    w = window(name)
    return w and w["workspace"]["name"]


# --- the config itself. Right after a reload: any eval or dispatch empties the list of errors.
ctl("reload")
time.sleep(1)
errors = ctl("configerrors")
check("the config loads without an error", lambda: errors in ("", "no errors"), lambda: errors)
check("the plugin is loaded", lambda: "macos-topbar-ceiling" in ctl("plugin", "list"), lambda: ctl("plugin", "list"))
print(f"      {len(ask('binds'))} bindings, {ctl('version').splitlines()[0]}")

bar = subprocess.Popen([sys.executable, str(HERE / "bar.py"), str(BAR)], stdout=subprocess.DEVNULL,
                       stderr=(OUT / "bar.err").open("w"))
check("the menu bar has its place", lambda: ask("monitors")[0]["reserved"][1] == BAR, lambda: ask("monitors")[0]["reserved"])
screen = ask("monitors")[0]
W, H = screen["width"] / screen["scale"], screen["height"] / screen["scale"]

os.environ["BQ_W"], os.environ["BQ_H"] = str(W), str(H)
spec = importlib.util.spec_from_file_location("bq_input", HERE.parent / "bq-input.py")
bq = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bq)
dev = bq.Dev()
check("the keyboard and mouse are there", lambda: any("bq-input" in k["name"] for k in ask("devices")["keyboards"]),
      lambda: ctl("devices"))


def frames_now():
    return {c["class"]: (*c["at"], *c["size"]) for c in ask("clients")}


def drag(x, y, x2, y2, hold=0.0):
    """Move the window under the pointer with Cmd+drag."""
    dev.move(x, y)
    dev.key(bq.KEYS["cmd"], True)
    dev.button("left", True)
    for i in range(1, 21):
        dev.move(x + (x2 - x) * i / 20, y + (y2 - y) * i / 20)
    time.sleep(hold)
    during = frames_now()
    dev.button("left", False)
    dev.key(bq.KEYS["cmd"], False)
    return during


# --- windows
one = start("rig.One")
check("a new window floats", lambda: window("rig.One")["floating"])
home = frame("rig.One")
check("in the middle of the screen", lambda: near((home[0] + home[2] / 2,), (W / 2,)), lambda: home)
two = start("rig.Two", 420, 300)
check("a new window has the keyboard", lambda: focused() == "rig.Two", focused)

one.send_signal(signal.SIGUSR1)
check("an app can minimize its window", lambda: space("rig.One") == "special:minimized", lambda: space("rig.One"))
lua(f"hl._quickintoshWM.restore('{window('rig.One')['address']}')")
check("the Dock brings it back", lambda: space("rig.One") == "1" and near(frame("rig.One"), home), lambda: (space("rig.One"), frame("rig.One")))
check("and gives it the keyboard", lambda: focused() == "rig.One", focused)

dev.combo("cmd+m")
check("Cmd+M minimizes", lambda: space("rig.One") == "special:minimized", lambda: space("rig.One"))
check("and the window left gets the keyboard", lambda: focused() == "rig.Two", focused)
lua(f"hl._quickintoshWM.activate('{window('rig.One')['address']}')")
check("activate brings it back", lambda: focused() == "rig.One" and space("rig.One") == "1", focused)
dev.combo("cmd+tab")
check("Cmd+Tab goes to the other app", lambda: focused() == "rig.Two", focused)
dev.combo("cmd+tab")
check("and back", lambda: focused() == "rig.One", focused)
dev.combo("cmd+h")
check("Cmd+H hides", lambda: str(space("rig.One")).startswith("special:"), lambda: space("rig.One"))
lua(f"hl._quickintoshMacState.unhide('{window('rig.One')['address']}')")
check("a click in the Dock shows it again", lambda: space("rig.One") == "1", lambda: space("rig.One"))

# --- snapping: 10 px around and between
before = still("rig.One")
fill = (10, BAR + 10, W - 20, H - BAR - 20)
half = (W - 30) // 2
dev.combo("ctrl+super+left")
check("Ctrl+Option+Left fills the left half", lambda: near(frame("rig.One"), (10, BAR + 10, half, fill[3])), lambda: frame("rig.One"))
dev.combo("ctrl+super+right")
check("and the right one", lambda: near(frame("rig.One"), (20 + half, BAR + 10, half, fill[3])), lambda: frame("rig.One"))
dev.combo("ctrl+super+return")
check("Return fills the screen", lambda: near(frame("rig.One"), fill), lambda: frame("rig.One"))
shot("fill")

two.kill()
check("a closed window is gone", lambda: window("rig.Two") is None)
address = window("rig.One")["address"]
lua(f"hl.dispatch(hl.dsp.window.resize({{ x = 500, y = 360, exact = true, window = 'address:{address}' }}))")
lua(f"hl.dispatch(hl.dsp.window.move({{ x = 200, y = 200, exact = true, window = 'address:{address}' }}))")
check("a window goes where it is told", lambda: near(frame("rig.One"), (200, 200, 500, 360)), lambda: frame("rig.One"))
lua(f"hl.dispatch(hl.dsp.window.move({{ x = 200, y = 2, exact = true, window = 'address:{address}' }}))")
check("but not under the menu bar", lambda: near(frame("rig.One"), (200, BAR, 500, 360), 1), lambda: frame("rig.One"))

lua(f"hl.dispatch(hl.dsp.window.move({{ x = 200, y = 200, exact = true, window = 'address:{address}' }}))")
still("rig.One")
during = drag(400, 300, 420, 60)["rig.One"]
check("a dragged window stops at the menu bar while it is held", lambda: BAR <= during[1] <= BAR + 1, lambda: during)
check("and moved with the pointer", lambda: near(during[:1], (220,), 12), lambda: during)
still("rig.One")
lua(f"hl.dispatch(hl.dsp.window.move({{ x = 200, y = 200, exact = true, window = 'address:{address}' }}))")
still("rig.One")
drag(400, 300, 2, H / 2, 0.6)
check("dropped at the left edge it fills that half", lambda: near(frame("rig.One"), (10, BAR + 10, half, fill[3])), lambda: frame("rig.One"))
shot("edge")

# --- overviews
two = start("rig.Two", 420, 300)
frames = {n: still(n) for n in ("rig.One", "rig.Two")}
lua("MACOS_EXPOSE.toggle()")
check("Expose shows every window", lambda: holds("MACOS_EXPOSE.is_active()") and frame("rig.One") != frames["rig.One"])
shot("expose")
lua("MACOS_EXPOSE.exit(nil)")
check("and puts them back", lambda: all(near(frame(n), f) for n, f in frames.items()), frames_now)

lua("MACOS_REVEAL.toggle()")
check("Show Desktop puts them aside", lambda: all(str(space(n)).startswith("special:") for n in frames), frames_now)
lua("MACOS_REVEAL.toggle()")
check("and brings them back", lambda: all(space(n) == "1" and near(frame(n), f) for n, f in frames.items()), frames_now)

lua(f"hl._quickintoshWM.zoom('{window('rig.Two')['address']}', false)")
check("the green button makes it large", lambda: frame("rig.Two")[2] > W * 0.9 and frame("rig.Two")[1] >= BAR, lambda: frame("rig.Two"))
still("rig.Two")
lua(f"hl._quickintoshWM.zoom('{window('rig.Two')['address']}', false)")
check("and small again", lambda: near(frame("rig.Two"), frames["rig.Two"]), lambda: frame("rig.Two"))

for turn in range(3):
    more = [start(f"rig.More{k}", 300 + 40 * k, 240) for k in range(4)]
    for p in more:
        p.kill()
    check(f"windows come and go ({turn + 1})", lambda: len(ask("clients")) == 2, frames_now)

# --- displays
ctl("output", "create", "headless", "RIG-2")
check("a second display", lambda: len(ask("monitors")) == 2)
time.sleep(0.6)
second = next(m for m in ask("monitors") if m["name"] == "RIG-2")
there = second["activeWorkspace"]["name"]
address = window("rig.Two")["address"]
lua(f"hl.dispatch(hl.dsp.window.move({{ workspace = '{there}', follow = false, window = 'address:{address}' }}))")
x, y = second["x"] + 900, second["y"] + 600
lua(f"hl.dispatch(hl.dsp.window.resize({{ x = 900, y = 440, exact = true, window = 'address:{address}' }}))")
lua(f"hl.dispatch(hl.dsp.window.move({{ x = {x}, y = {y}, exact = true, window = 'address:{address}' }}))")
check("a window on it", lambda: near(frame("rig.Two"), (x, y, 900, 440)), lambda: (frame("rig.Two"), second))
ctl("output", "remove", "RIG-2")


def inside():
    f = frame("rig.Two")
    return f and len(ask("monitors")) == 1 and f[0] >= 0 and f[1] >= BAR and f[0] + f[2] <= W + 1 and f[1] + f[3] <= H + 1


check("unplugged, its window is on the first one, whole", inside, lambda: (frame("rig.Two"), W, H))
ctl("output", "create", "headless", "RIG-2")
check("plugged in again, the window is where it was", lambda: near(frame("rig.Two"), (x, y, 900, 440)), lambda: frame("rig.Two"))
shot("displays")

ctl("reload")
time.sleep(1)
errors = ctl("configerrors")
check("a second reload is clean too", lambda: errors in ("", "no errors"), lambda: errors)
check("and keeps the plugin", lambda: "macos-topbar-ceiling" in ctl("plugin", "list"))
lua(f"hl.dispatch(hl.dsp.focus({{ window = 'address:{window('rig.Two')['address']}' }}))")
check("the window to quit has the keyboard", lambda: focused() == "rig.Two", focused)
dev.combo("cmd+q")
check("Cmd+Q quits the app", lambda: window("rig.Two") is None, lambda: frame("rig.Two"))
check("and leaves the other", lambda: window("rig.One"))
dev.close()
for p in (one, two, bar):
    p.kill()
print(f"hyprland: {len(failed)} problems")
sys.exit(1 if failed else 0)
