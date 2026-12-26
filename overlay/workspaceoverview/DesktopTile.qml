import QtQuick
import Quickshell
import Quickshell.Widgets
import Quickshell.Io
import qs.components
import qs.services
import "OverviewModel.js" as Model

// One workspace in the strip: wallpaper, miniature windows and its number.
Item {
    id: root
    property var desktop: null
    property var monitor: null
    readonly property string revision: JSON.stringify(desktop?.windows.map(w => [w.address, w.at, w.size, w.floating]) ?? [])
    // A geometry change can reuse the last frame. A window that moved away
    // must disappear immediately, even if its old capture is still in flight.
    readonly property string membership: JSON.stringify([desktop?.key, desktop?.name, desktop?.hasFull,
        desktop?.windows.map(w => w.address).sort() ?? []])
    property int generation: 0
    property bool expanded: false
    signal sorting(point position)
    signal sorted(point position)
    property bool pending: false
    onMembershipChanged: {
        generation++
        plane.source = ""
        scheduleCapture()
    }
    onExpandedChanged: if (expanded) scheduleCapture()
    onRevisionChanged: scheduleCapture()
    Component.onCompleted: {
        if (desktop?.windows.length)
            plane.source = WorkspaceOverviewState.thumbnail(membership)
        scheduleCapture()
    }
    function scheduleCapture() {
        pending = true
        Qt.callLater(startCapture)
    }
    function startCapture() {
        if (!expanded || !pending || capture.running) return
        pending = false
        if (desktop?.hasFull || !desktop?.windows.length || !WorkspaceOverviewState.opened) return
        capture.generation = generation
        capture.running = true
    }
    Process {
        id: capture
        property int generation: -1
        onExited: if (root.pending) Qt.callLater(root.startCapture)
        command: [Quickshell.shellPath("workspaceoverview/capture"), String(root.desktop?.name ?? "")]
        stdout: StdioCollector {
            onStreamFinished: {
                if (capture.generation !== root.generation || !root.desktop?.windows.length || !text.trim()) return
                const source = "data:image/png;base64," + text.trim()
                plane.source = source
                WorkspaceOverviewState.remember(root.membership, source)
            }
        }
    }
    property string wallpaper: ""
    property real tileHeight: 110
    property real reveal: 1
    readonly property real tileWidth: tileHeight * screenSize[0] / screenSize[1]
    property bool previewed: false
    readonly property bool highlighted: previewed || (!fresh && !desktop.active && tileHover.hovered && !area.sorting)
    property bool dropTarget: false
    readonly property bool fresh: desktop === null
    readonly property var screenSize: monitor ? Model.logicalSize(monitor) : [16, 9]
    readonly property string caption: fresh ? I18n.tr("New Workspace")
        : (desktop.full ? desktop.name : "") || (desktop.gaming ? I18n.tr("Gaming workspace") : I18n.tr("Desktop %1").arg(desktop.name))
    property bool removable: false
    signal removed()
    signal activated()

    width: 78 + (Math.max(78, tileWidth) - 78) * reveal
    height: tileHeight * reveal + 28
    Accessible.role: Accessible.Button
    Accessible.name: caption
    Accessible.selected: !fresh && desktop.active
    Accessible.onPressAction: activated()

    ClippingRectangle {
        id: face
        objectName: "workspace-face-" + root.desktop?.key
        // Scale the whole scene about its top edge, including fullscreen clients.
        anchors.horizontalCenter: parent.horizontalCenter
        transformOrigin: Item.Top
        visible: root.reveal > 0
        opacity: root.reveal
        Repeater {
            model: root.expanded && root.desktop?.hasFull && !root.desktop.full && root.monitor ? root.desktop.windows : []
            WindowPreview {
                required property var modelData
                readonly property var box: Model.miniature(modelData, root.monitor, face.width, face.height)
                x: box.x; y: box.y; width: box.width; height: box.height
                z: 1
                address: modelData.address
            }
        }
        WindowPreview {
            z: 2
            anchors.fill: parent
            visible: !!root.desktop?.full && root.expanded
            address: visible ? root.desktop.full : ""
        }
        width: root.tileWidth; height: root.tileHeight
        radius: 6
        color: root.fresh ? (area.containsMouse || root.dropTarget ? "#38ffffff" : "#1fffffff") : "#1c1c1e"
        property real emphasis: root.dropTarget ? 1.06 : area.pressed ? .98 : 1
        scale: root.reveal * emphasis
        Behavior on emphasis { NumberAnimation { duration: ShellMotion.duration(140); easing.type: Easing.OutCubic } }

        Image {
            anchors.fill: parent
            visible: !root.fresh
            source: root.fresh || !root.wallpaper ? "" : QuickLookState.urlFor(root.wallpaper)
            sourceSize.height: 240
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
        }
        Image {
            id: plane
            visible: !root.desktop?.hasFull
            objectName: "workspace-plane-" + root.desktop?.key
            anchors.fill: parent
            mipmap: true
            cache: false
        }
        GalleryPngIcon {
            visible: root.fresh
            anchors.centerIn: parent
            size: 26
            iconName: "plus"
            foreground: "#ffffff"
        }
    }
    Rectangle {
        anchors.horizontalCenter: face.horizontalCenter
        width: face.width + 6
        height: face.height + 6
        transformOrigin: Item.Top
        y: face.y - 3 * face.scale
        scale: face.scale
        opacity: face.opacity
        radius: 9
        color: "transparent"
        border.width: 3
        border.color: root.dropTarget || root.highlighted ? "#ffffff" : "#159bff"
        visible: face.visible && (root.dropTarget || root.highlighted || (!root.fresh && root.desktop.active))
    }
    Rectangle {
        width: parent.width; height: 22; radius: 5
        visible: !!root.desktop?.active
        opacity: 1 - root.reveal
        color: "#5082bfff"
    }
    Text {
        y: root.tileHeight * root.reveal + 3 + 2 * root.reveal
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(implicitWidth, root.width + 12)
        text: root.caption
        textFormat: Text.PlainText
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
        color: Theme.isLight ? "#101923" : "#ffffff"
        font.family: "SF Pro Text"
        font.pixelSize: 12
        font.weight: !root.fresh && root.desktop.active ? Font.DemiBold : Font.Normal
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        preventStealing: true
        property real startX
        property bool sorting: false
        onPressed: event => { startX = event.x; sorting = false }
        onPositionChanged: event => {
            if (!pressed || root.desktop?.gaming || (!sorting && Math.abs(event.x - startX) < 8)) return
            sorting = true
            root.sorting(mapToItem(null, event.x, event.y))
        }
        onReleased: event => {
            if (sorting) root.sorted(mapToItem(null, event.x, event.y))
            else if (containsMouse) root.activated()
        }
        onCanceled: if (sorting) root.sorted(Qt.point(-1,-1))
    }
    Rectangle {
        width: 22; height: 22; radius: 11
        x: (root.width - face.width * face.scale) / 2 - 7; y: -7
        opacity: root.reveal
        visible: root.reveal > .9 && root.removable && (area.containsMouse || removeArea.containsMouse || tileHover.hovered)
        color: removeArea.containsMouse ? "#ffffff" : "#e6ffffff"
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Remove Workspace")
        Accessible.onPressAction: root.removed()
        GalleryPngIcon { anchors.centerIn: parent; size: 12; iconName: "close"; foreground: "#32363c" }
        MouseArea {
            id: removeArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.removed()
        }
    }
    HoverHandler { id: tileHover }
}
