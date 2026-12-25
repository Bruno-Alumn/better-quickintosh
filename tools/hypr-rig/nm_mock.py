"""nm_mock.py: dbusmock's NetworkManager, a bit more like the real one when a network is joined.

One Wi-Fi device has one network at a time and says which. A password other than PASSWORD is refused after a moment, the way
NetworkManager does it, and the network before is back. The profile of the refused attempt stays, as it does there.
"""
import dbus
import dbusmock
from dbusmock.templates import networkmanager as nm
from dbusmock.templates.networkmanager import *  # noqa: F401,F403  (dbusmock looks for the methods in this module)
from gi.repository import GLib

PASSWORD = "sesame-1234"
WIRELESS = "org.freedesktop.NetworkManager.Device.Wireless"
DEACTIVATED, DEVICE_DISCONNECTED = dbus.UInt32(4), dbus.UInt32(3)  # of a connection
AUTH, FAILED, NO_SECRETS = dbus.UInt32(60), dbus.UInt32(120), dbus.UInt32(7)  # of a device


def leave(manager, dev):
    for active in list(manager.Get(nm.MANAGER_IFACE, "ActiveConnections")):
        manager.RemoveActiveConnection(dev, active)


def use(manager, conn, dev, ap):
    leave(manager, dev)
    active = nm.activate_connection(manager, conn, dev, ap)
    dbusmock.get_object(dev).UpdateProperties(WIRELESS, {"ActiveAccessPoint": dbus.ObjectPath(ap)})
    return active


def activate(manager, conn, dev, ap):
    if str(dev) == "/":
        dev = manager.Get(nm.MANAGER_IFACE, "Devices")[0]
    if str(ap) == "/":  # nmcli connection up: the access point is ours to find
        ssid = dbusmock.get_object(conn).settings["802-11-wireless"]["ssid"]
        ap = next(p for p in dbusmock.get_object(dev).access_points if bytes(dbusmock.get_object(p).Get(nm.ACCESS_POINT_IFACE, "Ssid")) == bytes(ssid))
    return use(manager, conn, dev, ap)


def add_and_activate(manager, conf, dev, ap):
    before = [dbusmock.get_object(a) for a in manager.Get(nm.MANAGER_IFACE, "ActiveConnections")]
    before = [(a.Get(nm.ACTIVE_CONNECTION_IFACE, "Connection"), a.Get(nm.ACTIVE_CONNECTION_IFACE, "SpecificObject")) for a in before]
    name = str(ap).rsplit("/", 1)[1]
    ssid = bytes(dbusmock.get_object(ap).Get(nm.ACCESS_POINT_IFACE, "Ssid")).decode()
    manager.RemoveWifiConnection(dev, "/org/freedesktop/NetworkManager/Settings/" + name)
    conn = dbus.ObjectPath(manager.AddWiFiConnection(dev, name, ssid, ""))
    if conf.get("802-11-wireless-security", {}).get("psk", PASSWORD) == PASSWORD:
        return conn, use(manager, conn, dev, ap)

    leave(manager, dev)
    active = dbus.ObjectPath(manager.AddActiveConnection([], conn, ap, "refused", dbus.UInt32(1)))
    link = dbusmock.get_object(active)
    link.UpdateProperties(nm.ACTIVE_CONNECTION_IFACE, {"Devices": dbus.Array([dev], signature="o")})

    def refuse():
        card = dbusmock.get_object(dev)
        card.UpdateProperties(nm.DEVICE_IFACE, {"State": FAILED, "StateReason": (FAILED, NO_SECRETS)})
        card.EmitSignal(nm.DEVICE_IFACE, "StateChanged", "uuu", [FAILED, AUTH, NO_SECRETS])
        link.EmitSignal(nm.ACTIVE_CONNECTION_IFACE, "StateChanged", "uu", [DEACTIVATED, DEVICE_DISCONNECTED])
        link.UpdateProperties(nm.ACTIVE_CONNECTION_IFACE, {"State": DEACTIVATED})
        GLib.timeout_add(100, again)
        return False

    def again():
        leave(manager, dev)
        for old, point in before[:1]:
            use(manager, old, dev, point)
        return False

    GLib.timeout_add(700, refuse)
    return conn, active


def load(mock, parameters):
    nm.load(mock, parameters)
    manager = dbusmock.get_object(nm.MANAGER_OBJ)
    manager.activate_connection = activate
    manager.add_and_activate_connection = add_and_activate
