import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import QtQuick.Effects
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.components.glass
import qs.services
import qs.components

Item {
    id: root

    property var entries: []
    property var subEntries: []
    property real subY: 0
    readonly property int rowHeight: 26
    readonly property int separatorHeight: 9
    signal chosen(string action)

    anchors.fill: parent
    visible: false
    z: 1000

    function heightOf(list) {
        var h = 12
        for (var i = 0; i < list.length; i++) h += list[i].separator ? root.separatorHeight : root.rowHeight
        return h
    }

    readonly property var host: QsWindow.window
    function openAt(px, py, list) {
        const point = root.host ? root.mapToItem(root.host.contentItem, px, py) : Qt.point(px,py)
        const a=root.host?.anchors, m=root.host?.margins
        const ox=a ? (a.left ? m.left : a.right ? overlay.screen.width-root.host.width-m.right : (overlay.screen.width-root.host.width)/2) : 0
        const oy=a ? (a.top ? m.top : a.bottom ? overlay.screen.height-root.host.height-m.bottom : (overlay.screen.height-root.host.height)/2) : 0
        px=point.x+ox;py=point.y+oy
        root.subEntries = []
        root.entries = list
        panel.x = Math.max(8, Math.min(px, overlay.screen.width - panel.width - 8))
        panel.y = Math.max(8, Math.min(py, overlay.screen.height - root.heightOf(list) - 8))
        root.visible = true
    }

    function close() {
        root.visible = false
        root.subEntries = []
    }

    component MenuPanel: Item {
        id: menuPanel

        property var items: []
        signal picked(string action)
        signal rowHovered(var item, real rowY)

        width: 260
        height: root.heightOf(menuPanel.items)
        Rectangle {
            anchors.fill:parent;radius:12
            visible:true
            color:MenuBarMetrics.menuFill
                        RectangularShadow { visible:!MenuBarMetrics.glassEnabled; anchors.fill:parent; z:-1; radius:parent.radius; blur:22; offset.y:6; color:'#59000000' }
            border.width:1;border.color:MenuBarMetrics.menuBorder
        }

        Column {
            x: 6
            y: 6
            width: parent.width - 12

            Repeater {
                model: menuPanel.items

                delegate: Item {
                    id: row

readonly property bool padAvailable:!isDisabled && !isSeparator
                    function padActivate() {
                        if(hasChildren)menuPanel.rowHovered(modelData,y)
                        else menuPanel.picked(modelData.action)
                    }
                    required property var modelData

                    readonly property bool isSeparator: row.modelData.separator === true
                    readonly property bool isDisabled: row.modelData.disabled === true
                    readonly property bool hasChildren: row.modelData.children !== undefined

                    width: parent.width
                    height: row.isSeparator ? root.separatorHeight : root.rowHeight

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 4
                        anchors.rightMargin: 4
                        height: 1
                        color: Qt.rgba(1, 1, 1, 0.12)
                        visible: row.isSeparator
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: 6
                        color: MenuBarMetrics.menuHighlight
                        visible: !row.isSeparator && !row.isDisabled && area.containsMouse
                    }

                    GalleryPngIcon {
                        anchors.right:parent.right
                        anchors.rightMargin:row.hasChildren ? 26:8
                        anchors.verticalCenter:parent.verticalCenter
                        visible:row.modelData.checked === true
                        iconName:"check";size:14
                        foreground:area.containsMouse ? "white":Theme.textPrimary
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.right: parent.right
                        anchors.rightMargin: 26
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !row.isSeparator
                        text: row.modelData.label !== undefined ? row.modelData.label : ""
                        elide: Text.ElideRight
                        color: row.isDisabled ? Theme.textSecondary : area.containsMouse ? "white" : (row.modelData.danger === true && !area.containsMouse ? "#ff6961" : Theme.textPrimary)
                        font.pixelSize: 13
                        font.family: "SF Pro Text"
                        renderType: Text.NativeRendering
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        visible: row.hasChildren
                        text: I18n.tr("›")
                        color: Theme.textPrimary
                        font.pixelSize: 16
                        font.family: "SF Pro Text"
                        renderType: Text.NativeRendering
                    }

                    MouseArea {
                        id: area
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !row.isSeparator
                        onEntered: menuPanel.rowHovered(row.modelData, row.y)
                        onClicked: {
                            if (row.isDisabled || row.hasChildren) return
                            menuPanel.picked(row.modelData.action)
                        }
                    }
                }
            }
        }
    }

    PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

        id:overlay
        BackgroundEffect.blurRegion:Region{
            Region{item:MenuBarMetrics.blurMenus ? panel:null;radius:12}
            Region{item:MenuBarMetrics.blurMenus && subPanel.visible ? subPanel:null;radius:12}
        }
        screen:root.host?.screen || Quickshell.screens[0]
        visible:root.visible
        anchors {left:true;right:true;top:true;bottom:true}
        color:'transparent';exclusionMode:ExclusionMode.Ignore
        WlrLayershell.layer:WlrLayer.Overlay
        WlrLayershell.namespace:'quickintosh:desktop-menu'
        WlrLayershell.keyboardFocus:WlrKeyboardFocus.Exclusive
        
        // Until this window has been shown once, Qt counts its shortcuts to the window around the
        // menu: enabled all the time, it swallowed Escape for Control Center and Notification Center.
        Shortcut{sequence:'Escape';enabled:root.visible;onActivated:root.close()}
    GlassBackdrop{element:"menus";gateEnabled:false}
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onPressed: root.close()
    }

    MenuPanel {
        id: panel

PadUI.ControllerScope {
        area: "widgetMenu"
        scope: panel
        priority: 88
        active: root.visible
        onDismissed: { root.close() }
        wrap:true
    }
        items: root.entries
        onPicked: function(action) {
            root.close()
            root.chosen(action)
        }
        onRowHovered: function(item, rowY) {
            root.subEntries = item.children !== undefined ? item.children : []
            root.subY = panel.y + 6 + rowY
        }
    }

    MenuPanel {
        id: subPanel

PadUI.ControllerScope {
        area: "widgetSubmenu"
        scope: subPanel
        priority: 89
        active: root.visible && subPanel.visible
        onDismissed: { root.subEntries=[] }
        wrap:true
    }
        visible: root.subEntries.length > 0
        items: root.subEntries
        x: panel.x + panel.width + subPanel.width + 8 > overlay.width ? panel.x - subPanel.width + 2 : panel.x + panel.width - 2
        y: Math.max(8, Math.min(root.subY, overlay.height - subPanel.height - 8))
        onPicked: function(action) {
            root.close()
            root.chosen(action)
        }
    }
    }
}
