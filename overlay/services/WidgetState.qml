pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import "WidgetPlacement.js" as Placement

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
    property alias widgetGrid:widgetsAdapter.widgetGrid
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
    // Stage Manager can hide them too. What is not seen must not be deleted or renamed either.
    readonly property bool iconsShown: root.showDesktopIcons && (!SettingsPreferences.stageManager.enabled || SettingsPreferences.stageManager.desktopItems)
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
    property bool desktopMenuOpen: false
    property string galleryTheme: "auto"
    property int areaWidth: 1280
    property int areaHeight: 720

    readonly property int cell: Placement.CELL
    readonly property int gap: Placement.GAP
    readonly property int step: Placement.STEP
    // Positions snap to this pitch in logical pixels. Coarse is the original
    // one-cell grid; every grid shares the same origin.
    readonly property var gridSteps: ({coarse:root.step, fine:16, finer:4})
    readonly property string placementGrid: root.gridSteps[root.widgetGrid] ? root.widgetGrid : "fine"
    readonly property int placementStep: root.gridSteps[root.placementGrid]
    function area() {
        return { width: root.areaWidth, height: root.areaHeight, left: root.widgetLeft, step: root.placementStep }
    }
    readonly property int desktopOffsetX: 4
    readonly property int badgeOutset: 7
    readonly property int widgetLeft: Math.max(0, badgeOutset + 4 - desktopOffsetX)
    function widgetY(y, h) {
        return Placement.within(0, y, root.areaHeight - h)
    }
    function widgetX(x, w) {
        return Placement.within(root.widgetLeft, x, root.areaWidth - w)
    }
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
        onLoaded: DamagedFile.keep(widgetsFile)
        onAdapterUpdated: writeTimer.restart()
        onLoadFailed: function(error) {
            // Not at once: Quickshell never says "saved" for a write that begins in here.
            if (error === FileViewError.FileNotFound) { created = true; writeTimer.restart() }
        }
        // There was no folder to watch either: start again, or Settings is not heard until a restart.
        property bool created: false
        onSaved: if (created) { created = false; watchChanges = false; watchChanges = true }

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
            property string widgetGrid:"fine"
            property bool avoidDesktopIcons:true
            property string widgetStyle:"auto"
            property string dimWidgets:"auto"
            property string widgetTint:"#5589c9"
        }
    }

    // Keep the registry as the authority for allowed presets, including
    // variant-specific and extended sizes.
    function resizeLimits(entry) {
        const kind = WidgetRegistry.resolve(entry)
        return Placement.resizeLimits(WidgetRegistry.sizesOf(kind.type, kind.variant), kind.type === "musicsticker" ? 180 : 0, root.area())
    }

    function boundedSize(limits, width, height) {
        return Placement.bounded(limits, width, height)
    }

    function desktopSize(entry) {
        const d = root.sizeOf(entry)
        if (typeof entry !== "object") return d
        return root.boundedSize(root.resizeLimits(entry), d.w, d.h)
    }

    function sizeOf(size) {
        return Placement.sizeOf(size)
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

    function obstacles(list, skipId) {
        const rects = []
        if (root.avoidDesktopIcons && typeof DesktopFiles !== "undefined") {
            for (const icon of DesktopFiles.layout || [])
                rects.push({x:icon.x - root.desktopOffsetX, y:icon.y - root.desktopOffsetY, w:icon.w, h:icon.h})
        }
        for (const o of list) {
            if (o.id === skipId || o.locked === true) continue
            const d = root.desktopSize(o)
            rects.push({x:root.widgetX(o.x, d.w), y:root.widgetY(o.y, d.h), w:d.w, h:d.h})
        }
        return rects
    }

    function collides(list, skipId, x, y, w, h) {
        return Placement.blocked(root.obstacles(list, skipId), x, y, w, h)
    }

    function placed(list, skipId, shape, x, y, free) {
        if (free) return { x: root.widgetX(x, shape.w), y: root.widgetY(y, shape.h) }
        return Placement.snapped(root.area(), root.obstacles(list, skipId), shape, x, y)
    }

    function freeSlot(list, skipId, size) {
        return Placement.freeSlot(root.area(), root.obstacles(list, skipId), root.desktopSize(size))
    }

    function hasWidget(zone, type, size, variant, theme) {
        return !!root.matchWidget(zone, type, size, variant, theme)
    }
    function matchWidget(zone, type, size, variant, theme) {
        const entries = zone === "desktop" ? root.desktop : root.notifCenter
        return entries.find(w => w.type === type && w.size === size &&
            (w.variant || "") === (variant || "") && (w.theme || "auto") === (theme || "auto"))
    }

    property var insertOrigins: ({})
    function recordOrigin(id, origin) {
        if (!origin) return
        insertOrigins[id] = origin
        expireOrigins.restart()
    }
    Timer { id: expireOrigins; interval: 900; onTriggered: root.insertOrigins = ({}) }
    // New lyrics tell what they wait for: an empty box looks broken. Hiding that is among their settings.
    function fresh(entry) {
        return entry.type === "lyricssticker" ? Object.assign(entry, { lyricsHideUnavailable: false }) : entry
    }
    function addWidget(zone, type, size, variant, theme, origin) {
        if (root.hasWidget(zone, type, size, variant, theme)) return
        var list = root.listOf(zone)
        var entry = root.fresh({ id: "w_" + Date.now(), type: type, variant: variant || "", size: size, theme: theme || "auto", x: 0, y: 0 })
        if (zone === "desktop") {
            var p = root.freeSlot(list, "", entry)
            const dims = root.desktopSize(entry)
            if (p.x+dims.w>root.areaWidth || p.y+dims.h>root.areaHeight ||
                root.collides(list, "", p.x, p.y, dims.w, dims.h)) return
            root.recordOrigin(entry.id, origin)
            entry.x = p.x
            entry.y = p.y
        }
        list.push(entry)
        root.setList(zone, list)
    }

    function snap(size, x, y, free) {
        return root.placed(root.listOf("desktop"), "", root.desktopSize(size), x, y, free && root.allowCtrlFreePlacement)
    }

    function addWidgetAt(zone, type, size, variant, x, y, theme, free) {
        if (root.hasWidget(zone, type, size, variant, theme)) return
        if (zone !== "desktop") {
            root.addWidget(zone, type, size, variant, theme)
            return
        }
        var list = root.listOf("desktop")
        const spec = {type,variant,size}
        const p = root.snap(spec, x, y, free)
        const d = root.desktopSize(spec)
        if (!(free && root.allowCtrlFreePlacement) && root.collides(list,"",p.x,p.y,d.w,d.h)) return
        const newId = "w_" + Date.now()
        root.recordOrigin(newId, root.galleryDrag)
        list.push(root.fresh({ id: newId, type: type, variant: variant || "", size: size, theme: theme || "auto", x: p.x, y: p.y, freePosition:!!free && root.allowCtrlFreePlacement }))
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
        free=!!free && root.allowCtrlFreePlacement
        const spot = root.placed(list, id, root.desktopSize(list[i]), x, y, free)
        list[i] = Object.assign({}, list[i], { x: spot.x, y: spot.y, freePosition:free })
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

    function resizeWidgetTo(id, width, height, free, left, top) {
        const list = root.listOf("desktop"), i = root.indexOfId(list,id)
        if (i < 0 || list[i].locked || !Number.isFinite(width) || !Number.isFinite(height)) return false
        const entry = list[i]
        const d = root.boundedSize(root.resizeLimits(entry), width, height)
        const x = root.widgetX(Math.round(left ?? entry.x), d.w)
        const y = root.widgetY(Math.round(top ?? entry.y), d.h)
        const overlap = (free && root.allowCtrlFreePlacement) || !!entry.freePosition
        if (!overlap && root.collides(list,id,x,y,d.w,d.h)) return false
        list[i] = Object.assign({},entry,{x,y,customWidth:d.w,customHeight:d.h,freePosition:overlap})
        root.setList("desktop",list)
        return true
    }

    function resizeWidget(zone, id, size) {
        var list = root.listOf(zone)
        var i = root.indexOfId(list, id)
        if (i < 0) return
        var next = Object.assign({}, list[i], { size: size, customWidth:0, customHeight:0 })
        if (zone === "desktop") {
            var d = root.desktopSize(next)
            next.x = Math.max(root.widgetLeft, next.x)
            if (next.x + d.w > root.areaWidth || next.y + d.h > root.areaHeight
                    || (!next.freePosition && root.collides(list, id, next.x, next.y, d.w, d.h))) {
                var p = root.freeSlot(list, id, next)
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
        if(widget && zone==='desktop' && !widget.locked)entries.push({label:I18n.tr('Resize Widget'),action:'resize'})
        if (widget) {
            entries.push({ label: I18n.tr("Remove Widget"), action: "remove" })
            var current = widget.theme || "auto"
            entries.push({ label: I18n.tr("Style"), children: [
                { label: I18n.tr("Transparent"), action: "theme:transparent", checkable: true, checked: current === "transparent" },
                { label: I18n.tr("Automatic"), action: "theme:auto", checkable: true, checked: current === "auto" },
                { label: I18n.tr("Full Color"), action: "theme:color", checkable: true, checked: current === "color" },
                { label: I18n.tr("Liquid Glass"), action: "theme:clear", checkable: true, checked: current === "clear" || current === "glass" },
                { label: I18n.tr("Tinted"), action: "theme:tinted", checkable: true, checked: current === "tinted" },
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

    function setIconPositions(entries) {
        root.iconPositions = entries
    }

    function renameIcon(oldName, newName) {
        // A file of the new name that is gone may have left its place.
        var known = root.iconPositions.some(function(p) { return p.name === oldName })
        var list = root.iconPositions.filter(function(p) { return !known || p.name !== newName || p.name === oldName }).map(function(p) {
            return p.name === oldName ? { name: newName, col: p.col, row: p.row } : p
        })
        root.iconPositions = list
    }
}
