import QtQuick
import qs.components.glass
import qs.services

// One control on the grid: its place, size and look, how it appears, hides and is pressed,
// and how it is dragged and removed while the controls are edited.
BoxGlass {
    id: tile

    required property var modelData
    readonly property string widgetId: modelData.uid
    property int xPos: 0
    property int yPos: 0
    property int columns: 1
    property int rows: 1
    readonly property real restWidth: ControlCatalog.span(columns)
    readonly property real restHeight: ControlCatalog.span(rows)
    readonly property real restLeft: ControlCatalog.start(xPos)
    readonly property real restTop: ControlCatalog.start(yPos)

    // A panel that covers the grid hides every tile but the one it grew from.
    property bool covered: false
    property ExpandingPanel panel: null
    property real leftEdge: restLeft
    property real topEdge: restTop
    property bool followsWidth: false  // `leftEdge` is computed from the animated width
    property bool bare: false          // The panel inside brings its own surface

    property bool lit: false
    property real shownOpacity: 1
    property bool hoverFx: true
    property bool isPressed: false
    property real zoom: 1
    property real edgeReveal: 1
    readonly property bool editing: ControlCatalog.galleryOpen && tile.widgetId !== ""
    signal menuRequested(real x, real y)

    property bool appeared: false
    property bool dragging: false
    property real dragDX: 0
    property real dragDY: 0
    readonly property bool padContainer: true

    component Fade: NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
    component Glide: NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }

    objectName: "control-item-" + widgetId
    Component.onCompleted: tile.appeared = true
    width: restWidth
    height: restHeight
    radius: 32
    color: "transparent"
    light: "transparent"
    z: tile.dragging ? 100 : 0
    opacity: (tile.covered && !tile.panel?.busy) || ControlCatalog.isLeaving(tile.widgetId) || !tile.appeared ? 0 : tile.shownOpacity
    visible: opacity > 0
    scale: tile.dragging ? 1.06 : tile.isPressed ? 0.97 : 1.0
    transformOrigin: Item.Top
    transform: Scale {
        origin.x: tile.width / 2
        origin.y: tile.height / 2
        xScale: tile.zoom
        yScale: tile.zoom
    }
    anchors {
        top: parent.top
        left: parent.left
        leftMargin: tile.leftEdge + tile.dragDX
        topMargin: tile.topEdge + tile.dragDY
    }

    Behavior on anchors.leftMargin {
        enabled: !tile.followsWidth && !tile.dragging
        Glide {}
    }
    Behavior on anchors.topMargin {
        enabled: !tile.dragging
        Glide {}
    }
    Behavior on opacity { Fade { duration: ShellMotion.fade(0.8) } }
    Behavior on scale {
        NumberAnimation {
            duration: tile.dragging ? ShellMotion.spatial() : 200
            easing.type: tile.dragging ? Easing.BezierSpline : Easing.OutBack
            easing.overshoot: 2.4
            easing.bezierCurve: ShellMotion.spatialCurve
        }
    }
    Behavior on width { Glide {} }
    Behavior on height { Glide {} }
    Behavior on radius { Glide {} }

    HoverHandler { id: hover }
    Rectangle {
        anchors.fill: parent
        radius: Math.min(width / 2, height / 2, tile.radius)
        visible: !tile.backdrop?.glassReady && !tile.backdrop?.nativeOverride && !Theme.plainSurfaces && !tile.bare
        color: Theme.isLight ? Qt.rgba(0.96, 0.96, 0.98, 0.62) : "#550e3558"
        border.color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.11 * tile.edgeReveal) : Qt.rgba(1, 1, 1, 0.235 * tile.edgeReveal)
    }
    // The glass does not draw the color of its box.
    Rectangle {
        anchors.fill: parent
        radius: Math.min(width / 2, height / 2, tile.radius)
        color: Theme.isLight ? "#007AFF" : "#0A84FF"
        opacity: tile.lit && !tile.bare ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { Fade {} }
    }
    Rectangle {
        anchors.fill: parent
        radius: tile.radius
        color: tile.isPressed && !tile.editing ? "#c00078ff"
            : !(tile.hoverFx && !tile.editing && hover.hovered) ? "transparent"
            : Theme.isLight ? Qt.rgba(0, 0, 0, 0.06) : Qt.rgba(1, 1, 1, 0.07)
        Behavior on color { ColorAnimation { duration: ShellMotion.duration(tile.isPressed ? 55 : 150); easing.type: Easing.OutCubic } }
    }

    Rectangle {
        x: -6
        y: -6
        z: 60
        width: 22
        height: 22
        radius: 11
        color: Theme.popup("#e0303034")
        border.width: 1
        border.color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.16) : "#50ffffff"
        visible: tile.editing
        scale: removeArea.pressed ? 0.9 : 1

        Rectangle {
            anchors.centerIn: parent
            width: 10
            height: 2
            radius: 1
            color: Theme.ink(parent, false)
        }

        MouseArea {
            id: removeArea
            anchors.fill: parent
            anchors.margins: -4
            cursorShape: Qt.PointingHandCursor
            onClicked: padActivate()
            function padActivate() { ControlCatalog.remove(tile.widgetId) }
        }
    }

    MouseArea {
        anchors.fill: parent
        z: 50
        visible: tile.editing
        enabled: tile.editing
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onPressed: mouse => {
            if (mouse.button === Qt.RightButton) tile.menuRequested(mouse.x, mouse.y)
        }

        DragHandler {
            target: null
            acceptedButtons: Qt.LeftButton
            onActiveChanged: {
                tile.dragging = active
                if (active) return
                tile.dragDX = 0
                tile.dragDY = 0
                ControlCatalog.commitPreview()
            }
            onCentroidChanged: {
                if (!active) return
                tile.dragDX = centroid.scenePosition.x - centroid.scenePressPosition.x
                tile.dragDY = centroid.scenePosition.y - centroid.scenePressPosition.y
                const left = tile.restLeft + tile.dragDX
                const top = tile.restTop + tile.dragDY
                const cx = left + tile.width / 2
                const cy = top + tile.height / 2
                const slack = ControlCatalog.cell / 2
                const outside = cx < -slack || cx > tile.parent.width + slack || cy < -slack || cy > tile.parent.height + slack
                if (outside) ControlCatalog.clearPreview()
                else ControlCatalog.setPreview(tile.widgetId, ControlCatalog.typeOfUid(tile.widgetId), (left - ControlCatalog.boxMargin) / ControlCatalog.cell, (top - ControlCatalog.boxMargin) / ControlCatalog.cell)
            }
        }
    }
}
