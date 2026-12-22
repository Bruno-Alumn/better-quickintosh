pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    reloadableId: "nightShift"

    readonly property int minTemperature: 2500
    readonly property int maxTemperature: 6000

    property bool enabled: false
    property int temperature: 4000
    property bool available: true
    property bool _adoptingAmbient: false

    function toggle() {
        if (root.available) root.enabled = !root.enabled
    }

    function setTemperature(value) {
        root.temperature = Math.max(root.minTemperature, Math.min(root.maxTemperature, Math.round(value)))
    }

    function _sync() {
        if (root._adoptingAmbient) return
        AmbientDisplay.syncNightShift(root.enabled, root.temperature)
    }

    function _adoptFromAmbient() {
        if (!AmbientDisplay.ready) return
        root._adoptingAmbient = true
        var clamped = Math.max(root.minTemperature, Math.min(root.maxTemperature, Math.round(AmbientDisplay.nightTemperature)))
        if (root.temperature !== clamped) root.temperature = clamped
        if (root.enabled !== AmbientDisplay.nightShift) root.enabled = AmbientDisplay.nightShift
        root._adoptingAmbient = false
    }

    function _restore() {
        if (!ShellConfig.ready) return
        if (AmbientDisplay.ready) {
            root._adoptFromAmbient()
            return
        }
        root.temperature = ShellConfig.options.session.nightTemperature
        root.enabled = ShellConfig.options.session.nightShift
        root._sync()
    }

    onEnabledChanged: {
        if (ShellConfig.ready) ShellConfig.options.session.nightShift = root.enabled
        root._sync()
    }

    onTemperatureChanged: {
        if (ShellConfig.ready) ShellConfig.options.session.nightTemperature = root.temperature
        if (root.enabled) syncDebounce.restart()
    }

    Component.onCompleted: root._restore()

    Connections {
        target: ShellConfig
        function onReadyChanged() { root._restore() }
    }

    // Settings runs in its own process with its own copy of this singleton, and
    // the two only meet in shell-config.json. Adopt changes the other side made.
    // Debounced, so a reload of our own older write cannot pull a slider back
    // while it is still being dragged.
    Connections {
        target: ShellConfig.options.session
        function onNightShiftChanged() { adoptExternal.restart() }
        function onNightTemperatureChanged() { adoptExternal.restart() }
    }

    Connections {
        target: AmbientDisplay
        function onReadyChanged() { if (AmbientDisplay.ready) adoptAmbient.restart() }
        function onNightShiftChanged() { adoptAmbient.restart() }
        function onNightTemperatureChanged() { adoptAmbient.restart() }
    }

    Timer {
        id: adoptAmbient
        interval: 250
        onTriggered: root._adoptFromAmbient()
    }

    Timer {
        id: adoptExternal
        interval: 300
        onTriggered: {
            if (!ShellConfig.ready) return
            var session = ShellConfig.options.session
            if (root.temperature !== session.nightTemperature) root.setTemperature(session.nightTemperature)
            if (root.enabled !== session.nightShift) root.enabled = session.nightShift
        }
    }

    Timer {
        id: syncDebounce
        interval: 180
        repeat: false
        onTriggered: root._sync()
    }
}
