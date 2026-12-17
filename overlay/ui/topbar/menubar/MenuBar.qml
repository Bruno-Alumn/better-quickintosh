import qs.services
import qs.components
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import qs.ui.topbar.menubar.activewindows
import qs.ui.topbar.menubar.globalmenu

RowLayout {
    id: menuBarRoot
    spacing: MenuBarMetrics.controlGap
    implicitHeight:MenuBarMetrics.barHeight
    signal appleClicked()
    property bool appleActive: false
    property real availableWidth:800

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
        Layout.alignment: Qt.AlignVCenter
    }

    GlobalMenuBar {
        availableWidth:Math.max(0,menuBarRoot.availableWidth-(appleSlot.visible ? appleSlot.Layout.preferredWidth:0)-activeAppLabel.implicitWidth-2*MenuBarMetrics.controlGap)
        Layout.maximumWidth:availableWidth
        Layout.alignment: Qt.AlignVCenter
    }
}
