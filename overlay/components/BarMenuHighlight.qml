import QtQuick
import qs.services

Rectangle {
    id: pill
    property bool active: false
    anchors.centerIn: parent
    width: parent.width
    height: Math.min(24, parent.height)
    radius: height / 2
    color: Theme.isLight ? "#26000000" : "#38ffffff"
    opacity: active ? 1 : 0
    visible: opacity > 0
    z: -1
    Behavior on opacity { NumberAnimation { duration: ShellMotion.duration(115) } }
    transform: Translate {
        readonly property var menu: StatusMenuState.activeMenu
        x: pill.active && menu && menu.origin && menu.progress < 1
           ? (menu.origin.anchor - menu.xPos) * (1 - menu.progress) : 0
    }
}
