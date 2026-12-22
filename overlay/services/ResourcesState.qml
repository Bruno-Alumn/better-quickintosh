pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root
    property int watchers:0
    property int storageWatchers:0
    function watch(active){watchers=Math.max(0,watchers+(active ? 1:-1))}
    function watchStorage(active){storageWatchers=Math.max(0,storageWatchers+(active ? 1:-1))}

    reloadableId: "resourcesState"

    property real cpuPercent:     0
    property string cpuName:      ""
    property real cpuTempC:       0
    property bool cpuTempAvailable: false

    property real memoryPercent:  0
    property real memoryUsedGb:   0
    property real memoryTotalGb:  0

    property real storagePercent: 0
    property real storageUsedGb:  0
    property real storageTotalGb: 0
    property string storageDevice: "sda"

    property real netDownBps: 0
    property real netUpBps:   0
    property real netTotalDownGb: 0
    property real netTotalUpGb:   0

    property var cpuHistory: []
    property var memoryHistory: []
    property var storageHistory: []
    property var batteryHistory: []
    property var topMemory: []
    property int topMemoryWatchers: 0

    function _pushHistory(list, value) {
        var next = list.concat([value])
        return next.length > 40 ? next.slice(next.length - 40) : next
    }

    Process {
        id: _topProc
        command: ["sh", "-c", "ps -eo comm=,rss= --sort=-rss | head -n 60"]
        stdout: StdioCollector { onStreamFinished: root._parseTop(text) }
    }

    function _parseTop(raw) {
        var sums = {}
        var lines = raw.trim().split("\n")
        for (var i = 0; i < lines.length; i++) {
            var m = lines[i].trim().match(/^(.+?)\s+(\d+)$/)
            if (!m) continue
            sums[m[1]] = (sums[m[1]] || 0) + Number(m[2])
        }
        var list = []
        for (var name in sums) list.push({ name: name, mb: sums[name] / 1024 })
        list.sort(function(a, b) { return b.mb - a.mb })
        root.topMemory = list.slice(0, 6)
    }

    property var _prevCpu: null
    property var _prevNet: null

    FileView {
        id: _cpuFile
        path: "/proc/stat"
        watchChanges: false
        onLoaded: {
            var raw = text()
            var nl = raw.indexOf("\n")
            root._parseCpu(nl >= 0 ? raw.slice(0, nl) : raw)
        }
    }

    function _parseCpu(line) {
        var parts = line.trim().split(/\s+/).slice(1).map(Number)
        if (parts.length < 4) return
        var idle  = parts[3] + (parts[4] || 0)
        var total = parts.reduce((a, b) => a + b, 0)
        if (root._prevCpu) {
            var deltaTotal = total - root._prevCpu.total
            var deltaIdle  = idle  - root._prevCpu.idle
            if (deltaTotal > 0) {
                root.cpuPercent = Math.max(0, Math.min(100, 100 * (1 - deltaIdle / deltaTotal)))
                root.cpuHistory = root._pushHistory(root.cpuHistory, root.cpuPercent)
            }
        }
        root._prevCpu = { total: total, idle: idle }
    }

    FileView {
        id: _cpuNameFile
        path: "/proc/cpuinfo"
        watchChanges: false
        onLoaded: {
            var m = text().match(/^model name\s*:\s*(.+)$/m)
            if (m) root.cpuName = m[1].trim()
        }
    }

    Process {
        id: _cpuTempProc
        command: ["sh", "-c",
            "for z in /sys/class/thermal/thermal_zone*/; do " +
            "  t=$(cat \"$z/type\" 2>/dev/null); " +
            "  if echo \"$t\" | grep -qiE 'x86_pkg_temp|cpu|k10temp|coretemp'; then cat \"$z/temp\" 2>/dev/null; exit; fi; " +
            "done; " +
            "cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || true"]
        stdout: StdioCollector {
            onStreamFinished: {
                var v = parseFloat(text.trim())
                if (!isNaN(v) && v > 0) {
                    root.cpuTempC = v > 1000 ? v / 1000 : v
                    root.cpuTempAvailable = true
                } else {
                    root.cpuTempAvailable = false
                }
            }
        }
    }

    FileView {
        id: _memFile
        path: "/proc/meminfo"
        watchChanges: false
        onLoaded: root._parseMem(text())
    }

    function _parseMem(raw) {
        var totalMatch = raw.match(/^MemTotal:\s+(\d+)/m)
        var availMatch = raw.match(/^MemAvailable:\s+(\d+)/m)
        if (!totalMatch || !availMatch) return
        var totalKb = Number(totalMatch[1]), availKb = Number(availMatch[1])
        if (!(totalKb > 0)) return
        var usedKb  = totalKb - availKb
        root.memoryTotalGb = totalKb / 1048576
        root.memoryUsedGb  = usedKb  / 1048576
        root.memoryPercent = Math.max(0, Math.min(100, 100 * usedKb / totalKb))
        root.memoryHistory = root._pushHistory(root.memoryHistory, root.memoryPercent)
    }

    Process {
        id: _storageProc
        command: ["sh", "-c", "df -B1 --output=pcent,used,size,source / | tail -1"]
        stdout: StdioCollector { onStreamFinished: root._parseStorage(text) }
    }

    function _parseStorage(line) {
        var parts = line.trim().split(/\s+/)
        if (parts.length < 4) return
        var pcent = parseFloat(parts[0].replace('%', ''))
        var used  = parseFloat(parts[1])
        var size  = parseFloat(parts[2])
        if (!isNaN(pcent)) {
            root.storagePercent = pcent
            root.storageHistory = root._pushHistory(root.storageHistory, pcent)
        }
        if (!isNaN(used))  root.storageUsedGb  = used / 1e9
        if (!isNaN(size))  root.storageTotalGb = size / 1e9
        var dev = parts[3] || ""
        var m = dev.match(/([a-zA-Z0-9]+)$/)
        if (m) root.storageDevice = m[1].replace(/^(nvme\d+n\d+|mmcblk\d+)(p\d+)?$|[0-9]+$/, "$1")
    }

    FileView {
        id: _netFile
        path: "/proc/net/dev"
        watchChanges: false
        onLoaded: root._parseNet(text())
    }

    function _parseNet(raw) {
        var lines = raw.trim().split("\n")
        var rx = 0, tx = 0
        for (var i = 2; i < lines.length; i++) {
            var colon = lines[i].indexOf(":")
            if (colon < 0) continue
            var iface = lines[i].slice(0, colon).trim()
            if (iface === "lo") continue
            var cols = lines[i].slice(colon + 1).trim().split(/\s+/)
            if (cols.length < 9) continue
            rx += Number(cols[0]) || 0
            tx += Number(cols[8]) || 0
        }
        var now = Date.now()
        if (root._prevNet) {
            var dt = (now - root._prevNet.t) / 1000
            if (dt > 0) {
                root.netDownBps = Math.max(0, (rx - root._prevNet.rx) / dt)
                root.netUpBps   = Math.max(0, (tx - root._prevNet.tx) / dt)
            }
        } else {
            root._sessionStartRx = rx
            root._sessionStartTx = tx
        }
        root.netTotalDownGb = Math.max(0, (rx - (root._sessionStartRx || rx)) / 1073741824)
        root.netTotalUpGb   = Math.max(0, (tx - (root._sessionStartTx || tx)) / 1073741824)
        root._prevNet = { rx: rx, tx: tx, t: now }
    }
    property real _sessionStartRx: 0
    property real _sessionStartTx: 0

    Timer {
        interval: 2000
        running: root.watchers > 0 && !GameMode.enabled && !SettingsPreferences.locked
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            _cpuFile.reload()
            _memFile.reload()
            _netFile.reload()
            root.batteryHistory = root._pushHistory(root.batteryHistory, NotchState.batteryPercent)
            if (root.topMemoryWatchers > 0 && !_topProc.running) _topProc.running = true
        }
    }

    Timer {
        interval: 60000
        running: (root.watchers > 0 || root.storageWatchers > 0) && !GameMode.enabled && !SettingsPreferences.locked
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!_storageProc.running) _storageProc.running = true
            if (root.watchers > 0 && !_cpuTempProc.running) _cpuTempProc.running = true
        }
    }
}
