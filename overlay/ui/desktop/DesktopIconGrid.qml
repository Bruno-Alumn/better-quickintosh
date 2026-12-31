import QtQuick
import qs.services
import "DesktopGrid.js" as Grid

// The desktop's own area: the icons on their grid, the band that selects them, the keyboard,
// and the files dropped on it. What else stands on the desktop is given to it as children.
Item {
    id: stage

    required property var contextMenu
    signal pressed() // the empty desktop or a file on it
    property bool held: false // the button that did it is still down

    visible:!GameMode.enabled
    Connections{target:DesktopFiles;function onDesktopFocusedChanged(){if(DesktopFiles.desktopFocused)stage.forceActiveFocus()}}
    property var pendingFileDrops:({})
    function placeImported(paths,point) {
        stage.commitCells(Grid.planArrivals(stage.openGrid(),stage.iconCells,paths.map(path=>DesktopFiles.nameOfPath(path)),point))
        if(paths.length)DesktopFiles.selectMany(paths)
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

    // What was typed to find a file; a pause starts a new name.
    property string typed: ""
    Timer { id: typing; interval: 1000; onTriggered: stage.typed = "" }
    function typeName(text) {
        stage.typed += text
        typing.restart()
        const name = Grid.named(Object.keys(stage.iconPaths), stage.typed)
        if (name !== null) DesktopFiles.selectOnly(stage.iconPaths[name])
    }

    function moveSelection(across, down, extend) {
        const chosen = DesktopFiles.selection
        const from = chosen.length ? DesktopFiles.nameOfPath(chosen[chosen.length - 1]) : ""
        const name = Grid.neighbour(stage.iconCells, from, across, down)
        if (name === null) return
        const path = stage.iconPaths[name]
        // The last one is where the next arrow starts from.
        if (extend) DesktopFiles.selectMany(chosen.filter(other => other !== path).concat([path]))
        else DesktopFiles.selectOnly(path)
    }

    function showInfo() {
        for (let i = 0; i < DesktopFiles.model.count; i++) {
            const path = DesktopFiles.model.get(i, "filePath")
            if (path !== DesktopFiles.selection[0]) continue
            DesktopFiles.infoTarget = {
                kind: "icon", path: path, name: DesktopFiles.model.get(i, "fileName"), isDir: DesktopFiles.model.get(i, "fileIsDir"),
                size: DesktopFiles.model.get(i, "fileSize"), modified: DesktopFiles.model.get(i, "fileModified")
            }
            return
        }
    }

    Keys.onPressed: function(event) {
        // The field passes its Return on to here, where it would start renaming the old name again.
        if(stage.renameJustEnded){event.accepted=true;return}
        if(!WidgetState.iconsShown){event.accepted=false;return}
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

        if(event.modifiers===Qt.AltModifier && (event.key===Qt.Key_Return || event.key===Qt.Key_Enter)){stage.showInfo();event.accepted=true;return}

        if(event.key===Qt.Key_Escape && WidgetState.resizingId!==""){WidgetState.resizingId="";event.accepted=true;return}
        if(WidgetState.resizingId==="" && (event.modifiers & ~(Qt.ShiftModifier|Qt.KeypadModifier))===0){
            const arrow={[Qt.Key_Left]:[1,0],[Qt.Key_Right]:[-1,0],[Qt.Key_Up]:[0,-1],[Qt.Key_Down]:[0,1]}[event.key]
            if(arrow){stage.moveSelection(arrow[0],arrow[1],!!(event.modifiers & Qt.ShiftModifier));event.accepted=true;return}
            if(event.text.length && event.text>" " && event.key!==Qt.Key_Delete && event.key!==Qt.Key_Backspace){stage.typeName(event.text);event.accepted=true;return}
        }
        if(event.matches(StandardKey.SelectAll) && DesktopFiles.renaming==="" && !WidgetState.typing){
            const paths=[]
            for(let i=0;i<DesktopFiles.model.count;i++)paths.push(DesktopFiles.model.get(i,"filePath"))
            DesktopFiles.selectMany(paths);event.accepted=true
        }
    }
    Keys.onSpacePressed: function(event) {
        if(stage.typed!=="" && DesktopFiles.renaming==="" && !WidgetState.typing){stage.typeName(" ");event.accepted=true;return}
        if(!WidgetState.iconsShown || DesktopFiles.renaming!=="" || WidgetState.typing || !DesktopFiles.selection.length){event.accepted=false;return}
        let paths=DesktopFiles.selection.slice();let index=0
        if(paths.length===1){const chosen=paths[0];paths=[];for(let i=0;i<DesktopFiles.model.count;i++)paths.push(DesktopFiles.model.get(i,"filePath"));index=Math.max(0,paths.indexOf(chosen))}
        QuickLookState.show(paths,index,"desktop");event.accepted=true
    }
    Keys.onDeletePressed: function(event) {
        // Key-specific handlers run before onPressed, so its guard does not cover
        // this one: never trash files whose icons are hidden.
        if (!WidgetState.iconsShown || DesktopFiles.renaming !== "" || WidgetState.typing || DesktopFiles.selection.length === 0) {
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
            // The selection also changes when a copy ends or a file goes away: that must not take the
            // keyboard from the window being typed in. Whoever presses something here asks for it there.
            if (DesktopFiles.desktopFocused && DesktopFiles.selection.length > 0 && DesktopFiles.renaming === "" && !WidgetState.typing)
                {WidgetState.resizingId="";stage.forceActiveFocus()}
        }
    }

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
    property string previewTarget: ""
    function updatePreview(name, x, y) {
        // In free mode selected icons follow groupDX/Y directly.
        if (!WidgetState.snapDesktopIcons) return
        const target = Grid.cellAt(stage.grid(), x, y)
        const key = target.col + "," + target.row + ":" + name
        if (stage.previewTarget === key) return
        stage.previewTarget = key
        stage.preview = stage.computeDrop(name,x,y)
    }
    property var preview: ({})
    property real groupDX: 0
    property real groupDY: 0

    // Where the widgets stand, with some room around them.
    function widgetRects() {
        if (!WidgetState.showDesktopWidgets && WidgetState.galleryZone !== "desktop") return []
        const pad = 8
        return Array.from(WidgetState.desktop || [], widget => {
            const d = WidgetState.desktopSize(widget)
            return {x: WidgetState.widgetX(widget.x, d.w) - pad, y: WidgetState.widgetY(widget.y, d.h) - pad, w: d.w + pad * 2, h: d.h + pad * 2}
        })
    }

    // Files that were here and are gone (removed or renamed by another program) must leave
    // the rename and the selection. A file that vanishes while being renamed takes its text
    // field with it, so nothing else would end the rename and this layer would keep the
    // keyboard; and Return on a stale selection would start such a rename.
    function forgetMissing(paths) {
        const present = new Set(Object.values(paths))
        const gone = new Set(Object.values(stage.iconPaths).filter(path => !present.has(path)))
        if (!gone.size) return
        if (gone.has(DesktopFiles.renaming)) DesktopFiles.renaming = ""
        const kept = DesktopFiles.selection.filter(path => !gone.has(path))
        if (kept.length !== DesktopFiles.selection.length) DesktopFiles.selection = kept
    }

    function relayout() {
        const names = [], paths = {}
        for (let i = 0; i < DesktopFiles.model.count; i++) {
            const name = DesktopFiles.model.get(i, "fileName")
            names.push(name)
            paths[name] = DesktopFiles.model.get(i, "filePath")
        }
        stage.forgetMissing(paths)
        stage.iconPaths = paths
        stage.previewTarget = ""
        stage.iconCells = Grid.layout(stage.openGrid(), names, WidgetState.iconPositions, WidgetState.snapDesktopIcons)
    }

    // A property here could still hold the old size when one of these handlers runs.
    function grid() {
        return {cols:stage.iconCols, rows:stage.iconRows, width:stage.width, pad:stage.iconPad, iconW:stage.iconW, iconH:stage.iconH, stepX:stage.iconStepX, stepY:stage.iconStepY}
    }

    // The grid for finding places: without the cells under widgets.
    function openGrid() {
        const grid = stage.grid()
        grid.blocked = Grid.covered(grid, stage.widgetRects())
        return grid
    }

    function commitCells(overrides) {
        WidgetState.setIconPositions(Grid.positions(stage.iconCells, overrides))
    }

    function selectedNames() {
        var names = []
        for (var name in stage.iconPaths) {
            if (DesktopFiles.isSelected(stage.iconPaths[name])) names.push(name)
        }
        return names
    }

    function computeDrop(name, centerX, centerY) {
        let group = stage.selectedNames()
        if (group.indexOf(name) < 0) group = [name]
        return Grid.planDrop(stage.openGrid(), stage.iconCells, name, centerX, centerY, group, WidgetState.snapDesktopIcons)
    }

    function dropIcon(name, centerX, centerY) {
        var overrides = stage.computeDrop(name, centerX, centerY)
        stage.commitCells(overrides)
        stage.previewTarget = ""
        stage.preview = ({})
        stage.groupDragging = false
        stage.groupDX = 0
        stage.groupDY = 0
    }

    property bool settled: false

    Timer {
        interval: 700
        running: true
        onTriggered: stage.settled = true
    }

    function publishLayout() {
        const grid = stage.grid()
        var out = []
        for (var i = 0; i < DesktopFiles.model.count; i++) {
            var name = DesktopFiles.model.get(i, "fileName")
            var cell = stage.iconCells[name]
            if (cell === undefined) continue
            out.push({
                name: name,
                path: DesktopFiles.model.get(i, "filePath"),
                isDir: DesktopFiles.model.get(i, "fileIsDir"),
                x: stage.x + Grid.cellX(grid, cell.col),
                y: stage.y + Grid.cellY(grid, cell.row),
                w: stage.iconW,
                h: stage.iconH
            })
        }
        DesktopFiles.layout = out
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

    // It comes full when the folder was read before it was shown.
    Connections { target: DesktopFiles; function onModelChanged() { Qt.callLater(stage.relayout) } }
    Connections {
        target: DesktopFiles.model

        function onCountChanged() { Qt.callLater(stage.relayout) }
        function onModelReset() { Qt.callLater(stage.relayout) }
        function onRowsInserted() { Qt.callLater(stage.relayout) }
        function onRowsRemoved() { Qt.callLater(stage.relayout) }
        // A rename keeps the count, so the model only reports changed rows.
        function onDataChanged() { Qt.callLater(stage.relayout) }
    }

    Connections {
        target: WidgetState

        function onIconPositionsChanged() { stage.relayout() }
        function onDesktopChanged() { stage.relayout() }
        function onShowDesktopWidgetsChanged() { stage.relayout() }
        // The widgets move with the area, which follows the size of this one.
        function onAreaWidthChanged() { Qt.callLater(stage.relayout) }
        function onAreaHeightChanged() { Qt.callLater(stage.relayout) }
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
            const grid = stage.grid()
            var picked = backdrop.baseSelection.slice()
            for (var name in stage.iconCells) {
                var cell = stage.iconCells[name]
                var left = Grid.cellX(grid, cell.col) + 6
                var top = Grid.cellY(grid, cell.row) + 4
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
            stage.held = true
            {WidgetState.resizingId="";DesktopFiles.desktopFocused=true;stage.forceActiveFocus()}
            stage.pressed()
            DesktopFiles.renaming = ""
            if (mouse.button === Qt.RightButton) {
                DesktopFiles.clearSelection()
                stage.contextMenu.show({ kind: "desktop" }, stage, mouse.x, mouse.y, DesktopFiles.desktopMenu())
                return
            }
            backdrop.startX = mouse.x
            backdrop.startY = mouse.y
            const more = mouse.modifiers & (Qt.ControlModifier | Qt.MetaModifier)
            backdrop.baseSelection = more ? DesktopFiles.selection.slice() : []
            if (!more) DesktopFiles.clearSelection()
        }
        onPositionChanged: function(mouse) {
            if (!WidgetState.iconsShown || !pressed || pressedButtons !== Qt.LeftButton) return
            if (!backdrop.banding && Math.abs(mouse.x - backdrop.startX) + Math.abs(mouse.y - backdrop.startY) < 6) return
            backdrop.banding = true
            backdrop.updateBand(mouse)
        }
        onReleased: { backdrop.banding = false; stage.held = false }
        onCanceled: { backdrop.banding = false; stage.held = false }
    }

    Repeater {
        model: WidgetState.iconsShown ? DesktopFiles.model:null

        delegate: DesktopIcon {
            id: icon

            required property int index
            required property var fileSize
            previewVersion:{DesktopFiles.contents;return DesktopFiles.versionAt(index)}
            required property var fileModified

            readonly property var shownCell: (!icon.selected && stage.preview[icon.fileName]) ? stage.preview[icon.fileName] : (stage.iconCells[icon.fileName] || ({ col: 0, row: 0 }))

            cellX: Grid.cellX(stage.grid(), icon.shownCell.col)
            cellY: Grid.cellY(stage.grid(), icon.shownCell.row)
            cellWidth: stage.iconW
            cellHeight: stage.iconH
            instant: icon.selected && stage.groupDragging
            animate: stage.settled && !WidgetState.desktopResizing
            followX: icon.selected && !icon.dragActive && stage.groupDragging ? stage.groupDX : 0
            followY: icon.selected && !icon.dragActive && stage.groupDragging ? stage.groupDY : 0

            // A click on a file that is selected already changes nothing in the selection, but the
            // keyboard has to come here too: Cmd+C went to the window behind.
            Item {
                anchors.fill: parent
                PointHandler {
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    // The file may go away under the pointer.
                    Component.onDestruction: if (active) stage.held = false
                    onActiveChanged: {
                        stage.held = active
                        if (!active || DesktopFiles.renaming !== "" || WidgetState.typing) return
                        WidgetState.resizingId = ""
                        DesktopFiles.desktopFocused = true
                        stage.forceActiveFocus()
                        stage.pressed()
                    }
                }
            }

            onDragMoved: function(dx, dy) {
                stage.groupDragging = true
                stage.groupDX = dx
                stage.groupDY = dy
                stage.updatePreview(icon.fileName, icon.cellX + dx + icon.width / 2, icon.cellY + dy + icon.height / 2)
            }
            onDropped: function(centerX, centerY) { stage.dropIcon(icon.fileName, centerX, centerY) }
            onContextRequested: function(x, y) {
                if (!icon.selected) DesktopFiles.selectOnly(icon.filePath)
                const target = {
                    kind: "icon",
                    path: icon.filePath,
                    name: icon.fileName,
                    isDir: icon.fileIsDir,
                    size: icon.fileSize,
                    modified: icon.fileModified
                }
                stage.contextMenu.show(target, stage, x, y, DesktopFiles.fileMenu(target))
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

    DropArea {
        z: -1 // above the icons it took what was meant for a folder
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
                stage.dropIcon(DesktopFiles.nameOfPath(DesktopFiles.isSelected(DesktopFiles.grabbed) ? DesktopFiles.grabbed:DesktopFiles.selection[0]),drop.x,drop.y)
                drop.accept(Qt.MoveAction);return
            }
            const token=DesktopFiles.importUrls(drop.urls,operation)
            const next=Object.assign({},stage.pendingFileDrops);next[token]={x:drop.x,y:drop.y}
            stage.pendingFileDrops=next
            drop.accept(operation==="move" ? Qt.MoveAction:operation==="link" ? Qt.LinkAction:Qt.CopyAction)
        }
    }
}
