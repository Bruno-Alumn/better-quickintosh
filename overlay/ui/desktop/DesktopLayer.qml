import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services
import qs.ui.widgets
import qs.components
import qs.components.glass

Scope {
    id: root
    Connections {
        target: WorkspaceWatcher
        function onChanged() {
            if (WidgetState.galleryZone === "desktop" || WidgetState.resizingId !== "") {
                if (WidgetState.editingZone === "desktop") WidgetState.editingId = ""
                WidgetState.closeGallery()
            }
        }
    }
    Component.onCompleted:{KeepAwake.claimOwner(root);ShelfState.claimStatistics(root)}
    Component.onDestruction:{KeepAwake.releaseOwner(root);ShelfState.releaseStatistics(root)}

    PanelWindow {
        id: win
        Shortcut{sequence:"Escape";context:Qt.ApplicationShortcut;enabled:WidgetState.resizingId!=="";onActivated:WidgetState.resizingId=""}
        Shortcut{sequence:"Escape";enabled:DesktopFiles.infoTarget!==null && WidgetState.resizingId==="";onActivated:DesktopFiles.infoTarget=null}
        mask: DesktopInputMask {output:win.screen}

        // The laptop's own panel when it is on, else the first display. The first one alone is not
        // stable: the order changes when a display is turned off and on, and the icons would jump.
        screen: Quickshell.screens.find(function(s) { return /^(eDP|LVDS|DSI)-/i.test(s.name) }) || Quickshell.screens[0] || null
        onScreenChanged: hitboxSyncTimer.restart()

        WlrLayershell.namespace: "quickshell:desktop"
        WlrLayershell.layer:GameMode.enabled ? WlrLayer.Bottom:WidgetState.resizingId!=="" || WidgetState.galleryZone==="desktop" ? WlrLayer.Top:WlrLayer.Bottom
        WlrLayershell.keyboardFocus:GameMode.enabled ? WlrKeyboardFocus.None: QuickLookState.returnToDesktop || WidgetState.resizingId!=="" ? WlrKeyboardFocus.Exclusive : DesktopFiles.renaming !== "" || WidgetState.typing ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        anchors { top: true; right: true; bottom: true; left: true }

        IdleInhibitor {
            window: win
            enabled: KeepAwake.enabled || KeepAwake.active === true
        }

        GlassBackdrop {
            visible:!GameMode.enabled
            id:desktopWidgetBackdrop; element:"widgets"
            Component.onCompleted:WidgetState.desktopBackdrop=desktopWidgetBackdrop
            Component.onDestruction:if(WidgetState.desktopBackdrop===desktopWidgetBackdrop)WidgetState.desktopBackdrop=null
            captureWindows: false
            gateEnabled: false
            showDesktopWidgets: false
        }

        Item {
            id: stage
            visible:!GameMode.enabled
            Connections{target:DesktopFiles;function onDesktopFocusedChanged(){if(DesktopFiles.desktopFocused)stage.forceActiveFocus()}}
            property var pendingFileDrops:({})
            function placeImported(paths,point) {
                const names=paths.map(path=>DesktopFiles.nameOfPath(path));const taken=[];const overrides={}
const skip={}
                for(const name of names)skip[name]=true
                for(const name of names){
                    const cell=stage.cellFromCenter(point.x,point.y)
                    const spot=stage.nearestFreeCell(skip,cell.col,cell.row,taken);taken.push(spot);overrides[name]=spot
                }
                stage.commitCells(overrides);if(paths.length)DesktopFiles.selectMany(paths)
            }
            Connections {
                target:QuickLookState
                function onTransferred(paths,token){
                    const point=stage.pendingFileDrops[token];if(!point)return
                    const next=Object.assign({},stage.pendingFileDrops);delete next[token];stage.pendingFileDrops=next
                    stage.placeImported(paths,point)
                }
                function onTransferFailed(token){const next=Object.assign({},stage.pendingFileDrops);delete next[token];stage.pendingFileDrops=next}
            }
            focus: true
            Connections{target:WidgetState;function onResizingIdChanged(){if(WidgetState.resizingId!=="")Qt.callLater(()=>stage.forceActiveFocus())}}

            // The widget menu keeps an Escape shortcut on this window even while it is closed, and a
            // shortcut is tried before a key handler: claim Escape back while a name is being edited,
            // or it cannot cancel the rename.
            Keys.onShortcutOverride: function(event) {
                if (event.key === Qt.Key_Escape && DesktopFiles.renaming !== "") event.accepted = true
            }
            // True while the key press that ended a rename is still being delivered.
            property bool renameJustEnded: false
            Connections {
                target: DesktopFiles
                function onRenamingChanged() {
                    if (DesktopFiles.renaming !== "") return
                    stage.renameJustEnded = true
                    // The name field is only hidden, and a hidden field keeps the keyboard: the next
                    // Return would rename the file to whatever text was left in it. Not right now:
                    // the field still counts as editing and would take losing focus as a commit.
                    Qt.callLater(function() {
                        stage.renameJustEnded = false
                        if (DesktopFiles.renaming === "" && !WidgetState.typing) stage.forceActiveFocus()
                    })
                }
            }

            Keys.onPressed: function(event) {
                // The field passes its Return on to here, where it would start renaming the old name again.
                if(stage.renameJustEnded){event.accepted=true;return}
                if(!WidgetState.showDesktopIcons){event.accepted=false;return}
                if(DesktopFiles.renaming!=="" || WidgetState.typing){event.accepted=false;return}
                if(event.matches(StandardKey.Copy)){DesktopFiles.copySelection(false);event.accepted=true;return}
                if(event.matches(StandardKey.Cut)){DesktopFiles.copySelection(true);event.accepted=true;return}
                if(event.matches(StandardKey.Paste)){DesktopFiles.pasteSelection();event.accepted=true;return}
                if(event.matches(StandardKey.Undo)){DesktopFiles.undoFiles(false);event.accepted=true;return}
                if(event.matches(StandardKey.Redo)){DesktopFiles.undoFiles(true);event.accepted=true;return}
                if(event.modifiers===Qt.ControlModifier && event.key===Qt.Key_D){DesktopFiles.duplicateSelection();event.accepted=true;return}
                if(event.modifiers===(Qt.ControlModifier|Qt.ShiftModifier) && event.key===Qt.Key_N){DesktopFiles.newFolder();event.accepted=true;return}
                if(event.modifiers===Qt.ControlModifier && event.key===Qt.Key_H){WidgetState.showHidden=!WidgetState.showHidden;event.accepted=true;return}
                if(event.modifiers===Qt.NoModifier && (event.key===Qt.Key_Return || event.key===Qt.Key_Enter)){if(DesktopFiles.selection.length===1)DesktopFiles.renaming=DesktopFiles.selection[0];event.accepted=true;return}
                if(event.modifiers===Qt.ControlModifier && event.key===Qt.Key_O && DesktopFiles.selection.length){for(const path of DesktopFiles.selection)DesktopFiles.open(path,DesktopFiles.nameOfPath(path));event.accepted=true;return}
                if(event.key===Qt.Key_F2 && DesktopFiles.selection.length===1){DesktopFiles.renaming=DesktopFiles.selection[0];event.accepted=true;return}

                if(event.key===Qt.Key_Escape && WidgetState.resizingId!==""){WidgetState.resizingId="";event.accepted=true;return}
                if(event.matches(StandardKey.SelectAll) && DesktopFiles.renaming==="" && !WidgetState.typing){
                    const paths=[]
                    for(let i=0;i<DesktopFiles.model.count;i++)paths.push(DesktopFiles.model.get(i,"filePath"))
                    DesktopFiles.selectMany(paths);event.accepted=true
                }
            }
            Keys.onSpacePressed: function(event) {
                if(!WidgetState.showDesktopIcons || DesktopFiles.renaming!=="" || WidgetState.typing || !DesktopFiles.selection.length){event.accepted=false;return}
                let paths=DesktopFiles.selection.slice();let index=0
                if(paths.length===1){const chosen=paths[0];paths=[];for(let i=0;i<DesktopFiles.model.count;i++)paths.push(DesktopFiles.model.get(i,"filePath"));index=Math.max(0,paths.indexOf(chosen))}
                QuickLookState.show(paths,index,"desktop");event.accepted=true
            }
            Keys.onDeletePressed: function(event) {
                // Key-specific handlers run before onPressed, so its guard does not cover
                // this one: never trash files whose icons are hidden.
                if (!WidgetState.showDesktopIcons || DesktopFiles.renaming !== "" || WidgetState.typing || DesktopFiles.selection.length === 0) {
                    event.accepted = false
                    return
                }
                DesktopFiles.trashMany(DesktopFiles.selection.slice())
                DesktopFiles.clearSelection()
                event.accepted = true
            }

            Connections {
                target: DesktopFiles
                function onSelectionChanged() {
                    if (DesktopFiles.selection.length > 0 && DesktopFiles.renaming === "" && !WidgetState.typing)
                        {WidgetState.resizingId="";DesktopFiles.desktopFocused=true;stage.forceActiveFocus()}
                }
            }
            anchors.fill: parent
            anchors.topMargin: WidgetState.desktopOffsetY
            anchors.leftMargin: 4
            anchors.rightMargin: 4
            anchors.bottomMargin: 0

            readonly property real iconW: WidgetState.iconSize+WidgetState.iconSpacing
            readonly property real iconH: Math.max(WidgetState.iconSize+WidgetState.iconSpacing+4,WidgetState.iconSize+52)
            readonly property real iconPad: 8
            readonly property int iconCols: Math.max(1, Math.floor((stage.width - stage.iconPad * 2+8) / (stage.iconW+8)))
            readonly property real iconStepX: Math.max(1,(stage.width-stage.iconPad*2-stage.iconW)/Math.max(1,stage.iconCols-1))
            readonly property real iconStepY: Math.max(1,(stage.height-stage.iconPad*2-stage.iconH)/Math.max(1,stage.iconRows-1))
            readonly property int iconRows: Math.max(1, Math.floor((stage.height - stage.iconPad * 2+8) / (stage.iconH+8)))

            onIconWChanged: Qt.callLater(stage.relayout)
            onIconHChanged: Qt.callLater(stage.relayout)
            Connections{target:WidgetState;function onSnapDesktopIconsChanged(){stage.relayout()}}
            property var iconCells: ({})
            property var iconPaths: ({})
            property bool groupDragging: false
            property var preview: ({})
            property real groupDX: 0
            property real groupDY: 0

            function fileNames() {
                var names = []
                for (var i = 0; i < DesktopFiles.model.count; i++) names.push(DesktopFiles.model.get(i, "fileName"))
                return names
            }

            function widgetRects() {
                if (!WidgetState.showDesktopWidgets && WidgetState.galleryZone !== "desktop") return []
                var list = WidgetState.desktop || []
                var pad = 8
                var m = WidgetState.edgeMargin
                var rects = []
                for (var i = 0; i < list.length; i++) {
                    var w = list[i]
                    var d = WidgetState.sizeOf(w)
                    var wx = Math.max(m, Math.min(w.x, Math.max(m, stage.width - d.w - m)))
                    var wy = Math.max(m, Math.min(w.y, Math.max(m, stage.height - d.h - m)))
                    rects.push({ x: wx - pad, y: wy - pad, w: d.w + pad * 2, h: d.h + pad * 2 })
                }
                return rects
            }

            function widgetBlockedCells() {
                var blocked = {}
                var rects = stage.widgetRects()
                if (!rects.length) return blocked
                for (var c = 0; c < stage.iconCols; c++) {
                    var ix = stage.cellX(c)
                    for (var r = 0; r < stage.iconRows; r++) {
                        var iy = stage.cellY(r)
                        for (var k = 0; k < rects.length; k++) {
                            var wr = rects[k]
                            if (ix < wr.x + wr.w && ix + stage.iconW > wr.x &&
                                iy < wr.y + wr.h && iy + stage.iconH > wr.y) {
                                blocked[c + "," + r] = true
                                break
                            }
                        }
                    }
                }
                return blocked
            }

            function relayout() {
                var names = stage.fileNames()
                var paths = {}
                for (var n = 0; n < DesktopFiles.model.count; n++) paths[DesktopFiles.model.get(n, "fileName")] = DesktopFiles.model.get(n, "filePath")
                // Files that were here and are gone (removed or renamed by another program) must leave
                // the rename and the selection. A file that vanishes while being renamed takes its text
                // field with it, so nothing else would end the rename and this layer would keep the
                // keyboard; and Return on a stale selection would start such a rename.
                var present = {}
                for (var now in paths) present[paths[now]] = true
                var gone = {}, anyGone = false
                for (var before in stage.iconPaths) {
                    if (!present[stage.iconPaths[before]]) { gone[stage.iconPaths[before]] = true; anyGone = true }
                }
                if (anyGone) {
                    if (gone[DesktopFiles.renaming]) DesktopFiles.renaming = ""
                    var kept = DesktopFiles.selection.filter(function(path) { return !gone[path] })
                    if (kept.length !== DesktopFiles.selection.length) DesktopFiles.selection = kept
                }
                stage.iconPaths = paths
                var saved = Object.create(null)
                WidgetState.iconPositions.forEach(function(entry) { if (saved[entry.name] === undefined) saved[entry.name] = entry })
                var widgetBlocked = stage.widgetBlockedCells()
                var taken = Object.assign({}, widgetBlocked)
                var result = Object.create(null)
                names.forEach(function(name) {
                    var place = saved[name]
                    if (!place || place.col < 0 || place.row < 0) return
                    const stored = WidgetState.snapDesktopIcons
                        ? { col: Math.min(stage.iconCols - 1, Math.round(place.col)), row: Math.min(stage.iconRows - 1, Math.round(place.row)) }
                        : { col: Math.max(0, Math.min(stage.iconCols - 1, place.col)), row: Math.max(0, Math.min(stage.iconRows - 1, place.row)) }
                    var key = Math.round(stored.col) + "," + Math.round(stored.row)
                    // Never allow a saved icon position to sit underneath/on top of a widget
                    if (widgetBlocked[key]) return
                    if (WidgetState.snapDesktopIcons && taken[key]) return
                    taken[key] = true
                    result[name] = { col: stored.col, row: stored.row }
                })
                // The next free cell, column by column. Cells never become free again below.
                var next = 0, cells = stage.iconCols * stage.iconRows, extra = 0
                names.forEach(function(name) {
                    if (result[name]) return
                    while (next < cells && taken[Math.floor(next / stage.iconRows) + "," + next % stage.iconRows]) next++
                    if (next < cells) {
                        result[name] = { col: Math.floor(next / stage.iconRows), row: next % stage.iconRows }
                        next++
                        return
                    }
                    // More files than cells: over the others, each a little aside, so that none is
                    // completely covered. They used to lie exactly on top of each other in the corner.
                    var shift = 0.2 * (1 + Math.floor(extra / cells) % 4), spot = extra++ % cells
                    result[name] = { col: Math.min(stage.iconCols - 1, Math.floor(spot / stage.iconRows) + shift), row: Math.min(stage.iconRows - 1, spot % stage.iconRows + shift) }
                })
                stage.iconCells = result
            }

            function cellX(col) {
                return stage.width-stage.iconPad-stage.iconW-col*stage.iconStepX
            }

            function cellY(row) {
                return stage.iconPad+row*stage.iconStepY
            }

            function cellFromCenter(centerX, centerY) {
                return {
                    col: Math.min(stage.iconCols - 1, Math.max(0, Math.round((stage.width-stage.iconPad-stage.iconW/2-centerX)/stage.iconStepX))),
                    row: Math.min(stage.iconRows - 1, Math.max(0, Math.round((centerY-stage.iconPad-stage.iconH/2)/stage.iconStepY)))
                }
            }

            function commitCells(overrides) {
                var list = []
                for (var name in stage.iconCells) {
                    var cell = overrides[name] || stage.iconCells[name]
                    list.push({ name: name, col: cell.col, row: cell.row })
                }
                for (var extra in overrides) {
                    if (stage.iconCells[extra] === undefined) list.push({ name: extra, col: overrides[extra].col, row: overrides[extra].row })
                }
                WidgetState.setIconPositions(list)
            }

            function selectedNames() {
                var names = []
                for (var name in stage.iconPaths) {
                    if (DesktopFiles.isSelected(stage.iconPaths[name])) names.push(name)
                }
                return names
            }

            function nearestAvoiding(blocked, col, row) {
                var best = null
                for (var c = 0; c < stage.iconCols; c++) {
                    for (var r = 0; r < stage.iconRows; r++) {
                        if (blocked[c + "," + r]) continue
                        var dist = (c - col) * (c - col) + (r - row) * (r - row)
                        if (best === null || dist < best.dist) best = { col: c, row: r, dist: dist }
                    }
                }
                return best || { col: col, row: row }
            }

            function computeDrop(name, centerX, centerY) {
                var group = stage.selectedNames()
                if (group.indexOf(name) < 0) group = [name]
                var inGroup = {}
                group.forEach(function(member) { inGroup[member] = true })
                var origin = stage.iconCells[name]
                if (!origin) return {}
                if(!WidgetState.snapDesktopIcons){
                    const result={}
                    let dx=(stage.cellX(origin.col)+stage.iconW/2-centerX)/stage.iconStepX
                    let dy=(centerY-stage.cellY(origin.row)-stage.iconH/2)/stage.iconStepY
                    let minCol=Infinity,maxCol=-Infinity,minRow=Infinity,maxRow=-Infinity
                    for(const member of group){const from=stage.iconCells[member];if(!from)continue;minCol=Math.min(minCol,from.col);maxCol=Math.max(maxCol,from.col);minRow=Math.min(minRow,from.row);maxRow=Math.max(maxRow,from.row)}
                    if(!Number.isFinite(minCol))return {}
                    dx=Math.max(-minCol,Math.min(stage.iconCols-1-maxCol,dx))
                    dy=Math.max(-minRow,Math.min(stage.iconRows-1-maxRow,dy))
                    for(const member of group){const from=stage.iconCells[member];if(!from)continue;result[member]={col:from.col+dx,row:from.row+dy}}
                    return result
                }
                var target = stage.cellFromCenter(centerX, centerY)
                var widgetBlocked = stage.widgetBlockedCells()
                var occupant = {}
                for (var other in stage.iconCells) {
                    if (inGroup[other]) continue
                    occupant[stage.iconCells[other].col + "," + stage.iconCells[other].row] = other
                }
                var claimed = Object.assign({}, widgetBlocked)
                var overrides = {}
                var displaced = []
                var ordered = [name].concat(group.filter(function(member) { return member !== name }))
                ordered.forEach(function(member) {
                    var from = stage.iconCells[member]
                    if (!from) return
                    var col = member === name ? target.col : Math.min(stage.iconCols - 1, Math.max(0, from.col + target.col - origin.col))
                    var row = member === name ? target.row : Math.min(stage.iconRows - 1, Math.max(0, from.row + target.row - origin.row))
                    var spot = claimed[col + "," + row] ? stage.nearestAvoiding(claimed, col, row) : { col: col, row: row }
                    var key = spot.col + "," + spot.row
                    claimed[key] = true
                    overrides[member] = { col: spot.col, row: spot.row }
                    if (occupant[key] !== undefined) {
                        displaced.push({ name: occupant[key], prefer: from })
                        delete occupant[key]
                    }
                })
                var blocked = Object.assign({}, claimed)
                for (var k in occupant) blocked[k] = true
                displaced.forEach(function(entry) {
                    var home = stage.iconCells[entry.name]
                    var spot = !blocked[entry.prefer.col + "," + entry.prefer.row] ? { col: entry.prefer.col, row: entry.prefer.row } : stage.nearestAvoiding(blocked, home.col, home.row)
                    blocked[spot.col + "," + spot.row] = true
                    overrides[entry.name] = spot
                })
                return overrides
            }

            function dropIcon(name, centerX, centerY) {
                var overrides = stage.computeDrop(name, centerX, centerY)
                stage.commitCells(overrides)
                stage.preview = ({})
                stage.groupDragging = false
                stage.groupDX = 0
                stage.groupDY = 0
            }

            function nearestFreeCell(skip, col, row, extra) {
                var occupied = stage.widgetBlockedCells()
                for (var other in stage.iconCells) {
                    if (skip[other]) continue
                    occupied[stage.iconCells[other].col + "," + stage.iconCells[other].row] = true
                }
                for (var k = 0; k < extra.length; k++) occupied[extra[k].col + "," + extra[k].row] = true
                var best = null
                for (var c = 0; c < stage.iconCols; c++) {
                    for (var r = 0; r < stage.iconRows; r++) {
                        if (occupied[c + "," + r]) continue
                        var dist = (c - col) * (c - col) + (r - row) * (r - row)
                        if (best === null || dist < best.dist) best = { col: c, row: r, dist: dist }
                    }
                }
                return best || { col: col, row: row }
            }

            property bool settled: false

            Timer {
                interval: 700
                running: true
                onTriggered: stage.settled = true
            }

            FileView {
                id: desktopHitboxesFile
                path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickintosh-desktop-hitboxes.tsv"
            }

            Timer {
                id: hitboxSyncTimer
                interval: 80
                repeat: false
                onTriggered: stage.writeDesktopHitboxes()
            }

            function writeDesktopHitboxes() {
                // The boxes are relative to this display. Readers skip lines they do not know.
                var lines = ["monitor\t" + (win.screen ? win.screen.name : "")]
                // When widget gallery/resizing or file Get Info overlay is active, block Reveal Desktop everywhere
                if (WidgetState.galleryZone === "desktop" || WidgetState.resizingId !== "" || DesktopFiles.infoTarget !== null) {
                    lines.push("0\t0\t" + Math.ceil(win.width || 4096) + "\t" + Math.ceil(win.height || 4096))
                } else {
                    if (WidgetState.showDesktopIcons) {
                        for (var i = 0; i < DesktopFiles.layout.length; i++) {
                            var ic = DesktopFiles.layout[i]
                            lines.push(Math.floor(ic.x) + "\t" + Math.floor(ic.y) + "\t" + Math.ceil(ic.w) + "\t" + Math.ceil(ic.h))
                        }
                    }
                    var wrects = stage.widgetRects()
                    for (var j = 0; j < wrects.length; j++) {
                        var wr = wrects[j]
                        lines.push(Math.floor(stage.x + wr.x) + "\t" + Math.floor(stage.y + wr.y) + "\t" + Math.ceil(wr.w) + "\t" + Math.ceil(wr.h))
                    }
                }
                desktopHitboxesFile.setText(lines.join("\n") + "\n")
            }

            function publishLayout() {
                var out = []
                for (var i = 0; i < DesktopFiles.model.count; i++) {
                    var name = DesktopFiles.model.get(i, "fileName")
                    var cell = stage.iconCells[name]
                    if (cell === undefined) continue
                    out.push({
                        name: name,
                        path: DesktopFiles.model.get(i, "filePath"),
                        isDir: DesktopFiles.model.get(i, "fileIsDir"),
                        x: stage.x + stage.cellX(cell.col),
                        y: stage.y + stage.cellY(cell.row),
                        w: stage.iconW,
                        h: stage.iconH
                    })
                }
                DesktopFiles.layout = out
                hitboxSyncTimer.restart()
            }

            onIconCellsChanged: stage.publishLayout()
            onWidthChanged: {stage.relayout();stage.publishLayout()}
            onHeightChanged: {stage.relayout();stage.publishLayout()}
            onXChanged: stage.publishLayout()
            onYChanged: stage.publishLayout()
            Component.onDestruction: DesktopFiles.layout = []

            onIconColsChanged: stage.relayout()
            onIconRowsChanged: stage.relayout()
            Component.onCompleted: stage.relayout()

            Connections {
                target: DesktopFiles.model

                // A folder that fills up reports every file: lay the icons out once for all of them.
                function onCountChanged() { Qt.callLater(stage.relayout) }
                function onModelReset() { Qt.callLater(stage.relayout) }
                function onRowsInserted() { Qt.callLater(stage.relayout) }
                function onRowsRemoved() { Qt.callLater(stage.relayout) }
                // A rename keeps the count, so the model only reports changed rows.
                function onDataChanged() { Qt.callLater(stage.relayout) }
            }

            Connections {
                target: WidgetState

                function onIconPositionsChanged() { stage.relayout(); hitboxSyncTimer.restart() }
                function onDesktopChanged() { stage.relayout(); hitboxSyncTimer.restart() }
                function onShowDesktopWidgetsChanged() { stage.relayout(); hitboxSyncTimer.restart() }
                function onShowDesktopIconsChanged() { if (!WidgetState.showDesktopIcons) DesktopFiles.clearSelection(); hitboxSyncTimer.restart() }
                function onGalleryZoneChanged() { hitboxSyncTimer.restart() }
                function onResizingIdChanged() { hitboxSyncTimer.restart() }
            }

            Connections {
                target: DesktopFiles
                function onInfoTargetChanged() { hitboxSyncTimer.restart() }
            }

            Binding {
                target: WidgetState
                property: "areaWidth"
                value: stage.width
            }

            Binding {
                target: WidgetState
                property: "areaHeight"
                value: stage.height
            }

            MouseArea {
                id: backdrop

                property real startX: 0
                property real startY: 0
                property var baseSelection: []
                property bool banding: false

                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton

                function updateBand(mouse) {
                    var x1 = Math.min(backdrop.startX, mouse.x)
                    var y1 = Math.min(backdrop.startY, mouse.y)
                    var x2 = Math.max(backdrop.startX, mouse.x)
                    var y2 = Math.max(backdrop.startY, mouse.y)
                    band.x = x1
                    band.y = y1
                    band.width = x2 - x1
                    band.height = y2 - y1
                    var picked = backdrop.baseSelection.slice()
                    for (var name in stage.iconCells) {
                        var cell = stage.iconCells[name]
                        var left = stage.cellX(cell.col) + 6
                        var top = stage.cellY(cell.row) + 4
                        var hit = left < x2 && left + stage.iconW - 12 > x1 && top < y2 && top + stage.iconH - 8 > y1
                        var path = stage.iconPaths[name]
                        if (hit && picked.indexOf(path) < 0) picked.push(path)
                    }
                    DesktopFiles.selectMany(picked)
                }

onWheel: function(event) {
            if(!(event.modifiers & Qt.ControlModifier)){event.accepted=false;return}
            const delta=event.angleDelta.y || event.pixelDelta.y
            if(delta){WidgetState.resizeDesktopIcons(WidgetState.iconSize+(delta>0 ? 4:-4));event.accepted=true}
        }
                        onPressed: function(mouse) {
                    {WidgetState.resizingId="";DesktopFiles.desktopFocused=true;stage.forceActiveFocus()}
                    DesktopFiles.renaming = ""
                    if (mouse.button === Qt.RightButton) {
                        DesktopFiles.clearSelection()
                        menu.target = { kind: "desktop" }
                        menu.openAt(mouse.x + stage.x, mouse.y + stage.y, DesktopFiles.desktopMenu())
                        return
                    }
                    backdrop.startX = mouse.x
                    backdrop.startY = mouse.y
                    backdrop.baseSelection = (mouse.modifiers & Qt.ControlModifier) ? DesktopFiles.selection.slice() : []
                    if (!(mouse.modifiers & Qt.ControlModifier)) DesktopFiles.clearSelection()
                }
                onPositionChanged: function(mouse) {
                    if (!WidgetState.showDesktopIcons || !pressed || pressedButtons !== Qt.LeftButton) return
                    if (!backdrop.banding && Math.abs(mouse.x - backdrop.startX) + Math.abs(mouse.y - backdrop.startY) < 6) return
                    backdrop.banding = true
                    backdrop.updateBand(mouse)
                }
                onReleased: backdrop.banding = false
            }

            Repeater {
                model: WidgetState.showDesktopIcons ? DesktopFiles.model:null

                delegate: DesktopIcon {
                    id: icon

                    required property var fileSize
                    previewVersion:String(fileSize)+":"+String(fileModified)
                    required property var fileModified

                    readonly property var shownCell: (!icon.selected && stage.preview[icon.fileName]) ? stage.preview[icon.fileName] : (stage.iconCells[icon.fileName] || ({ col: 0, row: 0 }))

                    cellX: stage.cellX(icon.shownCell.col)
                    cellY: stage.cellY(icon.shownCell.row)
                    cellWidth: stage.iconW
                    cellHeight: stage.iconH
                    instant: icon.selected && stage.groupDragging
                    animate: stage.settled && !WidgetState.desktopResizing
                    followX: icon.selected && !icon.dragActive && stage.groupDragging ? stage.groupDX : 0
                    followY: icon.selected && !icon.dragActive && stage.groupDragging ? stage.groupDY : 0

                    onDragMoved: function(dx, dy) {
                        stage.groupDragging = true
                        stage.groupDX = dx
                        stage.groupDY = dy
                        stage.preview = stage.computeDrop(icon.fileName, icon.cellX + dx + icon.width / 2, icon.cellY + dy + icon.height / 2)
                    }
                    onDropped: function(centerX, centerY) { stage.dropIcon(icon.fileName, centerX, centerY) }
                    onContextRequested: function(x, y) {
                        if (!icon.selected) DesktopFiles.selectOnly(icon.filePath)
                        menu.target = {
                            kind: "icon",
                            path: icon.filePath,
                            name: icon.fileName,
                            isDir: icon.fileIsDir,
                            size: icon.fileSize,
                            modified: icon.fileModified
                        }
                        var p = stage.mapToItem(menu, x, y)
                        menu.openAt(p.x, p.y, DesktopFiles.fileMenu(menu.target))
                    }
                }
            }

            Repeater {
                model: ScriptModel {
                    values: WidgetState.desktop
                    objectProp: "id"
                }

                delegate: Item {
                    id: slot
                    visible:WidgetState.showDesktopWidgets || WidgetState.galleryZone==="desktop"

                    required property var modelData
                    readonly property var spec: WidgetState.entryOf("desktop", slot.modelData.id) || slot.modelData
                    readonly property var dims: WidgetState.sizeOf(slot.spec)

                    property bool resizing:false
                    property real resizeWidth:0
                    property real resizeHeight:0
                    property bool dragging: false
                    property bool freePlacement:false
                    property real dragDX: 0
                    property real dragDY: 0

                    readonly property real clampedBaseX: Math.max(WidgetState.edgeMargin, Math.min(slot.spec.x, Math.max(WidgetState.edgeMargin, stage.width - slot.width - WidgetState.edgeMargin)))
                    readonly property real clampedBaseY: Math.max(WidgetState.edgeMargin, Math.min(slot.spec.y, Math.max(WidgetState.edgeMargin, stage.height - slot.height - WidgetState.edgeMargin)))
                    x: slot.clampedBaseX + slot.dragDX
                    y: slot.clampedBaseY + slot.dragDY
                    z:slot.spec.locked===true ? -1:(slot.dragging || slot.resizing ? 500:20)
                    enabled:slot.spec.locked!==true
                    width:slot.resizing ? slot.resizeWidth:slot.dims.w
                    height:slot.resizing ? slot.resizeHeight:slot.dims.h
                    scale: slot.dragging ? 1.04 : 1

                    Behavior on x {
                        enabled: stage.settled && !slot.dragging && !slot.resizing
                        NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                    }
                    Behavior on y {
                        enabled: stage.settled && !slot.dragging && !slot.resizing
                        NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                    }
                    Behavior on scale {
                        NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                    }

                    MouseArea{anchors.fill:parent;z:-1;acceptedButtons:Qt.LeftButton}
                    WidgetView {
                        id:liveWidget
                        interactionPaused:slot.dragging && RenderingState.options.cacheWidgetDrag
                        desktopWidget:true
                        width:slot.width;height:slot.height
                        widgetData: slot.spec
                    }
                    GalleryAddBadge {
                        visible:WidgetState.galleryZone==="desktop" && !slot.dragging
                        removeOnly:true
                        anchors.leftMargin:-7
                        anchors.topMargin:-7
                        color:"#303034"
                        border.width:1
                        border.color:"#50ffffff"
                        z:1100
                        added:true
                        hovered:false
                        onActivated:WidgetState.removeWidget("desktop",slot.spec.id)
                    }
                    WidgetResizeHandles{
                        anchors.fill:parent;slot:parent;stage:parent.parent
                        visible:['personalclock','image','musicsticker','textsticker','lyricssticker','notes','shortcuts','microphone','display','storageinfo','systeminfo'].includes(slot.spec.type) && (WidgetState.galleryZone==='desktop' || WidgetState.resizingId===slot.spec.id || active)
                    }
                    ShaderEffectSource{
                        anchors.fill:parent;sourceItem:liveWidget
                        live:false;hideSource:slot.dragging && RenderingState.options.cacheWidgetDrag;visible:slot.dragging && RenderingState.options.cacheWidgetDrag
                        onVisibleChanged:if(visible)scheduleUpdate()
                    }

                    DragHandler {
                        enabled:!slot.resizing
                        target: null
                        acceptedModifiers:Qt.NoModifier
                        acceptedButtons: Qt.LeftButton
                        onActiveChanged: {
                            if (active) {
                                slot.freePlacement=false
                                slot.dragging = true
                                return
                            }
                            var nx = slot.x
                            var ny = slot.y
                            WidgetState.moveWidget(slot.modelData.id, nx, ny, slot.freePlacement)
                            slot.dragDX = 0
                            slot.dragDY = 0
                            slot.dragging = false
                        }
                        onCentroidChanged: {
                            if (!active) return
                            var m = WidgetState.edgeMargin
                            var maxX = Math.max(m, stage.width - slot.width - m)
                            var maxY = Math.max(m, stage.height - slot.height - m)
                            slot.dragDX = Math.max(m, Math.min(maxX, slot.clampedBaseX + centroid.scenePosition.x - centroid.scenePressPosition.x)) - slot.clampedBaseX
                            slot.dragDY = Math.max(m, Math.min(maxY, slot.clampedBaseY + centroid.scenePosition.y - centroid.scenePressPosition.y)) - slot.clampedBaseY
                        }
                    }

                    DragHandler {
                        enabled:!slot.resizing
                        target: null
                        acceptedModifiers:Qt.ControlModifier
                        acceptedButtons: Qt.LeftButton
                        onActiveChanged: {
                            if (active) {
                                slot.freePlacement=true
                                slot.dragging = true
                                return
                            }
                            var nx = slot.x
                            var ny = slot.y
                            WidgetState.moveWidget(slot.modelData.id, nx, ny, slot.freePlacement)
                            slot.dragDX = 0
                            slot.dragDY = 0
                            slot.dragging = false
                        }
                        onCentroidChanged: {
                            if (!active) return
                            var m = WidgetState.edgeMargin
                            var maxX = Math.max(m, stage.width - slot.width - m)
                            var maxY = Math.max(m, stage.height - slot.height - m)
                            slot.dragDX = Math.max(m, Math.min(maxX, slot.clampedBaseX + centroid.scenePosition.x - centroid.scenePressPosition.x)) - slot.clampedBaseX
                            slot.dragDY = Math.max(m, Math.min(maxY, slot.clampedBaseY + centroid.scenePosition.y - centroid.scenePressPosition.y)) - slot.clampedBaseY
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.RightButton
                        onPressed: function(mouse) {
                            menu.target = { kind: "widget", id: slot.modelData.id }
                            var p = mapToItem(menu, mouse.x, mouse.y)
                            menu.openAt(p.x, p.y, WidgetState.menuEntries("desktop", slot.spec))
                        }
                    }
                }
            }

            Rectangle {
                id: band
                visible: backdrop.banding
                color: Qt.rgba(Theme.accent.r,Theme.accent.g,Theme.accent.b,0.18)
                border.width: 1
                border.color: Qt.rgba(Theme.accent.r,Theme.accent.g,Theme.accent.b,0.75)
                radius: 3
                z: 50
            }

            Rectangle {
                id: dropGuide
                property var shape: null
                property real gx: 0
                property real gy: 0
                property bool active: false
                x: dropGuide.gx
                y: dropGuide.gy
                width: dropGuide.shape ? dropGuide.shape.w : 0
                height: dropGuide.shape ? dropGuide.shape.h : 0
                radius: 22
                color: Qt.rgba(Theme.accent.r,Theme.accent.g,Theme.accent.b,0.18)
                border.width: 2
                border.color: Qt.rgba(Theme.accent.r,Theme.accent.g,Theme.accent.b,0.75)
                opacity: dropGuide.active ? 1 : 0
                visible: opacity > 0
                Behavior on x {
                    enabled: dropGuide.opacity > 0.5
                    NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                }
                Behavior on y {
                    enabled: dropGuide.opacity > 0.5
                    NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                }
                Behavior on opacity {
                    NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                }
            }

            DropArea {
                anchors.fill: parent
                keys: ["text/uri-list"]

                onEntered: function(drag) {
                    drag.accepted = drag.hasUrls
                }
                onDropped: function(drop) {
                    if(!drop.hasUrls)return
                    const operation=DesktopFiles.dropOperation(drop)
                    if(!operation){drop.accepted=false;return}
                    if(drop.formats.indexOf("application/x-quickintosh-desktop")!==-1 && operation==='move' && DesktopFiles.selection.length){
                        stage.dropIcon(DesktopFiles.nameOfPath(DesktopFiles.selection[0]),drop.x,drop.y)
                        drop.accept(Qt.MoveAction);return
                    }
                    const token=DesktopFiles.importUrls(drop.urls,operation)
                    const next=Object.assign({},stage.pendingFileDrops);next[token]={x:drop.x,y:drop.y}
stage.pendingFileDrops=next
                    drop.accept(operation==="move" ? Qt.MoveAction:operation==="link" ? Qt.LinkAction:Qt.CopyAction)
                }
            }

            Item{
                readonly property var dragSpec:WidgetState.galleryDrag
                visible:!!dragSpec && dragSpec.outside && dragSpec.screen===win.screen.name
                x:dragSpec ? WidgetState.snap(dragSpec.size,dragSpec.x-WidgetState.sizeOf(dragSpec.size).w/2,dragSpec.y-WidgetState.sizeOf(dragSpec.size).h/2).x:0
                y:dragSpec ? WidgetState.snap(dragSpec.size,dragSpec.x-WidgetState.sizeOf(dragSpec.size).w/2,dragSpec.y-WidgetState.sizeOf(dragSpec.size).h/2).y:0
                width:dragSpec ? WidgetState.sizeOf(dragSpec.size).w:0;height:dragSpec ? WidgetState.sizeOf(dragSpec.size).h:0
                opacity:.65;z:500
                WidgetView{visible:!!parent.dragSpec;widgetData:parent.dragSpec || ({type:'personalclock',size:'s',theme:'transparent'})}
            }
            DropArea {
                anchors.fill: parent
                keys: ["text/plain"]

                function parse(drag) {
                    if (!drag.hasText || drag.text.indexOf("widget:") !== 0) return null
                    var parts = drag.text.split(":")
                    return { type: parts[1], size: parts[2], variant: parts[3] || "", theme: parts[4] || "glass" }
                }

                function track(drag) {
                    var spec = parse(drag)
                    if (!spec) return
                    var d = WidgetState.sizeOf(spec.size)
                    var p = WidgetState.snap(spec.size, drag.x - d.w / 2, drag.y - d.h / 2)
                    dropGuide.shape = d
                    dropGuide.gx = p.x
                    dropGuide.gy = p.y
                    dropGuide.active = true
                }

                onEntered: function(drag) {
                    drag.accepted = WidgetState.galleryZone === "desktop" && parse(drag) !== null
                    if (drag.accepted) track(drag)
                }
                onPositionChanged: function(drag) { track(drag) }
                onExited: dropGuide.active = false
                onDropped: function(drop) {
                    var spec = parse(drop)
                    dropGuide.active = false
                    if (!spec) return
                    drop.accept(Qt.CopyAction)
                    WidgetState.addWidgetAt("desktop", spec.type, spec.size, spec.variant, dropGuide.gx, dropGuide.gy, spec.theme)
                }
            }
        }

        Item {
            id: infoLayer
            anchors.fill: parent
            visible: DesktopFiles.infoTarget !== null
            z: 900

            MouseArea {
                anchors.fill: parent
                onPressed: DesktopFiles.infoTarget = null
            }

            Rectangle {
                anchors.centerIn: parent
                width: 320
                height: infoColumn.implicitHeight + 36
                radius: 18
                color: Qt.rgba(0.16, 0.16, 0.18, 0.97)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.12)

                MouseArea {
                    anchors.fill: parent
                }

                ColumnLayout {
                    id: infoColumn
                    anchors.fill: parent
                    anchors.margins: 18
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: DesktopFiles.infoTarget ? DesktopFiles.labelFor(DesktopFiles.infoTarget.name) : ""
                        elide: Text.ElideMiddle
                        color: "#ffffff"
                        font.pixelSize: 16
                        font.weight: Font.Bold
                        font.family: "SF Pro Text"
                        renderType: Text.NativeRendering
                    }

                    Repeater {
                        model: DesktopFiles.infoTarget ? [
                            { key: "Kind", value: DesktopFiles.kindFor(DesktopFiles.infoTarget.name, DesktopFiles.infoTarget.isDir) },
                            { key: "Size", value: DesktopFiles.infoTarget.isDir ? "—" : DesktopFiles.formatSize(DesktopFiles.infoTarget.size) },
                            { key: "Modified", value: I18n.date(DesktopFiles.infoTarget.modified, "d MMM yyyy, HH:mm") },
                            { key: "Where", value: DesktopFiles.infoTarget.path.slice(0, DesktopFiles.infoTarget.path.lastIndexOf("/")) }
                        ] : []

                        delegate: RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 10

                            Text {
                                Layout.preferredWidth: 64
                                text: modelData.key
                                color: Qt.rgba(1, 1, 1, 0.55)
                                font.pixelSize: 12
                                font.family: "SF Pro Text"
                                renderType: Text.NativeRendering
                            }

                            Text {
                                Layout.fillWidth: true
                                text: modelData.value
                                elide: Text.ElideMiddle
                                color: "#ffffff"
                                font.pixelSize: 12
                                font.family: "SF Pro Text"
                                renderType: Text.NativeRendering
                            }
                        }
                    }
                }
            }
        }

        WidgetContextMenu {
            id: menu

            property var target: ({ kind: "desktop" })

            onChosen: function(action) {
                if (menu.target.kind === "widget") {
                    const id=menu.target.id
                    Qt.callLater(function(){
                        if(!WidgetState.entryOf("desktop",id))return
                        DesktopFiles.desktopFocused=true
                        WidgetState.applyAction("desktop",id,action)
                    })
                }
                else DesktopFiles.handle(action, menu.target)
            }
        }
    }
}
