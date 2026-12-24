pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "SunTimes.js" as SunTimes

Singleton {
    id: root

    reloadableId: "nightShift"

    readonly property int minTemperature: 2500
    readonly property int maxTemperature: 6000

    property bool enabled: false
    property int temperature: 4000
    property bool available: true
    property bool _adoptingAmbient: false

    // Set by SettingsRuntime. The temperature itself belongs to quickintosh-ambientd in every process.
    property bool runtimeOwner: false
    function scheduledAt(now,start,end) {
        if (start===end) return false
        return start<end ? now>=start && now<end : now>=start || now<end
    }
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

    // Sunset to sunrise. Like macOS this switches at the two moments only, so turning Night
    // Shift on or off by hand holds until the next one. ShellConfig keeps the last applied half
    // of the day: a restart neither repeats a switch nor misses one that fell into it. The
    // temperature itself is still the daemon's (see _sync).
    readonly property bool scheduled: ShellConfig.ready && ShellConfig.options.session.nightShiftSchedule === "sun"
    // Only the shell process follows it. SettingsRuntime loads this service before it says so.
    readonly property bool following: root.scheduled && FocusState.primary
    property double nextSwitch: 0
    property string _zone: ""

    // The weather's place if there is one, else the main city of the time zone.
    function _phase(now) {
        const place = SunTimes.parsePlace(WeatherState.loc)
            || SunTimes.zonePlace(zoneTable.text(), root._zone) || SunTimes.zonePlace(zoneTable1970.text(), root._zone)
        return place ? SunTimes.phase(now, place.lat, place.lon) : SunTimes.clockPhase(now)
    }
    function followSun() {
        if (!root.following) return
        const now = Date.now(), sun = root._phase(now), name = sun.night ? "night" : "day"
        root.nextSwitch = sun.next
        if (ShellConfig.options.session.nightShiftPhase !== name) {
            ShellConfig.options.session.nightShiftPhase = name
            root.enabled = sun.night
            // Twice a day is enough to notice a journey to another time zone.
            zoneProc.running = true
        }
        // Not one long wait: the timer stands still while the laptop sleeps.
        sunTimer.interval = Math.max(1000, Math.min(300000, sun.next - now + 500))
        sunTimer.restart()
    }
    onFollowingChanged: {
        if (root.following) zoneProc.running = true
        else {
            sunTimer.stop()
            root.nextSwitch = 0
            // Turned on again later, the schedule applies at once.
            if (ShellConfig.ready) ShellConfig.options.session.nightShiftPhase = ""
        }
    }
    FileView { id: zoneTable; path: root.scheduled ? "/usr/share/zoneinfo/zone.tab" : ""; printErrors: false }
    FileView { id: zoneTable1970; path: root.scheduled ? "/usr/share/zoneinfo/zone1970.tab" : ""; printErrors: false }
    Process {
        id: zoneProc
        command: ["readlink", "-f", "/etc/localtime"]
        stdout: StdioCollector { onStreamFinished: root._zone = text.trim() }
        // Leaves the daemon's own state time to arrive first; it would undo the switch.
        onExited: { sunTimer.interval = 3000; sunTimer.restart() }
    }
    Timer { id: sunTimer; onTriggered: root.followSun() }

    Component.onCompleted: {
        root._restore()
        if (root.following && !zoneProc.running) zoneProc.running = true
    }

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
        // One schedule at a time: the hours are followed by SettingsRuntime, the sun from here.
        function onNightScheduleChanged() { if (ShellConfig.options.session.nightSchedule) ShellConfig.options.session.nightShiftSchedule = "off" }
        function onNightShiftScheduleChanged() { if (ShellConfig.options.session.nightShiftSchedule === "sun") ShellConfig.options.session.nightSchedule = false }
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
