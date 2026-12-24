import qs.startup as Startup
import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services
import qs.components.glass

Scope {
    id: root
    property bool enabled: true
    readonly property var cfg: ShellConfig.options.edges
    readonly property bool topOnly: cfg.topCornersOnly !== false
    readonly property real radius: Math.max(0, Number(cfg.cornerRadius) || 0)
    readonly property bool watching: enabled && cfg.roundedCorners && cfg.hideCornersFullscreen
    property bool subscribed: false

    function syncInventory() {
        if (subscribed === watching) return
        subscribed = watching
        GlassTracker.inventoryUsers += watching ? 1 : -1
        if (watching) {
            GlassTracker.refreshWindows()
            GlassTracker.refreshMonitorSnapshot()
        }
    }
    onWatchingChanged: syncInventory()
    Component.onCompleted: syncInventory()
    Component.onDestruction: if (subscribed) GlassTracker.inventoryUsers--

    function fullscreen(screen) {
        const monitor = Hyprland.monitorFor(screen)
        if (!monitor) return false
        const ws = monitor.activeWorkspace?.id
        return GlassTracker.clientsSnapshot.some(w =>
            (w.monitor === monitor.id || w.monitor?.id === monitor.id)
            && w.workspace?.id === ws && !w.hidden && w.mapped !== false && w.fullscreen >= 2
        )
    }

    // Crisp anti-aliased MacBook display bezel corner cutout (exact SVG path per corner — zero rotation drift on fractional HiDPI)
    component Cutout: Shape {
        id: cutout
        property real cornerRadius: 10
        property string corner: "tl" // "tl" | "tr" | "br" | "bl"
        width: cornerRadius
        height: cornerRadius
        antialiasing: true
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            fillColor: "black"
            strokeWidth: 0
            strokeColor: "transparent"
            PathSvg {
                path: {
                    const r = cutout.cornerRadius
                    if (r <= 0) return ""
                    if (cutout.corner === "tr")
                        return "M" + r + ",0 L0,0 A" + r + "," + r + " 0 0 1 " + r + "," + r + " Z"
                    if (cutout.corner === "br")
                        return "M" + r + "," + r + " L" + r + ",0 A" + r + "," + r + " 0 0 1 0," + r + " Z"
                    if (cutout.corner === "bl")
                        return "M0," + r + " L" + r + "," + r + " A" + r + "," + r + " 0 0 1 0,0 Z"
                    return "M0,0 L" + r + ",0 A" + r + "," + r + " 0 0 0 0," + r + " Z"
                }
            }
        }
    }

    Variants {
        model: root.enabled && root.cfg.roundedCorners && root.radius > 0 ? Quickshell.screens : []
        PanelWindow {
            Binding on visible { when: Startup.Gate.pending; value: false }

            id: window
            required property var modelData
            screen: modelData
            // When topOnly (MacBook style), only allocate a tiny top strip instead of a full-screen framebuffer
            anchors {
                top: true
                left: true
                right: true
                bottom: !root.topOnly
            }
            implicitHeight: Math.max(2, Math.ceil(root.radius))
            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: -1
            WlrLayershell.namespace: "quickintosh-screen-corners"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            color: "transparent"
            mask: Region {}
            visible: root.enabled && root.radius > 0 && !(root.cfg.hideCornersFullscreen && root.fullscreen(modelData))

            Cutout {
                corner: "tl"
                cornerRadius: root.radius
                anchors { top: parent.top; left: parent.left }
            }
            Cutout {
                corner: "tr"
                cornerRadius: root.radius
                anchors { top: parent.top; right: parent.right }
            }
            Cutout {
                corner: "br"
                cornerRadius: root.radius
                visible: !root.topOnly
                anchors { bottom: parent.bottom; right: parent.right }
            }
            Cutout {
                corner: "bl"
                cornerRadius: root.radius
                visible: !root.topOnly
                anchors { bottom: parent.bottom; left: parent.left }
            }
        }
    }
}
