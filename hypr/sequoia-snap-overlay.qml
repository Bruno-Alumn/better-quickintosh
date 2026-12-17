import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// macOS Sequoia-style translucent glass snap-zone preview overlay.
// 100% click-through (mask: Region { item: null }), 0% CPU when hidden.
Scope {
    id: root

    property bool active: false
    property real targetX: 10
    property real targetY: 46
    property real targetW: 945
    property real targetH: 1024
    property bool hasShownOnce: false

    FileView {
        id: stateFile
        path: "/tmp/sequoia-snap-preview.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text())
                if (data && data.visible) {
                    const wasActive = root.active
                    root.targetX = Number(data.x) || 10
                    root.targetY = Number(data.y) || 46
                    root.targetW = Math.max(80, Number(data.w) || 945)
                    root.targetH = Math.max(80, Number(data.h) || 1024)
                    if (!wasActive) {
                        // Snap geometry immediately before popping in so it doesn't slide from old zone
                        root.hasShownOnce = false
                    }
                    root.active = true
                    if (!wasActive) {
                        enableMorphTimer.restart()
                    }
                } else {
                    root.active = false
                }
            } catch (e) {
                root.active = false
            }
        }
    }

    Timer {
        id: enableMorphTimer
        interval: 20
        onTriggered: root.hasShownOnce = true
    }

    // Native Wayland battery-only idle manager (MacBook power behavior, respects media/video inhibitors).
    // On AC power, battery-idle-action.sh exits immediately without dimming, locking, or sleeping.
    Process { id: idleDimProc }
    Process { id: idleLockProc }
    Process { id: idleSleepProc }

    IdleMonitor {
        timeout: 180
        respectInhibitors: true
        onIsIdleChanged: {
            idleDimProc.command = ["/home/hotpe/.config/quickintosh/hypr/battery-idle-action.sh", isIdle ? "dim" : "undim"]
            idleDimProc.running = true
        }
    }

    IdleMonitor {
        timeout: 300
        respectInhibitors: true
        onIsIdleChanged: {
            idleLockProc.command = ["/home/hotpe/.config/quickintosh/hypr/battery-idle-action.sh", isIdle ? "lock" : "wake"]
            idleLockProc.running = true
        }
    }

    IdleMonitor {
        timeout: 900
        respectInhibitors: true
        onIsIdleChanged: {
            if (isIdle) {
                idleSleepProc.command = ["/home/hotpe/.config/quickintosh/hypr/battery-idle-action.sh", "sleep"]
                idleSleepProc.running = true
            }
        }
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: win
            required property var modelData
            screen: modelData

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "quickintosh-sequoia-snap"
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            mask: Region { item: null }
            visible: root.active || glassBox.opacity > 0.005

            // Soft outer halo + crisp macOS Sequoia frosted glass outline
            Rectangle {
                id: glassBox
                x: root.targetX - (win.screen ? win.screen.x : 0)
                y: root.targetY - (win.screen ? win.screen.y : 0)
                width: root.targetW
                height: root.targetH
                radius: 14

                color: Qt.rgba(0.86, 0.94, 0.90, 0.13)
                border.width: 2
                border.color: Qt.rgba(1.0, 1.0, 1.0, 0.62)

                opacity: root.active ? 1.0 : 0.0
                scale: root.active ? 1.0 : 0.96

                Behavior on opacity {
                    NumberAnimation {
                        duration: root.active ? 170 : 110
                        easing.type: Easing.OutCubic
                    }
                }
                Behavior on scale {
                    NumberAnimation {
                        duration: root.active ? 190 : 120
                        easing.type: Easing.OutCubic
                    }
                }
                Behavior on x {
                    enabled: root.hasShownOnce
                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                }
                Behavior on y {
                    enabled: root.hasShownOnce
                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                }
                Behavior on width {
                    enabled: root.hasShownOnce
                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                }
                Behavior on height {
                    enabled: root.hasShownOnce
                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                }

                // Subtle inner specular ring for Apple glass depth
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: Math.max(0, parent.radius - 2)
                    color: "transparent"
                    border.width: 1
                    border.color: Qt.rgba(1.0, 1.0, 1.0, 0.22)
                }
            }
        }
    }
}
