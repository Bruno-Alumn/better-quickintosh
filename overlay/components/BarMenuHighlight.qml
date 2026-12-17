import QtQuick
import qs.services

Rectangle {
    property bool active: false
    anchors.centerIn: parent
    width: parent.width
    height: Math.min(24, parent.height)
    radius: height / 2
    color: Theme.isLight ? "#1f000000" : "#1fffffff"
    visible: active
    z: -1
}
