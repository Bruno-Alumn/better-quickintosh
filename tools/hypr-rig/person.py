"""What the drives share: look at the Hyprland of this session, and use it the way a person does."""
import importlib.util
import json
import os
import pathlib
import subprocess
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
OUT = pathlib.Path(sys.argv[1])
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


def check(what, test, found=lambda: "", seconds=4.0):
    if wait(test, seconds):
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


def start(name, width=500, height=360, **env):
    p = subprocess.Popen([sys.executable, str(HERE / "window.py"), name, str(width), str(height)],
                         stdout=(OUT / f"{name}.keys").open("w"), stderr=(OUT / f"{name}.err").open("w"), env={**os.environ, **env})
    check(f"{name} opens", lambda: window(name))
    still(name)
    return p


def clicks_of(name):
    return [line[6:] for line in (OUT / f"{name}.keys").read_text().splitlines() if line.startswith("click ")]


def keys_of(name):
    return [line[4:] for line in (OUT / f"{name}.keys").read_text().splitlines() if line.startswith("key ")]


def focused():
    return (ask("activewindow") or {}).get("class")


def space(name):
    w = window(name)
    return w and w["workspace"]["name"]


def frames_now():
    return {c["class"]: (*c["at"], *c["size"]) for c in ask("clients")}


class Hands:
    """A keyboard and a mouse for a display of W x H."""

    def __init__(self, W, H):
        os.environ["BQ_W"], os.environ["BQ_H"] = str(W), str(H)
        spec = importlib.util.spec_from_file_location("bq_input", HERE.parent / "bq-input.py")
        self.bq = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.bq)
        self.dev = self.bq.Dev()
        self.keys, self.combo, self.move, self.close = self.bq.KEYS, self.dev.combo, self.dev.move, self.dev.close
        check("the keyboard and mouse are there", lambda: any("bq-input" in k["name"] for k in ask("devices")["keyboards"]),
              lambda: ctl("devices"))

    def hold(self, key, down=True):
        self.dev.key(self.keys[key], down)

    def click(self, x, y, button="left"):
        self.move(x, y)
        self.dev.button(button, True)
        self.dev.button(button, False)

    def pull(self, x, y, x2, y2):
        """Press the left button at one place and let it go at another."""
        self.move(x, y)
        self.dev.button("left", True)
        for i in range(1, 11):
            self.move(x + (x2 - x) * i / 10, y + (y2 - y) * i / 10)
        self.dev.button("left", False)

    def carry(self, x, y, x2, y2):
        """Drag what is under the pointer, such as a file, and let it go there."""
        self.move(x, y)
        time.sleep(0.2)
        self.dev.button("left", True)
        time.sleep(0.2)
        for i in range(1, 21):
            self.move(x + (x2 - x) * i / 20, y + (y2 - y) * i / 20)
            time.sleep(0.03)
        time.sleep(0.5)
        self.dev.button("left", False)

    def drag(self, x, y, x2, y2, to_edge=False):
        """Move the window under the pointer with Cmd+drag; at an edge, until it shows where it will go. Returns where windows were before it is let go."""
        self.move(x, y)
        self.hold("cmd")
        self.dev.button("left", True)
        for i in range(1, 21):
            self.move(x + (x2 - x) * i / 20, y + (y2 - y) * i / 20)
        if to_edge:
            check("the edge shows where the window will go", preview)
        during = frames_now()
        self.dev.button("left", False)
        self.hold("cmd", False)
        return during


def preview():
    """Whether the edge of the display shows a place for the window that is dragged."""
    try:
        return '"visible":true' in open(os.environ["XDG_RUNTIME_DIR"] + "/sequoia-snap-preview.json").read()
    except OSError:
        return False


def config_loads():
    """Asked right after a reload: any eval or dispatch empties the list of errors."""
    ctl("reload")
    time.sleep(1)
    errors = ctl("configerrors")
    check("the config loads without an error", lambda: errors in ("", "no errors"), lambda: errors)
    check("the plugin is loaded", lambda: "macos-topbar-ceiling" in ctl("plugin", "list"), lambda: ctl("plugin", "list"))


def finish(what):
    print(f"{what}: {len(failed)} problems")
    sys.exit(1 if failed else 0)
