"""window.py CLASS WIDTH HEIGHT: a GTK window. It minimizes itself when it gets SIGUSR1, and goes to full
screen and back when it gets SIGHUP. It prints the keys that reach it. GDK_BACKEND=x11 makes it an X11 one."""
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
    keys = Gtk.EventControllerKey()
    keys.connect("key-pressed", lambda _c, key, *_: print("key", Gdk.keyval_name(key), flush=True))
    w.add_controller(keys)
    w.present()


GLib.set_prgname(name)  # the class of an X11 window
app = Gtk.Application(application_id=name, flags=Gio.ApplicationFlags.NON_UNIQUE)
app.connect("activate", activate)
app.run([])
