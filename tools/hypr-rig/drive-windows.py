#!/usr/bin/env python3
"""drive-windows.py OUT: windows, snapping, overviews and displays, with a stand-in for the menu bar."""
import signal
import subprocess
import sys
import time

from person import (HERE, OUT, Hands, ask, check, clicks_of, config_loads, ctl, finish, focused, frame, frames_now, holds, lua, near,
                    preview, shot, space, start, still, window)

BAR = 30

config_loads()
print(f"      {len(ask('binds'))} bindings, {ctl('version').splitlines()[0]}")

bar = subprocess.Popen([sys.executable, str(HERE / "bar.py"), str(BAR)], stdout=subprocess.DEVNULL,
                       stderr=(OUT / "bar.err").open("w"))
check("the menu bar has its place", lambda: ask("monitors")[0]["reserved"][1] == BAR, lambda: ask("monitors")[0]["reserved"])
screen = ask("monitors")[0]
W, H = screen["width"] / screen["scale"], screen["height"] / screen["scale"]
hands = Hands(W, H)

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

hands.combo("cmd+m")
check("Cmd+M minimizes", lambda: space("rig.One") == "special:minimized", lambda: space("rig.One"))
check("and the window left gets the keyboard", lambda: focused() == "rig.Two", focused)
lua(f"hl._quickintoshWM.activate('{window('rig.One')['address']}')")
check("activate brings it back", lambda: focused() == "rig.One" and space("rig.One") == "1", focused)
hands.combo("cmd+tab")
check("Cmd+Tab goes to the other app", lambda: focused() == "rig.Two", focused)
hands.combo("cmd+tab")
check("and back", lambda: focused() == "rig.One", focused)
hands.combo("cmd+h")
check("Cmd+H hides", lambda: str(space("rig.One")).startswith("special:"), lambda: space("rig.One"))
lua(f"hl._quickintoshMacState.unhide('{window('rig.One')['address']}')")
check("a click in the Dock shows it again", lambda: space("rig.One") == "1", lambda: space("rig.One"))

# --- snapping: 10 px around and between
before = still("rig.One")
fill = (10, BAR + 10, W - 20, H - BAR - 20)
half = (W - 30) // 2
hands.combo("ctrl+super+left")
check("Ctrl+Option+Left fills the left half", lambda: near(frame("rig.One"), (10, BAR + 10, half, fill[3])), lambda: frame("rig.One"))
hands.combo("ctrl+super+right")
check("and the right one", lambda: near(frame("rig.One"), (20 + half, BAR + 10, half, fill[3])), lambda: frame("rig.One"))
hands.combo("ctrl+super+return")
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
during = hands.drag(400, 300, 420, 60)["rig.One"]
check("a dragged window stops at the menu bar while it is held", lambda: BAR <= during[1] <= BAR + 1, lambda: during)
check("and moved with the pointer", lambda: near(during[:1], (220,), 12), lambda: during)
still("rig.One")
lua(f"hl.dispatch(hl.dsp.window.move({{ x = 200, y = 200, exact = true, window = 'address:{address}' }}))")
still("rig.One")
hands.drag(400, 300, 2, H / 2, to_edge=True)
check("dropped at the left edge it fills that half", lambda: near(frame("rig.One"), (10, BAR + 10, half, fill[3])), lambda: frame("rig.One"))
shot("edge")

lua(f"hl.dispatch(hl.dsp.window.move({{ x = 200, y = 200, exact = true, window = 'address:{address}' }}))")
put = still("rig.One")
seen = len(clicks_of("rig.One"))
middle = (put[0] + put[2] / 2, put[1] + put[3] / 2)
hands.hold("cmd")
hands.click(*middle)
hands.hold("shift")
hands.click(*middle)
hands.hold("shift", False)
hands.hold("cmd", False)
check("Cmd+click reaches the app as Ctrl+click, with Shift too", lambda: clicks_of("rig.One")[seen:] == ["4", "5"], lambda: clicks_of("rig.One"))
check("and leaves the window where it is", lambda: near(frame("rig.One"), put), lambda: frame("rig.One"))
hands.drag(*middle, middle[0] + 60, middle[1] + 40)
still("rig.One")
check("Cmd+drag is not a click", lambda: clicks_of("rig.One")[seen:] == ["4", "5"] and not near(frame("rig.One"), put), lambda: clicks_of("rig.One"))

# --- overviews
two = start("rig.Two", 420, 300)
frames = {n: still(n) for n in ("rig.One", "rig.Two")}
lua("MACOS_EXPOSE.toggle()")
check("Expose shows every window", lambda: holds("MACOS_EXPOSE.is_active()") and frame("rig.One") != frames["rig.One"])
shot("expose")
lua("MACOS_EXPOSE.exit(nil)")
check("and puts them back", lambda: all(near(frame(n), f) for n, f in frames.items()), frames_now)
seen = len(clicks_of("rig.One"))
lua("MACOS_EXPOSE.toggle()")
thumb = still("rig.One")
hands.click(thumb[0] + thumb[2] / 2, thumb[1] + thumb[3] / 2)
check("a click on a window there chooses it", lambda: not holds("MACOS_EXPOSE.is_active()") and focused() == "rig.One", focused)
check("and the app gets nothing of it", lambda: len(clicks_of("rig.One")) == seen, lambda: clicks_of("rig.One"))
check("which leaves the windows as they were", lambda: all(near(frame(n), f) for n, f in frames.items()), frames_now)

lua("MACOS_REVEAL.toggle()")
check("Show Desktop puts them aside", lambda: all(str(space(n)).startswith("special:") for n in frames), frames_now)
lua("MACOS_REVEAL.toggle()")
check("and brings them back", lambda: all(space(n) == "1" and near(frame(n), f) for n, f in frames.items()), frames_now)

lua(f"hl._quickintoshWM.zoom('{window('rig.Two')['address']}', false)")
check("the green button makes it large", lambda: frame("rig.Two")[2] > W * 0.9 and frame("rig.Two")[1] >= BAR, lambda: frame("rig.Two"))
still("rig.Two")
lua(f"hl._quickintoshWM.zoom('{window('rig.Two')['address']}', false)")
check("and small again", lambda: near(frame("rig.Two"), frames["rig.Two"]), lambda: frame("rig.Two"))

# --- an app that makes its own window large, as with a double-click on its title bar
big = start("rig.Big", 640, 420, RIG_BAR="1")
home = still("rig.Big")
size = lambda: (window("rig.Big")["fullscreen"], frame("rig.Big"))
big.send_signal(signal.SIGWINCH)
check("an app can maximize its window", lambda: window("rig.Big")["fullscreen"] == 1 and frame("rig.Big")[2] > W * 0.9, size)
large = still("rig.Big")
hands.carry(W / 2 - 200, H / 2, W / 2 + 200, H / 2 + 120)
time.sleep(0.3)
check("text selected in it leaves it large", lambda: window("rig.Big")["fullscreen"] == 1 and near(frame("rig.Big"), large), size)
hands.carry(W / 2, large[1] + 20, W / 2 + 90, large[1] + 220)
check("dragged by its title bar it has its own size again", lambda: window("rig.Big")["fullscreen"] == 0 and near(frame("rig.Big")[2:], home[2:]), size)
moved = still("rig.Big")
check("and is where it was let go", lambda: moved[1] > large[1] + 120, size)
big.send_signal(signal.SIGWINCH)
check("it can do so again", lambda: window("rig.Big")["fullscreen"] == 1, size)
still("rig.Big")
hands.move(W / 2, large[1] + 20)
time.sleep(0.2)
hands.dev.button("left", True)
time.sleep(0.2)
for i in range(1, 21):
    hands.move(W / 2 + (2 - W / 2) * i / 20, large[1] + 20 + (H / 2 - large[1] - 20) * i / 20)
    time.sleep(0.03)
check("dragged to the edge it shows where it will go", preview)
hands.dev.button("left", False)
check("and fills that half", lambda: near(frame("rig.Big"), (10, BAR + 10, half, fill[3])), size)
big.kill()
check("it is gone", lambda: window("rig.Big") is None)

# --- full screen, and an app that knows only X11
three = start("rig.Three", 640, 420, GDK_BACKEND="x11")
check("an X11 window", lambda: window("rig.Three")["xwayland"], lambda: window("rig.Three"))
check("floats", lambda: window("rig.Three")["floating"])
check("below the menu bar, whole", lambda: frame("rig.Three")[1] >= BAR and frame("rig.Three")[1] + frame("rig.Three")[3] <= H, lambda: frame("rig.Three"))
check("it has the keyboard", lambda: focused() == "rig.Three", focused)
for name, app in (("rig.Three", three), ("rig.Two", two)):
    kind = "X11" if app is three else "Wayland"
    lua(f"hl.dispatch(hl.dsp.focus({{ window = 'address:{window(name)['address']}' }}))")
    home = still(name)
    app.send_signal(signal.SIGHUP)
    check(f"{kind}: full screen covers the menu bar", lambda: near(frame(name), (0, 0, W, H), 1), lambda: frame(name))
    still(name)
    app.send_signal(signal.SIGHUP)
    check(f"{kind}: and back where it was", lambda: near(frame(name), home), lambda: (frame(name), home))
    still(name)
    hands.combo("ctrl+super+left")
    check(f"{kind}: snaps", lambda: near(frame(name), (10, BAR + 10, half, fill[3])), lambda: frame(name))
    hands.combo("cmd+m")
    check(f"{kind}: Cmd+M minimizes", lambda: space(name) == "special:minimized", lambda: space(name))
    lua(f"hl._quickintoshWM.activate('{window(name)['address']}')")
    check(f"{kind}: and it comes back in its place", lambda: space(name) == "1" and near(frame(name), (10, BAR + 10, half, fill[3])),
          lambda: (space(name), frame(name)))
    app.send_signal(signal.SIGUSR1)
    check(f"{kind}: it can minimize itself", lambda: space(name) == "special:minimized", lambda: space(name))
    lua(f"hl._quickintoshWM.restore('{window(name)['address']}')")
    check(f"{kind}: and comes back with the keyboard", lambda: focused() == name, focused)
hands.combo("cmd+tab")
check("Cmd+Tab goes from Wayland to X11", lambda: focused() == "rig.Three", focused)
hands.combo("cmd+q")
check("Cmd+Q quits an X11 app", lambda: window("rig.Three") is None)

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

# A shell that asks for a picture of a window that just closed must not be disconnected for it.
answer = subprocess.run(["python3", str(HERE / "capture.py")], capture_output=True, text=True)
check("a picture of a window that is gone fails, and only that", lambda: answer.stdout == "failed\n", lambda: answer.stdout + answer.stderr)

config_loads()
lua(f"hl.dispatch(hl.dsp.focus({{ window = 'address:{window('rig.Two')['address']}' }}))")
check("the window to quit has the keyboard", lambda: focused() == "rig.Two", focused)
hands.combo("cmd+q")
check("Cmd+Q quits the app", lambda: window("rig.Two") is None, lambda: frame("rig.Two"))
check("and leaves the other", lambda: window("rig.One"))
hands.close()
for p in (one, two, bar):
    p.kill()
finish("windows")
