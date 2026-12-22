pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root
    property var pendingConfiguration:({})
    Timer{id:configurationFrame;interval:16;onTriggered:root.flushConfiguration()}
    function flushConfiguration(){
        const patches=root.pendingConfiguration,keys=Object.keys(patches)
        if(!keys.length)return
        root.pendingConfiguration={}
        for(const zone of ['desktop','notifCenter']){
            const list=(zone==='desktop' ? root.desktop:root.notifCenter).slice();let changed=false
            for(const key of keys){const patch=patches[key];if(patch.zone!==zone)continue
                const index=root.indexOfId(list,patch.id);if(index<0)continue
                const previous=list[index],next=Object.assign({},previous,patch.changes)
                if(Object.keys(patch.changes).some(field=>JSON.stringify(previous[field])!==JSON.stringify(next[field]))){list[index]=next;changed=true}
            }
            if(changed)root.setList(zone,list)
        }
    }
    onEditingIdChanged:root.flushConfiguration()
    onEditingZoneChanged:root.flushConfiguration()
    property var galleryDrag:null
    property var desktopBackdrop:null
    property string resizingId:""

    property alias desktopMenuMaterial:widgetsAdapter.desktopMenuMaterial
    property alias widgetMaterial:widgetsAdapter.widgetMaterial
    property alias allowCtrlFreePlacement:widgetsAdapter.allowCtrlFreePlacement
    property alias avoidDesktopIcons:widgetsAdapter.avoidDesktopIcons

    reloadableId: "widgetState"

    readonly property string filePath: Quickshell.env("HOME") + "/.config/quickintosh/core/widgets.json"

    property alias desktop: widgetsAdapter.desktop
    property alias notifCenter: widgetsAdapter.notifCenter
    property alias snapDesktopIcons:widgetsAdapter.snapDesktopIcons
    property alias iconPositions: widgetsAdapter.iconPositions
    property alias desktopSort: widgetsAdapter.desktopSort
    property alias showHidden: widgetsAdapter.showHidden
    property alias showDesktopIcons: widgetsAdapter.showDesktopIcons
    property bool desktopResizing:false
    Timer{id:desktopResizeIdle;interval:180;onTriggered:root.desktopResizing=false}
    function resizeDesktopIcons(size){
        root.desktopResizing=true;desktopResizeIdle.restart()
        root.iconSize=Math.max(32,Math.min(128,Math.round(size)))
    }
    property alias iconSize: widgetsAdapter.iconSize
    property alias iconSpacing: widgetsAdapter.iconSpacing
    property alias showDesktopWidgets: widgetsAdapter.showDesktopWidgets
    property alias widgetStyle: widgetsAdapter.widgetStyle
    property alias dimWidgets: widgetsAdapter.dimWidgets
    readonly property color effectiveWidgetTint:AppearanceState.iconColor
    property alias widgetTint: widgetsAdapter.widgetTint
    property string editingId:""
    property string editingZone:"desktop"
    function editWidget(zone,id){root.editingZone=zone;root.editingId=id}

    property string galleryZone: ""
    property bool typing: false
    property string galleryTheme: "auto"
    property int areaWidth: 1280
    property int areaHeight: 720
    readonly property int edgeMargin: 12

    Timer {
        id: clampBoundsTimer
        interval: 120
        onTriggered: root.clampAllDesktopWidgets()
    }
    onAreaWidthChanged: if (areaWidth >= 400 && areaHeight >= 300) clampBoundsTimer.restart()
    onAreaHeightChanged: if (areaWidth >= 400 && areaHeight >= 300) clampBoundsTimer.restart()

    function clampRect(x, y, w, h) {
        var m = root.edgeMargin
        var maxX = Math.max(m, root.areaWidth - w - m)
        var maxY = Math.max(m, root.areaHeight - h - m)
        return {
            x: Math.round(Math.max(m, Math.min(x, maxX))),
            y: Math.round(Math.max(m, Math.min(y, maxY)))
        }
    }

    function clampAllDesktopWidgets() {
        if (root.areaWidth < 400 || root.areaHeight < 300) return
        var list = root.desktop.slice()
        var changed = false
        for (var i = 0; i < list.length; i++) {
            var w = list[i]
            var d = root.sizeOf(w)
            var c = root.clampRect(w.x, w.y, d.w, d.h)
            if (c.x !== w.x || c.y !== w.y) {
                list[i] = Object.assign({}, w, { x: c.x, y: c.y })
                changed = true
            }
        }
        if (changed) root.desktop = list
    }

    readonly property int cell: 153
    readonly property int gap: 14
    readonly property int step: root.cell + root.gap
    readonly property int desktopOffsetX: 16
    readonly property int desktopOffsetY: 44

    Timer {
        id: reloadTimer
        interval: 100
        // A pending local change is newer than the file and is about to replace it.
        onTriggered: if (!writeTimer.running) widgetsFile.reload()
    }

    Timer {
        id: writeTimer
        interval: 100
        onTriggered: widgetsFile.writeAdapter()
    }

    FileView {
        id: widgetsFile
        path: root.filePath
        watchChanges: true
        onFileChanged: reloadTimer.restart()
        onAdapterUpdated: writeTimer.restart()
        onLoadFailed: function(error) {
            if (error === FileViewError.FileNotFound) writeAdapter()
        }

        JsonAdapter {
            id: widgetsAdapter
            property list<var> desktop: []
            property list<var> notifCenter: [
                { "id": "w_default_weather", "type": "weather", "size": "m", "x": 0, "y": 0 }
            ]
            property bool snapDesktopIcons:true
            property list<var> iconPositions: []
            property string desktopSort: "name"
            property bool showHidden: false
            property bool showDesktopIcons:true
            property int iconSize:56
            property int iconSpacing:40
            property bool showDesktopWidgets:true
            property string desktopMenuMaterial:"glass"
            property string widgetMaterial:"glass"
            property bool allowCtrlFreePlacement:true
            property bool avoidDesktopIcons:true
            property string widgetStyle:"auto"
            property string dimWidgets:"auto"
            property string widgetTint:"#5589c9"
        }
    }

    function sizeOf(size) {
        if(typeof size==='object' && size){
            const preset=root.sizeOf(size.size)
            return {w:size.customWidth>0 ? size.customWidth:preset.w,h:size.customHeight>0 ? size.customHeight:preset.h}
        }
        const extended={portrait:{w:153,h:320},banner:{w:487,h:153},wide:{w:487,h:320},tall:{w:320,h:487},square:{w:487,h:487}}
        if(extended[size])return extended[size]
        var wide = root.cell * 2 + root.gap
        if (size === "m") return { w: wide, h: root.cell }
        if (size === "l") return { w: wide, h: wide }
        return { w: root.cell, h: root.cell }
    }

    function listOf(zone) {
        root.flushConfiguration()
        return zone === "desktop" ? root.desktop.slice() : root.notifCenter.slice()
    }

    function setList(zone, list) {
        if (zone === "desktop") root.desktop = list
        else root.notifCenter = list
    }

    function indexOfId(list, id) {
        for (var i = 0; i < list.length; i++) {
            if (list[i].id === id) return i
        }
        return -1
    }

    function collides(list, skipId, x, y, w, h) {
        // Desktop files/folders dynamically flow around widgets in DesktopLayer.qml,
        // so widgets only avoid colliding with other desktop widgets.
        for (var i = 0; i < list.length; i++) {
            var o = list[i]
            if (o.id === skipId || o.locked===true) continue
            var d = root.sizeOf(o)
            if (x < o.x + d.w && x + w > o.x && y < o.y + d.h && y + h > o.y) return true
        }
        return false
    }

    function freeSlot(list, skipId, size) {
        var d = root.sizeOf(size)
        var m = root.edgeMargin
        var cols = Math.max(1, Math.floor((root.areaWidth - m * 2) / root.step))
        var rows = Math.max(1, Math.floor((root.areaHeight - m * 2) / root.step))
        for (var c = 0; c < cols; c++) {
            for (var r = 0; r < rows; r++) {
                var x = m + c * root.step
                var y = m + r * root.step
                if (x + d.w > root.areaWidth - m || y + d.h > root.areaHeight - m) continue
                if (!root.collides(list, skipId, x, y, d.w, d.h)) return { x: x, y: y }
            }
        }
        return root.clampRect(m, m, d.w, d.h)
    }

    function nearestFree(list, skipId, size, x, y) {
        var d = root.sizeOf(size)
        var m = root.edgeMargin
        var cols = Math.max(1, Math.floor((root.areaWidth - m * 2) / root.step))
        var rows = Math.max(1, Math.floor((root.areaHeight - m * 2) / root.step))
        var best = null
        var bestDist = 1e12
        for (var c = 0; c < cols; c++) {
            for (var r = 0; r < rows; r++) {
                var cx = m + c * root.step
                var cy = m + r * root.step
                if (cx + d.w > root.areaWidth - m || cy + d.h > root.areaHeight - m) continue
                if (root.collides(list, skipId, cx, cy, d.w, d.h)) continue
                var dist = (cx - x) * (cx - x) + (cy - y) * (cy - y)
                if (dist < bestDist) {
                    bestDist = dist
                    best = { x: cx, y: cy }
                }
            }
        }
        return best || root.clampRect(x, y, d.w, d.h)
    }

    function hasWidget(zone, type, size, variant, theme) {
        return !!root.matchWidget(zone, type, size, variant, theme)
    }
    function matchWidget(zone, type, size, variant, theme) {
        const entries = zone === "desktop" ? root.desktop : root.notifCenter
        return entries.find(w => w.type === type && w.size === size &&
            (w.variant || "") === (variant || "") && (w.theme || "auto") === (theme || "auto"))
    }

    function addWidget(zone, type, size, variant, theme) {
        if (root.hasWidget(zone, type, size, variant, theme)) return
        var list = root.listOf(zone)
        var entry = { id: "w_" + Date.now(), type: type, variant: variant || "", size: size, theme: theme || "auto", x: 0, y: 0 }
        if (zone === "desktop") {
            var p = root.freeSlot(list, "", size)
            entry.x = p.x
            entry.y = p.y
        }
        list.push(entry)
        root.setList(zone, list)
    }

    function snap(size, x, y, free) {
        var list = root.listOf("desktop")
        var d = root.sizeOf(size)
        var m = root.edgeMargin
        if (free && root.allowCtrlFreePlacement) return root.clampRect(x, y, d.w, d.h)
        var snappedX = m + Math.round((x - m) / root.step) * root.step
        var snappedY = m + Math.round((y - m) / root.step) * root.step
        var clamped = root.clampRect(snappedX, snappedY, d.w, d.h)
        if (root.collides(list, "", clamped.x, clamped.y, d.w, d.h)) return root.nearestFree(list, "", size, clamped.x, clamped.y)
        return clamped
    }

    function addWidgetAt(zone, type, size, variant, x, y, theme, free) {
        if (root.hasWidget(zone, type, size, variant, theme)) return
        if (zone !== "desktop") {
            root.addWidget(zone, type, size, variant, theme)
            return
        }
        var list = root.listOf("desktop")
        var p = root.snap(size, x, y, free)
        list.push({ id: "w_" + Date.now(), type: type, variant: variant || "", size: size, theme: theme || "auto", x: p.x, y: p.y, freePosition:!!free && root.allowCtrlFreePlacement })
        root.setList("desktop", list)
    }

    function entryOf(zone, id) {
        var list = zone === "desktop" ? root.desktop : root.notifCenter
        var i = root.indexOfId(list, id)
        return i < 0 ? null : list[i]
    }

    function removeWidget(zone, id) {
        if(root.resizingId===id)root.resizingId=""
        if(root.editingId===id)root.editingId=""
        root.setList(zone, root.listOf(zone).filter(function(w) { return w.id !== id }))
    }

    function moveWidget(id, x, y, free) {
        var list = root.listOf("desktop")
        var i = root.indexOfId(list, id)
        if (i < 0) return
        var d = root.sizeOf(list[i])
        var m = root.edgeMargin
        free = !!free && root.allowCtrlFreePlacement
        var rawX = free ? x : (m + Math.round((x - m) / root.step) * root.step)
        var rawY = free ? y : (m + Math.round((y - m) / root.step) * root.step)
        var clamped = root.clampRect(rawX, rawY, d.w, d.h)
        var nx = clamped.x
        var ny = clamped.y
        if (!free && root.collides(list, id, nx, ny, d.w, d.h)) {
            var p = root.nearestFree(list, id, list[i], nx, ny)
            nx = p.x
            ny = p.y
        }
        list[i] = Object.assign({}, list[i], { x: nx, y: ny, freePosition: free })
        root.setList("desktop", list)
    }

    function setTheme(zone, id, theme) {
        var list = root.listOf(zone)
        var i = root.indexOfId(list, id)
        if (i < 0) return
        list[i] = Object.assign({}, list[i], { theme: theme })
        root.setList(zone, list)
    }

    function configure(zone,id,changes){
        zone=zone==='desktop' ? 'desktop':'notifCenter'
        if(!root.entryOf(zone,id))return
        const key=zone+':'+id,previous=root.pendingConfiguration[key]
        const merged=Object.assign({},previous?.changes || {},changes)
        root.pendingConfiguration[key]={zone:zone,id:id,changes:merged}
        if(!configurationFrame.running)configurationFrame.start()
    }
    function setImage(zone, id, path) {
        var list = root.listOf(zone)
        var i = root.indexOfId(list, id)
        if (i < 0) return
        list[i] = Object.assign({}, list[i], { image:path, mediaFiles:path ? [path]:[], mediaFolder:'' })
        root.setList(zone, list)
    }

    function resizeWidgetTo(id,width,height,free){
        const list=root.listOf('desktop'),i=root.indexOfId(list,id)
        if(i<0)return false
        const entry=list[i], m=root.edgeMargin
        const w=Math.round(Math.max(100,Math.min(root.areaWidth-entry.x-m,width)))
        const h=Math.round(Math.max(72,Math.min(root.areaHeight-entry.y-m,height)))
        const overlap=(free && root.allowCtrlFreePlacement) || !!entry.freePosition
        if(!overlap && root.collides(list,id,entry.x,entry.y,w,h))return false
        list[i]=Object.assign({},entry,{customWidth:w,customHeight:h,freePosition:overlap})
        root.setList('desktop',list);return true
    }
    function resizeWidget(zone, id, size) {
        var list = root.listOf(zone)
        var i = root.indexOfId(list, id)
        if (i < 0) return
        var next = Object.assign({}, list[i], { size: size, customWidth:0, customHeight:0 })
        if (zone === "desktop") {
            var d = root.sizeOf(size), m = root.edgeMargin
            if (next.x + d.w > root.areaWidth - m || next.y + d.h > root.areaHeight - m
                    || (!next.freePosition && root.collides(list, id, next.x, next.y, d.w, d.h))) {
                var p = root.freeSlot(list, id, size)
                next.x = p.x
                next.y = p.y
            }
        }
        list[i] = next
        root.setList(zone, list)
    }

    function shiftWidget(zone, id, delta) {
        var list = root.listOf(zone)
        var i = root.indexOfId(list, id)
        var j = i + delta
        if (i < 0 || j < 0 || j >= list.length) return
        if(zone==='notifCenter') {
            list=list.map(w=>{const copy=Object.assign({},w);delete copy.gridSlot;return copy})
        }
        var tmp = list[i]
        list[i] = list[j]
        list[j] = tmp
        root.setList(zone, list)
    }

    function openGallery(zone) {
        root.galleryZone = zone
    }

    function closeGallery() {
        root.resizingId=""
        root.galleryDrag=null
        root.galleryZone = ""
    }

    function menuEntries(zone, widget) {
        var entries = []
        if(widget && zone==='desktop')entries.push({label:I18n.tr('Lock Widget'),action:'lock',checkable:true,checked:widget.locked===true})
        if (widget) entries.push({label:I18n.tr("Edit Widget…"),action:"configure"})
        if(widget && zone==='desktop' && ['personalclock','image','musicsticker','textsticker','lyricssticker','notes','shortcuts','microphone','display','storageinfo','systeminfo'].includes(widget.type))entries.push({label:I18n.tr('Resize Widget'),action:'resize'})
        if (widget) {
            entries.push({ label: I18n.tr("Remove Widget"), action: "remove" })
            var current = widget.theme || "glass"
            entries.push({ label: I18n.tr("Style"), children: [
                { label: I18n.tr("Transparent"), action: "theme:transparent", checkable: true, checked: current === "transparent" },
                { label: I18n.tr("Glass"), action: "theme:glass", checkable: true, checked: current === "glass" },
                { label: I18n.tr("Light"), action: "theme:light", checkable: true, checked: current === "light" },
                { label: I18n.tr("Dark"), action: "theme:dark", checkable: true, checked: current === "dark" }
            ] })
            var resolved = WidgetRegistry.resolve(widget)
            if (resolved.type === "image")entries.push({label:I18n.tr("Choose Media…"),action:"configure"})
            var sizes = WidgetRegistry.sizesOf(resolved.type, resolved.variant)
            if (sizes.length > 1) {
                for (var i = 0; i < sizes.length; i++) {
                    entries.push({
                        label: (widget.size === sizes[i] ? "✓ " : "    ") + WidgetRegistry.sizeLabels[sizes[i]],
                        action: "size:" + sizes[i]
                    })
                }
            }
            if (zone === "notifCenter") {
                entries.push({ label: I18n.tr("Move Up"), action: "up" })
                entries.push({ label: I18n.tr("Move Down"), action: "down" })
            }
        }
        entries.push({ label: I18n.tr("Edit Widgets…"), action: "edit" })
        return entries
    }

    function applyAction(zone, id, action) {
        if(action==='lock'){const list=root.listOf(zone),i=root.indexOfId(list,id);if(i>=0){list[i]=Object.assign({},list[i],{locked:!list[i].locked});root.setList(zone,list);if(root.resizingId===id)root.resizingId=''}}
        else if(action==="resize")root.resizingId=id
        else if (action === "configure") root.editWidget(zone,id)
        else if (action === "edit") root.openGallery(zone)
        else if (action === "remove") root.removeWidget(zone, id)
        else if (action === "up") root.shiftWidget(zone, id, -1)
        else if (action === "down") root.shiftWidget(zone, id, 1)
        else if (action.indexOf("size:") === 0) root.resizeWidget(zone, id, action.slice(5))
        else if (action.indexOf("image:") === 0) root.setImage(zone, id, action.slice(6))
        else if (action.indexOf("theme:") === 0) root.setTheme(zone, id, action.slice(6))
    }

    function iconPosition(name) {
        for (var i = 0; i < root.iconPositions.length; i++) {
            if (root.iconPositions[i].name === name) return root.iconPositions[i]
        }
        return null
    }

    function setIconPosition(name, col, row) {
        var list = root.iconPositions.filter(function(p) { return p.name !== name })
        list.push({ name: name, col: col, row: row })
        root.iconPositions = list
    }

    function setIconPositions(entries) {
        root.iconPositions = entries
    }

    function renameIcon(oldName, newName) {
        var list = root.iconPositions.map(function(p) {
            return p.name === oldName ? { name: newName, col: p.col, row: p.row } : p
        })
        root.iconPositions = list
    }
}
