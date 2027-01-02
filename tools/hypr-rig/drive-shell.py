#!/usr/bin/env python3
"""drive-shell.py OUT: our shell in our Hyprland. What each asks of the other has to arrive."""
import json
import os
import pathlib
import re
import signal
import subprocess
import sys
import time

from gi.repository import Gio, GLib

from person import (HERE, OUT, Hands, ask, check, clicks_of, config_loads, ctl, finish, focused, frame, frames_now, holds, keys_of, lua, near, shot,
                    space, start, still, wait, window)

SHELL = os.environ["RIG"] + "/newours/shell.qml"
CONFIG = OUT / "home/.config/quickintosh/shell-config.json"
SAVED = OUT / "home/.config/quickintosh/core/settings-preferences.json"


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


def prefer(group, **values):
    saved = json.loads(SAVED.read_text())
    saved.setdefault(group, {}).update(values)
    SAVED.write_text(json.dumps(saved))
    time.sleep(1.5)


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
# This computer draws without a graphics card, and the shell may learn late that a key was let go. A short press of Down
# then counted as a held one: up to twenty rows, and "Hide" instead of "Quit". Nothing here holds a key to repeat it.
lua("hl.config({ input = { repeat_rate = 0 } })")
check("a short press stays one press", lambda: json.loads(ctl("-j", "getoption", "input:repeat_rate"))["int"] == 0, lambda: ctl("getoption", "input:repeat_rate"))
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
    ipc("rice", "applyBackground", "lockscreen", str(path))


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


# No window was open yet: the keyboard is nobody's.
hands.click(1860, 218)
time.sleep(0.6)
hands.combo("cmd+c")
time.sleep(0.4)
hands.combo("cmd+v")
check("Cmd+C and Cmd+V copy a file on an empty desktop", lambda: len(list((OUT / "home/Desktop").iterdir())) == 3,
      lambda: list((OUT / "home/Desktop").iterdir()))
time.sleep(0.5)
hands.combo("cmd+z")
check("Cmd+Z takes it away again", lambda: len(list((OUT / "home/Desktop").iterdir())) == 2)
hands.click(300, 700)
hands.combo("cmd+ctrl+space")
check("Cmd+Ctrl+Space opens the emoji picker", lambda: "quickintosh-emoji-picker" in layers(), layers)
ipc("rice", "closePanels")
time.sleep(1)
panels("on an empty desktop")
over = start("rig.Over", 700, 500)
panels("over a window")
lua("MACOS_EXPOSE.enter()")
time.sleep(0.5)
before = set(layers())
hands.click(W + MENUS["wifi"][0], MENUS["wifi"][1])
check("the menu bar gets its clicks in Mission Control", lambda: set(layers()) - before or holds("MACOS_WINDOWS.has_popup()"), layers)
time.sleep(0.6)
hands.combo("esc")
ipc("rice", "closePanels")
lua("MACOS_EXPOSE.exit(nil)")
wait(lambda: not set(layers()) - before)
time.sleep(0.4)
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
subprocess.run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "0.4"], timeout=10)
time.sleep(1)
check("a program that changes the volume does not turn the sound on", lambda: volume() == (40, True), volume)
subprocess.run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "0.5"], timeout=10)
hands.combo("mute")
check("and gives the sound back", lambda: volume() == (50, False), volume)

# --- what is in the menus, down to the services. The places are those of a display of 1920 x 1080.
def said(*command):
    return subprocess.run(command, capture_output=True, text=True, timeout=15).stdout.strip()


def output():
    return re.findall(r'node.name = "(.*)"', said("wpctl", "inspect", "@DEFAULT_AUDIO_SINK@"))


def bluetooth(path, interface, name):
    return said("busctl", "--address=" + os.environ["DBUS_SYSTEM_BUS_ADDRESS"], "get-property", "org.bluez", path, "org.bluez." + interface, name)


def menu(name):
    x, y = MENUS[name]
    ipc("rice", "closePanels")
    time.sleep(0.5)
    hands.click(W + x, y)
    wait(lambda: holds("MACOS_WINDOWS.has_popup()"))
    time.sleep(0.8)


menu("volume")
shot("menu-sound")
hands.click(1527, 178)
check("the Sound menu switches to the AirPods", lambda: output() == ["airpods"], output)
hands.click(1527, 148)
check("and back to the speakers", lambda: output() == ["speakers"], output)
hands.pull(1573, 86, 1527, 86)
check("its slider turns the sound down", lambda: 15 < volume()[0] < 35, volume)
shot("did-volume")
menu("bluetooth")
MOUSE = "/org/bluez/hci0/dev_AA_00_00_00_00_02"
hands.click(1610, 148)  # below the AirPods: they are in the order of their names
time.sleep(1.5)
# The stand-in keeps to itself that it is connected, but does not connect twice.
again = subprocess.run(["busctl", "--address=" + os.environ["DBUS_SYSTEM_BUS_ADDRESS"], "call", "org.bluez", MOUSE, "org.bluez.Device1", "Connect"],
                       capture_output=True, text=True, timeout=10).stderr
check("the Bluetooth menu connects the mouse", lambda: "Already" in again, lambda: again)
shot("did-bluetooth-connect")
hands.click(1725, 59)
check("its switch turns Bluetooth off", lambda: bluetooth("/org/bluez/hci0", "Adapter1", "Powered") == "b false",
      lambda: bluetooth("/org/bluez/hci0", "Adapter1", "Powered"))
time.sleep(0.5)
shot("did-bluetooth-off")
hands.click(1725, 59)
check("and on", lambda: bluetooth("/org/bluez/hci0", "Adapter1", "Powered") == "b true")
menu("wifi")
hands.click(1675, 159)
time.sleep(1)
shot("did-wifi-others")


def joined():
    """The network it is on, and the profiles there are."""
    return said("nmcli", "-g", "NAME", "connection", "show", "--active"), sorted(said("nmcli", "-g", "NAME", "connection", "show").split("\n"))


def password(last):
    for key in ("s", "e", "s", "a", "m", "e", "slash", "1", "2", "3", last, "enter"):  # sesame-1234 on a Spanish keyboard
        hands.combo(key)


hands.click(1700, 189)  # Home Office
time.sleep(1)
shot("did-wifi-password")
password("5")
check("a password is tried", lambda: len(joined()[1]) == 2 or wait(lambda: len(joined()[1]) == 2, 10), joined)
wait(lambda: len(joined()[1]) == 1, 10)
time.sleep(1)
shot("did-wifi-refused")
check("a wrong password does not join, and leaves no profile", lambda: joined() == ("Home", ["Home"]), joined)
password("4")
check("asked again, the right one does", lambda: joined() == ("Home Office", ["Home", "Home Office"]), joined)
time.sleep(1)
shot("did-wifi-joined")
hands.click(1700, 171)
check("a click on a known network goes back to it", lambda: joined()[0] == "Home", joined)
time.sleep(1)
shot("did-wifi-back")
hands.click(1775, 60)
check("the switch in the Wi-Fi menu turns it off", lambda: said("nmcli", "radio", "wifi") == "disabled", lambda: said("nmcli", "radio", "wifi"))
time.sleep(0.5)
shot("did-wifi-off")
time.sleep(2)
shot("did-wifi-off-later")
hands.click(1775, 60)
check("and on", lambda: said("nmcli", "radio", "wifi") == "enabled", lambda: said("nmcli", "radio", "wifi"))
ipc("rice", "closePanels")
time.sleep(0.5)
ipc("rice", "controlCenter")
time.sleep(1.2)
hands.click(1639, 231)
check("Control Center turns Do Not Disturb on", lambda: state()["dnd"] is True, state)
time.sleep(0.5)
shot("did-focus")
hands.click(1639, 231)
check("and off", lambda: state()["dnd"] is False, state)
hands.pull(1700, 390, 1755, 390)
check("its slider changes the sound too", lambda: 35 < volume()[0] < 65, volume)
ipc("rice", "closePanels")
time.sleep(0.5)
hands.combo("cmd+super+space")
check("Cmd+Option+Space opens Spotlight", lambda: any("spotlight" in name for name in layers()), layers)
time.sleep(1)
for key in ("4", "2", "slash", "1", "2"):  # 42-12: the keyboard is a Spanish one
    hands.combo(key)
time.sleep(1.5)
shot("did-spotlight")
hands.combo("esc")
hands.combo("esc")
ipc("rice", "closePanels")

# --- notifications: what is clicked has to reach the app that sent it
class Notification:
    """One from an app that waits for what the user does with it."""
    bus = Gio.bus_get_sync(Gio.BusType.SESSION)

    def __init__(self, summary, *actions, timeout=20000, replaces=0, body="Are we still on for lunch?", hints=None):
        self.got = []
        name = "org.freedesktop.Notifications"
        self.watch = self.bus.signal_subscribe(name, name, None, "/org/freedesktop/Notifications", None, 0, lambda *a: self.got.append((a[4], *a[5].unpack())))
        self.id = self.bus.call_sync(name, "/org/freedesktop/Notifications", name, "Notify", GLib.Variant("(susssasa{sv}i)", (
            "Mail", replaces, "", summary, body, actions, hints or {}, timeout)), None, 0, 5000).unpack()[0]

    def answer(self):
        while GLib.MainContext.default().iteration(False):
            pass
        return next((what for signal_name, number, what in self.got if signal_name == "ActionInvoked" and number == self.id), None)


sent = Notification("Anna Lee", "yes", "Yes", "no", "No")
time.sleep(1.5)
shot("did-banner")
hands.click(1612, 146)
check("a button of a notification reaches the app", lambda: sent.answer() == "yes", lambda: sent.got)
time.sleep(1)
sent = Notification("Anna Lee", "default", "Open")
time.sleep(1.5)
hands.click(W - 220, 100)
check("so does a click on it", lambda: sent.answer() == "default", lambda: sent.got)
time.sleep(1)
kept = [Notification(who) for who in ("Anna Lee", "Ben")]
time.sleep(1)
ipc("rice", "notifications")
time.sleep(1.5)
shot("did-notifications")
check("they stay in Notification Center", lambda: not [n.answer() for n in kept if n.answer()] and not any(n.got for n in kept), lambda: [n.got for n in kept])
hands.move(1700, 105)
time.sleep(0.5)
hands.click(1615, 81)
# 2: dismissed by the user
check("cleared there, the apps are told", lambda: [n.answer() for n in kept] and all(("NotificationClosed", n.id, 2) in n.got for n in kept), lambda: [n.got for n in kept])
time.sleep(0.5)
shot("did-notifications-cleared")
hands.combo("esc")
ipc("rice", "closePanels")
time.sleep(0.5)

# A chat writes its next message into the notification it has already sent.
def banners():
    return state("notificationBanners").get("count")


def heard():
    return state("notificationAudio").get("played")


hands.move(600, 700)  # a banner stays under the pointer
first = Notification("Carla", body="One")
check("a notification has a banner", lambda: banners() == 1, banners)
unread = state().get("unread")
check("which goes by itself", lambda: banners() == 0, banners, 15)
before = heard()
again = Notification("Carla", replaces=first.id, body="Two")
check("the next message is the same notification", lambda: again.id == first.id, lambda: (first.id, again.id))
check("and has a banner again", lambda: banners() == 1, banners)
check("with a sound", lambda: heard() == before + 1, lambda: (before, heard()))
check("it counts once", lambda: state().get("unread") == unread, lambda: (unread, state()))
check("that one goes too", lambda: banners() == 0, banners, 15)
soon = Notification("Dora", body="One")
check("one that is changed", lambda: banners() == 1, banners)
time.sleep(3)
Notification("Dora", replaces=soon.id, body="Two")
time.sleep(3)
check("stays its time from then on", lambda: banners() == 1, banners, 0)
other = Notification("Eve")
time.sleep(3)
check("and takes no other with it", lambda: banners() == 1, banners, 0)
check("until both are gone", lambda: banners() == 0, banners, 15)
bar = Notification("Copying", hints={"value": GLib.Variant("i", 10)})
check("so does one with a progress bar", lambda: banners() == 1, banners)
check("after a while", lambda: banners() == 0, banners, 15)
Notification("Copying", replaces=bar.id, body="Half way", hints={"value": GLib.Variant("i", 50)})
time.sleep(1.5)
check("which stays away while it moves on", lambda: banners() == 0, banners)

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

# --- music: two apps have some, and the shell follows the one that plays. Its track is longer than an hour.
def player(name, *track):
    return subprocess.Popen([sys.executable, str(HERE / "player.py"), name, *map(str, track)],
                            stdout=(OUT / f"{name}.told").open("w"), stderr=(OUT / f"{name}.err").open("w"))


def told():
    return [(OUT / f"{name}.told").read_text().split() for name in ("radio", "tape")]


def on_the_desktop():
    """What the shell tells our config about its widgets and desktop icons, for the clicks on them."""
    return (pathlib.Path(os.environ["XDG_RUNTIME_DIR"]) / "quickintosh-desktop-hitboxes.tsv").read_text().splitlines()


# This is a first start: the shell made these files, and their folders, itself. Settings is another program and writes them too.
ISLAND, WIDGETS = (OUT / "home/.config/quickintosh" / name for name in ("rosa/island.json", "core/widgets.json"))
island, widgets = (json.loads(f.read_text()) for f in (ISLAND, WIDGETS))
ISLAND.write_text(json.dumps({"style": {**island["style"], "enabled": False}}))
check("on a first start too, Settings turns the island off", lambda: "qs-island" not in layers(), layers)
ISLAND.write_text(json.dumps(island))
check("and on", lambda: "qs-island" in layers(), layers)
radio, tape = player("radio", "News at Nine", 1800, 60, "Paused"), player("tape", "The Long Evening", 7500, 4512, "Playing")
WIDGETS.write_text(json.dumps(widgets | {"desktop": [{"id": f"w_{size}", "type": "media", "variant": "", "size": size, "theme": "auto", "x": x, "y": 120}
                                                     for size, x in (("l", 260), ("m", 700), ("s", 1140))]}))
check("and the desktop has the widgets that it writes", lambda: {"256\t156\t336\t336", "696\t156\t336\t169", "1136\t156\t169\t169"} <= set(on_the_desktop()),
      on_the_desktop)
time.sleep(2)
shot("music-widgets")
ipc("rice", "controlCenter")
time.sleep(1.2)
hands.click(1792, 80)
time.sleep(1.5)
shot("music-player")
ipc("rice", "closePanels")
time.sleep(0.5)
ipc("shelf", "open", "3")
time.sleep(1.5)
shot("music-island")
ipc("shelf", "close")
hands.combo("nextsong")
check("the key for the next song goes to the app that plays", lambda: told() == [[], ["Next"]], told)
hands.combo("playpause")
check("the one for a pause too", lambda: told() == [[], ["Next", "Pause"]], told)
time.sleep(1)
hands.combo("playpause")
check("and after it that app goes on, not the other", lambda: told() == [[], ["Next", "Pause", "Play"]], told)

# --- every widget in every size, in English and in a language with longer words. What one draws beside its frame is on the wallpaper.
EVERY = {
    "l": (320, 320, """gamepads musicsticker:card musicsticker:disc lyricssticker:stacked personalclock:stacked calendar weather tasks notes battery media quote bluetooth
        worldclock image"""),
    "s": (153, 153, """gamepads personalclock:classic personalclock:stacked personalclock:minimal display storageinfo systeminfo microphone shortcuts clock:analog clock:digital
        clock:numbered clock:indices clock:quarter calendar weather tasks notes battery media timer stopwatch focus volume bluetooth worldclock worldclock:cityNumbers
        worldclock:cityIndices worldclock:cityQuarter worldclock:cityDigital image"""),
    "m": (320, 153, """gamepads personalclock:classic personalclock:glass personalclock:minimal display storageinfo systeminfo microphone shortcuts clock:digital calendar weather
        tasks notes battery media timer stopwatch focus quote volume bluetooth worldclock worldclock:cityNumbers worldclock:cityIndices textsticker:modern
        textsticker:typewriter textsticker:neon lyricssticker:line image"""),
}


def places(size):
    """Each widget, and its left and upper end on the display. The files are on the right."""
    w, h, kinds = EVERY[size]
    columns = (W - 250) // (w + 14)
    return [(kind, 11 + k % columns * (w + 14), 44 + k // columns * (h + 14)) for k, kind in enumerate(kinds.split())]


def outside(size, name):
    """The widgets with something in the gap below or to the right of them, and how far it is from the wallpaper."""
    from PIL import Image, ImageChops
    shot(name)
    before, after = (Image.open(OUT / f"{n}.png").convert("RGB") for n in ("no-widgets", name))
    other, (w, h, _) = ImageChops.difference(before, after).convert("L"), EVERY[size]
    return [(kind, side, far) for kind, x, y in places(size)
            for side, box in (("below", (x, y + h + 2, x + w, y + h + 12)), ("right", (x + w + 2, y, x + w + 12, y + h)))
            if box[3] < H - 95 and (far := other.crop(tuple(map(int, box))).getextrema()[1]) > 12]


def pale(size, name):
    """The widgets on which next to nothing stands out from the card, and how many dots do. The same words have as many on a large card as on a small one."""
    from PIL import Image
    shot(name)
    picture, (w, h, _), found = Image.open(OUT / f"{name}.png").convert("L"), EVERY[size], []
    for kind, x, y in places(size):
        if y + h < H - 95:
            dots = picture.crop((x + 8, y + 8, x + w - 8, y + h - 8)).histogram()
            card = max(range(256), key=lambda v: sum(dots[max(0, v - 3):v + 4]))
            ink = sum(n for v, n in enumerate(dots) if abs(v - card) > 70)
            if ink < 200: # a list without entries has 263, white on white had 143
                found.append((kind, ink))
    return found


def page(size, language):
    """All of this size on the desktop."""
    WIDGETS.write_text(json.dumps(widgets | {"desktop": [
        {"id": f"w_{size}_{kind}", "type": kind.partition(":")[0], "variant": kind.partition(":")[2], "size": size, "theme": "auto", "x": x - 4, "y": y - 44,
         "lyricsHideUnavailable": False} for kind, x, y in places(size)]}))
    check(f"all widgets are there ({size}, {language})", lambda: len(on_the_desktop()) == icons + len(places(size)), on_the_desktop, 10)
    time.sleep(3)


def timer(size, x, y):
    """A click on the timer widget of this page, and what the shell has written about its timer then."""
    left, top = next((a, b) for kind, a, b in places(size) if kind == "timer")
    hands.click(left + x, top + y)
    hands.move(W - 120, H - 200)
    time.sleep(0.8)
    told = json.loads((OUT / "home/.local/state/quickintosh/timer.json").read_text())
    return told["running"], round(told["total"] / 60000), told["left"] < told["total"]


config = json.loads(CONFIG.read_text())
WIDGETS.write_text(json.dumps(widgets))
hands.move(W - 120, H - 200)
time.sleep(2)
icons = len(on_the_desktop())
shot("no-widgets")
for language in ("en", "es"):
    CONFIG.write_text(json.dumps(config | {"general": {**config.get("general", {}), "language": language}}))
    for size in EVERY:
        page(size, language)
        if size != "l":
            clicks = {("en", "s"): [], ("en", "m"): [((231, 125), (True, 25, False))], # 25 min
                      ("es", "s"): [((56, 125), (False, 25, True)), ((56, 125), (True, 25, True))], # pause, and on
                      ("es", "m"): []}[language, size]
            for (x, y), wanted in clicks:
                found = timer(size, x, y)
                check(f"the timer widget does as it is told ({size}, {language})", lambda: found == wanted, lambda: (found, wanted), 0)
        check(f"no widget draws outside its frame ({size}, {language})", lambda: not outside(size, f"widgets-{size}-{language}"),
              lambda: outside(size, f"widgets-{size}-{language}"))
found = timer("m", 209, 117)
check("the cross of the timer widget stops it", lambda: found[:2] == (False, 0), lambda: found, 0)


def look(mode):
    """The other look, when the shell has also written it down."""
    ipc("rice", "theme")
    check(f"the look is {mode}", lambda: json.loads(CONFIG.read_text())["appearance"]["mode"] == mode, lambda: CONFIG.read_text()[:300])


look("light")
time.sleep(1.5)
for size in EVERY:
    page(size, "light")
    check(f"every widget can be read in the light look ({size})", lambda: not pale(size, f"widgets-{size}-light"), lambda: pale(size, f"widgets-{size}-light"))
look("dark")
CONFIG.write_text(json.dumps(config))
radio.kill()
tape.kill()
WIDGETS.write_text(json.dumps(widgets))
time.sleep(1)

# --- the keyboard, the pointer and the desktop. A layer that takes keys takes them when the pointer comes by.
def typed(name, key):
    """Press a key; did it arrive in the window?"""
    before = len(keys_of(name))
    hands.combo(key)
    return wait(lambda: len(keys_of(name)) > before, 2)


for x, y, where in ((300, 900, "the wallpaper"), (1755, 16, "the menu bar"), (W / 2, H - 40, "the Dock"), (W / 2, H / 2, "itself")):
    hands.move(x, y)
    time.sleep(0.4)
    first = start("rig.First")
    check(f"the first window gets the keyboard, the pointer over {where}", lambda: focused() == "rig.First" and typed("rig.First", "a"), focused)
    second = start("rig.Second", 420, 300)
    check("the second too", lambda: focused() == "rig.Second" and typed("rig.Second", "a"), focused)
    first.kill()
    second.kill()
    check("both are gone", lambda: not ask("clients"), frames_now)
    time.sleep(0.4)
# The Dock by keyboard. Under the pointer is another window than the one in use.
hands.move(300, 900)
first = start("rig.First", 420, 300)
second = start("rig.Second", 420, 300)
for name, x in (("First", 200), ("Second", 1200)):
    lua(f"hl.dispatch(hl.dsp.window.move({{ x = {x}, y = 300, exact = true, window = 'class:rig.{name}' }}))")
time.sleep(0.6)
hands.move(1400, 450)
time.sleep(0.4)
lua("hl.dispatch(hl.dsp.focus({ window = 'class:rig.First' }))")
time.sleep(1)  # the shell asks Hyprland which window it is


def dock_key():
    return state("dock").get("keyboard", -1)


for way in ("esc", "ctrl+f3"):
    check(f"the window in use has the keyboard, the pointer over another ({way})", lambda: focused() == "rig.First" and typed("rig.First", "a"), focused)
    hands.combo("ctrl+f3")
    check("Control-F3 gives it to the Dock", lambda: dock_key() == 0, dock_key)
    time.sleep(0.4)
    hands.combo("right")
    check("the arrow keys move along it", lambda: dock_key() == 1, dock_key)
    shot("dock-keyboard")
    check("the window does not get them", lambda: "Right" not in keys_of("rig.First"), lambda: keys_of("rig.First"))
    hands.combo(way)
    check("the Dock lets go", lambda: dock_key() == -1, dock_key)
    time.sleep(0.5)
check("the same window has the keyboard back", lambda: focused() == "rig.First" and typed("rig.First", "a"), focused)
hands.combo("ctrl+f3")
check("the Dock has the keyboard again", lambda: dock_key() == 0, dock_key)
time.sleep(0.4)
hands.combo("cmd+tab")
check("a quick Cmd+Tab goes to the other window", lambda: dock_key() == -1 and focused() == "rig.Second" and typed("rig.Second", "a"), lambda: (dock_key(), focused()))
first.kill()
second.kill()
check("both windows are gone", lambda: not ask("clients"), frames_now)
time.sleep(0.4)
NOTES = OUT / "home/Desktop/Notes.txt"
first = start("rig.First")
hands.click(1860, 218)
time.sleep(0.8)
shot("desktop-selected")
hands.move(1700, 218)
check("a click on a file gives the desktop the keyboard", lambda: not typed("rig.First", "a"), lambda: keys_of("rig.First"))
hands.click(W / 2, H / 2)
check("a click on the window gives it back", lambda: typed("rig.First", "a"), lambda: (focused(), keys_of("rig.First")))
first_keys = len(keys_of("rig.First"))
hands.move(1700, 218)
hands.move(1690, 230)
time.sleep(0.6)
# The shell hears of the new window and of the click at once, the window last or not.
shells = subprocess.run(["pgrep", "-f", SHELL], capture_output=True, text=True).stdout.split()
for turn in range(4):
    for pid in shells:
        os.kill(int(pid), signal.SIGSTOP)
    late = start("rig.Late")
    hands.click(1860, 218)
    time.sleep(0.2)
    for pid in shells:
        os.kill(int(pid), signal.SIGCONT)
    time.sleep(1.5)
    hands.combo("a")
    time.sleep(0.5)
    check("a click on a file right after a window opened gives the desktop the keyboard", lambda: "a" not in keys_of("rig.Late") + keys_of("rig.First")[first_keys:],
          lambda: (shells, keys_of("rig.Late"), keys_of("rig.First")), 0)
    late.kill()
    check("that window is gone", lambda: not window("rig.Late"), frames_now)
    hands.click(W / 2, H / 2)
    time.sleep(0.4)
    first_keys = len(keys_of("rig.First"))
hands.move(1700, 218)
hands.move(1690, 230)
check("the window keeps it while the pointer is over the desktop", lambda: typed("rig.First", "a"), lambda: (focused(), keys_of("rig.First")))
hands.combo("delete")
time.sleep(1.5)
check("Delete, meant for the window, leaves the selected file alone", NOTES.exists)
first.kill()
wait(lambda: not ask("clients"))

# --- the files on the desktop, with a window behind that must not notice
DESK = OUT / "home/Desktop"


def desk():
    return sorted(p.name for p in DESK.iterdir() if not p.name.startswith("."))


def press(*keys):
    for key in keys:
        hands.combo(key)
        time.sleep(0.35)


before = desk()
first = start("rig.First", 420, 300)
# The file is still selected.
quiet = len(keys_of("rig.First"))
hands.click(1860, 218)
time.sleep(0.8)
press("cmd+c", "cmd+v")
check("Cmd+C and Cmd+V copy a file on the desktop", lambda: len(desk()) == len(before) + 1, desk)
time.sleep(1)
shot("desktop-copied")
press("cmd+z")
check("Cmd+Z takes the copy away", lambda: desk() == before, desk)
hands.click(1860, 218)
time.sleep(0.6)
press("cmd+backspace")
check("Cmd+Delete puts it in the Trash", lambda: not NOTES.exists(), desk)
press("cmd+z")
check("Cmd+Z brings it back", NOTES.exists, desk)
(DESK / "Notes.txt.zip").write_text("mine")
time.sleep(1.5)
hands.click(1860, 218, "right")
time.sleep(1)
shot("desktop-file-menu")
hands.click(1730, 385)
time.sleep(1)
press("cmd+z")
check("Cmd+Z after the menu takes the archive away", lambda: "Notes.txt 2.zip" not in desk(), desk)
hands.click(1860, 218, "right")
time.sleep(1)
hands.click(1730, 385)
check("Compress makes a new archive", lambda: "Notes.txt 2.zip" in desk(), desk)
check("and leaves the one with that name alone", lambda: (DESK / "Notes.txt.zip").read_text() == "mine", desk)
time.sleep(1)
for name in set(desk()) - set(before):
    (DESK / name).unlink()
time.sleep(1.5)
hands.click(1860, 218)
time.sleep(0.6)
time.sleep(1)
press("cmd+shift+n")
check("Cmd+Shift+N makes a folder", lambda: (DESK / "untitled folder").is_dir(), desk)
time.sleep(1)
press("z", "o", "o", "enter")
check("which takes the name that is typed", lambda: (DESK / "zoo").is_dir(), desk)
time.sleep(1)
hands.click(1860, 218)
time.sleep(1.2)
press("z", "o")
time.sleep(0.4)
shot("desktop-typed")
press("cmd+i")
check("Cmd+I opens Get Info over the window", lambda: "quickshell:desktop-info" in layers(), layers)
time.sleep(0.8)
shot("desktop-info")
press("esc")
check("Escape closes it", lambda: "quickshell:desktop-info" not in layers(), layers)
time.sleep(1)
press("cmd+backspace")
check("typing a name selects that file", lambda: desk() == before, desk)
press("cmd+z")
check("and it comes back", lambda: (DESK / "zoo").is_dir(), desk)
time.sleep(1.2)
press("p", "r")
time.sleep(1.2)
press("down", "down")
shot("desktop-arrows")
press("cmd+backspace")
check("the arrow keys go to another file", lambda: len(desk()) == len(before) and "Projects" in desk(), desk)
press("cmd+z")
check("it is back too", lambda: len(desk()) == len(before) + 1, desk)
time.sleep(1.2)
hands.click(1860, 350, "right") # Notes.txt: Projects and zoo are above it
time.sleep(1)
shot("desktop-menu-info")
hands.click(1730, 465)
check("Get Info is in the menu too", lambda: "quickshell:desktop-info" in layers(), layers)
time.sleep(1)
check("and stays", lambda: "quickshell:desktop-info" in layers(), layers)
hands.click(1700, 900)
check("a click elsewhere closes it", lambda: "quickshell:desktop-info" not in layers(), layers)
time.sleep(1)
# Projects, zoo and Notes.txt, one below the other.
hands.click(1860, 218)
time.sleep(0.6)
press("cmd+a")
shot("desktop-all")
all_there = desk()
inside = lambda: {p.name: sorted(f.name for f in p.iterdir()) for p in DESK.iterdir() if p.is_dir()}
empty = inside()
hands.carry(1860, 218, 1874, 230)
time.sleep(1.5)
check("a selected folder dragged a little does not swallow the others", lambda: desk() == all_there and inside() == empty, lambda: (desk(), inside()))
shot("desktop-nudged")
press("cmd+backspace") # a press that never became a drag leaves only the folder selected
check("and they are all still selected", lambda: desk() == [], desk)
press("cmd+z")
check("they come back together", lambda: desk() == all_there and inside() == empty, lambda: (desk(), inside()))
time.sleep(1.5)
hands.click(1860, 350) # the wallpaper would show the desktop
time.sleep(0.8)
hands.carry(1860, 350, 1860, 218)
check("a file dropped on a folder goes into it", lambda: (DESK / "zoo/Notes.txt").exists(), lambda: (desk(), inside()))
hands.click(1860, 218)
time.sleep(0.6)
press("cmd+z")
check("and Cmd+Z takes it out again", lambda: desk() == all_there and inside() == empty, lambda: (desk(), inside()))
time.sleep(1.2)
press("cmd+w", "cmd+q", "cmd+m", "cmd+h")
time.sleep(1)
check("the window behind stays", lambda: space("rig.First") == "1", lambda: space("rig.First"))
check("and got none of the keys", lambda: len(keys_of("rig.First")) == quiet, lambda: keys_of("rig.First")[quiet:])
hands.click(W / 2, H / 2)
check("a click on it gives it the keyboard", lambda: typed("rig.First", "a"), focused)
(DESK / "Later.txt").write_text("x")
time.sleep(1.5)
hands.click(1860, 218)
time.sleep(0.6)
press("cmd+a")
hands.click(W / 2, H / 2)
check("the window has the keyboard while files are selected", lambda: typed("rig.First", "b"), focused)
(DESK / "Later.txt").unlink()
time.sleep(1.5)
check("and keeps it when one of them goes away", lambda: typed("rig.First", "c"), lambda: (focused(), keys_of("rig.First")[-5:]))
# A panel that has closed must not count as open. Do not ask Lua here: that used to put it right.
ipc("rice", "controlCenter")
time.sleep(1)
hands.combo("esc")
ipc("rice", "closePanels")
time.sleep(1)
hands.click(200, H / 2)
check("after a panel, a click on the wallpaper shows the desktop", lambda: str(space("rig.First")).startswith("special:"), lambda: (space("rig.First"), layers()))
hands.click(200, H / 2)
check("and another brings the window back", lambda: space("rig.First") == "1", lambda: space("rig.First"))
first.kill()
check("the desktop is empty again", lambda: not ask("clients"), frames_now)
time.sleep(1)
before = desk()
hands.carry(1740, 700, 1900, 60) # from the wallpaper, over all of them
time.sleep(0.8)
shot("desktop-band")
press("cmd+backspace")
check("a band drawn on the wallpaper selects the files", lambda: desk() == [], desk)
press("cmd+z")
check("and Cmd+Z brings them back", lambda: desk() == before, desk)
time.sleep(1)

# --- Spotlight, typing without a pause after the shortcut, as people do
def spotlight(text=""):
    """Open it and type at once."""
    hands.combo("cmd+super+space")
    for letter in text:
        hands.combo(letter)


def searching():
    return "quickshell:spotlight" in layers()


def noted(name):
    path = OUT / name
    return path.read_text() if path.exists() else ""


first = start("rig.First", 420, 300)
time.sleep(1)
spotlight("blue")
time.sleep(1)
shot("spotlight-typed")
check("letters typed right after the shortcut do not reach the window", lambda: not [k for k in keys_of("rig.First") if len(k.strip()) == 1],
      lambda: keys_of("rig.First"))
hands.combo("enter")
check("Return opens the app that was typed", lambda: focused() == "rig.Painter", lambda: (focused(), frames_now()))
check("which has the keyboard", lambda: typed("rig.Painter", "a"), lambda: noted("rig.Painter.keys"))
time.sleep(1)
for turn in range(4):  # once is not enough: the panel gives the keyboard back at the same moment
    ctl("dispatch", "hl.dsp.focus({ window = 'class:rig.First' })")
    check("the first window is in front again", lambda: focused() == "rig.First", lambda: (focused(), layers()))
    spotlight("blue")
    time.sleep(1)
    hands.combo("enter")
    time.sleep(1)
    check(f"the app is brought forward ({turn + 1})", lambda: focused() == "rig.Painter", lambda: (focused(), frames_now()))
for name, x, y in (("First", 500, 300), ("Painter", 600, 380)):
    lua(f"hl.dispatch(hl.dsp.window.move({{ x = {x}, y = {y}, exact = true, window = 'class:rig.{name}' }}))")
time.sleep(0.6)
hands.click(540, 560)
check("a click brings the first window to the front", lambda: focused() == "rig.First", lambda: (focused(), frames_now()))
spotlight("blue")
time.sleep(1)
hands.combo("enter")
time.sleep(1)
before = len(clicks_of("rig.Painter"))
hands.click(760, 520)
check("the app comes out from behind the window that covers it", lambda: len(clicks_of("rig.Painter")) > before, lambda: (focused(), frames_now()))
check("and not started twice", lambda: [c["class"] for c in ask("clients")].count("rig.Painter") == 1, frames_now)
spotlight("zebra")
time.sleep(1.5)
shot("spotlight-file")
hands.combo("cmd+enter")
check("Cmd+Return shows a file in Finder", lambda: noted("finder.args").strip().endswith("/Documents/Zebra Report.txt"), lambda: noted("finder.args"))
check("and closes Spotlight", lambda: not searching(), layers)
time.sleep(0.5)
spotlight("zebra")
time.sleep(1.5)
hands.combo("enter")
check("Return opens a file with its app", lambda: noted("rig.Editor.args").strip().endswith("/Documents/Zebra Report.txt") and focused() == "rig.Editor",
      lambda: (noted("rig.Editor.args"), focused(), frames_now()))
time.sleep(1)
spotlight()
check("the shortcut opens Spotlight", searching, layers)
time.sleep(0.6)
spotlight()
check("and closes it", lambda: not searching(), layers)
time.sleep(0.5)
check("the window has the keyboard again", lambda: typed("rig.Editor", "b"), lambda: (focused(), noted("rig.Editor.keys")))
for name in ("rig.Editor", "rig.Painter"):
    ctl("dispatch", f"hl.dsp.window.close({{ window = 'class:{name}' }})")
first.kill()
check("all are closed", lambda: not ask("clients"), frames_now)

# --- the Dock, with the mouse, and what the shell shows in front of the windows
def icon(key):
    """Where the middle of the icon of an application at rest meets the top of the Dock."""
    return next((e["at"] for e in state("dock").get("entries", []) if e["key"].lower() == key), None)


def over(key):
    """Go to the icon of an application, by way of the edge, where the Dock shows itself when a window is in its place.
    The icon grows under the pointer and stays there. Returns where to click."""
    check(f"{key} is in the Dock", lambda: icon(key), lambda: [e["key"] for e in state("dock").get("entries", [])])
    x, y = icon(key) or (W / 2, H)
    hands.move(x, H - 1)
    check("the Dock is there", lambda: state("dock").get("visible"), lambda: state("dock"))
    time.sleep(0.5)
    hands.move(x, y + 40)
    time.sleep(0.8)
    return x, y + 40


def lay(name, x, y, w, h):
    for what in (f"resize({{ x = {w}, y = {h}", f"move({{ x = {x}, y = {y}"):
        lua(f"hl.dispatch(hl.dsp.window.{what}, exact = true, window = 'class:{name}' }}))")
    still(name)


def here():
    return ask("activeworkspace")["name"]


def overview():
    return "quickintosh:workspace-overview" in layers()


def windows_of(name):
    return {c["address"]: c["workspace"]["name"] for c in ask("clients") if c["class"] == name}


def from_menu(key, label):
    """Choose a row of the menu of an icon with the keyboard, from the last one up."""
    ipc("dock", "openMenu", key)
    wait(lambda: "quickshell:dockmenu" in layers())
    time.sleep(0.4)
    press(*["up"] * (1 + ["Quit", "Hide", "Show All Windows"].index(label)), "enter")


behind, front = start("rig.Behind"), start("rig.Front", 300, 200)
lay("rig.Behind", 500, 620, 900, 440)
lay("rig.Front", 100, 100, 300, 200)
lua("hl.dispatch(hl.dsp.focus({ window = 'class:rig.Front' }))")
check("a window is open above another that is behind the Dock", lambda: focused() == "rig.Front", focused)
quiet = len(clicks_of("rig.Behind"))
x, y = over("kitty")
shot("dock-grown")
hands.click(x, y - 50)
check("the icon of an app that is not installed says so", lambda: banners() == 1, banners)
check("a click on a grown icon is not one on the window behind it", lambda: focused() == "rig.Front" and len(clicks_of("rig.Behind")) == quiet, focused, 0)
time.sleep(0.4)
shot("dock-not-installed")
hands.move(200, H / 2)
time.sleep(0.5)
hands.click(200, H / 2)
check("with a banner up too, a click on the wallpaper shows the desktop", lambda: str(space("rig.Front")).startswith("special:"), lambda: (space("rig.Front"), banners()))
hands.click(200, H / 2)
check("and another brings the windows back", lambda: space("rig.Front") == space("rig.Behind") == "1", frames_now)
check("the banner goes", lambda: banners() == 0, banners, 15)
time.sleep(1)
lay("rig.Behind", 1300, 60, 600, 400)
lua("hl.dispatch(hl.dsp.focus({ window = 'class:rig.Front' }))")
check("a window is behind the place of the banners", lambda: focused() == "rig.Front", focused)
sent = Notification("Fay", "default", "Open")
time.sleep(1.5)
hands.click(W - 220, 100)
check("a click on a banner reaches the app", lambda: sent.answer() == "default", lambda: sent.got)
check("and not the window behind it", lambda: focused() == "rig.Front" and len(clicks_of("rig.Behind")) == quiet, focused, 0)

for turn in range(3):  # the menu has the keyboard until after the window is gone
    from_menu("rig.front", "Hide")
    check("Hide in the menu of a Dock icon hides the app", lambda: str(space("rig.Front")).startswith("special:"), lambda: (space("rig.Front"), layers()))
    time.sleep(0.5)
    check(f"and the next app has the keyboard ({turn + 1})", lambda: focused() == "rig.Behind" and typed("rig.Behind", "a"), focused)
    hands.click(*over("rig.front"))
    check("a click on its icon shows it again", lambda: space("rig.Front") == "1" and focused() == "rig.Front", lambda: (space("rig.Front"), focused()))

ipc("windowManager", "minimize", window("rig.Front")["address"])
check("it is minimized", lambda: space("rig.Front") == "special:minimized" and state("windowManager").get("busy") is False, lambda: space("rig.Front"))
ipc("workspaces", "open")
check("Mission Control is open", overview, layers)
time.sleep(1)
hands.click(*over("rig.front"))
check("its icon brings it back from there", lambda: space("rig.Front") == "1" and not overview(), lambda: (space("rig.Front"), layers()))
check("with the keyboard", lambda: typed("rig.Front", "a"), lambda: (focused(), layers()))

# One app with a window on each of two Spaces. The one on the other Space was used last.
twice = [start("rig.Twice", 400, 300)]
here_one = next(iter(windows_of("rig.Twice")))
twice.append(subprocess.Popen([sys.executable, str(HERE / "window.py"), "rig.Twice", "400", "300"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
check("an app has two windows", lambda: len(windows_of("rig.Twice")) == 2, frames_now)
time.sleep(0.5)
there_one = next(a for a in windows_of("rig.Twice") if a != here_one)
lua(f"hl.dispatch(hl.dsp.window.move({{ workspace = '2', follow = true, window = 'address:{there_one}' }}))")
check("one is on the next Space", lambda: here() == "2" and windows_of("rig.Twice") == {here_one: "1", there_one: "2"}, lambda: (here(), frames_now()))
lua("hl.dispatch(hl.dsp.focus({ workspace = 1 }))")
check("back on Space 1", lambda: here() == "1", here)
time.sleep(0.3)
hands.click(200, 200)
check("another app is in use", lambda: here() == "1" and focused() == "rig.Front", lambda: (here(), focused(), frames_now()))
time.sleep(0.8)


def in_front():
    return here(), (ask("activewindow") or {}).get("address")


hands.click(*over("rig.twice"))
time.sleep(1)
check("a click on its icon stays on this Space", lambda: in_front() == ("1", here_one), in_front)
hands.click(*over("rig.twice"))
check("a second one goes on to the other", lambda: in_front() == ("2", there_one), in_front)
time.sleep(0.8)
hands.click(*over("rig.twice"))
check("and a third comes back", lambda: in_front() == ("1", here_one), in_front)
time.sleep(0.8)
from_menu("rig.twice", "Show All Windows")
check("Show All Windows opens the overview", overview, layers)
time.sleep(1.2)
shot("dock-all-windows")
hands.combo("esc")
check("which Escape closes", lambda: not overview(), layers)
time.sleep(0.5)
for p in twice:
    p.kill()
check("they are gone", lambda: not windows_of("rig.Twice") and here() == "1", lambda: (here(), frames_now()))

# An app that takes its time, with its own Space. It is in the Dock because it was used before.
(OUT / "slowly").touch()
count = noted("rig.Painter.args").count("\n")
prefer("spaceAssignments", **{"rig.painter": 2})
px, py = over("rig.painter")
hands.click(px, py)
time.sleep(0.6)
hands.click(px, py)
check("an app that is slow to start opens", lambda: window("rig.Painter"), frames_now, 10)
time.sleep(3)
check("once, whatever is clicked meanwhile", lambda: noted("rig.Painter.args").count("\n") == count + 1 and len(windows_of("rig.Painter")) == 1,
      lambda: (count, noted("rig.Painter.args"), frames_now()), 0)
check("it goes to the Space it is assigned to, and I with it", lambda: space("rig.Painter") == here() == "2" and focused() == "rig.Painter",
      lambda: (space("rig.Painter"), here(), focused()))
(OUT / "slowly").unlink()
saved = json.loads(SAVED.read_text())
saved["spaceAssignments"] = {}
SAVED.write_text(json.dumps(saved))
ctl("dispatch", "hl.dsp.window.close({ window = 'class:rig.Painter' })")
lua("hl.dispatch(hl.dsp.focus({ workspace = 1 }))")
check("the first Space is back", lambda: here() == "1", here)

config = json.loads(CONFIG.read_text())
for number, place in enumerate(("left", None, "right", "bottom")):  # as Hyprland lists the room it keeps free
    if place:
        CONFIG.write_text(json.dumps({**config, "dockAppearance": {**config.get("dockAppearance", {}), "position": place, "hoverToReveal": False}}))
        check(f"a Dock that stays, at the {place}, has its room to itself", lambda: [n for n in (0, 2, 3) if ask("monitors")[0]["reserved"][n] > 40] == [number],
              lambda: ask("monitors")[0]["reserved"], 8)
        time.sleep(1)
        shot(f"dock-{place}")
CONFIG.write_text(json.dumps(config))
check("one that goes away takes none", lambda: ask("monitors")[0]["reserved"] == [0, BAR, 0, 0], lambda: ask("monitors")[0]["reserved"], 8)
behind.kill()
front.kill()
check("the Dock section leaves no window", lambda: not ask("clients"), frames_now)
time.sleep(1)

# --- screenshots. Their files go to the desktop.
def pictures():
    return sorted(DESK.glob("Screenshot*.png"), key=lambda p: p.stat().st_mtime)


def picture(path):
    from PIL import Image
    return Image.open(path).convert("RGB")


def copied():
    """The size of the picture on the clipboard."""
    from PIL import Image
    import io
    got = subprocess.run(["wl-paste", "-t", "image/png"], capture_output=True, timeout=5).stdout
    return Image.open(io.BytesIO(got)).size if got else None


def capturing():
    return json.loads(ipc("capture", "status") or "{}")


def ready_for_more():
    return wait(lambda: not capturing().get("busy") and not capturing().get("opened"), 8)


first = start("rig.First", 420, 300)
at = still("rig.First")
time.sleep(1)
hands.combo("cmd+shift+3")
check("Cmd+Shift+3 saves the display", lambda: len(pictures()) == 1 and picture(pictures()[0]).size == (W, H), lambda: (pictures(), capturing()))
time.sleep(0.4)
shot("capture-saved")
check("and copies it", lambda: copied() == (W, H), copied)
ready_for_more()
time.sleep(1)
hands.combo("cmd+shift+4")
check("Cmd+Shift+4 waits for an area", lambda: capturing().get("opened") and "quickintosh:capture" in layers(), lambda: (capturing(), layers()))
time.sleep(0.5)
shot("capture-area")
hands.pull(200, 300, 500, 500)
check("which is saved when the mouse is let go", lambda: len(pictures()) == 2 and near(picture(pictures()[1]).size, (300, 200), 3),
      lambda: (pictures(), capturing()))
check("and nothing stays open", lambda: ready_for_more() and "quickintosh:capture" not in layers(), layers)
time.sleep(1)
check("the window has the keyboard", lambda: typed("rig.First", "a"), focused)
hands.combo("cmd+shift+4")
check("again", lambda: capturing().get("opened"), capturing)
time.sleep(0.5)
hands.click(W / 2, H / 2)
check("a click takes the window", lambda: len(pictures()) == 3 and near(picture(pictures()[2]).size, at[2:], 3), lambda: (pictures(), capturing(), at))
ready_for_more()
time.sleep(1)
hands.combo("cmd+shift+4")
check("and again", lambda: capturing().get("opened"), capturing)
time.sleep(0.5)
hands.combo("esc")
check("Escape takes nothing", lambda: ready_for_more() and len(pictures()) == 3, lambda: (pictures(), capturing()))
time.sleep(1)
hands.combo("cmd+ctrl+shift+4")
check("with Ctrl", lambda: capturing().get("opened"), capturing)
time.sleep(0.5)
hands.pull(200, 300, 450, 400)
check("it is only copied", lambda: near(copied() or (0, 0), (250, 100), 3) and len(pictures()) == 3, lambda: (copied(), pictures()))
ready_for_more()
time.sleep(1)
hands.combo("cmd+shift+5")
check("Cmd+Shift+5 opens the menu of screenshots", lambda: capturing().get("opened"), capturing)
time.sleep(0.5)
hands.pull(300, 300, 900, 700)
time.sleep(0.7)
shot("capture-menu")
check("which stays, with its tools", lambda: capturing().get("opened") and "quickintosh-quickshot-controls" in layers(), layers)
hands.combo("enter")
check("Return copies the area", lambda: near(copied() or (0, 0), (600, 400), 3), copied)
check("and closes it", lambda: ready_for_more(), capturing)
first.kill()
for path in pictures():
    path.unlink()
wait(lambda: not ask("clients"))
time.sleep(1)

# --- emoji and the clipboard, into the text of an app
def text_of(name):
    lines = [line[5:] for line in (OUT / f"{name}.keys").read_text().splitlines() if line.startswith("text ")]
    return json.loads(lines[-1]) if lines else ""


def type_(text):
    for letter in text:
        hands.combo("space" if letter == " " else letter)


def clip():
    return subprocess.run(["wl-paste", "-n"], capture_output=True, text=True, timeout=5).stdout


def put(text):
    subprocess.run(["wl-copy", text], timeout=5)
    time.sleep(0.8)


writer = start("rig.Writer", 600, 300, RIG_TEXT="1")
other = start("rig.Other", 300, 200)
ctl("dispatch", "hl.dsp.focus({ window = 'class:rig.Writer' })")
time.sleep(1)
put("mine")
type_("hi ")
hands.combo("cmd+ctrl+space")
type_("pizza")
time.sleep(2)
print("emoji picker:", ipc("emoji", "status"))
shot("emoji-typed")
check("all of them are in its search field", lambda: json.loads(ipc("emoji", "status") or "{}").get("letters") == 5, lambda: ipc("emoji", "status"), 0)
check("letters typed right after the shortcut search for the emoji", lambda: text_of("rig.Writer") == "hi ", lambda: text_of("rig.Writer"))
hands.combo("enter")
check("Return puts it into the text", lambda: text_of("rig.Writer") == "hi \U0001F355", lambda: (text_of("rig.Writer"), clip()))
time.sleep(1)
check("the clipboard is as before", lambda: clip() == "mine", clip)
type_("a")
check("and typing goes on", lambda: text_of("rig.Writer").endswith("a"), lambda: (text_of("rig.Writer"), focused()))
hands.combo("cmd+ctrl+space")
check("the picker opens again", lambda: "quickintosh-emoji-picker" in layers(), layers)
time.sleep(0.5)
type_("cat")
hands.combo("cmd+a")
hands.combo("cmd+q")
time.sleep(1)
check("Cmd+Q in it does not quit the app", lambda: window("rig.Writer") and window("rig.Other"), frames_now)
ipc("rice", "closePanels")
hands.combo("esc")
check("Escape closes it", lambda: "quickintosh-emoji-picker" not in layers(), layers)
time.sleep(0.5)
put("alpha")
put("beta")
before = text_of("rig.Writer")
ipc("rice", "clipboard")
time.sleep(1.2)
type_("alp")
time.sleep(0.6)
shot("clipboard-typed")
hands.combo("enter")
check("an entry of the clipboard history goes into the text", lambda: text_of("rig.Writer") == before + "alpha", lambda: (before, text_of("rig.Writer"), clip()))
time.sleep(1)
ipc("rice", "clipboard")
time.sleep(1.2)
shot("clipboard-open")
hands.combo("enter")
check("Return takes the newest", lambda: text_of("rig.Writer") == before + "alphaalpha", lambda: (text_of("rig.Writer"), clip()))
time.sleep(1)
spotlight("12")
hands.combo("esc")
hands.combo("esc")
time.sleep(1)
writer.kill()
other.kill()
check("both are closed", lambda: not ask("clients"), frames_now)
time.sleep(0.5)

# --- the menus of an app, with the keyboard and with the mouse
APP, FILE, EDIT, WINDOW = 57, 94, 135, 190  # where they are in the menu bar, for an app called Rig


def choose(x, row):
    """Open a menu and choose its row (lines between do not count) with the keyboard."""
    hands.click(x, 16)
    wait(lambda: "quickshell:globalmenu" in layers())
    time.sleep(0.6)
    for _ in range(row):
        hands.combo("down")
        time.sleep(0.1)
    hands.combo("enter")
    wait(lambda: "quickshell:globalmenu" not in layers())
    time.sleep(0.5)


writer = start("rig.Writer", 600, 300, RIG_TEXT="1")
time.sleep(1)
type_("one")
choose(EDIT, 6)
choose(EDIT, 4)
check("Edit > Select All and Copy", lambda: clip() == "one", clip)
choose(EDIT, 3)
check("Cut", lambda: text_of("rig.Writer") == "", lambda: text_of("rig.Writer"))
choose(EDIT, 5)
check("Paste", lambda: text_of("rig.Writer") == "one", lambda: text_of("rig.Writer"))
choose(EDIT, 1)
check("Undo", lambda: text_of("rig.Writer") == "", lambda: text_of("rig.Writer"))
choose(EDIT, 2)
check("and Redo", lambda: text_of("rig.Writer") == "one", lambda: text_of("rig.Writer"))
hands.click(FILE, 16)
time.sleep(0.7)
hands.combo("right")
time.sleep(0.5)
shot("app-menu-edit")
hands.combo("esc")
time.sleep(0.5)
type_("s")
check("Escape closes a menu, and typing goes on", lambda: text_of("rig.Writer") == "ones", lambda: (text_of("rig.Writer"), layers()))
at = still("rig.Writer")
choose(WINDOW, 2)
check("Window > Zoom fills the display", lambda: near(frame("rig.Writer")[2:], (W - 22, H - BAR - 22), 16), lambda: frame("rig.Writer"))
choose(WINDOW, 2)
check("and puts it back", lambda: near(frame("rig.Writer"), at), lambda: (frame("rig.Writer"), at))

# --- the Apple menu is one of them
recent = OUT / "home/.local/share/recently-used.xbel"
kept = recent.read_text() if recent.exists() else None
recent.write_text('<xbel>\n  <bookmark href="file://' + str(OUT / "home/Documents/Zebra%20Report.txt") + '" visited="2099-01-01T00:00:00Z">\n</xbel>\n')


def open_menu(x=0):
    ipc("rice", "session") if not x else hands.click(x, 16)
    wait(lambda: MENU[bool(x)] in layers())
    time.sleep(0.8)


def press_until(key, there):
    """On a busy computer the keyboard comes later than the menu: what is pressed before that is the app's."""
    for _ in range(4):
        hands.combo(key)
        if wait(there, 1.5):
            return


def lit():
    """Whether a row of the Apple menu is blue."""
    from PIL import Image
    shot("pixel")
    menu = Image.open(OUT / "pixel.png").convert("RGB")
    return any(b > 220 and r < 40 and 120 < g < 170 for r, g, b in (menu.getpixel((205, y)) for y in range(40, 330)))


MENU = ("quickshell:applemenu", "quickshell:globalmenu")
open_menu()
press_until("right", lambda: MENU[1] in layers() and MENU[0] not in layers())
check("Right in the Apple menu goes to the menu with the name of the app", lambda: MENU[1] in layers() and MENU[0] not in layers(), layers)
time.sleep(0.6)
press_until("left", lambda: MENU[0] in layers() and MENU[1] not in layers())
check("and Left back to it", lambda: MENU[0] in layers() and MENU[1] not in layers(), layers)
time.sleep(0.8)
press_until("down", lit)
for _ in range(3):
    hands.combo("down")
    time.sleep(0.2)
time.sleep(0.5)
shot("recent-items-row")
hands.combo("right")
time.sleep(0.3)
shot("recent-items")
hands.combo("enter")
check("the keyboard opens one of the Recent Items", lambda: window("rig.Editor"), lambda: (frames_now(), layers()), 10)
check("and the menu is gone", lambda: MENU[0] not in layers(), layers)
hands.combo("cmd+q")
check("the editor closes", lambda: not window("rig.Editor"), frames_now)
recent.unlink() if kept is None else recent.write_text(kept)
open_menu()
hands.combo("left")
time.sleep(0.8)
hands.combo("right")
check("Left goes to the last menu, and Right back", lambda: MENU[0] in layers() and MENU[1] not in layers(), layers)
time.sleep(0.8)
hands.combo("esc")
check("Escape closes the Apple menu", lambda: not set(MENU) & set(layers()), layers)
time.sleep(0.5)
type_("k")
check("and the app has the keyboard again", lambda: text_of("rig.Writer") == "onesk", lambda: text_of("rig.Writer"))
hands.combo("backspace")

other = start("rig.Other", 300, 200)
time.sleep(1)
choose(APP, 1)
check("Hide in the menu of the app hides it", lambda: space("rig.Other") == "special:minimized", lambda: space("rig.Other"))
type_("x")
check("and the next app has the keyboard", lambda: text_of("rig.Writer") == "onesx", lambda: (focused(), text_of("rig.Writer")))
ipc("dock", "activateApp", "rig.other")
check("the Dock brings it back", lambda: focused() == "rig.Other", focused)
time.sleep(1)
choose(APP, 2)
check("Hide Others hides the others", lambda: space("rig.Writer") == "special:minimized" and space("rig.Other") == "1", lambda: (space("rig.Writer"), space("rig.Other")))
choose(APP, 3)
check("Quit quits it", lambda: not window("rig.Other"), frames_now)
writer.kill()
other.kill()
check("the menus leave nothing behind", lambda: not ask("clients"), frames_now)
time.sleep(0.5)

# --- a reply in the island. The island has the keyboard only for as long as somebody writes in it.
def banners_in(place):
    prefer("notifications", placement=place)


def reply_button(name):
    """The middle of the Reply button, which is a little less black than the card it is on."""
    from PIL import Image
    shot(name)
    card = Image.open(OUT / f"{name}.png").convert("RGB").crop((760, 40, 1160, 260))
    rows = {}
    for y in range(card.height):
        run = best = end = 0
        for x in range(card.width):
            red, green, blue = card.getpixel((x, y))
            run = run + 1 if 9 <= red <= 18 and red == green == blue else 0
            if run > best:
                best, end = run, x
        if best >= 30:
            rows[y] = end - best / 2
    if not rows:
        return None
    y = sorted(rows)[len(rows) // 2]
    return 760 + rows[y], 40 + y


def message(name, body):
    sent = Notification(name, "inline-reply", "Reply", body=body)
    time.sleep(1.2)
    return sent


def replied(sent):
    sent.answer()  # takes in what has arrived
    return [what for signal_name, number, what in sent.got if signal_name == "NotificationReplied" and number == sent.id]


def write_back(sent, name):
    at = reply_button(name)
    check(f"the island has a Reply button ({name})", lambda: at, lambda: (at, layers(), sent.got), 0)
    if at:
        hands.click(*at)
        time.sleep(0.8)


def focus_mode():
    return json.loads((OUT / "home/.config/quickintosh/shell-config.json").read_text()).get("session", {}).get("focus", False)


def use_with(apps):
    """Settings > Focus > When Using Apps, as its picker writes it."""
    first, *others = json.loads(SAVED.read_text())["focus"]["profiles"]
    prefer("focus", profiles=[{**first, "triggerApps": apps}, *others])


writer = start("rig.Writer", 600, 300, RIG_TEXT="1")
use_with("rig.Other.desktop")
check("a Focus for another app stays off", lambda: focus_mode() is False, focus_mode, 0)
use_with("rig.Other.desktop\nrig.Writer.desktop")
check("and one for the app in use goes on", lambda: focus_mode() is True, focus_mode)
use_with("")
check("and off again without it", lambda: focus_mode() is False, focus_mode)
banners_in("island")
hands.move(600, 700)
ipc("remind", "demo")
time.sleep(2.5)
shot("reminder")
check("a reminder rings in the island", lambda: ipc("remind", "ringing"), lambda: ipc("remind", "ringing"), 0)
hands.click(W / 2, 16)
check("and a click puts it away", lambda: not ipc("remind", "ringing"), lambda: ipc("remind", "ringing"))
time.sleep(1)
shot("reminder-gone")
hands.move(600, 700)
time.sleep(1)
anna = message("Anna Lee", "Lunch today?")
write_back(anna, "reply-card")
type_("see")
shot("reply-typed")
check("what is typed goes to the reply", lambda: text_of("rig.Writer") == "", lambda: text_of("rig.Writer"), 0)
hands.combo("volumeup")
time.sleep(0.5)
type_(" you")
message("Ben", "Are you there?")
type_(" at")
shot("reply-goes-on")
hands.combo("volumedown")
time.sleep(0.5)
type_(" one")
hands.combo("enter")
check("the volume and another message do not cut a reply short", lambda: replied(anna) == ["see you at one"], lambda: (anna.got, text_of("rig.Writer")))
time.sleep(0.8)
type_("a")
check("once it is sent the window has the keyboard", lambda: text_of("rig.Writer") == "a", lambda: (text_of("rig.Writer"), focused()))
hands.move(600, 700)
time.sleep(6)
carla = message("Carla", "Tea?")
write_back(carla, "reply-escape")
type_("no")
hands.combo("esc")
time.sleep(0.6)
type_("b")
check("Escape leaves a reply", lambda: text_of("rig.Writer") == "ab" and not replied(carla), lambda: (text_of("rig.Writer"), carla.got))
hands.move(600, 700)
time.sleep(6)
dora = message("Dora", "Cake?")
write_back(dora, "reply-elsewhere")
type_("no")
x, y, w, h = still("rig.Writer")
hands.click(x + w / 2, y + h - 40)
time.sleep(0.8)
type_("c")
check("so does a click on a window", lambda: text_of("rig.Writer") == "abc" and not replied(dora), lambda: (text_of("rig.Writer"), dora.got))
# What is under the pointer is being read: it stays, also when the volume has shown in between.
hands.move(600, 700)
time.sleep(6)
message("Emil", "Under the pointer")
hands.move(W / 2, 20)
time.sleep(9)
there = reply_button("island-held")
check("a notification in the island stays under the pointer", lambda: there, lambda: there, 0)
hands.combo("volumeup")
time.sleep(0.6)
shot("island-volume")
time.sleep(5)
there = reply_button("island-held-on")
check("and comes back after the volume", lambda: there, lambda: there, 0)
hands.move(600, 700)
time.sleep(8)
there = reply_button("island-left")
check("and goes once the pointer has left", lambda: not there, lambda: there, 0)
banners_in("corner")
writer.kill()
check("the replies leave nothing behind", lambda: not ask("clients"), frames_now)
time.sleep(0.5)

# --- Stage Manager: one app on the desktop, the others in a rail beside it
RAIL = "special:qistage_1"


def stage():
    return {name: space(name) for name in ("rig.One", "rig.Two", "rig.Three") if window(name)}


def shown_over():
    return ask("monitors")[0]["specialWorkspace"]["name"]


one, two, three = (start(name, 500, 360) for name in ("rig.One", "rig.Two", "rig.Three"))
for number, name in enumerate(("rig.One", "rig.Two", "rig.Three")):  # side by side, for Mission Control below
    lay(name, 200 + 560 * number, 300, 500, 360)
prefer("stageManager", enabled=True)
check("Stage Manager keeps the app in use", lambda: stage() == {"rig.One": RAIL, "rig.Two": RAIL, "rig.Three": "1"}, stage)
time.sleep(1)
shot("stage")
address = window("rig.One")["address"]
lua(f"hl.dispatch(hl.dsp.focus({{ window = 'address:{address}' }}))")
check("an app of the rail that comes to the front by itself takes the stage", lambda: stage() == {"rig.One": "1", "rig.Two": RAIL, "rig.Three": RAIL}
      and not shown_over() and focused() == "rig.One", lambda: (stage(), shown_over(), focused()))
time.sleep(1)
ipc("rice", "closePanels")
hands.combo("f11")
time.sleep(1.5)
check("Show Desktop shows the desktop", lambda: stage() == {"rig.One": "special:desktop_reveal", "rig.Two": RAIL, "rig.Three": RAIL}, stage, 0)
shot("stage-desktop")
hands.combo("f11")
check("and brings the app back", lambda: stage().get("rig.One") == "1" and focused() == "rig.One", lambda: (stage(), focused()))
time.sleep(1)
hands.click(66, H / 2 - 42)
check("a click in the rail changes the stage", lambda: stage().get("rig.One") == RAIL and stage().get(focused()) == "1", lambda: (stage(), focused()))
time.sleep(1)
check("and does not show the desktop", lambda: "special:desktop_reveal" not in stage().values() and holds("not MACOS_REVEAL.is_active()"), stage, 0)
lua(f"hl.dispatch(hl.dsp.focus({{ window = 'address:{address}' }}))")
check("the first app is on the stage again", lambda: stage() == {"rig.One": "1", "rig.Two": RAIL, "rig.Three": RAIL}, stage)
time.sleep(1)
CHOOSER = "org.quickintosh.Finder.FileChooser"
chooser = start(CHOOSER, 400, 300)
time.sleep(1.5)
check("the dialog to open a file leaves its app where it is", lambda: stage().get("rig.One") == "1" and space(CHOOSER) == "1",
      lambda: (stage(), space(CHOOSER)), 0)
address = window("rig.Two")["address"]
lua(f"hl.dispatch(hl.dsp.focus({{ window = 'address:{address}' }}))")
check("and goes to the rail with it", lambda: stage() == {"rig.One": RAIL, "rig.Two": "1", "rig.Three": RAIL} and space(CHOOSER) == RAIL,
      lambda: (stage(), space(CHOOSER)))
time.sleep(1)
address = window("rig.One")["address"]
lua(f"hl.dispatch(hl.dsp.focus({{ window = 'address:{address}' }}))")
check("and back", lambda: stage() == {"rig.One": "1", "rig.Two": RAIL, "rig.Three": RAIL} and space(CHOOSER) == "1",
      lambda: (stage(), space(CHOOSER)))
chooser.kill()
wait(lambda: not window(CHOOSER))
time.sleep(1)
ipc("workspaces", "open")
check("Mission Control shows the apps of the rail too", lambda: overview() and set(stage().values()) == {"1"}, lambda: (overview(), stage()), 2)
time.sleep(1)
shot("stage-mission-control")
hands.click(W / 2, H / 2)
check("a click there on an app of the rail puts it on the stage", lambda: not overview() and focused() == "rig.Two" and not shown_over()
      and stage() == {"rig.One": RAIL, "rig.Two": "1", "rig.Three": RAIL}, lambda: (overview(), focused(), stage(), shown_over()))
time.sleep(1)
check("where it stays, with the keyboard", lambda: typed("rig.Two", "a") and stage().get("rig.Two") == "1" and not shown_over(), lambda: (focused(), stage(), shown_over()))
hands.combo("cmd+tab")
check("a quick Cmd+Tab brings the app before it", lambda: focused() == "rig.One" and stage() == {"rig.One": "1", "rig.Two": RAIL, "rig.Three": RAIL},
      lambda: (focused(), stage()))
time.sleep(1)
check("and that one stays", lambda: focused() == "rig.One" and stage().get("rig.One") == "1" and not shown_over(), lambda: (focused(), stage(), shown_over()), 0)
hands.combo("ctrl+up")
check("Ctrl+Up opens the same Mission Control", lambda: overview() and holds("not MACOS_EXPOSE.is_active()"), layers)
time.sleep(1)
hands.combo("ctrl+up")
check("and closes it", lambda: not overview() and stage().get("rig.One") == "1", lambda: (layers(), stage()))
time.sleep(1)
one.kill()
check("after the last window is closed the next app has the keyboard", lambda: list(stage().values()).count("1") == 1 and stage().get(focused()) == "1",
      lambda: (stage(), focused()))
time.sleep(1)
prefer("stageManager", enabled=False)
check("without Stage Manager all are back", lambda: set(stage().values()) == {"1"}, stage)
two.kill()
three.kill()
check("the stage is empty", lambda: not ask("clients"), frames_now)
time.sleep(0.5)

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
check("a snapped window leaves the menu bar free", lambda: near(frame("rig.One")[:2], (10, BAR + 10)),
      lambda: (focused(), frames_now(), layers()))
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
# Nine windows: the cells are smaller than Settings gets.
was = frame("org.quickintosh.Settings")
many = [start(f"rig.Many{i}") for i in range(7)]
hands.combo("ctrl+up")
time.sleep(1)
shot("expose-settings")
check("Settings is in Mission Control", lambda: not near(frame("org.quickintosh.Settings"), was), frames_now)
check("below the menu bar", lambda: frame("org.quickintosh.Settings")[1] >= BAR, lambda: frame("org.quickintosh.Settings"))
x, y, w, h = frame("org.quickintosh.Settings")
hands.click(x + w / 2, y + h / 3)
check("a click there chooses it", lambda: focused() == "org.quickintosh.Settings" and holds("not MACOS_EXPOSE.is_active()"), focused)
check("as large as before", lambda: near(frame("org.quickintosh.Settings"), was), lambda: (frame("org.quickintosh.Settings"), was))
for other in many:
    other.kill()
check("the others are gone", lambda: not [c for c in ask("clients") if c["class"].startswith("rig.Many")], frames_now)
time.sleep(0.5)
settings = SHELL.replace("shell.qml", "settings.qml")
pages = state("settingsWindow", settings).get("pages", [])
check("Settings has its pages", lambda: len(pages) > 40, lambda: pages)
for look in ("", "-light"):
    if look:
        ipc("rice", "theme")
        time.sleep(1.5)
    for page in pages:
        ipc("settingsWindow", "navigate", page, of=settings)
        now = {}

        def loaded():
            now.update(state("settingsWindow", settings))
            return now.get("loaded") and not now.get("error")
        if not wait(loaded, 6):
            check(f"Settings: {page}{look}", lambda: False, lambda: {k: v for k, v in now.items() if k != "pages"})
        time.sleep(0.5)
        shot(f"settings-{page}{look}")
ipc("rice", "theme")
spoken = CONFIG.read_text()
for language in ("es", "pt_BR"):
    config = json.loads(spoken)
    CONFIG.write_text(json.dumps(config | {"general": {**config.get("general", {}), "language": language}}))
    check(f"Settings speaks the language ({language})", lambda: window("org.quickintosh.Settings")["title"] != "Settings", lambda: window("org.quickintosh.Settings"))
    for page in ("general", "language", "datetime", "focus", "mouse", "displays", "login", "users"):
        if page in pages:
            ipc("settingsWindow", "navigate", page, of=settings)
            time.sleep(1)
            shot(f"settings-{page}-{language}")
    ipc("settingsWindow", "navigate", "language", of=settings)
    time.sleep(1)
    x, y, w, h = frame("org.quickintosh.Settings")
    hands.click(x + w - 70, y + 120)
    time.sleep(0.8)
    shot(f"settings-menu-{language}")
    hands.combo("esc")
    time.sleep(0.4)
CONFIG.write_text(spoken)
check("and English again", lambda: titled("Settings"), frames_now)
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
time.sleep(0.5)
hands.click(200, H / 2)
check("the desktop once more", lambda: str(space("rig.One")).startswith("special:"), lambda: space("rig.One"))
time.sleep(0.8)
hands.hold("cmd")
hands.combo("tab")
time.sleep(0.8)
shot("switcher-desktop")
check("the windows stay aside while the app switcher is open", lambda: str(space("rig.One")).startswith("special:"), lambda: space("rig.One"), 0)
hands.hold("cmd", False)
check("and the chosen one comes back", lambda: space("rig.One") == "1" and focused() == "rig.One", lambda: (space("rig.One"), focused()))
time.sleep(0.5)
hands.click(200, H / 2)
check("the desktop a last time", lambda: str(space("rig.One")).startswith("special:"), lambda: space("rig.One"))
time.sleep(0.8)
hands.combo("cmd+tab")
check("a quick Cmd+Tab goes back to the app as well", lambda: space("rig.One") == "1" and focused() == "rig.One", lambda: (space("rig.One"), focused()))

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


def hint():
    """Whether the password field says "Enter Password", as it does while it is empty."""
    from PIL import Image
    shot("pixel")
    return Image.open(OUT / "pixel.png").convert("L").crop((900, 955, 1000, 975)).getextrema()[1] > 150


check("nor the password: it is still empty", hint)
hands.combo("a")
check("a letter does", lambda: not hint())
hands.combo("backspace")
check("the shell has no complaints", lambda: not complaints((OUT / "shell.log").read_text()),
      lambda: "\n      ".join(complaints((OUT / "shell.log").read_text())))
hands.close()
finish("shell")
