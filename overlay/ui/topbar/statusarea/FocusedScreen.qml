import QtQuick
import Quickshell
import Quickshell.Hyprland

// The screen a panel belongs on: the focused one, but fixed while `held`. Binding a
// window straight to Hyprland.focusedMonitor makes an open panel jump to the other
// monitor as soon as the pointer crosses over. A held screen that is unplugged is
// replaced at once.
QtObject {
    id: root
    property bool held: false
    property var screen: null

    readonly property string focusedName: Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    readonly property var screens: Quickshell.screens

    function pick() {
        return root.screens.find(s => s.name === root.focusedName) || root.screens[0] || null
    }
    function update() {
        if (root.held && root.screen && root.screens.some(s => s === root.screen)) return
        const next = root.pick()
        if (next !== root.screen) root.screen = next
    }

    onHeldChanged: update()
    onFocusedNameChanged: update()
    onScreensChanged: update()
    Component.onCompleted: update()
}
