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

    function toggle() {
        if (root.available) root.enabled = !root.enabled
    }

    function setTemperature(value) {
        root.temperature = Math.max(root.minTemperature, Math.min(root.maxTemperature, Math.round(value)))
    }

    function _sync() {
        AmbientDisplay.syncNightShift(root.enabled, root.temperature)
    }

    function _restore() {
        if (!ShellConfig.ready) return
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

    Timer {
        id: syncDebounce
        interval: 180
        repeat: false
        onTriggered: root._sync()
    }
}
