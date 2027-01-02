"""window.py CLASS WIDTH HEIGHT: a GTK window. It minimizes itself when it gets SIGUSR1, goes to full
screen and back when it gets SIGHUP, and makes itself large and small again when it gets SIGWINCH. It prints the
keys that reach it, clicks with 1 for Shift and 4 for Ctrl, and with RIG_TEXT=1 it is a text field and prints what
is in it. With RIG_BAR=1 it has a title bar of its own. GDK_BACKEND=x11 makes it an X11 one."""
import json
import os
import signal
import sys

import gi

gi.require_version("Gdk", "4.0")
gi.require_version("Gtk", "4.0")
from gi.repository import Gdk, Gio, GLib, Gtk  # noqa: E402

name, width, height = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])


def activate(app):
    w = Gtk.ApplicationWindow(application=app, title=name, default_width=width, default_height=height)
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGUSR1, lambda: (w.minimize(), True)[1])
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGHUP,
                         lambda: (w.unfullscreen() if w.is_fullscreen() else w.fullscreen(), True)[1])
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGWINCH,
                         lambda: (w.unmaximize() if w.is_maximized() else w.maximize(), True)[1])
    if os.environ.get("RIG_BAR"):
        w.set_titlebar(Gtk.HeaderBar())
    keys = Gtk.EventControllerKey()
    keys.connect("key-pressed", lambda _c, key, *_: print("key", Gdk.keyval_name(key), flush=True))
    w.add_controller(keys)
    clicks = Gtk.GestureClick()
    clicks.connect("pressed", lambda g, *_: print("click", int(g.get_current_event_state()) & 5, flush=True))
    w.add_controller(clicks)
    if os.environ.get("RIG_TEXT"):
        field = Gtk.TextView()
        text = field.get_buffer()
        text.connect("changed", lambda b: print("text", json.dumps(b.get_property("text")), flush=True))
        w.set_child(field)
    w.present()


GLib.set_prgname(name)  # the class of an X11 window
app = Gtk.Application(application_id=name, flags=Gio.ApplicationFlags.NON_UNIQUE)
app.connect("activate", activate)
app.run([])
