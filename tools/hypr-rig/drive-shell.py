#!/usr/bin/env python3
"""drive-shell.py OUT: our shell in our Hyprland. What each asks of the other has to arrive."""
import json
import os
import re
import subprocess
import time

from person import (HERE, Hands, ask, check, config_loads, ctl, finish, focused, frame, frames_now, holds, lua, near, shot,
                    space, start, still, wait, window)

SHELL = os.environ["RIG"] + "/newours/shell.qml"


def ipc(*args):
    return subprocess.run(["qs", "-p", SHELL, "ipc", "call", "--", *args], capture_output=True, text=True, timeout=10).stdout.strip()


def state(target="rice"):
    try:
        return json.loads(ipc(target, "state"))
    except ValueError:
        return {}


def layers():
    return sorted({layer["namespace"] for m in ask("layers").values() for level in m["levels"].values() for layer in level})


wait(lambda: ipc("rice", "status") == "ready", 60)
check("the shell starts", lambda: ipc("rice", "status") == "ready", lambda: ipc("rice", "status"))
config_loads()
check("and is still there after the reload", lambda: ipc("rice", "status") == "ready")
time.sleep(2)
screen = ask("monitors")[0]
W, H = screen["width"] / screen["scale"], screen["height"] / screen["scale"]
hands = Hands(W, H)
BAR = screen["reserved"][1]
check("the menu bar keeps windows out", lambda: 20 < ask("monitors")[0]["reserved"][1] < 60, lambda: screen["reserved"])
print(f"      reserved {screen['reserved']}, layers {', '.join(layers())}")
check("nothing on an idle desktop counts as an open panel", lambda: holds("not MACOS_WINDOWS.has_popup()"), layers)
shot("desktop")

# --- every shortcut our config sends to the shell must be one the shell knows
sent = set()
for file in (HERE.parent.parent / "hypr").glob("*.lua"):
    text = file.read_text()
    for call in re.findall(r"dsp\.global\((.*)", text) + re.findall(r'^\s*\["[a-z-]+"\]\s*=(.*)', text, re.M):
        sent |= set(re.findall(r'"((?:quickintosh|quickshell):[a-z-]+)"', call))
known = {s["name"] for s in ask("globalshortcuts")}
print(f"      {len(known)} shortcuts of the shell, {len(sent)} used")
check("the shell knows every shortcut it is sent", lambda: not sent - known, lambda: (sorted(sent - known), sorted(known)))

# --- panels
IDLE = set(layers())
PANELS = ("controlCenter", "notifications", "spotlight", "launchpad", "clipboard", "emoji", "session", "ai")


def panels(where):
    for name in PANELS:
        ipc("rice", name)
        if not wait(lambda: set(layers()) - IDLE, 3):
            check(f"{name} opens {where}", lambda: False, layers)
            continue
        time.sleep(0.8)
        check(f"{name} counts as an open panel {where}", lambda: holds("MACOS_WINDOWS.has_popup()"), layers)
        shot(f"{name}-{where.split()[-1]}")
        hands.combo("esc")
        check(f"Escape closes {name} {where}", lambda: not set(layers()) - IDLE, layers)
        ipc("rice", "closePanels")
        wait(lambda: not set(layers()) - IDLE)
        time.sleep(0.3)


hands.combo("cmd+ctrl+space")
check("Cmd+Ctrl+Space opens the emoji picker", lambda: "quickintosh-emoji-picker" in layers(), layers)
ipc("rice", "closePanels")
time.sleep(1)
panels("on an empty desktop")
over = start("rig.Over", 700, 500)
panels("over a window")
check("the window has the keyboard back", lambda: focused() == "rig.Over", focused)

# --- windows of the shell itself. Its glass takes pictures of the windows behind it all the time.
def titled(title):
    return next((c for c in ask("clients") if c["title"] == title), None)


ipc("rice", "about")
check("About is a window", lambda: titled("About Quickintosh"), frames_now)
time.sleep(0.8)
shot("about")
for turn in range(4):
    more = [start(f"rig.Behind{k}", 500, 400) for k in range(3)]
    for p in more:
        p.kill()
    check(f"windows close behind the glass, the shell stays ({turn + 1})", lambda: len(ask("clients")) == 2 and ipc("rice", "status") == "ready",
          frames_now)
lua(f"hl.dispatch(hl.dsp.focus({{ window = 'address:{titled('About Quickintosh')['address']}' }}))")
hands.combo("cmd+q")
check("Cmd+Q closes it", lambda: not titled("About Quickintosh"), frames_now)
time.sleep(0.5)
check("and not the shell", lambda: ipc("rice", "status") == "ready", lambda: ipc("rice", "status"))
over.kill()
check("the desktop is empty", lambda: not ask("clients"), frames_now)

# --- windows
one = start("rig.One")
home = still("rig.One")
address = window("rig.One")["address"]
check("the Dock shows the app", lambda: any(a["id"].lower() == "rig.one" for a in state("dock").get("applications", [])), lambda: state("dock"))
shot("window")
ipc("windowManager", "minimize", address)
check("the shell minimizes a window", lambda: space("rig.One") == "special:minimized", lambda: (space("rig.One"), state("windowManager")))
check("and is done with it", lambda: state("windowManager").get("busy") is False, lambda: state("windowManager"))
check("it runs our window policy", lambda: state("windowManager").get("mode") == "macos", lambda: state("windowManager"))
ipc("dock", "activateApp", "rig.one")
check("a click in the Dock brings it back", lambda: space("rig.One") == "1" and near(frame("rig.One"), home),
      lambda: (space("rig.One"), frame("rig.One"), home))
check("with the keyboard", lambda: focused() == "rig.One", focused)

two = start("rig.Two", 420, 300)
hands.hold("cmd")
hands.combo("tab")
time.sleep(0.8)
shot("switcher")
hands.hold("cmd", False)
check("Cmd+Tab, held, goes to the other app", lambda: focused() == "rig.One", focused)
time.sleep(0.5)
hands.combo("ctrl+super+left")
check("a snapped window leaves the menu bar free", lambda: near(frame("rig.One")[:2], (10, BAR + 10)), lambda: frame("rig.One"))
two.kill()
check("one window is left", lambda: len(ask("clients")) == 1)
sel = f"window = 'address:{address}'"
lua(f"hl.dispatch(hl.dsp.window.resize({{ x = 500, y = 360, exact = true, {sel} }}))")
lua(f"hl.dispatch(hl.dsp.window.move({{ x = 300, y = 300, exact = true, {sel} }}))")
still("rig.One")
hands.drag(500, 400, W - 2, H / 2, 0.6)
check("a window dropped at the edge snaps", lambda: near(frame("rig.One"), ((W + 10) / 2, BAR + 10, W / 2 - 15), 6), lambda: frame("rig.One"))
shot("snapped")

hands.click(200, H / 2)
check("a click on the wallpaper shows the desktop", lambda: str(space("rig.One")).startswith("special:"), lambda: (space("rig.One"), layers()))
hands.click(200, H / 2)
check("another brings the windows back", lambda: space("rig.One") == "1", lambda: space("rig.One"))

# --- displays
ctl("output", "create", "headless", "RIG-2")
check("a second display gets a menu bar", lambda: len(ask("monitors")) == 2 and all(m["reserved"][1] == BAR for m in ask("monitors")),
      lambda: [m["reserved"] for m in ask("monitors")])
time.sleep(1)
check("still no open panel", lambda: holds("not MACOS_WINDOWS.has_popup()"), layers)
ctl("output", "remove", "RIG-2")
time.sleep(1)
check("the shell survives the unplug", lambda: ipc("rice", "status") == "ready")
check("nothing is left open", lambda: holds("not MACOS_WINDOWS.has_popup()"), layers)

# --- the lock screen, last: nobody can unlock it here
ipc("lock", "lock")
check("it locks", lambda: ipc("lock", "isLocked") == "true", lambda: ipc("lock", "isLocked"))
time.sleep(1)
hands.combo("cmd+q")
time.sleep(0.5)
check("shortcuts do not reach the windows behind it", lambda: window("rig.One"))
shot("locked")
hands.close()
finish("shell")
