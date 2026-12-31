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
import "../../components/MenuKeys.js" as MenuKeys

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
        panel.current = panel.pointed = -1
        root.visible = true
    }

    // The keys go to the submenu once Right went into it or the pointer is there.
    property bool inside: false
    readonly property bool inSub: root.subEntries.length > 0 && (root.inside || subPanel.pointed >= 0)
    onSubEntriesChanged: { subPanel.current = subPanel.pointed = -1; if (!root.subEntries.length) root.inside = false }
    function step(by) {
        root.inside = root.inSub
        if (!root.inside) root.subEntries = []
        const list = root.inside ? subPanel : panel
        list.current = MenuKeys.step(list.items.length, list.current < 0 ? list.pointed : list.current, by,
            i => !list.items[i].separator && !list.items[i].disabled)
    }
    function enter(only) {
        const list = root.inSub ? subPanel : panel
        const at = list.current < 0 ? list.pointed : list.current
        const item = list.items[at]
        if (!item || item.separator || item.disabled || (only && item.children === undefined)) return
        if (item.children === undefined) { list.picked(item.action); return }
        list.current = at
        list.rowHovered(item, list.rowY(at))
        root.inside = true
        root.step(1)
    }

    function close() {
        root.visible = false
        root.subEntries = []
    }

    component MenuPanel: Item {
        id: menuPanel

        property var items: []
        // A checkmark has a column of its own, on the left.
        readonly property bool checks: items.some(item => item.checked !== undefined)
        signal picked(string action)
        // The row the keys chose, and the one under the pointer. Only one of them is lit.
        property int current: -1
        property int pointed: -1
        function rowY(index) {
            let y = 0
            for (let i = 0; i < index; i++) y += items[i].separator ? root.separatorHeight : root.rowHeight
            return y
        }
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
                    required property int index
                    readonly property bool lit: !isSeparator && !isDisabled && (menuPanel.current < 0 ? area.containsMouse : menuPanel.current === index)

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
                        color: Theme.separator
                        visible: row.isSeparator
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: 6
                        color: MenuBarMetrics.menuHighlight
                        visible: row.lit
                    }

                    GalleryPngIcon {
                        anchors.left:parent.left
                        anchors.leftMargin:7
                        anchors.verticalCenter:parent.verticalCenter
                        visible:row.modelData.checked === true
                        iconName:"check";size:14
                        foreground:row.lit ? "white":Theme.textPrimary
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: menuPanel.checks ? 26 : 10
                        anchors.right: parent.right
                        anchors.rightMargin: 26
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !row.isSeparator
                        text: row.modelData.label !== undefined ? row.modelData.label : ""
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: row.isDisabled ? Theme.textSecondary : row.lit ? "white" : (row.modelData.danger === true ? "#ff6961" : Theme.textPrimary)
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
                        onEntered: {
                            menuPanel.pointed = row.index
                            menuPanel.current = -1
                            menuPanel.rowHovered(row.modelData, row.y)
                        }
                        onPositionChanged: menuPanel.current = -1
                        onExited: if (menuPanel.pointed === row.index) menuPanel.pointed = -1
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
        Shortcut{sequence:'Down';enabled:root.visible;onActivated:root.step(1)}
        Shortcut{sequence:'Up';enabled:root.visible;onActivated:root.step(-1)}
        Shortcut{sequences:['Return','Enter','Space'];enabled:root.visible;onActivated:root.enter(false)}
        Shortcut{sequence:'Right';enabled:root.visible;onActivated:root.enter(true)}
        Shortcut{sequence:'Left';enabled:root.visible && root.inSub;onActivated:root.subEntries=[]}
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
            root.inside = false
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
