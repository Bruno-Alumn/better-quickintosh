pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "AlarmSchedule.js" as Schedule

Singleton {
    id: root

    reloadableId: "alarmState"

    readonly property string filePath: Quickshell.env("HOME") + "/.config/quickintosh/core/alarms.json"
    property alias alarms: alarmAdapter.list
    onAlarmsChanged: if (root._begun) alarmAdapter.checked = Math.floor(Date.now() / 60000)

    property string firingAlarmId: ""
    property var _waiting: [] // { id, at }, due as well: each rings when the one before it is stopped, within an hour
    property int _lastCheckedMinute: -1
    // An alarm of 7:00 rings too when the shell starts a little later. It has been looked at when the list last changed:
    // one set at 7:05 for the next morning is not late.
    property bool _begun: false
    function _begin() {
        if (root._begun) return
        root._begun = true
        const now = Math.floor(Date.now() / 60000)
        root._lastCheckedMinute = alarmAdapter.checked > 0 && alarmAdapter.checked <= now ? Math.max(alarmAdapter.checked, now - 60) : now - 1
        root._checkAlarms()
    }

    // Keep ringing until dismissed, like macOS. The stop button lives in the
    // built-in notch, which the default "rosa" island replaces, so ring only
    // briefly there instead of leaving a sound that cannot be turned off.
    readonly property int _maxRings: ShellConfig.options.topbar.islandProvider === "rosa" ? 5 : 60
    property int _rings: 0
    onFiringAlarmIdChanged: {
        root._rings = 0
        if (root.firingAlarmId === "") {
            _ringAgain.stop()
            _alarmSoundProc.running = false
        }
    }
    Timer {
        id: _ringAgain
        interval: 1000
        onTriggered: {
            if (root.firingAlarmId === "" || root._rings >= root._maxRings) return
            root._rings++
            _alarmSoundProc.running = true
        }
    }

    FileView {
        id: alarmFileView
        path: root.filePath
        watchChanges: true
        onFileChanged: reload()
        onLoaded: { DamagedFile.keep(alarmFileView); Qt.callLater(root._begin) }
        onAdapterUpdated: writeAdapter()
        onLoadFailed: function(error) {
            if (error === FileViewError.FileNotFound) writeAdapter()
            root._begin()
        }

        JsonAdapter {
            id: alarmAdapter
            property list<var> list: []
            property double checked: 0 // the minute until which these alarms have been looked at
        }
    }

    function addAlarm(hour, minute, label, repeatDays, snoozedUntil) {
        var list = root.alarms.slice()
        var entry = {
            id: "alarm_" + Date.now(),
            hour: hour,
            minute: minute,
            label: label || "",
            repeatDays: repeatDays || [],
            enabled: true
        }
        if (snoozedUntil) {
            entry.snooze = true
            entry.at = snoozedUntil // minutes since 1970: the time alone comes twice when the clocks change
        }
        list.push(entry)
        root.alarms = list
    }

    function removeAlarm(id) {
        const ringing = id === root.firingAlarmId
        if (ringing) root.firingAlarmId = ""
        root.alarms = root.alarms.filter(function(a) { return a.id !== id })
        if (ringing) root._ringNext()
    }

    // "7:30", "07.30", "730" or "7:30 PM" as [hour, minute], or null.
    function parseTime(text) { return Schedule.parseTime(text) }
    function timeText(alarm) { return Schedule.timeText(alarm.hour, alarm.minute, !ShellConfig.timeFormat.startsWith("H")) }
    function setAlarmTime(id, hour, minute) {
        root._waiting = root._waiting.filter(w => w.id !== id)
        root.alarms = root.alarms.map(a => a.id === id ? Object.assign({}, a, { hour: hour, minute: minute, enabled: true, at: 0 }) : a)
    }

    function setAlarmEnabled(id, enabled) {
        root._waiting = root._waiting.filter(w => w.id !== id)
        var list = root.alarms.slice()
        for (var i = 0; i < list.length; i++) {
            if (list[i].id === id) {
                list[i] = Object.assign({}, list[i], { enabled: enabled, at: 0 })
                root.alarms = list
                return
            }
        }
    }

    // A snooze is a one-shot entry; once it has fired it must not stay in the list.
    function _dropFiredSnooze(id) {
        if (root.alarms.some(function(a) { return a.id === id && a.snooze === true }))
            root.alarms = root.alarms.filter(function(a) { return a.id !== id })
    }

    function _ring(id) {
        root.firingAlarmId = id
        root._rings = 0
        _alarmSoundProc.running = true
    }
    function _ringNext() {
        const left = root._waiting.filter(w => Date.now() - w.at < 3600000 && root.alarms.some(a => a.id === w.id))
        root._waiting = left.slice(1)
        if (left.length > 0) root._ring(left[0].id)
    }

    function dismissFiringAlarm() {
        root._dropFiredSnooze(root.firingAlarmId)
        root.firingAlarmId = ""
        root._ringNext()
    }

    function snoozeFiringAlarm(minutes) {
        root._dropFiredSnooze(root.firingAlarmId)
        root.firingAlarmId = ""
        var until = new Date(Date.now() + (minutes || 9) * 60000)
        root.addAlarm(until.getHours(), until.getMinutes(), I18n.tr("Snooze"), [], Math.floor(until.getTime() / 60000))
        root._ringNext()
    }

    function _checkAlarms() {
        if (!root._begun) return
        var now = Date.now()
        var due = Schedule.due(root.alarms, root._lastCheckedMinute, now)
        root._lastCheckedMinute = Math.floor(now / 60000)
        if (due.length === 0) return
        const ids = due.map(a => a.id)
        const before = root._waiting.filter(w => !ids.includes(w.id))
        due.forEach(function(a) {
            if (!a.repeatDays || a.repeatDays.length === 0) root.setAlarmEnabled(a.id, false)
        })
        root._waiting = ids.slice(1).map(id => ({ id: id, at: now })).concat(before)
        alarmAdapter.checked = root._lastCheckedMinute
        root._ring(ids[0])
    }

    Process {
        id: _alarmSoundProc
        command: ["sh", "-c",
            // The player runs in the background so that stopping sh also stops it.
            "p=; trap 'kill $p 2>/dev/null; exit 0' TERM INT; " +
            "play() { \"$@\" 2>/dev/null & p=$!; wait $p; }; " +
            "S=\"$HOME/.local/share/quickintosh/sounds/alarm.wav\"; " +
            "if [ -r \"$S\" ]; then play pw-play --volume 0.70 \"$S\" || play paplay \"$S\" || true; " +
            "else play paplay /usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga || true; fi"]
        onExited: if (root.firingAlarmId !== "") _ringAgain.restart()
    }

    Timer {
        id: _nextMinute
        running: root.alarms.some(function(a) { return a && a.enabled })
        repeat: true
        onRunningChanged: {
            if (!running) return
            if (root._begun) root._lastCheckedMinute = Math.floor(Date.now() / 60000)
            interval = Schedule.untilNextMinute(Date.now())
        }
        onTriggered: {
            root._checkAlarms()
            interval = Schedule.untilNextMinute(Date.now())
        }
    }
}
