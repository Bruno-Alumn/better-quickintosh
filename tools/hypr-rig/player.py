"""player.py NAME TITLE LENGTH POSITION Playing|Paused: an app with music, as the shell sees it (MPRIS). Both times are in
seconds. It prints what it is told to do, and does what a player would: it pauses, goes on and jumps."""
import sys
import time

from gi.repository import Gio, GLib

name, title, length, at, status = sys.argv[1], sys.argv[2], int(sys.argv[3]), float(sys.argv[4]), sys.argv[5]
since = time.monotonic()
PATH = "/org/mpris/MediaPlayer2"
PLAYER = "org.mpris.MediaPlayer2.Player"
TRACK = "/rig/" + name
SPEC = Gio.DBusNodeInfo.new_for_xml("""<node>
  <interface name="org.mpris.MediaPlayer2">
    <method name="Raise"/><method name="Quit"/>
    <property name="Identity" type="s" access="read"/><property name="DesktopEntry" type="s" access="read"/>
    <property name="CanQuit" type="b" access="read"/><property name="CanRaise" type="b" access="read"/>
    <property name="HasTrackList" type="b" access="read"/>
    <property name="SupportedUriSchemes" type="as" access="read"/><property name="SupportedMimeTypes" type="as" access="read"/>
  </interface>
  <interface name="org.mpris.MediaPlayer2.Player">
    <method name="Next"/><method name="Previous"/><method name="Pause"/><method name="PlayPause"/><method name="Stop"/><method name="Play"/>
    <method name="Seek"><arg type="x" direction="in"/></method>
    <method name="SetPosition"><arg type="o" direction="in"/><arg type="x" direction="in"/></method>
    <method name="OpenUri"><arg type="s" direction="in"/></method>
    <signal name="Seeked"><arg type="x"/></signal>
    <property name="PlaybackStatus" type="s" access="read"/><property name="Metadata" type="a{sv}" access="read"/>
    <property name="Position" type="x" access="read"/><property name="Rate" type="d" access="read"/>
    <property name="MinimumRate" type="d" access="read"/><property name="MaximumRate" type="d" access="read"/>
    <property name="Volume" type="d" access="read"/>
    <property name="CanGoNext" type="b" access="read"/><property name="CanGoPrevious" type="b" access="read"/>
    <property name="CanPlay" type="b" access="read"/><property name="CanPause" type="b" access="read"/>
    <property name="CanSeek" type="b" access="read"/><property name="CanControl" type="b" access="read"/>
  </interface>
</node>""")


def position():
    return min(length, at + (time.monotonic() - since if status == "Playing" else 0))


def value(prop):
    text = {"Identity": "Rig " + name.title(), "DesktopEntry": "", "PlaybackStatus": status}
    if prop in text:
        return GLib.Variant("s", text[prop])
    if prop.startswith("Supported"):
        return GLib.Variant("as", [])
    if prop.startswith("Can") or prop == "HasTrackList":
        return GLib.Variant("b", prop not in ("CanQuit", "CanRaise", "HasTrackList"))
    if prop == "Position":
        return GLib.Variant("x", int(position() * 1e6))
    if prop == "Metadata":
        return GLib.Variant("a{sv}", {"mpris:trackid": GLib.Variant("o", TRACK), "mpris:length": GLib.Variant("x", length * 1000000),
                                      "xesam:title": GLib.Variant("s", title), "xesam:artist": GLib.Variant("as", ["The Rig Ensemble"]),
                                      "xesam:album": GLib.Variant("s", "Live")})
    return GLib.Variant("d", 1.0)


def told(bus, _sender, _path, _interface, method, args, call):
    global at, since, status
    print(method, *args.unpack(), flush=True)
    before = position(), status
    if method in ("PlayPause", "Play", "Pause", "Stop"):
        at, since = position(), time.monotonic()
        status = {"PlayPause": {"Playing": "Paused"}.get(status, "Playing"), "Play": "Playing"}.get(method, "Paused")
    elif method in ("Seek", "SetPosition"):
        at, since = max(0, min(length, args.unpack()[-1] / 1e6 + (position() if method == "Seek" else 0))), time.monotonic()
        bus.emit_signal(None, PATH, PLAYER, "Seeked", GLib.Variant("(x)", (int(at * 1e6),)))
    if before[1] != status:
        bus.emit_signal(None, PATH, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                        GLib.Variant("(sa{sv}as)", (PLAYER, {"PlaybackStatus": value("PlaybackStatus")}, [])))
    call.return_value(None)


def there(bus, _name):
    for interface in SPEC.interfaces:
        bus.register_object(PATH, interface, told, lambda _b, _s, _p, _i, prop: value(prop), None)


Gio.bus_own_name(Gio.BusType.SESSION, "org.mpris.MediaPlayer2.rig." + name, Gio.BusNameOwnerFlags.NONE, there, None, None)
GLib.MainLoop().run()
