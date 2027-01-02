pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    reloadableId: "stopwatchState"

    property bool running: false
    property double startedAtMs: 0
    property double accumulatedMs: 0

    // It goes on after the shell starts again, like one on a phone.
    property bool _restored: false
    function _save() {
        root._restored = true // what is pressed before the file was read counts
        _file.setText(JSON.stringify({ running: root.running, started: root.startedAtMs, elapsed: root.accumulatedMs }))
    }
    function _restore(text) {
        if (root._restored) return
        root._restored = true
        let was = null
        try { was = JSON.parse(text) } catch (error) {}
        if (!(Number.isFinite(was?.elapsed) && was.elapsed >= 0 && Number.isFinite(was.started) && was.started >= 0 && was.started <= Date.now())) return
        root.accumulatedMs = was.elapsed
        root.startedAtMs = was.started
        root.running = was.running === true
    }
    FileView {
        id: _file
        path: Quickshell.env("HOME") + "/.local/state/quickintosh/stopwatch.json"
        printErrors: false
        onLoaded: root._restore(text())
        onLoadFailed: root._restore("")
    }

    property int _tick: 0
    // How many places on the screen show the hundredths. For the others once a second is enough.
    property int watchers: 0

    readonly property double elapsedMs: {
        root._tick
        return root.running ? (root.accumulatedMs + (Date.now() - root.startedAtMs)) : root.accumulatedMs
    }

    function start() {
        if (root.running) return
        root.startedAtMs = Date.now()
        root.running = true
        root._save()
    }

    function stop() {
        if (!root.running) return
        root.accumulatedMs += Date.now() - root.startedAtMs
        root.running = false
        root._save()
    }

    function toggle() {
        if (root.running) root.stop()
        else root.start()
    }

    function reset() {
        root.running = false
        root.accumulatedMs = 0
        root.startedAtMs = 0
        root._save()
    }

    function formatSeconds(ms) {
        const seconds = Math.floor(ms / 1000), two = n => String(n).padStart(2, "0")
        return (seconds >= 3600 ? two(Math.floor(seconds / 3600)) + ":" : "") + two(Math.floor(seconds / 60) % 60) + ":" + two(seconds % 60)
    }

    function formatElapsed(ms) {
        var totalCentis = Math.floor(ms / 10)
        var centis = totalCentis % 100
        var totalSecs = Math.floor(totalCentis / 100)
        var secs = totalSecs % 60
        var totalMins = Math.floor(totalSecs / 60)
        var mins = totalMins % 60
        var hours = Math.floor(totalMins / 60)

        function pad(n) { return n < 10 ? "0" + n : "" + n }

        if (hours > 0) return pad(hours) + ":" + pad(mins) + ":" + pad(secs)
        return pad(mins) + ":" + pad(secs) + "." + pad(centis)
    }

    Timer {
        // Just after the next whole second, so that none is left out.
        interval: root.watchers > 0 ? 33 : 1005 - root.elapsedMs % 1000
        running: root.running
        repeat: true
        onTriggered: root._tick++
    }
}
