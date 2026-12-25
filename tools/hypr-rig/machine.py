#!/usr/bin/env python3
"""machine.py: the parts of a laptop the shell looks at, for a session on a machine without them.

Expects DBUS_SYSTEM_BUS_ADDRESS (a bus of its own, never the one of the host), DBUS_SESSION_BUS_ADDRESS and
XDG_RUNTIME_DIR. Runs until it is stopped; says "ready" when everything is there:
  NetworkManager  Wi-Fi with four networks, connected to "Home"; asked by the real nmcli
  BlueZ           headphones that are connected and a mouse that is not
  UPower          a battery at 62 %, discharging
  PipeWire        the real one, with speakers, headphones and a microphone that lead nowhere
"""
import json
import os
import signal
import subprocess
import sys
import time

BUS = os.environ["DBUS_SYSTEM_BUS_ADDRESS"]
children = []


def start(*command):
    children.append(subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=sys.stderr))


def stop(*_):
    for child in children:
        child.terminate()
    sys.exit(0)


signal.signal(signal.SIGTERM, stop)
start("dbus-daemon", "--session", "--address=" + BUS, "--nofork")
path = BUS.split("path=")[1].split(",")[0]
while not os.path.exists(path):
    time.sleep(0.05)
version = subprocess.run(["nmcli", "--version"], capture_output=True, text=True).stdout.split()[-1].split("-")[0]
for template, more in (("networkmanager", {"Version": version}), ("bluez5", {}), ("upower", {})):
    start(sys.executable, "-m", "dbusmock", "--system", "--template", template, "--parameters", json.dumps(more))

import dbus  # noqa: E402  (after the bus is there)

bus = dbus.bus.BusConnection(BUS)
MOCK = "org.freedesktop.DBus.Mock"


def service(name, where, interface=MOCK):
    while not bus.name_has_owner(name):
        time.sleep(0.05)
    return dbus.Interface(bus.get_object(name, where), interface)


nm = service("org.freedesktop.NetworkManager", "/org/freedesktop/NetworkManager")
wifi = nm.AddWiFiDevice("wlan0", "wlan0", 100)
points = {}
WPA2 = 0x100  # the mock knows single flags only
for index, (ssid, strength, security) in enumerate([("Home", 86, WPA2), ("Home Office", 64, WPA2), ("Café Lumière", 47, 0), ("AndroidAP_4711", 28, WPA2)]):
    points[ssid] = nm.AddAccessPoint(wifi, f"ap{index}", ssid, f"02:00:00:00:00:0{index}", dbus.UInt32(2), dbus.UInt32(5180),
                                     dbus.UInt32(866000), dbus.Byte(strength), dbus.UInt32(security))
home = nm.AddWiFiConnection(wifi, "home", "Home", "wpa-psk")
dbus.Interface(bus.get_object("org.freedesktop.NetworkManager", wifi), MOCK).AddProperty(
    "org.freedesktop.NetworkManager.Device.Wireless", "ActiveAccessPoint", dbus.ObjectPath(points["Home"]))
nm.AddActiveConnection([wifi], home, points["Home"], "home", dbus.UInt32(2))

bluez = service("org.bluez", "/", "org.bluez.Mock")
bluez.AddAdapter("hci0", "laptop")
for address, name, icon, connected in (("AA:00:00:00:00:01", "AirPods Pro", "audio-headphones", True), ("AA:00:00:00:00:02", "MX Master 3", "input-mouse", False)):
    device = bluez.AddDevice("hci0", address, name)
    bluez.PairDevice("hci0", address)
    dbus.Interface(bus.get_object("org.bluez", device), MOCK).UpdateProperties("org.bluez.Device1", {"Icon": icon, "Trusted": True})
    if connected:
        bluez.ConnectDevice("hci0", address)

upower = service("org.freedesktop.UPower", "/org/freedesktop/UPower")
upower.AddDischargingBattery("BAT0", "Battery", 62.0, dbus.Int64(4 * 3600 + 1200))
upower.SetupDisplayDevice(dbus.UInt32(2), dbus.UInt32(2), 62.0, 31.0, 50.0, 7.2, dbus.Int64(4 * 3600 + 1200), dbus.Int64(0), True,
                          "battery-good-symbolic", dbus.UInt32(1))
dbus.Interface(bus.get_object("org.freedesktop.UPower", "/org/freedesktop/UPower/devices/DisplayDevice"), MOCK).AddProperty(
    "org.freedesktop.UPower.Device", "PowerSupply", True)
dbus.Interface(bus.get_object("org.freedesktop.UPower", "/org/freedesktop/UPower"), MOCK).UpdateProperties("org.freedesktop.UPower", {"OnBattery": True})

start("pipewire")
while not os.path.exists(os.path.join(os.environ["XDG_RUNTIME_DIR"], "pipewire-0")):
    time.sleep(0.05)
start("wireplumber")  # it does not wait for PipeWire
start("pipewire-pulse")
for name, title, kind in (("speakers", "Built-in Speakers", "Audio/Sink"), ("airpods", "AirPods Pro", "Audio/Sink"), ("mic", "Built-in Microphone", "Audio/Source")):
    for _ in range(50):
        done = subprocess.run(["pw-cli", "create-node", "adapter", "{ factory.name=support.null-audio-sink node.name=%s node.description=\"%s\" "
                               "media.class=%s object.linger=true audio.position=[FL FR] }" % (name, title, kind)], capture_output=True, text=True, timeout=10)
        if done.returncode == 0 and "rror" not in done.stderr:
            break
        time.sleep(0.1)
while "Volume" not in subprocess.run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"], capture_output=True, text=True, timeout=10).stdout:
    time.sleep(0.1)
print("ready", flush=True)
signal.pause()
