pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.services

Singleton {
    id: root

    reloadableId: "batteryHealthState"

    // UPower reports these over D-Bus by itself. A laptop can have two batteries: their
    // capacities add up. healthPercentage is a full charge now against a full charge when new.
    readonly property var batteries: UPower.devices.values.filter(d => d.ready && d.isLaptopBattery && d.energyCapacity > 0)
    readonly property var _measured: batteries.filter(d => d.healthSupported && d.healthPercentage > 0)
    readonly property real energyFull: _measured.reduce((sum, d) => sum + d.energyCapacity, 0)
    readonly property real energyFullDesign: _measured.reduce((sum, d) => sum + d.energyCapacity * 100 / d.healthPercentage, 0)
    readonly property real healthPercent: energyFullDesign > 0
                                           ? Math.round((energyFull / energyFullDesign) * 100)
                                           : 100
    readonly property string healthLabel: {
        if (energyFullDesign <= 0) return I18n.tr("Unknown")
        if (healthPercent >= 80) return I18n.tr("Normal")
        if (healthPercent >= 60) return I18n.tr("Degraded")
        return I18n.tr("Service Recommended")
    }

    property bool   chargeLimitSupported: false
    property string chargeLimitPath: ""
    property int    chargeLimitValue: 100

    Process {
        id: _findChargeLimitPath
        running: true
        command: ["sh", "-c",
            "for f in /sys/class/power_supply/BAT*/charge_control_end_threshold; do " +
            "if [ -w \"$f\" ]; then echo \"$f\"; break; fi; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                var path = text.trim()
                if (path.length > 0) {
                    root.chargeLimitPath      = path
                    root.chargeLimitSupported = true
                    _readChargeLimit.running  = true
                }
            }
        }
    }

    Process {
        id: _readChargeLimit
        command: ["cat", root.chargeLimitPath]
        stdout: StdioCollector {
            onStreamFinished: {
                var v = parseInt(text.trim())
                if (!isNaN(v)) root.chargeLimitValue = v
            }
        }
    }

    function setChargeLimit(percent) {
        if (!root.chargeLimitSupported) return
        var v = Math.max(1, Math.min(100, Math.round(percent)))
        root.chargeLimitValue = v
        _writeChargeLimit.command = ["sh", "-c",
            "echo " + v + " | pkexec tee '" + root.chargeLimitPath.replace(/'/g, "'\\''") + "' >/dev/null"]
        _writeChargeLimit.running = true
    }

    Process {
        id: _writeChargeLimit
    }

    // Kept in ShellConfig: Settings, where it is chosen, is a process of its own.
    readonly property string lowPowerRule: ShellConfig.options.battery.lowPowerRule || "never"
    readonly property bool onBattery: UPower.onBattery

    // Only the shell process follows the charger, or Settings would do it a second time.
    onOnBatteryChanged: {
        if (FocusState.primary && root.lowPowerRule !== "never") root._applyLowPowerRule()
    }
    // The profile is forgotten at every boot. Only ever switch saving on here: a shell restart
    // must not undo a profile picked by hand.
    Component.onCompleted: {
        if (FocusState.primary && root._wantsPowerSaver()) root._applyLowPowerRule()
    }

    function setLowPowerRule(rule) {
        ShellConfig.options.battery.lowPowerRule = rule
        root._applyLowPowerRule()
    }

    function _wantsPowerSaver() {
        switch (root.lowPowerRule) {
            case "always":       return true
            case "only-battery": return root.onBattery
            case "only-ac":      return !root.onBattery
            default:             return false
        }
    }

    function _applyLowPowerRule() {
        ShellConfig.setPowerProfile(root._wantsPowerSaver() ? "power-saver" : "balanced")
    }
}
