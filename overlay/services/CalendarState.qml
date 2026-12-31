pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root

    reloadableId: "calendarState"

    property bool available: false
    property var events: []
    property date queryStart: new Date()

    Process {
        id: _detect
        running: true
        command: ["sh", "-c", "command -v khal >/dev/null 2>&1 && echo yes || echo no"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.available = text.trim() === "yes"
                if (root.available) root.refresh()
            }
        }
    }

    function refresh() {
        if (!root.available || _listProc.running) return
        root.queryStart = new Date()
        _listProc.running = true
    }

    Process {
        id: _listProc
        command: ["khal", "list", "--json", "uid", "--json", "title", "--json", "start-time", "--json", "end-time",
                  "--json", "start-date", "--json", "end-date", "today", "3d"]
        stdout: StdioCollector {
            onStreamFinished: root._parse(text)
        }
    }

    function _parse(text) {
        const result = []
        const lines = text.trim().split("\n").filter(line => line.trim())
        try {
            for (let i = 0; i < lines.length; ++i) {
                const day = new Date(root.queryStart)
                day.setDate(day.getDate() + i)
                for (const event of JSON.parse(lines[i])) {
                    const start = event["start-time"] || ""
                    const end = event["end-time"] || ""
                    result.push({day: I18n.date(day, "yyyy-MM-dd"), title: event.title, uid: event.uid,
                                 time: end && start ? start + "–" + end : start,
                                 spans: event["start-date"] !== event["end-date"], // listed under each of its days
                                 allDay: !start})
                }
            }
        } catch (error) {
            console.warn("Could not read calendar output:", error.message)
            return
        }
        root.events = result
    }

    Timer {
        interval: 15 * 60 * 1000
        running: root.available
        repeat: true
        onTriggered: root.refresh()
    }
}
