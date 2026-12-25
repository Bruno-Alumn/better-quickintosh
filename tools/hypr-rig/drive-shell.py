#!/usr/bin/env python3
"""drive-shell.py OUT: our shell in our Hyprland. What each asks of the other has to arrive."""
import json
import os
import re
import signal
import subprocess
import time

from person import (HERE, OUT, Hands, ask, check, config_loads, ctl, finish, focused, frame, frames_now, holds, lua, near, shot,
                    space, start, still, wait, window)

SHELL = os.environ["RIG"] + "/newours/shell.qml"


# What QML says when a name, a type or a property is wrong. Files and programs a rig does not have are not that.
BROKEN = re.compile(r"TypeError|ReferenceError|SyntaxError|RangeError|Unable to assign|Cannot assign|is not a type|is not defined|"
                    r"non-existent|Binding loop|Failed to load|unavailable", re.I)


def ipc(*args, of=SHELL):
    return subprocess.run(["qs", "-p", of, "ipc", "call", "--", *args], capture_output=True, text=True, timeout=10).stdout.strip()


def complaints(log):
    # The island of upstream has nowhere to be for a moment when a display goes.
    return sorted({re.sub(r"\x1b\[[0-9;]*m", "", line).strip()[:300] for line in log.splitlines()
                   if BROKEN.search(line) and not ("IslandDashboard.qml" in line and "of null" in line)})


def state(target="rice", of=SHELL):
    try:
        return json.loads(ipc(target, "state", of=of))
    except ValueError:
        return {}


def dock_apps():
    """The windows the Dock has, by application."""
    return {a["id"].lower(): a["windows"] for a in state("dock").get("applications", [])}


def dock_right():
    open_ = {}
    for c in ask("clients"):
        if c["class"].startswith("rig."):
            open_[c["class"].lower()] = open_.get(c["class"].lower(), 0) + 1
    return {k: n for k, n in dock_apps().items() if k.startswith("rig.")} == open_


def layers():
    return sorted({layer["namespace"] for m in ask("layers").values() for level in m["levels"].values() for layer in level})


wait(lambda: ipc("rice", "status") == "ready", 60)
check("the shell starts", lambda: ipc("rice", "status") == "ready", lambda: ipc("rice", "status"))
config_loads()
check("and is still there after the reload", lambda: ipc("rice", "status") == "ready")
time.sleep(2)
screen = ask("monitors")[0]
check("the glass plugin is loaded", lambda: "hyprglass" in ctl("plugins", "list"), lambda: ctl("plugins", "list"))
W, H = screen["width"] / screen["scale"], screen["height"] / screen["scale"]
hands = Hands(W, H)
BAR = screen["reserved"][1]
check("the menu bar keeps windows out", lambda: 20 < ask("monitors")[0]["reserved"][1] < 60, lambda: screen["reserved"])
print(f"      reserved {screen['reserved']}, layers {', '.join(layers())}")
check("nothing on an idle desktop counts as an open panel", lambda: holds("not MACOS_WINDOWS.has_popup()"), layers)


def wallpaper():
    """Something to see through the glass: hills under an evening sky, bright and dark, with straight edges."""
    from PIL import Image, ImageDraw
    w, h = 1920, 1080
    image = Image.new("RGB", (w, h))
    draw = ImageDraw.Draw(image)
    for y in range(h):
        k = y / h
        draw.line((0, y, w, y), fill=(int(40 + 215 * k), int(90 + 90 * k), int(200 - 90 * k)))
    draw.ellipse((1250, 120, 1650, 520), fill=(255, 236, 180))
    draw.polygon([(0, 800), (500, 480), (980, 860), (1400, 560), (1920, 900), (1920, h), (0, h)], fill=(52, 60, 110))
    draw.polygon([(0, 960), (700, 760), (1300, 1000), (1920, 780), (1920, h), (0, h)], fill=(24, 32, 60))
    path = OUT / "home/Pictures/hills.png"
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path)
    ipc("rice", "applyBackground", "wallpaper", str(path))


def pixel(x, y):
    from PIL import Image
    shot("pixel")
    return Image.open(OUT / "pixel.png").convert("RGB").getpixel((int(x), int(y)))


def bar_ink():
    """The brightest and the darkest there is where the menu bar has its menus."""
    from PIL import Image
    shot("pixel")
    grey = Image.open(OUT / "pixel.png").convert("L").crop((40, 4, 330, 28))
    return grey.getextrema()


wallpaper()
time.sleep(2)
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
STYLE = "glass"  # as installed; `theme` goes to dark from there, and then to and from light
PANELS = ("controlCenter", "notifications", "spotlight", "launchpad", "clipboard", "emoji", "session", "ai")


def panels(where):
    for name in PANELS:
        ipc("rice", name)
        if not wait(lambda: set(layers()) - IDLE, 3):
            check(f"{name} opens {where}", lambda: False, layers)
            continue
        time.sleep(0.8)
        check(f"{name} counts as an open panel {where}", lambda: holds("MACOS_WINDOWS.has_popup()"), layers)
        shot(f"{name}-{where.split()[-1]}-{STYLE}")
        hands.combo("esc")
        check(f"Escape closes {name} {where}", lambda: not set(layers()) - IDLE, layers)
        ipc("rice", "closePanels")
        wait(lambda: not set(layers()) - IDLE)
        time.sleep(0.3)


# Where they are from the right end of the menu bar, and the menus of the desktop and the Dock.
MENUS = {"audio": (-440, 16), "display": (-408, 16), "clipboard-menu": (-375, 16), "volume": (-341, 16), "battery": (-303, 16),
         "bluetooth": (-271, 16), "wifi": (-239, 16), "clock": (-70, 16)}


def menus():
    """Everything that opens from the menu bar or with the right button, and a notification."""
    places = {f"menu-{name}": (W + x, y, "left") for name, (x, y) in MENUS.items()}
    places |= {"menu-desktop": (200, H / 2, "right"), "menu-dock": (W / 2 - 235, H - 40, "right")}
    subprocess.run(["gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications", "--object-path", "/org/freedesktop/Notifications",
                    "--method", "org.freedesktop.Notifications.Notify", "Mail", "0", "", "Anna Lee", "Are we still on for lunch tomorrow?",
                    "[]", "{}", "5000"], capture_output=True, timeout=10)
    time.sleep(1)
    shot(f"banner-{STYLE}")
    for name, (x, y, button) in places.items():
        before = set(layers())
        hands.click(x, y, button)
        check(f"{name} opens ({STYLE})", lambda: set(layers()) - before or holds("MACOS_WINDOWS.has_popup()"), layers)
        time.sleep(0.8)
        shot(f"{name}-{STYLE}")
        hands.combo("esc")
        check(f"Escape closes {name} ({STYLE})", lambda: not set(layers()) - before, lambda: set(layers()) - before)
        ipc("rice", "closePanels")
        time.sleep(0.4)
    hands.move(W / 2, H / 2)


hands.combo("cmd+ctrl+space")
check("Cmd+Ctrl+Space opens the emoji picker", lambda: "quickintosh-emoji-picker" in layers(), layers)
ipc("rice", "closePanels")
time.sleep(1)
panels("on an empty desktop")
over = start("rig.Over", 700, 500)
panels("over a window")
for STYLE in ("dark", "light"):
    ipc("rice", "theme")
    time.sleep(1.5)
    panels("over a window")
    menus()
    check(f"the menu bar is white on blue ({STYLE})", lambda: bar_ink()[0] > 60 and bar_ink()[1] > 220, bar_ink)
check("the window has the keyboard back", lambda: focused() == "rig.Over", focused)

# --- sound: the keys, down to PipeWire
def volume():
    said = subprocess.run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"], capture_output=True, text=True, timeout=10).stdout.split()
    return round(float(said[1]) * 100) if len(said) > 1 else -1, "[MUTED]" in said


subprocess.run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "0.5"], timeout=10)
check("there is sound", lambda: volume() == (50, False), volume)
hands.combo("volumeup")
time.sleep(0.4)
shot("volume-key")
check("the volume key makes it louder", lambda: volume() == (55, False), volume)
hands.combo("volumedown")
check("the other one quieter", lambda: volume() == (50, False), volume)
hands.combo("mute")
check("and mute mutes", lambda: volume() == (50, True), volume)
time.sleep(0.4)
shot("mute-key")
hands.combo("mute")
check("and gives the sound back", lambda: volume() == (50, False), volume)

# --- windows of the shell itself. Its glass takes pictures of the windows behind it all the time.
def titled(title):
    return next((c for c in ask("clients") if c["title"] == title), None)


ipc("rice", "about")
check("About is a window", lambda: titled("About Quickintosh"), frames_now)
time.sleep(0.8)
shot("about-light")
ipc("rice", "theme")
time.sleep(1.5)
shot("about")
for turn in range(4):
    more = [start(f"rig.Behind{k}", 500, 400) for k in range(3)]
    check("the Dock has them", dock_right, dock_apps)
    for p in more:
        p.kill()
    check(f"windows close behind the glass, the shell stays ({turn + 1})", lambda: len(ask("clients")) == 2 and ipc("rice", "status") == "ready",
          frames_now)
    check("and the Dock lost them", dock_right, dock_apps)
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
check("the Dock shows the app", dock_right, dock_apps)
shot("window")
ipc("windowManager", "minimize", address)
time.sleep(0.25)
shot("genie")
check("the shell minimizes a window", lambda: space("rig.One") == "special:minimized", lambda: (space("rig.One"), state("windowManager")))
check("and is done with it", lambda: state("windowManager").get("busy") is False, lambda: state("windowManager"))
check("it flew into the Dock", lambda: state("windowManager").get("cached") == 1, lambda: state("windowManager"))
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
hands.drag(500, 400, W - 2, H / 2, to_edge=True)
check("a window dropped at the edge snaps", lambda: near(frame("rig.One"), ((W + 10) / 2, BAR + 10, W / 2 - 15), 6), lambda: frame("rig.One"))
shot("snapped")

before = still("rig.One")
check("the menu bar is drawn", lambda: pixel(W * 0.3, 10) != pixel(W * 0.75, H / 2), lambda: pixel(W * 0.3, 10))
one.send_signal(signal.SIGHUP)
check("full screen covers the menu bar and the Dock", lambda: pixel(W * 0.3, 10) == pixel(W / 2, H - 20) == pixel(W * 0.75, H / 2),
      lambda: (pixel(W * 0.3, 10), pixel(W / 2, H - 20), pixel(W * 0.75, H / 2)))
shot("fullscreen")
one.send_signal(signal.SIGHUP)
check("and gives them back", lambda: near(frame("rig.One"), before) and pixel(W * 0.3, 10) != pixel(W * 0.75, H / 2), lambda: (frame("rig.One"), before))

# --- Mission Control and Settings
ipc("workspaces", "open")
check("Mission Control opens", lambda: set(layers()) - IDLE, layers)
time.sleep(1)
shot("mission-control")
hands.combo("esc")
check("Escape closes it", lambda: not set(layers()) - IDLE, layers)
check("the window did not move", lambda: near(frame("rig.One"), before), lambda: frame("rig.One"))
ipc("rice", "settings")
check("Settings opens", lambda: wait(lambda: titled("Settings"), 15), frames_now)
time.sleep(3)
shot("settings")
check("Settings has the keyboard", lambda: (ask("activewindow") or {}).get("title") == "Settings", lambda: ask("activewindow"))
settings = SHELL.replace("shell.qml", "settings.qml")
pages = state("settingsWindow", settings).get("pages", [])
check("Settings has its pages", lambda: len(pages) > 40, lambda: pages)
for page in pages:
    ipc("settingsWindow", "navigate", page, of=settings)
    now = {}

    def loaded():
        now.update(state("settingsWindow", settings))
        return now.get("loaded") and not now.get("error")
    if not wait(loaded, 6):
        check(f"Settings: {page}", lambda: False, lambda: {k: v for k, v in now.items() if k != "pages"})
    time.sleep(0.5)
    shot(f"settings-{page}")
log = subprocess.run(["qs", "log", "-p", settings], capture_output=True, text=True, timeout=20).stdout
(OUT / "settings.log").write_text(log)
check(f"none of its {len(pages)} pages complains", lambda: log and not complaints(log), lambda: "\n      ".join(complaints(log) or ["no log"]))
hands.combo("cmd+q")
check("Cmd+Q closes Settings", lambda: not titled("Settings"), frames_now)
check("the window is next", lambda: focused() == "rig.One", focused)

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
check("the shell has no complaints", lambda: not complaints((OUT / "shell.log").read_text()),
      lambda: "\n      ".join(complaints((OUT / "shell.log").read_text())))
hands.close()
finish("shell")
