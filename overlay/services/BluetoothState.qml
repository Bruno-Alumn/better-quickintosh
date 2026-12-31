pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth
import qs.services

Singleton {
    id: root

    reloadableId: "bluetoothState"

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool enabled: adapter ? adapter.enabled : false
    readonly property bool discovering: adapter ? adapter.discovering : false

    // Your own devices by name: BlueZ lists them in another order each time. Found ones as they turn up.
    readonly property var devices: {
        if (!adapter || !enabled) return []
        return adapter.devices.values.filter(function(d) { return root.isListed(d) })
            .sort(function(a, b) { return a.paired && b.paired ? a.name.localeCompare(b.name) : Number(b.paired) - Number(a.paired) })
    }

    // BlueZ names an anonymous device after its address; only a real name is worth a row.
    function isListed(dev) {
        if (!dev || !dev.name) return false
        return dev.paired || dev.connected || dev.deviceName === undefined || dev.deviceName !== ""
    }

    readonly property var pairedDevices: devices.filter(function(d) { return d.paired })
    readonly property var otherDevices:  devices.filter(function(d) { return !d.paired })

    property bool _discoveringStarted: false
    property bool isScanning: false

    readonly property string panelStatus: {
        if (!adapter) return I18n.tr("Bluetooth unavailable")
        if (!enabled) return I18n.tr("Bluetooth is off")
        if (failedDevice && !failedDevice.connected)
            return I18n.tr("Could not connect")
        if (devices.length) return ""
        if (isScanning || discovering) return I18n.tr("Searching for devices…")
        return I18n.tr("No devices found")
    }

    property int viewers: 0
    function setDiscovering(on) {
        viewers = Math.max(0, viewers + (on ? 1 : -1))
        syncDiscovery()
    }
    onEnabledChanged: syncDiscovery()
    function syncDiscovery() {
        if (viewers && enabled) {
            if (!_discoveringStarted) rescan()
            return
        }
        _scanTimer.stop()
        if (adapter && enabled && _discoveringStarted) adapter.discovering = false
        _discoveringStarted = false
        isScanning = false
    }

    function rescan() {
        if (!root.adapter || !root.adapter.enabled) return
        _scanTimer.stop()
        root._discoveringStarted = true
        root._runScanCycle()
    }

    function _runScanCycle() {
        if (!root.adapter || !root.adapter.enabled || !root._discoveringStarted) return
        root.adapter.discovering = true
        root.isScanning = true
        _scanTimer.interval = 8000
        _scanTimer.restart()
    }

    Timer {
        id: _scanTimer
        repeat: false
        onTriggered: {
            if (!root.adapter || !root._discoveringStarted) return
            root.adapter.discovering = false
            root.isScanning = false
        }
    }

    function isConnecting(dev) {
        return dev ? dev.state === BluetoothDeviceState.Connecting : false
    }

    function isDisconnecting(dev) {
        return dev ? dev.state === BluetoothDeviceState.Disconnecting : false
    }

    function isBusy(dev) {
        return root.isConnecting(dev) || root.isDisconnecting(dev)
    }

    property var failedDevice: null
    // One for each device: a second one must not make us forget the first, which may still be pairing.
    property var attempts: [] // {id, device}
    property int attemptId: 0
    function forget(dev) { attempts = attempts.filter(attempt => attempt.device !== dev) }
    Instantiator {
        model: ScriptModel { values: root.attempts; objectProp: "id" }
        delegate: Scope {
            id: attempt
            required property var modelData
            readonly property var device: modelData.device
            Timer {
                interval: 10000
                running: true
                repeat: true
                onTriggered: {
                    const dev = attempt.device
                    if (dev && root.enabled && !dev.connected) {
                        if (root.isBusy(dev) || dev.pairing) return
                        root.failedDevice = dev
                        clearError.restart()
                    }
                    root.forget(dev)
                }
            }
            Connections {
                target: attempt.device
                ignoreUnknownSignals: true
                function onPairedChanged() {
                    if (attempt.device.paired && !attempt.device.connected) attempt.device.connected = true
                }
            }
        }
    }
    Timer { id: clearError; interval: 5000; onTriggered: root.failedDevice = null }

    function connectDevice(dev) {
        failedDevice = null
        if (!dev) return
        attempts = attempts.filter(attempt => attempt.device !== dev).concat([{ id: ++attemptId, device: dev }])
        if (!dev.paired && typeof dev.pair === "function") {
            // Trust it as well, so it can reconnect on its own later.
            dev.trusted = true
            dev.pair()
            return
        }
        dev.connected = true
    }

    function disconnectDevice(dev) {
        forget(dev)
        if (!dev) return
        dev.connected = false
    }

    function toggleConnection(dev) {
        if (!dev) return
        if (dev.connected) root.disconnectDevice(dev)
        else root.connectDevice(dev)
    }

    function forgetDevice(dev) {
        if (!dev) return
        dev.forget()
    }

    function isAirpods(dev) {
        if (!dev) return false
        var n  = (dev.name || "").toLowerCase()
        var ic = (dev.icon || "").toLowerCase()
        return n.indexOf("airpods") !== -1
               || ic.indexOf("airpods") !== -1
               || ic.indexOf("headset") !== -1
               || ic.indexOf("headphone") !== -1
               || ic.indexOf("audio") !== -1
    }

    function deviceIcon(dev) {
        if (!dev) return "bluetooth/bluetooth.svg"
        var ic = (dev.icon || "").toLowerCase()

        if (ic.indexOf("headset") !== -1
            || ic.indexOf("headphone") !== -1
            || ic.indexOf("audio") !== -1) return "devices/airpods-pro.svg"

        if (ic.indexOf("phone") !== -1)     return "devices/smartphone.svg"
        if (ic.indexOf("keyboard") !== -1)  return "devices/keyboard.svg"
        if (ic.indexOf("mouse") !== -1)     return "devices/mouse.svg"
        if (ic.indexOf("laptop") !== -1
            || ic.indexOf("notebook") !== -1) return "devices/computer-laptop.svg"
        if (ic.indexOf("computer") !== -1
            || ic.indexOf("desktop") !== -1)  return "devices/computer.svg"
        if (ic.indexOf("watch") !== -1)      return "devices/smartphone.svg"

        return "bluetooth/bluetooth.svg"
    }

    function statusText(dev) {
        if (!dev) return ""
        if (root.isConnecting(dev))    return I18n.tr("Connexion…")
        if (root.isDisconnecting(dev)) return I18n.tr("Disconnecting…")
        if (dev.pairing)               return I18n.tr("Pairing…")
        return dev.connected ? I18n.tr("Connecté") : (dev.paired ? I18n.tr("Appairé") : I18n.tr("Non appairé"))
    }

    function batteryPercent(dev) {
        if (!dev || !dev.batteryAvailable) return -1
        return Math.round(dev.battery * 100)
    }

    function batteryText(dev) {
        var pct = root.batteryPercent(dev)
        return pct >= 0 ? (pct + "%") : ""
    }

    function batteryIcon(dev) {
        var pct = root.batteryPercent(dev)
        if (pct < 0) return "battery/battery-000.svg"
        var step = Math.round(pct / 10) * 10
        if (step > 100) step = 100
        if (step < 0) step = 0
        var padded = step < 100 ? ("0" + step).slice(-3) : "100"
        return "battery/battery-" + padded + ".svg"
    }
}
