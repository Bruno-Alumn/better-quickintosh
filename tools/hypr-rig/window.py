"""window.py CLASS WIDTH HEIGHT: a GTK window that minimizes itself when it gets SIGUSR1."""
import signal
import sys

import gi

gi.require_version("Gtk", "4.0")
from gi.repository import Gio, GLib, Gtk  # noqa: E402

name, width, height = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])


def activate(app):
    w = Gtk.ApplicationWindow(application=app, title=name, default_width=width, default_height=height)
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGUSR1, lambda: (w.minimize(), True)[1])
    w.present()


app = Gtk.Application(application_id=name, flags=Gio.ApplicationFlags.NON_UNIQUE)
app.connect("activate", activate)
app.run([])
