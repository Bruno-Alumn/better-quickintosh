import qs as PadUI
import qs.services as PadServices
import Quickshell
import Quickshell.Hyprland
import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import qs.ui.topbar.menubar.globalmenu
import qs.ui.topbar.menubar.globalmenu.data
import qs.components
import qs.services
import "AppMenu.js" as AppMenu

RowLayout {
    id: root

PadUI.ControllerScope {
        area: "menus"
        scope: root
        priority: 12
        active: root.visible && PadServices.Controllers.desktopArea==="menus"
        onDismissed: { PadServices.Controllers.desktopArea="" }
        wrap:true
    }
    objectName:"global-menubar"
    spacing: MenuBarMetrics.controlGap
    visible: GlobalMenuService.hasWindow
    property int openIndex: -1
    readonly property var hostScreen: QsWindow.window ? QsWindow.window.screen : null
    // Apps that export no menu get one by category from GlobalMenuService. A window
    // always has a Window menu too; the desktop and our own windows bring theirs.
    readonly property var menus: GlobalMenuService.desktopMode || !GlobalMenuService.appId
        ? GlobalMenuService.menus : AppMenu.withWindowMenu(ownMenus, I18n.tr, I18n.lang)
    readonly property var ownMenus: GlobalMenuService.category === "fallback" && !NativeAppMenus.menus.length
        ? AppMenu.withEditBasics(GlobalMenuService.menus, I18n.tr) : GlobalMenuService.menus
    function closeMenus(){root.openIndex=-1}
    onOpenIndexChanged:if(openIndex===-1)MenuCoordinator.release(root)
    Component.onDestruction:MenuCoordinator.release(root)

    Connections {
        target: WorkspaceWatcher

        function onChanged() {
            root.openIndex = -1
        }
    }
    property int overflowStart: 999
    property int reservedLeft: 140
    property int reservedRight: 260
    property real availableWidth:Math.max(0,Window.width-root.reservedLeft-root.reservedRight)
    onAvailableWidthChanged:root.recomputeOverflow()

    function recomputeOverflow() {
        var avail = root.availableWidth
        var used = 0
        var cut = repeaterMain.count
        for (var i = 0; i < repeaterMain.count; i++) {
            var it = repeaterMain.itemAt(i)
            if (!it) continue
            used += it.implicitWidth + root.spacing
            if (used > avail) {
                cut = i
                break
            }
        }
        if(cut<repeaterMain.count){
            used=0
            const budget=Math.max(0,avail-overflowBtn.implicitWidth-root.spacing)
            cut=repeaterMain.count
            for(let i=0;i<repeaterMain.count;i++){
                const item=repeaterMain.itemAt(i)
                if(!item)continue
                used+=item.implicitWidth+root.spacing
                if(used>budget){cut=i;break}
            }
        }
        root.overflowStart = cut
    }

    function openMenu(index, x, items) {
        if(GlobalMenuService.category==='settings')SettingsMenus.refresh()
        const menu = root.menus[index]
        if (menu && menu.nativeAction !== undefined)
            NativeAppMenus.open(menu.nativeOwner, menu.nativeAction)
        MenuCoordinator.claim(root)
        popup.subIndex = -1
        popup.resetSelection()
        root.openIndex = index
        popup.xPos = x
        popup.yPos = MenuBarMetrics.panelTop
        popup.items = items
    }

    function openOverflow(x) {
        MenuCoordinator.claim(root)
        root.openIndex = -2
        overflowPopup.xPos = x
        overflowPopup.yPos = MenuBarMetrics.panelTop
        overflowPopup.items = root.hiddenMenus()
    }

    function hiddenMenus() {
        var hidden = []
        for (var i = root.overflowStart; i < root.menus.length; i++) {
            hidden.push(Object.assign({}, root.menus[i], { submenu: root.menus[i].items }))
        }
        return hidden
    }

    // Left/Right arrow in an open menu, wrapping around like macOS, where the Apple menu is one of them.
    function stepMenu(direction) {
        if (root.openIndex === -1) return
        var shown = Math.min(root.overflowStart, repeaterMain.count)
        var total = shown + (overflowBtn.visible ? 1 : 0)
        var next = (root.openIndex === -2 ? shown : root.openIndex) + direction
        if (next < 0 || next >= total) {
            Panels.appleMenuOpened = true
            return
        }
        root.openTitle(next, shown)
    }
    function openTitle(next, shown) {
        if (next === shown) {
            overflowPopup.resetSelection()
            root.openOverflow(overflowBtn.mapToItem(null, 0, 0).x)
            return
        }
        var title = repeaterMain.itemAt(next)
        if (title) root.openMenu(next, title.mapToItem(null, 0, 0).x, title.modelData.items)
    }

    onWidthChanged: root.recomputeOverflow()
    Connections {
        target: root
        function onMenusChanged() {
            root.recomputeOverflow()
            if (root.openIndex >= 0) {
                const menu = root.menus[root.openIndex]
                if (menu) popup.items = menu.items
                else root.openIndex = -1
            } else if (root.openIndex === -2) {
                const hidden = root.hiddenMenus()
                if (hidden.length > 0) overflowPopup.items = hidden
                else root.openIndex = -1
            }
        }
    }
    Connections {
        target: GlobalMenuService
        function onAppIdChanged() {
            root.openIndex = -1
        }
    }
    Connections {
        target: MenuCoordinator
        function onEntered(direction) {
            const shown = Math.min(root.overflowStart, repeaterMain.count)
            if (!root.visible || !shown || root.hostScreen?.name !== Hyprland.focusedMonitor?.name) return
            root.openTitle(direction > 0 ? 0 : shown - (overflowBtn.visible ? 0 : 1), shown)
        }
    }
    Component.onCompleted: root.recomputeOverflow()

    Repeater {
        id: repeaterMain
        onCountChanged:Qt.callLater(root.recomputeOverflow)
        model: root.menus

        delegate: Text {
            id: menuLabel

function padActivate() {root.openMenu(index,mapToItem(null,0,height).x,modelData.items)}
            objectName:"global-menu-title"
            onImplicitWidthChanged:Qt.callLater(root.recomputeOverflow)
            required property var modelData
            required property int index
            visible: index < root.overflowStart
            text: modelData.label
            leftPadding:MenuBarMetrics.controlPadding;rightPadding:MenuBarMetrics.controlPadding
            topPadding:0;bottomPadding:0
            Layout.preferredHeight:MenuBarMetrics.barHeight
            verticalAlignment:Text.AlignVCenter
            BarMenuHighlight{width:parent.width;active:root.openIndex===menuLabel.index}
            color: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null,"left")
            font.family: "SF Pro Text"
            font.pixelSize: 13
            renderType: Text.NativeRendering
            Layout.alignment: Qt.AlignVCenter

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: {
                    if (root.openIndex !== -1 && root.openIndex !== menuLabel.index) {
                        var p = menuLabel.mapToItem(null, 0, menuLabel.height)
                        root.openMenu(menuLabel.index, p.x, menuLabel.modelData.items)
                    }
                }
                onClicked: {
                    if (root.openIndex === menuLabel.index) {
                        root.openIndex = -1
                    } else {
                        var p = menuLabel.mapToItem(null, 0, menuLabel.height)
                        root.openMenu(menuLabel.index, p.x, menuLabel.modelData.items)
                    }
                }
            }
        }
    }

    Text {
        id: overflowBtn

function padActivate() {root.openOverflow(mapToItem(null,0,height).x)}
        objectName:"global-menu-overflow"
        visible: root.overflowStart < root.menus.length
        text: I18n.tr("··")
        leftPadding:MenuBarMetrics.controlPadding;rightPadding:MenuBarMetrics.controlPadding
        topPadding:0;bottomPadding:0
        Layout.preferredHeight:MenuBarMetrics.barHeight
        verticalAlignment:Text.AlignVCenter
        BarMenuHighlight{width:parent.width;active:root.openIndex===-2}
        color: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null,"left")
        font.family: "SF Pro Text"
        font.pixelSize: 13
        renderType: Text.NativeRendering
        Layout.alignment: Qt.AlignVCenter

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: {
                if (root.openIndex !== -1) {
                    var p = overflowBtn.mapToItem(null, 0, overflowBtn.height)
                    root.openOverflow(p.x)
                }
            }
            onClicked: {
                if (root.openIndex === -2) {
                    root.openIndex = -1
                } else {
                    var p = overflowBtn.mapToItem(null, 0, overflowBtn.height)
                    root.openOverflow(p.x)
                }
            }
        }
    }

    // Opening one of these two asks the other to close (StatusMenuState), while
    // openIndex already names the new one. Only the menu that is open may clear it,
    // or the new menu stays up with openIndex at -1 and nothing can close it.
    PopupMenu {
        id: popup
        hostScreen: root.hostScreen
        opened: root.openIndex >= 0
        onStepRequested: direction => root.stepMenu(direction)
        onCloseRequested: if (root.openIndex >= 0) root.openIndex = -1
    }

    PopupMenu {
        id: overflowPopup
        hostScreen: root.hostScreen
        opened: root.openIndex === -2
        onStepRequested: direction => root.stepMenu(direction)
        onCloseRequested: if (root.openIndex === -2) root.openIndex = -1
    }
}
