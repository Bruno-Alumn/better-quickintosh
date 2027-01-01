pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Services.UPower
import qs.services

Singleton {
    id: root

    reloadableId: "notchState"

    property real topbarZoneWidth: 220

    property string visualState: "idle"

    readonly property bool hovered:  root.visualState !== "idle"
    readonly property bool expanded: root.visualState === "expanded"

    function setHovered(on) {
        if (root.visualState === "expanded") return
        if (on) {
            root.visualState = "peek"
        } else {
            root.visualState = root._restState()
        }
    }

    function toggleExpanded() {
        root.visualState = root.expanded ? root._restState() : "expanded"
    }

    function _restState() {
        return root._urgent.length > 0 || root.alarmFiring || root.timerFiring ? "peek" : "idle"
    }

    function close() {
        root.visualState = root._restState()
    }

    readonly property var  _battery: UPower.displayDevice
    readonly property bool batteryCharging: root._battery !== null
                                             && root._battery.isLaptopBattery
                                             && root._battery.state === UPowerDeviceState.Charging
    readonly property int  batteryPercent: root._battery ? Math.round(root._battery.percentage * 100) : 0

    property var _urgent: []

    function _pushUrgent(kind, title, subtitle, icon, ttlMs) {
        const now   = Date.now()
        const entry = { id: kind + "_" + now, kind: kind, title: title, subtitle: subtitle || "", icon: icon || "", expiresAt: now + (ttlMs || 4000) }
        const list  = root._urgent.filter(e => e.kind !== kind)
        list.push(entry)
        root._urgent = list
        if (root.visualState === "idle") root.visualState = "peek"
    }

    function notifyIncoming(appName, summary, appIcon) {
        root._pushUrgent("notification", appName || "Notification", summary, appIcon, 4500)
    }

    function _pruneUrgent() {
        const now  = Date.now()
        const kept = root._urgent.filter(e => e.expiresAt > now)
        if (kept.length !== root._urgent.length) {
            root._urgent = kept
            if (root.visualState === "peek") root.visualState = root._restState()
        }
    }

    Timer { interval: 500; running: root._urgent.length>0; repeat: true; onTriggered: root._pruneUrgent() }

    readonly property var topUrgent: root._urgent.length > 0 ? root._urgent[root._urgent.length - 1] : null

    readonly property bool alarmFiring: AlarmState.firingAlarmId !== ""
    readonly property bool timerFiring: TimerState.firing

    // Also shrinks again when the alarm or timer is dismissed somewhere else.
    onAlarmFiringChanged: if (!root.expanded) root.visualState = root._restState()
    onTimerFiringChanged: if (!root.expanded) root.visualState = root._restState()

    property var _btKnownConnected: ({})
    property bool _btSeeded: false

    function _checkBluetoothTransitions() {
        const devices      = BluetoothState.devices
        const nowConnected = {}
        for (var i = 0; i < devices.length; i++) {
            const d   = devices[i]
            const key = d.bluetoothAddress || d.address || d.name
            if (d.connected) nowConnected[key] = true
        }
        for (const key in nowConnected) {
            if (root._btSeeded && !root._btKnownConnected[key]) {
                var dev = null
                for (var j = 0; j < devices.length; j++) {
                    const kk = devices[j].bluetoothAddress || devices[j].address || devices[j].name
                    if (kk === key) { dev = devices[j]; break }
                }
                root._pushUrgent("bluetooth", dev ? dev.name : "Bluetooth", I18n.tr("Connecté"), dev ? BluetoothState.deviceIcon(dev) : "", 3500)
            }
        }
        root._btKnownConnected = nowConnected
        root._btSeeded = true
    }

    readonly property bool watchBluetooth: ShellConfig.options.topbar.notchVisible && ShellConfig.options.topbar.islandProvider !== "rosa" && !GameMode.enabled
    // Reads every device's `connected`, so it changes when one connects or leaves.
    readonly property string connectedDevices: root.watchBluetooth
        ? BluetoothState.devices.filter(d => d.connected).map(d => d.bluetoothAddress || d.address || d.name).join("\n") : ""
    onWatchBluetoothChanged: root._btSeeded = false
    onConnectedDevicesChanged: if (root._btSeeded) Qt.callLater(root._checkBluetoothTransitions)
    // What is connected at login, or when the notch comes back, is not news.
    Timer { interval: 3000; running: root.watchBluetooth && !root._btSeeded; onTriggered: root._checkBluetoothTransitions() }

    property bool focusActive: false

    readonly property string ambientKind: {
        if (MediaCaptureState.cameraActive) return "capture-camera"
        if (MediaCaptureState.micActive)    return "capture-mic"
        if (MprisState.hasPlayer && MprisState.isPlaying) return "media"
        if (TimerState.running)     return "timer"
        if (StopwatchState.running) return "stopwatch"
        if (GameMode.enabled)       return "gamemode"
        if (root.focusActive)       return "focus"
        return "none"
    }

    // What rings comes first: its page has the buttons that stop it.
    readonly property string primaryKind: root.alarmFiring ? "alarm" : root.timerFiring ? "timer" : root.topUrgent ? root.topUrgent.kind : root.ambientKind
    readonly property bool hasUrgentActivity: root.topUrgent !== null || root.alarmFiring || root.timerFiring
}
