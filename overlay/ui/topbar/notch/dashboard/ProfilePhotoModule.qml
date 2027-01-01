import QtQuick
import QtQuick.Layouts
import qs.components
import qs.services

Item {
    id: root
    Layout.preferredWidth: 100
    Layout.fillHeight: true

    Rectangle {
        id: photoClip
        anchors.centerIn: parent
        width: 88
        height: 88
        radius: width / 2
        antialiasing: true
        color: "#2A2A3A"

        CircularPortrait {
            id: photo
            anchors.fill: parent
            source: ProfileState.avatarUrl
            visible: ProfileState.avatarPath !== ""
        }

        Text {
            anchors.centerIn: parent
            visible: photo.status !== Image.Ready
            text: ProfileState.initial
            color: "#8A8A8A"
            font.pixelSize: 32
            font.bold: true
        }
    }
}
