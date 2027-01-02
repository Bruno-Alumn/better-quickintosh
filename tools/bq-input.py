#!/usr/bin/env python3
"""Synthetic pointer/keyboard input for testing the desktop over SSH.

Creates a temporary uinput device (needs rw on /dev/uinput, which logind
grants the seat user), replays actions, then removes the device.

Actions (one per line on stdin, or as argv joined by ';'):
  move X Y            absolute pointer move, logical px of the (single) output
  click X Y [btn]     btn = left|right|middle (default left)
  dclick X Y
  down X Y / up X Y   press/release left at X Y (for drags)
  scroll X Y N        N wheel notches (negative = up)
  key COMBO...        e.g. key alt+space   key Return   key ctrl+shift+t
  hold KEY / release KEY   e.g. hold cmd; key tab; key tab; release cmd
  type TEXT           letters, digits and spaces only (layout independent)
  sleep MS
  expect CLASS        abort unless the focused window has this class (use before typing)

Every action is checked before the first one runs, so a typo can't stop a script halfway
with a button or key held down.

Key names follow the physical (US) keyboard: `cmd` is the left Alt key, which this setup maps
to Command, and `masculine` (or `grave`) is the key above Tab, used by Cmd+`.

Env: BQ_W / BQ_H = logical output size (default: the focused monitor of `hyprctl monitors`).
BQ_UINPUT = another path of the uinput device.
"""
import fcntl, json, os, struct, subprocess, sys, time

UI_SET_EVBIT, UI_SET_KEYBIT, UI_SET_RELBIT, UI_SET_ABSBIT = 0x40045564, 0x40045565, 0x40045566, 0x40045567
UI_DEV_CREATE, UI_DEV_DESTROY = 0x5501, 0x5502
EV_SYN, EV_KEY, EV_REL, EV_ABS = 0, 1, 2, 3
ABS_X, ABS_Y, REL_WHEEL = 0, 1, 8
BTN = {"left": 0x110, "right": 0x111, "middle": 0x112}
AMAX = 32767

KEYS = {"esc": 1, "minus": 12, "equal": 13, "backspace": 14, "tab": 15, "return": 28, "enter": 28,
        "space": 57, "capslock": 58, "comma": 51, "dot": 52, "period": 52, "slash": 53,
        "up": 103, "left": 105, "right": 106, "down": 108, "home": 102, "end": 107,
        "pageup": 104, "pagedown": 109, "delete": 111, "print": 99,
        "ctrl": 29, "control": 29, "shift": 42, "alt": 56, "super": 125, "meta": 125, "cmd": 56,
        "grave": 41, "masculine": 41, "insert": 110,
        "altgr": 100, "rctrl": 97, "rshift": 54}
for i, c in enumerate("qwertyuiop"): KEYS[c] = 16 + i
for i, c in enumerate("asdfghjkl"): KEYS[c] = 30 + i
for i, c in enumerate("zxcvbnm"): KEYS[c] = 44 + i
for i, c in enumerate("1234567890"): KEYS[c] = 2 + i
for i in range(1, 11): KEYS[f"f{i}"] = 58 + i
KEYS["f11"], KEYS["f12"] = 87, 88
KEYS["mute"], KEYS["volumedown"], KEYS["volumeup"] = 113, 114, 115
KEYS["nextsong"], KEYS["playpause"], KEYS["previoussong"] = 163, 164, 165


def output_size():
    if os.environ.get("BQ_W") and os.environ.get("BQ_H"):
        return float(os.environ["BQ_W"]), float(os.environ["BQ_H"])
    return logical_size(json.loads(subprocess.check_output(["hyprctl", "-j", "monitors"])))


def logical_size(mons):
    """Logical size of the focused monitor. hyprctl reports the unrotated panel size."""
    if not mons:
        raise SystemExit("bq-input: no active monitor (set BQ_W and BQ_H)")
    m = next((x for x in mons if x.get("focused")), mons[0])
    w, h = m["width"], m["height"]
    if (m.get("transform") or 0) % 2:
        w, h = h, w
    s = m.get("scale") or 1
    return w / s, h / s


class Dev:
    def __init__(self):
        self.w, self.h = output_size()  # before creating the device: this can fail
        self.fd = os.open(os.environ.get("BQ_UINPUT", "/dev/uinput"), os.O_WRONLY | os.O_NONBLOCK)
        for ev in (EV_KEY, EV_REL, EV_ABS, EV_SYN):
            fcntl.ioctl(self.fd, UI_SET_EVBIT, ev)
        for code in set(KEYS.values()) | set(BTN.values()):
            fcntl.ioctl(self.fd, UI_SET_KEYBIT, code)
        fcntl.ioctl(self.fd, UI_SET_RELBIT, REL_WHEEL)
        fcntl.ioctl(self.fd, UI_SET_ABSBIT, ABS_X)
        fcntl.ioctl(self.fd, UI_SET_ABSBIT, ABS_Y)
        name = b"bq-input virtual tablet".ljust(80, b"\0")
        absmax = [0] * 64; absmax[ABS_X] = AMAX; absmax[ABS_Y] = AMAX
        user_dev = name + struct.pack("HHHHI", 3, 0x1234, 0x5678, 1, 0) + struct.pack("64i", *absmax) + struct.pack("192i", *([0] * 192))
        os.write(self.fd, user_dev)
        fcntl.ioctl(self.fd, UI_DEV_CREATE)
        time.sleep(0.35)  # let libinput/Hyprland pick the device up

    def ev(self, t, c, v):
        os.write(self.fd, struct.pack("llHHi", 0, 0, t, c, v))

    def syn(self):
        self.ev(EV_SYN, 0, 0)

    def move(self, x, y):
        self.ev(EV_ABS, ABS_X, round(float(x) / self.w * AMAX))
        self.ev(EV_ABS, ABS_Y, round(float(y) / self.h * AMAX))
        self.syn(); time.sleep(0.03)

    def button(self, btn, down):
        self.ev(EV_KEY, BTN[btn], 1 if down else 0); self.syn(); time.sleep(0.03)

    def key(self, code, down):
        self.ev(EV_KEY, code, 1 if down else 0); self.syn(); time.sleep(0.012)

    def combo(self, spec):
        codes = [KEYS[p.lower()] for p in spec.split("+")]
        for c in codes: self.key(c, True)
        for c in reversed(codes): self.key(c, False)

    def type(self, text):
        for ch in text:
            if ch == " ": self.combo("space")
            elif ch.isdigit() or (ch.isalpha() and ch.lower() in KEYS):
                self.combo(("shift+" if ch.isupper() else "") + ch.lower())
            else:
                raise SystemExit(f"type: unsupported char {ch!r} (use clipboard paste)")

    def close(self):
        time.sleep(0.05)
        fcntl.ioctl(self.fd, UI_DEV_DESTROY); os.close(self.fd)


# action -> (min args, max args); None = any number
ARITY = {"move": (2, 2), "click": (2, 3), "dclick": (2, 3), "down": (2, 2), "up": (2, 2),
         "scroll": (3, 3), "key": (1, None), "hold": (1, 1), "release": (1, 1),
         "type": (1, None), "sleep": (1, 1), "expect": (1, None)}


def parse(lines):
    """[(op, args, rest-of-line)], or SystemExit naming the bad line."""
    out = []
    for n, line in enumerate(lines, 1):
        a = line.strip().split(None, 1)
        if not a:
            continue
        op, rest = a[0], (a[1] if len(a) > 1 else "")
        p = rest.split()

        def bad(why):
            raise SystemExit(f"bq-input: action {n} ({line.strip()!r}): {why}")

        if op not in ARITY:
            bad("unknown action")
        lo, hi = ARITY[op]
        if len(p) < lo or (hi is not None and len(p) > hi):
            bad("wrong number of arguments")
        try:
            if op in ("move", "click", "dclick", "down", "up", "scroll"):
                float(p[0]), float(p[1])
            if op == "scroll":
                int(p[2])
            if op == "sleep" and int(p[0]) < 0:
                bad("negative time")
        except ValueError:
            bad("not a number")
        if op in ("click", "dclick") and len(p) > 2 and p[2] not in BTN:
            bad(f"unknown button (use {', '.join(BTN)})")
        if op in ("key", "hold", "release"):
            for combo in p:
                for name in combo.split("+"):
                    if name.lower() not in KEYS:
                        bad(f"unknown key {name!r}")
        if op == "type":
            for ch in rest:
                if ch != " " and ch.lower() not in KEYS:
                    bad(f"unsupported character {ch!r} (use clipboard paste)")
        out.append((op, p, rest))
    return out


def run(lines):
    actions = parse(lines)
    d = Dev()
    held = []
    try:
        for op, p, rest in actions:
            if op == "move": d.move(p[0], p[1])
            elif op in ("click", "dclick"):
                d.move(p[0], p[1]); btn = p[2] if len(p) > 2 else "left"
                for _ in range(2 if op == "dclick" else 1):
                    d.button(btn, True); d.button(btn, False)
            elif op == "down": d.move(p[0], p[1]); d.button("left", True)
            elif op == "up": d.move(p[0], p[1]); d.button("left", False)
            elif op == "scroll":
                d.move(p[0], p[1]); n = int(p[2])
                for _ in range(abs(n)):
                    d.ev(EV_REL, REL_WHEEL, -1 if n > 0 else 1); d.syn(); time.sleep(0.03)
            elif op == "key":
                for c in p: d.combo(c)
            elif op in ("hold", "release"):
                for name in p[0].split("+"):
                    code = KEYS[name.lower()]
                    d.key(code, op == "hold")
                    if op == "hold": held.append(code)
                    elif code in held: held.remove(code)
            elif op == "type": d.type(rest)
            elif op == "sleep": time.sleep(int(p[0]) / 1000)
            elif op == "expect":
                aw = json.loads(subprocess.check_output(["hyprctl", "-j", "activewindow"]) or b"{}")
                if aw.get("class") != rest.strip():
                    raise SystemExit(f"expect: focused window is {aw.get('class')!r}, not {rest.strip()!r}; aborting")
    finally:
        for code in reversed(held): d.key(code, False)
        d.close()


if __name__ == "__main__":
    lines = " ".join(sys.argv[1:]).split(";") if len(sys.argv) > 1 else sys.stdin.read().splitlines()
    run(lines)
