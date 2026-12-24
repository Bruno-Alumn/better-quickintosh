pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    reloadableId: "ambientDisplay"

    property bool trueTone: true
    property bool autoBrightness: true
    property bool nightShift: false
    property int nightTemperature: 4000
    property int appliedTempK: 6500
    property int trueToneK: 5800
    property int ambientCctK: 5500
    property int ambientLux: 0
    property int targetBrightness: 50
    property string lightingLabel: "Adapting…"
    property string sensorState: "starting"
    property int intervalSecs: 180
    property bool ready: false

    readonly property string _bin: Quickshell.env("HOME") + "/.local/bin/quickintosh-ambientd"

    function _send(cmd) {
        Quickshell.execDetached([root._bin, "--send", cmd])
    }

    function toggleTrueTone() {
        root.trueTone = !root.trueTone
        root._send("toggle-truetone")
    }

    function setTrueTone(on) {
        if (root.trueTone === !!on) return
        root.toggleTrueTone()
    }

    function toggleAutoBrightness() {
        root.autoBrightness = !root.autoBrightness
        root._send("toggle-autobrightness")
    }

    function setAutoBrightness(on) {
        if (root.autoBrightness === !!on) return
        root.toggleAutoBrightness()
    }

    // How often the camera looks at the light, in seconds. 0: only after unlocking.
    readonly property var intervals: [60, 180, 600, 0]
    readonly property int intervalIndex: root.intervalSecs === 0 ? 3 : root.intervalSecs < 120 ? 0 : root.intervalSecs < 400 ? 1 : 2

    function setInterval(secs) {
        root.intervalSecs = secs
        root._send("interval:" + secs)
    }

    function sampleNow() {
        root._send("sample")
    }

    function syncNightShift(enabled, temperature) {
        root._send("nightshift:" + (enabled ? "1" : "0") + ":" + Math.round(temperature))
    }

    FileView {
        id: stateFile
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickintosh-ambient/state.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const d = JSON.parse(text())
                if (typeof d.trueTone === "boolean") root.trueTone = d.trueTone
                if (typeof d.autoBrightness === "boolean") root.autoBrightness = d.autoBrightness
                if (typeof d.nightShift === "boolean") root.nightShift = d.nightShift
                if (typeof d.nightTemperature === "number") root.nightTemperature = d.nightTemperature
                if (typeof d.appliedTempK === "number") root.appliedTempK = d.appliedTempK
                if (typeof d.trueToneK === "number") root.trueToneK = d.trueToneK
                if (typeof d.ambientCctK === "number") root.ambientCctK = d.ambientCctK
                if (typeof d.ambientLux === "number") root.ambientLux = d.ambientLux
                if (typeof d.targetBrightness === "number") root.targetBrightness = d.targetBrightness
                if (typeof d.lightingLabel === "string") root.lightingLabel = d.lightingLabel
                if (typeof d.sensorState === "string") root.sensorState = d.sensorState
                if (typeof d.intervalSecs === "number") root.intervalSecs = d.intervalSecs
                root.ready = true
            } catch (e) {}
        }
    }
}
