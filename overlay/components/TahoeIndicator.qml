import QtQuick
import qs.services

Rectangle {
    id: track
    required property var owner
    property color accent: Theme.accent
    readonly property bool motion: ShellMotion.motionScale > 0
    readonly property bool dragging: owner.down && owner.position > 0 && owner.position < 1
    readonly property bool expanded: motion && owner.down && (held || dragging)
    property bool held: false
    property bool focused: owner.visualFocus
    implicitWidth: 46
    implicitHeight: 21
    y: (owner.height - height) / 2
    radius: height / 2
    antialiasing: true
    color: owner.visualPosition >= 0.5 ? accent : Theme.isLight ? "#c7c7ca" : "#4b4b50"
    opacity: owner.enabled ? 1 : 0.45
    border.width: focused ? 2 : 0
    border.color: Theme.textPrimary
    Behavior on color { ColorAnimation { duration: ShellMotion.duration(135) } }

    // Ordinary clicks move in one continuous stroke. Only a hold or drag
    // exposes the translucent grip. The Switch owns every input event.
    Timer {
        interval: 120
        running: track.owner.down && track.motion
        onTriggered: track.held = true
    }
    Connections {
        target: track.owner
        function onDownChanged() { if (!track.owner.down) track.held = false }
    }
    property real progress: owner.visualPosition
    Behavior on progress {
        enabled: track.motion && !track.owner.down
        NumberAnimation { duration: ShellMotion.duration(250); easing.type: Easing.OutBack; easing.overshoot: 1.22 }
    }
    property real expansion: expanded ? 1 : 0
    Behavior on expansion {
        enabled: track.motion
        NumberAnimation { duration: ShellMotion.duration(115); easing.type: Easing.OutCubic }
    }
    Rectangle {
        objectName: "tahoe-switch-thumb"
        readonly property real inset: 1.5 - 2.5 * track.expansion
        readonly property real phase: Math.max(0, Math.min(1, track.progress))
        readonly property real stretch: track.motion && !track.owner.down ? 4 * phase * (1 - phase) : 0
        width: Math.min(track.width * 0.75, track.height * (1.32 + .30 * track.expansion + .22 * stretch))
        height: track.height - 2 * inset
        radius: height / 2
        anchors.verticalCenter: parent.verticalCenter
        x: inset + (track.width - width - 2 * inset) * track.progress
        color: Qt.rgba(1, 1, 1, 1 - .61 * track.expansion)
        border.width: .5 + .8 * track.expansion
        border.color: track.expanded ? "#eeffffff" : "#24000000"
    }
}
