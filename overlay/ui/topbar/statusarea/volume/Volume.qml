import qs.components
import qs.services
import Quickshell
import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire

RowLayout {
    id: root
    spacing: 0

    signal toggleVolume(int xPos)
    VolumeWheel { sink: root.sink; margin: 4 }

    readonly property var sink: Pipewire.defaultAudioSink

    PwObjectTracker {
        objects: [sink]
    }
    readonly property real volume: {
        const v = sink && sink.audio ? Number(sink.audio.volume) : 0
        return isFinite(v) ? Math.max(0, Math.min(1, v)) : 0
    }
    readonly property bool muted: {
        return !!(sink && sink.audio && sink.audio.muted)
    }

    Item {
        id: _volBtn
        width: 16
        height: 16
        Layout.alignment: Qt.AlignVCenter

        SoundLevelIcon {
            objectName: "menubar-sound-png"
            anchors.fill: parent
            size: 16
            pixelAligned: true
            muted: root.muted || root.volume === 0
            level: root.volume < 0.33 ? "low" : root.volume < 0.66 ? "medium" : "high"
            tintColor: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null, "right")
        }

        MouseArea {
            anchors.fill: parent
            anchors.margins: -4
            cursorShape: Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: root.toggleVolume(_volBtn.mapToItem(null, _volBtn.width / 2, 0).x)
        }
    }
}
