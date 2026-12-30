import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Widgets
import Quickshell.Io
import qs.tahoedock
import qs.services
import qs.components.glass

ClippingRectangle {
    id: desk
    objectName: "stage-preview"
    required property string output
    readonly property var prefs: SettingsPreferences.stageManager
    readonly property string picture: {
        const path = WallpaperSettings.pictureFor(output)
        const frame = WallpaperSettings.frames[output]
        if (frame && (WallpaperSettings.videoFor(output) || WallpaperSettings.isVideo(path))) return frame
        return path && !WallpaperSettings.isVideo(path) ? path : GlassWallpaper.stillPath
    }
    readonly property real unit: Math.min(width / 232, height / 130)
    readonly property string assets: "file://" + Quickshell.shellDir + "/assets/"
    // Settings runs separately from the Dock. Observe its saved order while this preview is open.
    property var pins: ShellConfig.pinnedApps
    FileView {
        path: Quickshell.env("HOME") + "/.config/quickintosh/dock/dock-state.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const saved = JSON.parse(text()).pinnedApps
                if (Array.isArray(saved)) desk.pins = saved
            } catch (error) {
                // Keep the previous icons if a write is still in progress.
            }
        }
    }
    readonly property var pinnedIcons: pins.filter(app => app && !DockIcons.hiddenApp(app.cmd)
        && !DockIcons.hiddenApp(app.name)).slice(0, 6).map(app => DockIcons.pinnedPng(app))
    radius: 9
    color: Theme.panel
    component Fade: NumberAnimation { duration: ShellMotion.duration(200); easing.type: Easing.OutCubic }
    component Art: Image {
        fillMode: Image.PreserveAspectFit
        sourceSize: Qt.size(48, 48)
        width: 12 * desk.unit
        height: width
        mipmap: true
    }
    Image {
        objectName: "stage-wallpaper"
        anchors.fill: parent
        source: desk.picture && !WallpaperSettings.isVideo(desk.picture)
            ? (desk.picture.startsWith("/") ? "file://" : "") + desk.picture : ""
        sourceSize: Qt.size(512, 320)
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: false
    }
    Column {
        x: (desk.prefs.recents ? 7 : -36) * desk.unit
        anchors.verticalCenter: parent.verticalCenter
        spacing: 4 * desk.unit
        opacity: desk.prefs.recents ? 1 : 0
        Behavior on opacity { Fade {} }
        Behavior on x { Fade {} }
        Repeater {
            model: 4
            Item {
                id: recent
                required property int index
                width: 32 * desk.unit
                height: 21 * desk.unit
                // Project each window toward the same horizon as the live Stage Manager rail.
                Rectangle {
                    anchors.fill: parent
                    radius: 3 * desk.unit
                    color: Theme.isLight ? "#f9f9fc" : "#363740"
                    border.color: "#70ffffff"
                    layer.enabled: true
                    layer.smooth: true
                    layer.textureSize: Qt.size(96, 63)
                    transform: Matrix4x4 {
                        readonly property real depth: .30 / Math.max(1, recent.width)
                        readonly property real horizon: recent.height * .5 + (1.5 - recent.index) * recent.height * .8
                        matrix: Qt.matrix4x4(.96, 0, 0, 0,
                                            horizon * depth, 1, 0, 0,
                                            0, 0, 1, 0,
                                            depth, 0, 0, 1)
                    }
                    Rectangle {
                        anchors { left: parent.left; right: parent.right; top: parent.top }
                        height: 4 * desk.unit
                        topLeftRadius: parent.radius
                        topRightRadius: parent.radius
                        color: Theme.isLight ? "#e7e7e9" : "#545459"
                    }
                }
                Art {
                    x: 17 * desk.unit
                    y: 11 * desk.unit
                    source: desk.pinnedIcons[recent.index] || ""
                }
            }
        }
    }
    Repeater {
        model: 2
        Rectangle {
            required property int index
            width: 129 * desk.unit
            height: 80 * desk.unit
            radius: 6 * desk.unit
            x: (desk.width - width) / 2 + ((desk.prefs.recents ? 11 : 0) + (desk.prefs.together ? (index ? 8 : -8) : 0)) * desk.unit
            y: (desk.height - height) / 2 + (desk.prefs.together ? (index ? -3 : -14) : -9) * desk.unit
            opacity: index || desk.prefs.together ? 1 : 0
            Behavior on opacity { Fade {} }
            Behavior on x { Fade {} }
            Behavior on y { Fade {} }
            color: Theme.isLight ? '#f2f2f4':'#28282a'
            border.color: Theme.panelRim
            layer.enabled: RenderingState.shadows
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: "#65000000"
                shadowBlur: .35
                shadowVerticalOffset: 3
            }
            Rectangle {
                anchors { top: parent.top; left: parent.left; right: parent.right }
                height: 12 * desk.unit
                topLeftRadius: parent.radius
                topRightRadius: parent.radius
                color: Theme.isLight ? "#e7e7e9" : "#3a3a3c"
                Row {
                    anchors.left: parent.left
                    anchors.leftMargin: 4 * desk.unit
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2 * desk.unit
                    Repeater {
                        model: ["close", "minimize", "maximize"]
                        Art {
                            required property string modelData
                            width: 5 * desk.unit
                            source: desk.assets + "window-controls/titlebutton-" + modelData + "-dark@2.png"
                        }
                    }
                }
            }
        }
    }
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 3 * desk.unit
        visible: dock.width > 0
        width: dock.width + 9 * desk.unit
        height: 20 * desk.unit
        radius: 6 * desk.unit
        color: Theme.isLight ? "#aaffffff" : "#99313136"
        border.color: "#55ffffff"
        Row {
            id: dock
            anchors.centerIn: parent
            spacing: 3 * desk.unit
            Repeater {
                model: desk.pinnedIcons
                Art {
                    required property string modelData
                    required property int index
                    objectName: "stage-pin-" + index
                    width: 14 * desk.unit
                    source: modelData
                    visible: status === Image.Ready
                }
            }
        }
    }
}
