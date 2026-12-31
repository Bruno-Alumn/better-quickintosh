import qs.file_drag
import qs.services as RenderPolicy
import qs.components
import QtQuick.Effects
import qs.tahoedock
import QtQuick
import qs.services

Item {
    id: root

    required property string fileName
    required property string filePath
    required property bool fileIsDir
    required property real cellX
    required property real cellY
    required property real cellWidth
    required property real cellHeight

    property string previewVersion: ''
    readonly property bool videoFile: !root.fileIsDir && DesktopFiles.isVideo(root.fileName)
    readonly property string videoPreview: root.videoFile && root.previewVersion ? QuickLookState.thumbnail(root.filePath,root.previewVersion):''
    property real followX: 0
    property real followY: 0
    property bool instant: false
    property bool animate: true
    readonly property bool dragActive: area.drag.active

    signal dragMoved(real dx, real dy)
    signal dropped(real centerX, real centerY)
    signal contextRequested(real x, real y)

    readonly property bool selected: DesktopFiles.selection.indexOf(root.filePath) >= 0
    readonly property bool editing: DesktopFiles.renaming === root.filePath
    // Half written, or no picture at all: the icon of its type. Nobody says when a file is written on,
    // only when it is replaced or another one comes: look again a few times.
    property bool broken: false
    property int tries: 0
    onPreviewVersionChanged: { tries = 0; broken = false }
    Timer { interval: 1500 << root.tries; running: root.broken && root.tries < 4; onTriggered: { root.tries++; root.broken = false } }
    readonly property bool thumbnail: root.previewVersion !== '' && !root.broken && !root.fileIsDir && (DesktopFiles.isImage(root.fileName) || root.videoPreview!=='')

    x: root.cellX + root.followX
    y: root.cellY + root.followY
    width: root.cellWidth
    height: root.cellHeight
    z: area.drag.active ? 100 : 0

    onXChanged: {
        if (area.drag.active) root.dragMoved(root.x - root.cellX, root.y - root.cellY)
    }

    onYChanged: {
        if (area.drag.active) root.dragMoved(root.x - root.cellX, root.y - root.cellY)
    }

    Behavior on x {
        enabled: root.animate && !area.drag.active && !root.instant
        NumberAnimation { duration:RenderPolicy.ShellMotion.duration(220); easing.type: Easing.OutCubic }
    }

    Behavior on y {
        enabled: root.animate && !area.drag.active && !root.instant
        NumberAnimation { duration:RenderPolicy.ShellMotion.duration(220); easing.type: Easing.OutCubic }
    }

    function resetPosition() {
        root.x = Qt.binding(function() { return root.cellX + root.followX })
        root.y = Qt.binding(function() { return root.cellY + root.followY })
    }

    function startEditing() {
        const draft = DesktopFiles.renameDraft
        if (draft && draft.path === root.filePath) {
            renameInput.text = draft.text
            renameInput.forceActiveFocus()
            renameInput.cursorPosition = draft.cursor
            return
        }
        renameInput.text = root.fileName
        renameInput.forceActiveFocus()
        const dot=root.fileName.lastIndexOf('.');renameInput.select(0,!root.fileIsDir && dot>0 ? dot:root.fileName.length)
    }

    onEditingChanged: {
        if (root.editing) root.startEditing()
    }

    Component.onCompleted: {
        if (root.editing) root.startEditing()
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: 4
        radius: 10
        color: Qt.rgba(1, 1, 1, 0.18)
        visible: root.selected && !root.editing && !DockDrag.desktopDragging
    }

    Image {
        id: glyph
        layer.enabled:false
        layer.effect:IconTreatment{}
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: 8
        width: WidgetState.iconSize
        height: width
        source: root.thumbnail ? (root.videoFile ? root.videoPreview:QuickLookState.urlFor(root.filePath)+'?v='+root.previewVersion+'.'+root.tries) : DesktopFiles.iconPathFor(root.fileName, root.fileIsDir)
        sourceSize: Qt.size(width*2,height*2)
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        // Later: an Image that gets another source while it reports an error does not load the next one.
        function giveUp() { if (status === Image.Error && root.thumbnail) root.broken = true }
        onStatusChanged: if (status === Image.Error) Qt.callLater(giveUp)
    }

    Text {
        anchors.top: glyph.bottom
        anchors.topMargin: 4
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 4
        anchors.rightMargin: 4
        visible: !root.editing
        horizontalAlignment: Text.AlignHCenter
        text: DesktopFiles.labelFor(root.fileName)
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
        color: "#ffffff"
        style: Text.Raised
        styleColor: Qt.rgba(0, 0, 0, 0.65)
        font.pixelSize: 12
        font.weight: Font.Medium
        font.family: "SF Pro Text"
        renderType: Text.QtRendering
    }

    Rectangle {
        anchors.top: glyph.bottom
        anchors.topMargin: 2
        anchors.horizontalCenter:parent.horizontalCenter
        width:Math.min(root.width,Math.max(64,renameInput.contentWidth+12))
        height:22
        radius:4
        color:Theme.isLight ? "#f7f7fa":"#303033"
        border.width: 1
        border.color:"#3985ef"
        visible: root.editing

        TextInput {
            id: renameInput
            anchors.fill: parent
            anchors.leftMargin: 4
            anchors.rightMargin: 4
            verticalAlignment: TextInput.AlignVCenter
            color:Theme.isLight ? "#202124":"#f5f5f7"
            horizontalAlignment:TextInput.AlignHCenter
            selectionColor:"#3478f6"
            selectedTextColor: "#ffffff"
            clip: true
            selectByMouse: true
            font.pixelSize: 12
            font.family: "SF Pro Text"
            renderType: Text.NativeRendering
            // Only once something is typed: until then the whole name is selected.
            function keep() {
                if (activeFocus && root.editing) DesktopFiles.renameDraft = { path: root.filePath, text: text, cursor: cursorPosition }
            }
            onTextEdited: keep()
            onCursorPositionChanged: if (DesktopFiles.renameDraft?.path === root.filePath) keep()
            onAccepted: {
                DesktopFiles.rename(root.filePath, renameInput.text)
                DesktopFiles.renaming = ""
            }
            Keys.onEscapePressed: DesktopFiles.renaming = ""
            onActiveFocusChanged: {
                if (renameInput.activeFocus || !root.editing) return
                DesktopFiles.rename(root.filePath, renameInput.text)
                DesktopFiles.renaming = ""
            }
        }
    }

    DropArea {
        id:folderDrop;anchors.fill:parent;enabled:root.fileIsDir
        // Dragged a little, or with the files beside it: a move on the desktop, not of all of them into this folder.
        function own(drag){return drag.formats.indexOf('application/x-quickintosh-desktop')!==-1 && root.selected}
        onEntered:drag=>{drag.accepted=drag.hasUrls && !own(drag)}
        onDropped:drop=>{
            if(!drop.hasUrls)return
            if(own(drop)){drop.accepted=false;return}
            const operation=DesktopFiles.dropOperation(drop)
            if(!operation){drop.accepted=false;return}
            // Not QuickLookState: Undo has to know about it.
            DesktopFiles.fileCommand('transfer',drop.urls.map(String),'',root.filePath,operation)
            drop.accept(operation==='move' ? Qt.MoveAction:operation==='link' ? Qt.LinkAction:Qt.CopyAction)
        }
    }
    Rectangle{anchors.fill:glyph;anchors.margins:-4;radius:9;color:'#30000000';border.color:'#28ffffff';border.width:1;visible:folderDrop.containsDrag}
    SafeFileDrag {
        id: nativeDrag;origin:"desktop"
        width:1;height:1
        active:area.drag.active
        supportedActions:(area.pressModifiers & Qt.ControlModifier) ? Qt.CopyAction:(area.pressModifiers & Qt.AltModifier) ? Qt.LinkAction:Qt.CopyAction | Qt.MoveAction | Qt.LinkAction
        proposedAction:(area.pressModifiers & Qt.ControlModifier) ? Qt.CopyAction:(area.pressModifiers & Qt.AltModifier) ? Qt.LinkAction:Qt.MoveAction
        mimeData:({'text/uri-list':(root.selected ? DesktopFiles.selection:[root.filePath]).map(path=>'file://'+String(path).split('/').map(encodeURIComponent).join('/')).join('\r\n')+'\r\n','application/x-quickintosh-desktop':'1','application/x-quickintosh-file-action':(area.pressModifiers & Qt.ControlModifier) ? 'copy':(area.pressModifiers & Qt.AltModifier) ? 'link':'move'})
        imageSource:glyph.source
        imageSourceSize:Qt.size(80,80)
        hotSpot:Qt.point(40,40)
        onFinished:{root.resetPosition();area.moved=true}

    }
    MouseArea {
        id: area

        property int pressModifiers: 0
        property bool moved: false
        property bool ctrlPressed: false
        property bool deselecting: false

        anchors.fill: parent
        enabled: !root.editing
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        drag.target: pressedButtons === Qt.LeftButton ? nativeDrag : null
        drag.threshold: 6

onWheel: function(event) {
            if(!(event.modifiers & Qt.ControlModifier)){event.accepted=false;return}
            const delta=event.angleDelta.y || event.pixelDelta.y
            if(delta){WidgetState.resizeDesktopIcons(WidgetState.iconSize+(delta>0 ? 4:-4));event.accepted=true}
        }
                onPressed: function(mouse) {
            area.pressModifiers=mouse.modifiers;area.moved=false;area.deselecting=false
            DesktopFiles.grabbed=root.filePath
            if (mouse.button === Qt.LeftButton && (mouse.modifiers & (Qt.ControlModifier | Qt.MetaModifier))) {
                // Only when released: it may be the start of a drag of the whole selection.
                if (root.selected) deselecting = true
                else DesktopFiles.toggleSelected(root.filePath)
                ctrlPressed = true
            } else if (!root.selected) {
                DesktopFiles.selectOnly(root.filePath)
            }
        }
        onPositionChanged: {
            if (drag.active) moved = true
        }
        onReleased: function(mouse) {
            if(!moved && mouse.button===Qt.LeftButton && !ctrlPressed && DesktopFiles.selection.length>1)DesktopFiles.selectOnly(root.filePath)
            if(!moved && deselecting)DesktopFiles.toggleSelected(root.filePath)
            ctrlPressed=false;deselecting=false
        }
        onClicked: function(mouse) {
            if (mouse.button === Qt.RightButton) root.contextRequested(root.x + mouse.x, root.y + mouse.y)
        }
        onDoubleClicked: function(mouse) {
            if (mouse.button === Qt.LeftButton) DesktopFiles.open(root.filePath, root.fileName)
        }
    }
}
