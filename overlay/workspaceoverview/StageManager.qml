import qs.startup as Startup
import QtQuick
import "StageModel.js" as Model
import QtQuick.Effects
import Quickshell.Widgets
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.services
import qs.tahoedock as Dock

Scope {
    id: manager
    readonly property var state: StageManagerState
    Binding { target: manager.state; property: "overview"; value: WorkspaceOverviewState.opened || WorkspaceOverviewState.leaving }
    GlobalShortcut {
        appid: "quickintosh"
        name: "stage-manager"
        description: "Stage Manager"
        onPressed: {
            if (SettingsPreferences.locked) return
            manager.state.prefs.enabled = !manager.state.prefs.enabled
        }
    }
    // Settings lives in another process. Explicit values are idempotent
    // even when the settings file still contains the previous switch state.
    GlobalShortcut {
        appid: "quickintosh"
        name: "stage-manager-enable"
        description: "Enable Stage Manager"
        onPressed: if (!SettingsPreferences.locked) manager.state.prefs.enabled = true
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "stage-manager-disable"
        description: "Disable Stage Manager"
        onPressed: if (!SettingsPreferences.locked) manager.state.prefs.enabled = false
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "mission-control"
        description: "Mission Control"
        onPressed: WorkspaceOverviewState.toggle()
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "app-expose"
        description: "Show application windows"
        onPressed: WorkspaceOverviewState.openApp([])
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "space-next"
        description: "Next workspace"
        onPressed: WorkspaceOverviewState.step(1)
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "space-previous"
        description: "Previous workspace"
        onPressed: WorkspaceOverviewState.step(-1)
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "mission-open"
        description: "Open Mission Control"
        onPressed: WorkspaceOverviewState.open()
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "mission-close"
        description: "Close Mission Control"
        onPressed: WorkspaceOverviewState.close()
    }
    IpcHandler {
        target: "stageManager"
        function enable(): void { manager.state.prefs.enabled = true }
        function disable(): void { manager.state.prefs.enabled = false }
        function toggle(): void { manager.state.prefs.enabled = !manager.state.prefs.enabled }
        function status(): string { return manager.state.enabled ? "enabled" : "disabled" }
    }
    Variants {
        model: manager.state.enabled && !manager.state.overview && !SettingsPreferences.locked ? Quickshell.screens : []
        delegate: PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

            id: rail
            required property var modelData
            screen: modelData
            readonly property var monitor: Hyprland.monitors.values.find(m => m.name === modelData.name)
            readonly property int space: monitor?.activeWorkspace?.id ?? 0
            readonly property var groups: manager.state.groups(space)
            readonly property var previewsToShow: groups.length === 1 && groups[0].windows.length === 1
                ? groups : groups.filter(r => !r.active)
            readonly property var front: groups.find(r => r.active)
            readonly property bool expanded: manager.state.prefs.recents || hover.hovered
            readonly property var members: (front?.windows.length ?? 0) > 1 ? front.windows : []
            anchors.left: true
            implicitWidth: 156
            // Keep the Wayland surface stable while the list goes through zero
            // rows. Resizing the surface from contentHeight can clip the first card.
            implicitHeight: Math.max(1, screen.height - 140)
            readonly property int insetHeight: 32 + (members.length ? 52 : 0)
            readonly property int rowHeight: Math.min(116, Math.max(1, height - insetHeight))
            readonly property int capacity: Model.railCapacity(height - insetHeight, rowHeight)
            readonly property int stripHeight: Math.min(height, Math.min(capacity, previewsToShow.length) * rowHeight + insetHeight)
            readonly property bool showing: space > 0 && (previewsToShow.length > 0 || (front?.windows.length ?? 0) > 1) && !front?.windows.some(c => c.fullscreen)
            color: "transparent"
            exclusiveZone: showing && manager.state.prefs.recents ? implicitWidth : 0
            WlrLayershell.namespace: "quickintosh:stage-manager"
            WlrLayershell.layer: WlrLayer.Top
            ClickBox {
                layer: "quickintosh:stage-manager"
                display: rail.screen?.name ?? ""
                boxes: rail.visible && rail.showing ? [Qt.rect(0, strip.y, rail.expanded ? 156 : 8, rail.stripHeight)] : []
            }
            mask: Region {
                y: strip.y
                width: !rail.showing ? 0 : rail.expanded ? 156 : 8
                height: rail.stripHeight
            }
            // One compositor source per address survives parking and reordering.
            // Keep the last delivered frame on the GPU. No JS grab callbacks
            // can outlive a delegate, and closing the rail releases the textures.
            readonly property var addresses: Model.snapshotAddresses(groups)
            Repeater {
                id: previews
                model: ScriptModel { values: rail.addresses }
                ShaderEffectSource {
                    id: frozen
                    required property string modelData
                    readonly property string address: modelData
                    readonly property var client: manager.state.clients.find(c => c.address === address)
                    readonly property bool onDesk: client?.workspace?.id === rail.space
                    property real ratio: 0
                    property bool captured: false
                    property int attempts: 0
                    width: 264; height: Math.round(width / Model.cardRatio(ratio,client?.size))
                    x: -512; y: -512
                    live: false
                    hideSource: true
                    smooth: true
                    // Freeze the actual pixels before parking, independently of
                    // the lifetime of the compositor's DMA buffer.
                    sourceItem: ScreencopyView {
                        id: capture
                        width: frozen.width; height: frozen.height
                        readonly property var handle: Hyprland.toplevels.values.find(
                            w => String(w.address).replace(/^0x/i,"") === frozen.address.replace(/^0x/i,""))?.wayland
                        captureSource: frozen.onDesk && !retry.resetting ? handle ?? null : null
                        live: false
                        paintCursor: false
                        onHasContentChanged: if (hasContent) Qt.callLater(frozen.freeze)
                        onSourceSizeChanged: if (hasContent) Qt.callLater(frozen.freeze)
                    }
                    function freeze() {
                        const aspect = Model.frameRatio(capture.sourceSize.width, capture.sourceSize.height)
                        if (!onDesk || !capture.hasContent || !aspect) return
                        ratio = aspect
                        scheduleUpdate()
                        retry.stop()
                    }
                    onScheduledUpdateCompleted: if (ratio && capture.hasContent) {
                        captured = true
                        manager.state.frameReady(address)
                    }
                    Timer {
                        id: retry
                        property bool resetting: false
                        interval: resetting ? 16 : 85
                        onTriggered: {
                            if (!frozen.onDesk) return
                            resetting = !resetting
                            if (resetting) frozen.attempts++
                            if (resetting || frozen.attempts < 3) restart()
                        }
                    }
                    function refresh() {
                        retry.stop()
                        retry.resetting = false
                        attempts = 0
                        if (onDesk) retry.restart()
                    }
                    onOnDeskChanged: refresh()
                    Component.onCompleted: refresh()
                }
            }
            Item {
                id: strip
                width: rail.width
                height: rail.stripHeight
                y: Math.round((rail.height - height)/2)
                clip: true
                visible: rail.showing
                HoverHandler { id: hover }
                // Drag a member of the current group back to the left edge.
                ListView {
                    orientation: ListView.Horizontal
                    x: list.x + 8
                    width: 140; height: 44; y: list.y + list.height + 4
                    visible: rail.members.length > 0
                    clip: true
                    model: rail.members
                    delegate: Item {
                        required property var modelData
                        width: 46; height: 42
                        WindowPreview {
                            anchors.centerIn: parent
                            width: 40; height: 32
                            address: parent.modelData.address
                            appId: parent.modelData.class
                        }
                        TapHandler { onTapped: manager.state.detach(parent.modelData) }
                        DragHandler {
                            target: null
                            yAxis.enabled: false
                            onActiveChanged: if (!active && persistentTranslation.x < -18) manager.state.detach(parent.modelData)
                        }
                    }
                }
                ListView {
                    id: list
                    y: 16
                    width: 156
                    height: Math.max(0, rail.stripHeight - 32 - (rail.members.length ? 52 : 0))
                    x: rail.expanded ? 0 : -156
                    Behavior on x { NumberAnimation { duration: ShellMotion.duration(180); easing.type: Easing.OutCubic } }
                    clip: true
                    snapMode: ListView.SnapToItem
                    boundsBehavior: Flickable.StopAtBounds
                    model: ScriptModel { values: rail.previewsToShow.map(r => r.key) }
                    add: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: ShellMotion.duration(180) } }
                    onCountChanged: if (count <= 1) positionViewAtBeginning()
                    delegate: Item {
                        id: card
                        required property string modelData
                        readonly property var row: rail.previewsToShow.find(r => r.key === modelData)
                        readonly property var client: row?.windows[0]
                        width: 156
                        height: rail.rowHeight
                        readonly property real zoom: height / 116
                        readonly property bool inView: y + height > list.contentY && y < list.contentY + list.height
                        Accessible.role: Accessible.Button
                        Accessible.name: client?.title || client?.class || ""
                        Accessible.onPressAction: manager.state.activate(rail.space, row, false)
                        Item {
                            id: tile
                            readonly property bool inspecting: pointer.hovered && pointer.point.position.x > 14
                            x: 22 + Math.min(22, Math.max(0, drag.activeTranslation.x / 4))
                            y: (card.height - height) / 2
                            width: 122
                            height: 92
                            transformOrigin: Item.Left
                            scale: card.zoom * (inspecting ? 1.07 : 1)
                            Behavior on scale { NumberAnimation { duration: ShellMotion.duration(130) } }
                            // Project the far edge towards the screen horizon.
                            property real tilt: inspecting ? .18 : 1
                            Behavior on tilt { NumberAnimation { duration: ShellMotion.duration(180); easing.type: Easing.OutCubic } }
                            transform: Matrix4x4 {
                                readonly property real t: tile.tilt
                                readonly property real depth: .0024 * t
                                readonly property real horizon: Math.max(-115, Math.min(207,
                                    list.height/2 - card.y + list.contentY - card.height/2))
                                matrix: Qt.matrix4x4(1 - .04*t, 0, 0, 0,
                                                     horizon*depth, 1, 0, 0,
                                                     0, 0, 1, 0,
                                                     depth, 0, 0, 1)
                            }
                            Repeater {
                                id: panes
                                model: Math.min(3,card.row?.windows.length ?? 0)
                                ClippingRectangle {
                                    id: pane
                                    required property int index
                                    readonly property var win: card.row?.windows[index]
                                    readonly property real ratio: Model.cardRatio(frame?.ratio, win?.size)
                                    width: Math.min(118, 86 * ratio)
                                    height: width / ratio
                                    x: index*5
                                    y: (92-height)/2 - index*4
                                    z: -index
                                    radius: 6
                                    color: "#29292c"
                                    layer.enabled: rail.expanded
                                    layer.effect: MultiEffect { shadowEnabled: true; shadowBlur: .45; shadowVerticalOffset: 3; shadowOpacity: .48 }
                                    // Parked Studio surfaces can report a valid but empty XWayland frame.
                                    readonly property bool studioTile: !!Model.origin(win || {}) && Dock.DockIcons.isStudio(win?.class)
                                    readonly property bool missing: fallback.visible && !fallback.captured
                                    readonly property int slot: rail.addresses.indexOf(win?.address)
                                    readonly property var frame: slot >= 0 && previews.count > slot ? previews.itemAt(slot) : null
                                    ShaderEffectSource {
                                        anchors.fill: parent
                                        sourceItem: !pane.studioTile && pane.frame?.address === pane.win?.address && pane.frame?.captured ? pane.frame : null
                                        textureSize: Qt.size(Math.ceil(width*2),Math.ceil(height*2))
                                        visible: !!sourceItem
                                        smooth: true
                                    }
                                    Image {
                                        anchors.centerIn: parent
                                        visible: pane.studioTile
                                        width: Math.min(parent.width, parent.height) * .78
                                        height: width
                                        source: visible ? Dock.DockIcons.forWindow(pane.win?.class) : ""
                                        mipmap: true
                                        fillMode: Image.PreserveAspectFit
                                    }
                                    WindowPreview {
                                        anchors.fill: parent
                                        id: fallback
                                        visible: card.inView && !pane.studioTile && (!pane.frame?.captured || pane.frame?.address !== pane.win?.address)
                                        address: visible ? pane.win?.address ?? "" : ""
                                        appId: pane.win?.class ?? ""
                                    }
                                }
                            }
                        }
                        Image {
                            readonly property var face: panes.count ? panes.itemAt(0) : null
                            visible: !face?.studioTile
                            x: tile.x - 9
                            y: card.height / 2 + ((face?.y ?? 0) + (face?.height ?? 86) - 46) * card.zoom - 21
                            width: 28; height: 28
                            source: Dock.DockIcons.forWindow(card.client?.class || "") || IconResolver.generic()
                            mipmap: true; fillMode: Image.PreserveAspectFit
                        }
                        Text {
                            readonly property var face: panes.count ? panes.itemAt(0) : null
                            visible: card.zoom < 0.75 || !!face?.missing
                            x: card.zoom < 0.75 ? 84 : 42
                            width: card.width - x - 6
                            y: card.zoom < 0.75 ? (card.height - height) / 2 : card.height - height - 6
                            text: card.client?.title || card.client?.class || ""
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            color: "white"
                            style: Text.Outline
                            styleColor: "#cc101014"
                            elide: Text.ElideMiddle
                            textFormat: Text.PlainText
                        }
                        HoverHandler { id: pointer; cursorShape: Qt.PointingHandCursor }
                        TapHandler {
                            onTapped: manager.state.activate(rail.space,card.row,false)
                        }
                        DragHandler {
                            id: drag
                            target: null
                            yAxis.enabled: false
                            onGrabChanged: (transition,point) => { if (transition === PointerDevice.GrabExclusive) persistentTranslation = Qt.vector2d(0,0) }
                            onActiveChanged: if (!active && !card.row?.active && persistentTranslation.x > 55) manager.state.activate(rail.space,card.row,true)
                        }
                    }
                }
                Text {
                    visible: rail.expanded && list.contentHeight > list.height
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 0
                    text: (Math.floor((list.contentY - list.originY) / rail.rowHeight) + 1)
                          + "–" + Math.min(list.count, Math.ceil((list.contentY - list.originY + list.height) / rail.rowHeight))
                          + " / " + list.count
                    color: "white"
                    style: Text.Outline
                    styleColor: "#cc101014"
                    font.pixelSize: 11
                }
            }
        }
    }
}
