"""bar.py HEIGHT: a bar along the top of the display that keeps windows out, like the menu bar."""
from ctypes import CDLL

CDLL("libgtk4-layer-shell.so")  # before GTK brings in libwayland-client
import sys  # noqa: E402

import gi  # noqa: E402

gi.require_version("Gtk", "4.0")
gi.require_version("Gtk4LayerShell", "1.0")
from gi.repository import Gio, Gtk  # noqa: E402
from gi.repository import Gtk4LayerShell as Layer  # noqa: E402

height = int(sys.argv[1])


def activate(app):
    w = Gtk.Window(application=app, default_height=height)
    w.set_child(Gtk.Label(label="File  Edit  View"))
    Layer.init_for_window(w)
    Layer.set_namespace(w, "quickshell")  # as the shell's: any other counts as an open panel
    Layer.set_layer(w, Layer.Layer.TOP)
    for edge in (Layer.Edge.TOP, Layer.Edge.LEFT, Layer.Edge.RIGHT):
        Layer.set_anchor(w, edge, True)
    Layer.set_exclusive_zone(w, height)
    w.present()


app = Gtk.Application(application_id="rig.Bar", flags=Gio.ApplicationFlags.NON_UNIQUE)
app.connect("activate", activate)
app.run([])
