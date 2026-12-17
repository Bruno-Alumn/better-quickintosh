import "NotificationGrid.js" as GridSlots
pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.services

Singleton {
    id: root

    reloadableId: "controlCatalog"

    readonly property int box: 54
    readonly property int boxMargin: 8
    readonly property int cell: root.box + root.boxMargin
    readonly property int gridW: 4
    readonly property int editExtraRows: 2
    readonly property int maxRows: 16

    property bool galleryOpen: false
    property var preview: null
    property var leaving: []

    readonly property var categories: [
        { key: "connectivity", title: I18n.tr("Connectivity"), icon: "notch/bluetooth.svg",  tint: Theme.accent },
        { key: "media",        title: I18n.tr("Media"),        icon: "music/play.svg",        tint: "#ff375f" },
        { key: "display",      title: I18n.tr("Display"),      icon: "sun-small.svg",         tint: "#ff9f0a" },
        { key: "focus",        title: I18n.tr("Focus"),        icon: "notch/moon.svg",               tint: "#5e5ce6" },
        { key: "screen",       title: I18n.tr("Screen Capture"),       icon: "notch/crop.svg", tint: "#30d158" },
        { key: "utilities",    title: I18n.tr("Utilities"),    icon: "notch/clock.svg",       tint: "#64d2ff" },
        { key: "gaming",       title: I18n.tr("Gaming"),       icon: "notch/zap.svg",         tint: "#bf5af2" }
    ]

    readonly property var items: ShellConfig.options.controlCenter.items

    readonly property var controls: ExtraControls.entries.concat([
        { id: "wifiWidget",      title: I18n.tr("Wi-Fi"),         icon: "wifi/nm-signal-100-symbolic.svg", category: "connectivity", w: 2, h: 1, subtitle: I18n.tr("Network") },
        { id: "musicWidget",     title: I18n.tr("Now Playing"),   icon: "music/play.svg",                  category: "media",        w: 2, h: 2, subtitle: I18n.tr("Not Playing") },
        { id: "btWidget",        title: I18n.tr("Bluetooth"),     icon: "bluetooth/bluetooth.svg",         category: "connectivity", w: 1, h: 1, subtitle: "" },
        { id: "adWidget",        title: I18n.tr("KDE Connect"),   icon: "devices/smartphone.svg",          category: "connectivity", w: 1, h: 1, subtitle: "" },
        { id: "focusWidget",     title: I18n.tr("Focus"),         icon: "notch/moon.svg",                         category: "focus",        w: 2, h: 1, subtitle: I18n.tr("Off") },
        { id: "stageWidget",     title: I18n.tr("Capture Region"),    icon: "notch/crop.svg",           category: "screen",       w: 1, h: 1, subtitle: "" },
        { id: "shareWidget",     title: I18n.tr("Capture Monitor"),  icon: "notch/monitor.svg",                 category: "screen",       w: 1, h: 1, subtitle: "" },
        { id: "displayWidget",   title: I18n.tr("Display"),       icon: "sun-small.svg",                   category: "display",      w: 4, h: 1, subtitle: "" },
        { id: "volumeWidget",    title: I18n.tr("Sound"),         icon: "volume/audio-volume-3.svg",       category: "media",        w: 4, h: 1, subtitle: "" },
        { id: "darkWidget",      title: I18n.tr("Theme"),         icon: "settings/appearance.svg",         category: "display",      w: 2, h: 1, subtitle: "" },
        { id: "calcWidget",      title: I18n.tr("Calculator"),    icon: "calculator.svg",                  category: "utilities",    w: 1, h: 1, subtitle: "" },
        { id: "gameModeWidget",  title: I18n.tr("Game Mode"),     icon: "notch/zap.svg",                   category: "gaming",       w: 1, h: 1, subtitle: "" },
        { id: "timerWidget",     title: I18n.tr("Timer"),         icon: "notch/clock.svg",                 category: "utilities",    w: 1, h: 1, subtitle: "" },
        { id: "alarmWidget",     title: I18n.tr("Alarm"),         icon: "notch/bell.svg",                  category: "utilities",    w: 1, h: 1, subtitle: "" },
        { id: "stopwatchWidget", title: I18n.tr("Stopwatch"),     icon: "notch/watch.svg",                 category: "utilities",    w: 1, h: 1, subtitle: "" },
        { id: "keepAwakeWidget", title: I18n.tr("Keep Awake"),    icon: "notch/coffee.svg",                category: "utilities",    w: 1, h: 1, subtitle: "" },
        { id: "nightShiftWidget", title: I18n.tr("Night Shift"), icon: "notch/sunset.svg",                category: "display",      w: 1, h: 1, subtitle: "" }
    ])

    readonly property var built: root.build(root.savedPositions(), "")
    readonly property var packedLayout: root.built.layout
    readonly property var occupied: root.built.occupied
    readonly property int lastRow: root.built.lastRow
    readonly property int shownRows: root.lastRow + 1 + (root.galleryOpen ? root.editExtraRows : 0)

    Timer {
        id: leaveTimer
        interval: ShellMotion.fade(0.8) + 40
        onTriggered: root.leaving = []
    }

    function compact(list) {
        const rows = {}
        for (const item of list) {
            const info = root.infoOf(item.type)
            if (!info || item.y === undefined) continue
            for (let dy=0; dy<info.h; dy++) rows[item.y+dy] = true
        }
        const map = GridSlots.rowMap(rows)
        return list.map(item => map[item.y] === undefined ? item : Object.assign({},item,{y:map[item.y]}))
    }

    function savedPositions() {
        var out = {}
        const saved = root.compact(root.items)
        for (var i = 0; i < saved.length; i++) {
            var it = saved[i]
            if (it.x !== undefined && it.y !== undefined) out[it.uid] = { x: it.x, y: it.y }
        }
        return out
    }

    function currentSaved() {
        var out = {}
        var layout = root.packedLayout
        for (var uid in layout) out[uid] = { x: layout[uid].xPos, y: layout[uid].yPos }
        return out
    }

    function key(x, y) {
        return x + "," + y
    }

    function isFree(occupied, x, y, w, h) {
        if (x < 0 || y < 0 || x + w > root.gridW || y + h > root.maxRows) return false
        for (var dy = 0; dy < h; dy++) {
            for (var dx = 0; dx < w; dx++) {
                if (occupied[root.key(x + dx, y + dy)]) return false
            }
        }
        return true
    }

    function mark(occupied, x, y, w, h) {
        for (var dy = 0; dy < h; dy++) {
            for (var dx = 0; dx < w; dx++) occupied[root.key(x + dx, y + dy)] = true
        }
    }

    function build(saved, skipUid) {
        var layout = {}
        var occupied = {}
        var lastRow = 0
        var pending = []
        for (var i = 0; i < root.items.length; i++) {
            var it = root.items[i]
            var info = root.infoOf(it.type)
            if (!info || it.uid === skipUid) continue
            var pos = saved[it.uid]
            if (pos && root.isFree(occupied, pos.x, pos.y, info.w, info.h)) {
                root.mark(occupied, pos.x, pos.y, info.w, info.h)
                layout[it.uid] = { xPos: pos.x, yPos: pos.y, wUnits: info.w, hUnits: info.h }
                lastRow = Math.max(lastRow, pos.y + info.h - 1)
            } else {
                pending.push({ uid: it.uid, info: info })
            }
        }
        for (var j = 0; j < pending.length; j++) {
            var item = pending[j]
            var spot = root.firstFree(occupied, item.info.w, item.info.h)
            if (!spot) continue
            root.mark(occupied, spot.x, spot.y, item.info.w, item.info.h)
            layout[item.uid] = { xPos: spot.x, yPos: spot.y, wUnits: item.info.w, hUnits: item.info.h }
            lastRow = Math.max(lastRow, spot.y + item.info.h - 1)
        }
        return { layout: layout, occupied: occupied, lastRow: lastRow }
    }

    function infoOf(type) {
        for (var i = 0; i < root.controls.length; i++) {
            if (root.controls[i].id === type) return root.controls[i]
        }
        return null
    }

    function typeOfUid(uid) {
        for (var i = 0; i < root.items.length; i++) {
            if (root.items[i].uid === uid) return root.items[i].type
        }
        for (var j = 0; j < root.leaving.length; j++) {
            if (root.leaving[j].uid === uid) return root.leaving[j].type
        }
        return ""
    }

    function isLeaving(uid) {
        for (var i = 0; i < root.leaving.length; i++) {
            if (root.leaving[i].uid === uid) return true
        }
        return false
    }

    function instancesOfType(type) {
        var out = root.items.filter(function(it) { return it.type === type }).map(function(it) { return { uid: it.uid } })
        for (var i = 0; i < root.leaving.length; i++) {
            if (root.leaving[i].type === type) out.push({ uid: root.leaving[i].uid })
        }
        return out
    }

    function firstFree(occupied, w, h) {
        for (var y = 0; y + h <= root.maxRows; y++) {
            for (var x = 0; x + w <= root.gridW; x++) {
                if (root.isFree(occupied, x, y, w, h)) return { x: x, y: y }
            }
        }
        return null
    }

    function nearestIn(occupied, w, h, fx, fy) {
        var best = null
        var bestDist = 1e9
        for (var y = 0; y + h <= root.maxRows; y++) {
            for (var x = 0; x + w <= root.gridW; x++) {
                if (!root.isFree(occupied, x, y, w, h)) continue
                var d = (x - fx) * (x - fx) + (y - fy) * (y - fy)
                if (d < bestDist) {
                    bestDist = d
                    best = { x: x, y: y }
                }
            }
        }
        return best
    }

    function resolve(uid, type, fx, fy) {
        var info = root.infoOf(type)
        if (!info) return null
        var rest = root.build(root.currentSaved(), uid)
        var rows = Math.max(info.h, Math.min(root.maxRows, rest.lastRow + 1 + root.editExtraRows))
        var x = Math.max(0, Math.min(root.gridW - info.w, Math.round(fx)))
        var y = Math.max(0, Math.min(rows - info.h, Math.round(fy)))
        var colliders = []
        var occupied = {}
        for (var id in rest.layout) {
            var pos = rest.layout[id]
            var hit = x < pos.xPos + pos.wUnits && x + info.w > pos.xPos && y < pos.yPos + pos.hUnits && y + info.h > pos.yPos
            if (hit) colliders.push(id)
            else root.mark(occupied, pos.xPos, pos.yPos, pos.wUnits, pos.hUnits)
        }
        root.mark(occupied, x, y, info.w, info.h)
        var old = root.packedLayout[uid]
        var moves = {}
        for (var j = 0; j < colliders.length; j++) {
            var ci = root.infoOf(root.typeOfUid(colliders[j]))
            var orig = rest.layout[colliders[j]]
            var spot = null
            if (colliders.length === 1 && old && root.isFree(occupied, old.xPos, old.yPos, ci.w, ci.h)) spot = { x: old.xPos, y: old.yPos }
            else spot = root.nearestIn(occupied, ci.w, ci.h, orig.xPos, orig.yPos)
            if (!spot) return null
            root.mark(occupied, spot.x, spot.y, ci.w, ci.h)
            moves[colliders[j]] = spot
        }
        const next = [{uid:uid,type:type,x:x,y:y}]
        for (const key in rest.layout) {
            const current = rest.layout[key]
            const dest = moves[key] || {x:current.xPos,y:current.yPos}
            next.push({uid:key,type:root.typeOfUid(key),x:dest.x,y:dest.y})
        }
        const packed = root.compact(next)
        for (let i=1; i<packed.length; i++) {
            const entry = packed[i]
            if (entry.y !== next[i].y) moves[entry.uid] = {x:entry.x,y:entry.y}
        }
        return { uid: uid, type: type, x: x, y: packed[0].y, moves: moves }
    }

    function setPreview(uid, type, fx, fy) {
        root.preview = root.resolve(uid, type, fx, fy)
    }

    function clearPreview() {
        root.preview = null
    }

    function commitPreview() {
        var p = root.preview
        root.preview = null
        if (!p) return false
        root.place(p.uid, p.type, p.x, p.y, p.moves)
        return true
    }

    function place(uid, type, x, y, moves) {
        if (!root.items.some(it => it.uid === uid) && ShellConfig.ccWidgetVisible(type)) return
        if (!root.infoOf(type)) return
        var layout = root.packedLayout
        var list = []
        var existing = false
        for (var i = 0; i < root.items.length; i++) {
            var it = root.items[i]
            var pos = layout[it.uid]
            if (it.uid === uid) {
                existing = true
                list.push({ uid: it.uid, type: it.type, x: x, y: y })
            } else if (moves && moves[it.uid]) {
                list.push({ uid: it.uid, type: it.type, x: moves[it.uid].x, y: moves[it.uid].y })
            } else if (pos) {
                list.push({ uid: it.uid, type: it.type, x: pos.xPos, y: pos.yPos })
            } else {
                list.push({ uid: it.uid, type: it.type })
            }
        }
        if (!existing) list.push({ uid: type + "_" + Date.now(), type: type, x: x, y: y })
        ShellConfig.options.controlCenter.items = root.compact(list)
    }

    function add(type) {
        if (ShellConfig.ccWidgetVisible(type)) return
        if (!root.infoOf(type)) return
        var list = root.items.slice()
        list.push({ uid: type + "_" + Date.now(), type: type })
        ShellConfig.options.controlCenter.items = root.compact(list)
    }

    function remove(uid) {
        var type = root.typeOfUid(uid)
        if (!type) return
        var layout = root.packedLayout
        var list = []
        for (var i = 0; i < root.items.length; i++) {
            var it = root.items[i]
            if (it.uid === uid) continue
            var pos = layout[it.uid]
            list.push(pos ? { uid: it.uid, type: it.type, x: pos.xPos, y: pos.yPos } : { uid: it.uid, type: it.type })
        }
        root.leaving = root.leaving.concat([{ uid: uid, type: type }])
        leaveTimer.restart()
        ShellConfig.options.controlCenter.items = root.compact(list)
    }
}
