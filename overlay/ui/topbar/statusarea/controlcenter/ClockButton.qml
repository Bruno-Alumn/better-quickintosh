import QtQuick
import qs.components
import qs.services

Rectangle {
    id: button
    property alias text: label.text
    property bool danger: false
    signal activated()
    width: 90
    height: 32
    radius: 8
    color: danger ? (area.containsMouse ? "#40ff453a" : "#20ff453a") : (area.containsMouse ? Theme.pick(Qt.rgba(0, 0, 0, 0.14), "#28ffffff") : Theme.pick(Qt.rgba(0, 0, 0, 0.08), "#18ffffff"))
    CFText {
        id: label
        anchors.centerIn: parent
        width: Math.min(implicitWidth, parent.width - 16)
        elide: Text.ElideRight
        font.pixelSize: 12
        color: button.danger ? "#ff453a" : Theme.ink(parent, false)
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: padActivate()
        function padActivate() { button.activated() }
    }
    KeyTarget {
        name: button.text
        radius: button.radius
        ring: Theme.accent
        onActivated: button.activated()
    }
}
