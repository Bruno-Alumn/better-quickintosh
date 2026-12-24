pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "ResourceParse.js" as Parse

Singleton {
    id: root
    property int watchers:0
    property int storageWatchers:0
    property int panelWatchers:0
    property bool panelCpuReady:false
    property bool panelMemoryReady:false
    property bool panelTemperatureReady:false
    readonly property bool desktopSampling:watchers>0 && !GameMode.enabled && !SettingsPreferences.locked
    readonly property bool storageSampling:(watchers>0 || storageWatchers>0) && !GameMode.enabled && !SettingsPreferences.locked
    readonly property bool panelSampling:panelWatchers>0
    function watch(active){watchers=Math.max(0,watchers+(active ? 1:-1))}
    function watchStorage(active){storageWatchers=Math.max(0,storageWatchers+(active ? 1:-1))}
    function watchPanel(active){
        panelWatchers=Math.max(0,panelWatchers+(active ? 1:-1))
    }
    onPanelSamplingChanged:{
        panelCpuReady=false
        panelMemoryReady=false
        panelTemperatureReady=false
        if(!panelSampling)return
        // Do not average the first CPU sample across time spent playing.
        _prevCpu=null
        _cpuFile.reload()
        _memFile.reload()
        if(_cpuTempPath)_cpuTempFile.reload()
        else if(!_cpuTempProc.running)_cpuTempProc.running=true
    }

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

    property double _topAt: 0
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
                root.panelCpuReady = root.panelSampling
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

    // Looking for the sensor starts a shell once; after that its file is read directly.
    property string _cpuTempPath: ""
    Process {
        id: _cpuTempProc
        command: ["sh", Quickshell.shellDir + "/tools/cpu-temp-path.sh"]
        stdout: StdioCollector { onStreamFinished: root._cpuTempPath = text.trim() }
    }
    FileView {
        id: _cpuTempFile
        path: root._cpuTempPath
        printErrors: false
        onLoaded: {
            var v = parseFloat(text().trim())
            root.cpuTempAvailable = !isNaN(v) && v > 0
            if (root.cpuTempAvailable) {
                root.cpuTempC = v > 1000 ? v / 1000 : v
                root.panelTemperatureReady = root.panelSampling
            }
        }
        // hwmon numbers can change when a driver is loaded again: search anew.
        onLoadFailed: { root.cpuTempAvailable = false; root._cpuTempPath = "" }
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
        root.panelMemoryReady = root.panelSampling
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
        var sum = Parse.traffic(raw)
        var rx = sum.rx, tx = sum.tx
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
        running: root.desktopSampling || root.panelSampling
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            _cpuFile.reload()
            _memFile.reload()
            if (root._cpuTempPath) _cpuTempFile.reload()
            if (!root.desktopSampling) return
            _netFile.reload()
            root.batteryHistory = root._pushHistory(root.batteryHistory, NotchState.batteryPercent)
            // ps walks through every process; the list of the largest hardly changes in 2 s.
            if (root.topMemoryWatchers > 0 && !_topProc.running && Math.abs(Date.now() - root._topAt) >= 5500) {
                root._topAt = Date.now()
                _topProc.running = true
            }
        }
    }

    Timer {
        interval: 60000
        running: root.storageSampling || root.panelSampling
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (root.storageSampling && !_storageProc.running) _storageProc.running = true
            if ((root.desktopSampling || root.panelSampling) && !root._cpuTempPath && !_cpuTempProc.running) _cpuTempProc.running = true
        }
    }
}
