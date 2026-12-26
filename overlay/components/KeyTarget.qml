import QtQuick

// Keyboard and screen reader access to a control that is otherwise only a click area.
Item {
    id: key

    property string name: ""
    property string details: ""
    property bool toggles: false
    property bool on: false
    property real radius: 0
    property color ring: "#0a84ff"
    signal activated()
    signal menuRequested()

    anchors.fill: parent
    activeFocusOnTab: true
    onVisibleChanged: if (!visible) focus = false // or the keys would still press it
    Accessible.role: key.toggles ? Accessible.CheckBox : Accessible.Button
    Accessible.name: key.name
    Accessible.description: key.details
    Accessible.focusable: true
    Accessible.checkable: key.toggles
    Accessible.checked: key.toggles && key.on
    Accessible.onPressAction: key.activated()
    Accessible.onToggleAction: key.activated()

    Keys.onPressed: event => {
        const press = event.key === Qt.Key_Space || event.key === Qt.Key_Return || event.key === Qt.Key_Enter
        const menu = event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))
        if (!press && !menu) return
        event.accepted = true
        if (event.isAutoRepeat) return
        if (press) key.activated()
        else key.menuRequested()
    }

    Rectangle {
        anchors.fill: parent
        visible: key.activeFocus
        radius: Math.min(width / 2, height / 2, key.radius)
        color: "transparent"
        border.width: 2
        border.color: key.ring
    }
}
