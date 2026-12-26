import qs.services
import qs.components
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell.Hyprland
import qs.ui.topbar.menubar.activewindows
import qs.ui.topbar.menubar.globalmenu

RowLayout {
    id: menuBarRoot
    spacing: MenuBarMetrics.controlGap
    implicitHeight:MenuBarMetrics.barHeight
    signal appleClicked()
    property bool appleActive: false
    property real availableWidth:800

    // Left and Right in an open menu: the Apple menu, the app's own, its others, and around, as in macOS.
    function fromApple(direction){
        if(direction>0 ? !activeAppLabel.enter():!titles.enter(-1)){
            if(direction>0)titles.enter(1);else activeAppLabel.enter()
        }
    }
    function toApple(direction){if(appleSlot.visible)Panels.appleMenuOpened=true;else fromApple(direction)}
    Connections{
        target:MenuCoordinator
        function onEntered(direction){if(titles.hostScreen?.name===Hyprland.focusedMonitor?.name)menuBarRoot.fromApple(direction)}
    }

    Item {
        id:appleSlot
        objectName:"menubar-apple-slot"
        Layout.preferredHeight:MenuBarMetrics.barHeight;Layout.preferredWidth:logo.implicitWidth+14
        Layout.alignment:Qt.AlignVCenter;visible:ShellConfig.options.topbar.logoVisible
        BarMenuHighlight{active:menuBarRoot.appleActive || appleMouse.containsMouse}
        BarLogo {id:logo;objectName:"menubar-apple-logo";anchors.centerIn:parent}
        MouseArea {id:appleMouse;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onClicked:menuBarRoot.appleClicked()}
    }

    ActiveWindow {
        id:activeAppLabel
        onLeaving:direction=>{if(direction<0 || !titles.enter(1))menuBarRoot.toApple(direction)}
        Layout.alignment: Qt.AlignVCenter
        Layout.maximumWidth: Math.max(60, menuBarRoot.availableWidth * 0.5)
        elide: Text.ElideRight
    }

    GlobalMenuBar {
        id:titles
        onLeaving:direction=>{if(direction>0 || !activeAppLabel.enter())menuBarRoot.toApple(direction)}
        availableWidth:Math.max(0,menuBarRoot.availableWidth-(appleSlot.visible ? appleSlot.Layout.preferredWidth:0)-Math.min(activeAppLabel.implicitWidth,activeAppLabel.Layout.maximumWidth)-2*MenuBarMetrics.controlGap)
        Layout.maximumWidth:availableWidth
        Layout.alignment: Qt.AlignVCenter
    }
}
