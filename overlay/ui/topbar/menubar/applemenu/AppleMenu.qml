import qs as PadUI
import qs.services as PadServices
import QtQuick
import QtQuick.Layouts
import QtQuick.VectorImage
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import qs.components.glass
import qs.services
import "AppleMenuKeys.js" as AppleMenuKeys

Item {
    id: root
    readonly property bool transitioning:menuFade.running

    property bool opened: false
    signal closeRequested()
    signal stepRequested(int direction)
    signal openAbout()
    signal lockRequested()
    signal powerRequested(string action)

    FontMetrics{id:appleLabelMetrics;font.family:"SF Pro Text";font.pixelSize:12}
    readonly property int menuWidth:{
        let width=MenuBarMetrics.actionMenuWidth
        for(const key of ['About This Mac','System Settings…','Apps','Recent Items','Force Quit…','Sleep','Restart…','Shut Down…','Lock Screen','Log Out…'])
            width=Math.max(width,Math.ceil(appleLabelMetrics.advanceWidth(I18n.tr(key))+78))
        return width
    }
    readonly property int rowHeight: MenuBarMetrics.menuRowHeight
    readonly property color hoverColor: MenuBarMetrics.menuHighlight
    readonly property color sepColor:   Theme.separator
    readonly property color textColor:  Theme.textPrimary
    readonly property color hoverTextColor: Theme.onAccent
    readonly property color dimColor:   Theme.textTertiary
    readonly property color shortcutColor: Theme.textSecondary

    implicitWidth:  menuWidth
    implicitHeight: menuCol.implicitHeight + 10

    // One highlight, shared by the pointer and the arrow keys.
    function rows() {
        const list = []
        for (const child of menuCol.children)
            if (child.menuRow === true && !child.dimmed) list.push(child)
        return list
    }
    function highlight(row) {
        for (const candidate of rows()) candidate._hovered = candidate === row
        root.recentIndex = -1
    }
    // The chosen line of Recent Items, by either of the two; -1 outside of it.
    property int recentIndex: -1
    function keyPressed(event) {
        const key = ({ [Qt.Key_Escape]: "escape", [Qt.Key_Up]: "up", [Qt.Key_Down]: "down", [Qt.Key_Left]: "left", [Qt.Key_Right]: "right",
            [Qt.Key_Return]: "enter", [Qt.Key_Enter]: "enter", [Qt.Key_Space]: "enter" })[event.key]
        event.accepted = key !== undefined
        if (!event.accepted || key === "enter" && event.isAutoRepeat) return // one press, one command
        if (!root.opened) return // while it closes, a key would open the menu beside it
        const list = rows()
        const next = AppleMenuKeys.press(key, { row: root.recentIndex >= 0 ? list.indexOf(recentRow) : list.findIndex(row => row._hovered),
            rows: list.length, submenu: list.indexOf(recentRow), item: root.recentIndex, items: recentSub.items.length })
        root.highlight(list[next.row] || null)
        root.recentIndex = next.item
        if (next.action === "activate") list[next.row].activated()
        else if (next.action === "open") root.openRecent(recentSub.items[next.item])
        else if (next.action === "close") root.closeRequested()
        else if (next.action !== "") root.stepRequested(next.action === "next" ? 1 : -1)
    }
    function openRecent(path) {
        Quickshell.execDetached(["xdg-open", path])
        root.closeRequested()
    }

    function openSettingsApp() {
        SettingsLauncher.open("")
    }

    Rectangle {
        anchors.fill: parent
        radius: 10
        color: MenuBarMetrics.menuFill; border.width:1; border.color:MenuBarMetrics.menuBorder
                        RectangularShadow { visible:!MenuBarMetrics.glassEnabled; anchors.fill:parent; z:-1; radius:parent.radius; blur:22; offset.y:6; color:'#59000000' }


    }

    component MenuRow: Item {
        id: _mr
        readonly property bool menuRow: true

readonly property bool padAvailable:!dimmed
        function padActivate() {if(hasSub)root.recentShown=true;else if(!dimmed) activated()}
        property string label: ""
        property string shortcut: ""
        property string icon: ""
        property bool dimmed: false
        property bool hasSub: false
        signal activated()

        height: root.rowHeight
        width: root.menuWidth

        property bool _hovered: false

        Rectangle {
            anchors.fill: parent
            anchors.leftMargin: 5
            anchors.rightMargin: 5
            radius: 6
            color: _mr._hovered && !_mr.dimmed ? root.hoverColor : "transparent"
        }

        Image {
            id: _icon
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 14
            height: 14
            source: _mr.icon === "apps.png" ? LayeredIcons.appsSymbol : _mr.icon !== "" ? Qt.resolvedUrl(Quickshell.shellDir + "/assets/icons/" + _mr.icon) : ""
            visible: _mr.icon !== ""
            fillMode:Image.PreserveAspectFit
            sourceSize: _mr.icon === "apps.png" ? Qt.size(128,128) : Qt.size(32,32)
            smooth: true
            mipmap: _mr.icon === "apps.png"
            layer.smooth: true
            layer.mipmap: _mr.icon === "apps.png"
            layer.textureSize: _mr.icon === "apps.png" ? Qt.size(96,96) : Qt.size(0,0)
            layer.enabled: _mr.icon !== "apps.png" || !LayeredIcons.customApps
            layer.effect: MultiEffect {
                colorization: 1
                colorizationColor: _mr._hovered ? root.hoverTextColor : root.textColor
            }
        }

        Text {
            anchors.left: _mr.icon !== "" ? _icon.right : parent.left
            anchors.leftMargin: _mr.icon !== "" ? 8 : 11
            anchors.verticalCenter: parent.verticalCenter
            text: _mr.label
            color: _mr.dimmed ? root.dimColor : (_mr._hovered ? root.hoverTextColor : root.textColor)
            font.family: "SF Pro Text"
            font.pixelSize: 12
            renderType: Text.NativeRendering
        }

        Text {
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: _mr.shortcut
            color: _mr._hovered ? root.hoverTextColor : root.shortcutColor
            font.family: "SF Pro Text"
            font.pixelSize: 11
            renderType: Text.NativeRendering
            visible: !_mr.hasSub
        }

        VectorImage {
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 10
            height: 10
            source: Qt.resolvedUrl(Quickshell.shellDir + "/assets/icons/chevron-right.svg")
            visible: _mr.hasSub
            preferredRendererType: VectorImage.CurveRenderer
            layer.enabled: true
            layer.effect: MultiEffect {
                colorization: 1
                colorizationColor: _mr._hovered ? root.hoverTextColor : root.textColor
            }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: _mr.dimmed ? Qt.ArrowCursor : Qt.PointingHandCursor
            onEntered: root.highlight(_mr)
            onPositionChanged: if (!_mr._hovered) root.highlight(_mr)
            onExited:  _mr._hovered = false
            onClicked: padActivate()
function padActivate() { if (!_mr.dimmed) _mr.activated() }

        }
    }

    component MenuSep: Item {
        width: root.menuWidth
        height: 7
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            height: 1
            color: root.sepColor
        }
    }

    Column {
        id: menuCol
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: 5
        spacing: 1

        MenuRow {
            label: I18n.tr("About This Mac")
            icon: "branding/about-laptop.png"
            onActivated: {
                root.openAbout()
                root.closeRequested()
            }
        }

        MenuSep {}

        MenuRow {
            label: I18n.tr("System Settings…")
            icon: "dropdown/settings.svg"
            onActivated: {
                root.openSettingsApp()
                root.closeRequested()
            }
        }
        MenuRow {
            label: I18n.tr("Apps")
            icon: "apps.png"
            onActivated: {
                LauncherState.openApplications()
                root.closeRequested()
            }
        }

        MenuSep {}

        MenuRow {
            id: recentRow
            label: I18n.tr("Recent Items")
            icon: "dropdown/clock.svg"
            hasSub: true
        }

        MenuSep {}

        MenuRow {
            label: I18n.tr("Force Quit…")
            icon: "notch/x-circle.svg"
            shortcut: "⌥⌘⎋"
            onActivated: {
                root.closeRequested()
                MenuActions.command([Quickshell.env("HOME") + "/.local/bin/tinycast", "kill"])
            }
        }

        MenuSep {}

        MenuRow {
            label: I18n.tr("Sleep")
            icon: "dropdown/sleep.svg"
            onActivated: {
                root.closeRequested()
                MenuActions.command(["systemctl", "suspend"])
            }
        }
        MenuRow {
            label: I18n.tr("Restart…")
            icon: "dropdown/reload.svg"
            onActivated: {
                root.powerRequested("reboot")
                root.closeRequested()
            }
        }
        MenuRow {
            label: I18n.tr("Shut Down…")
            icon: "dropdown/power.svg"
            onActivated: {
                root.powerRequested("poweroff")
                root.closeRequested()
            }
        }

        MenuSep {}

        MenuRow {
            label: I18n.tr("Lock Screen")
            icon: "dropdown/lock.svg"
            shortcut: "⌃⌘Q"
            onActivated: {
                root.lockRequested()
                root.closeRequested()
            }
        }
        MenuRow {
            label: I18n.tr("Log Out…")
            icon: "notch/log-out.svg"
            shortcut: "⇧⌘Q"
            onActivated: {
                root.powerRequested("logout")
                root.closeRequested()
            }
        }
    }

    readonly property bool recentOpen: recentRow._hovered || recentSub.hovered || recentIndex >= 0
    property bool recentShown: false

    onRecentOpenChanged: {
        if (recentOpen) {
            recentHide.stop()
            recentShown = true
        } else {
            recentHide.restart()
        }
    }

    onOpenedChanged: {
        if (opened) RecentFiles.refresh()
        else {
            recentShown = false
            root.highlight(null)
        }
    }

    Timer {
        id: recentHide
        interval: 120
        onTriggered: root.recentShown = false
    }

    Item {
        id: recentSub

PadUI.ControllerScope {
        area: "recent"
        scope: recentSub
        priority: 61
        active: root.opened && root.recentShown
        onDismissed: { root.recentShown=false }
        
    }
        readonly property bool hovered: subHover.hovered
        readonly property var items: RecentFiles.files.slice(0, 10)
        onItemsChanged: root.recentIndex = -1
        x: root.menuWidth - 4
        y: menuCol.y + recentRow.y - 5
        width: 236
        height: subCol.implicitHeight + 10
        visible: opacity > 0
        opacity: root.recentShown ? 1 : 0
        z: 5

        Behavior on opacity {
            NumberAnimation { duration:ShellMotion.duration(160); easing.type:root.opened ? Easing.OutCubic:Easing.InQuad }
        }

        HoverHandler { id: subHover }

        Rectangle {
            anchors.fill: parent
            radius: 10
            color: MenuBarMetrics.menuFill; border.width:1; border.color:MenuBarMetrics.menuBorder
                        RectangularShadow { visible:!MenuBarMetrics.glassEnabled; anchors.fill:parent; z:-1; radius:parent.radius; blur:22; offset.y:6; color:'#59000000' }


        }

        Column {
            id: subCol
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: 5
            spacing: 1

            Item {
                visible: recentSub.items.length === 0
                width: recentSub.width
                height: root.rowHeight

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 11
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.tr("No Recent Items")
                    color: root.dimColor
                    font.family: "SF Pro Text"
                    font.pixelSize: 12
                    renderType: Text.NativeRendering
                }
            }

            Repeater {
                model: recentSub.items

                delegate: Item {
                    id: recentItem
                    required property string modelData
                    required property int index
                    readonly property bool hovered: root.recentIndex === index

                    width: recentSub.width
                    height: root.rowHeight

                    Rectangle {
                        anchors.fill: parent
                        anchors.leftMargin: 5
                        anchors.rightMargin: 5
                        radius: 6
                        color: recentItem.hovered ? root.hoverColor : "transparent"
                    }

                    Image {
                        id: recentIcon
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14
                        height: 14
                        sourceSize: Qt.size(64, 64)
                        mipmap: true
                        source: IconResolver.byName(IconResolver.fileIconName(RecentFiles.nameOf(recentItem.modelData)))
                    }

                    Text {
                        anchors.left: recentIcon.right
                        anchors.leftMargin: 8
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: RecentFiles.nameOf(recentItem.modelData)
                        textFormat: Text.PlainText
                        elide: Text.ElideMiddle
                        color: recentItem.hovered ? root.hoverTextColor : root.textColor
                        font.family: "SF Pro Text"
                        font.pixelSize: 12
                        renderType: Text.NativeRendering
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: root.recentIndex = recentItem.index
                        onPositionChanged: root.recentIndex = recentItem.index
                        onExited: if (recentItem.hovered) root.recentIndex = -1
                        onClicked: padActivate()
function padActivate() { root.openRecent(recentItem.modelData) }
                    }
                }
            }
        }
    }

    opacity: opened ? 1 : 0
    scale:1
    transformOrigin: Item.TopLeft

    Behavior on opacity {
        NumberAnimation { id:menuFade; duration:ShellMotion.duration(160); easing.type:root.opened ? Easing.OutCubic:Easing.InQuad }
    }

}
