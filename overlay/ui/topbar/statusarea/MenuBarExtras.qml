import QtQuick
import QtQuick.Effects
import QtQuick.Window
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.components
import qs.services
import "../../../components/MenuKeys.js" as MenuKeys

Item {
    id: root
    property var hostWindow: null
    signal closeRequested()
    onCloseRequested: closeMenu()

    readonly property string homeDir: Quickshell.env("HOME") || ""
    readonly property string appleIconsDir: "file://" + homeDir + "/.local/share/quickintosh/apple-icons/"
    readonly property color rightTint: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null, "right")
    readonly property bool needsTintLayer: !(rightTint.r > 0.96 && rightTint.g > 0.96 && rightTint.b > 0.96)

    // The manifests, polls and IPC are in MenuBarExtrasState, once for all bars.
    readonly property var plugins: MenuBarExtrasState.plugins
    readonly property string screenName: root.hostWindow && root.hostWindow.screen ? root.hostWindow.screen.name : ""
    property string activePluginId: ""
    property var activePlugin: null
    property real activeAnchorX: 0
    property var activeMenuItems: []
    property bool menuLoading: false
    property int keyboardIndex: -1

    readonly property bool menuHasChecks: {
        const items = root.activeMenuItems
        if (!items || !items.length) return false
        for (let i = 0; i < items.length; i++) {
            if (items[i] && items[i].checked === true) return true
        }
        return false
    }

    implicitWidth: plugins.length > 0 ? extrasRow.implicitWidth : 0
    implicitHeight: MenuBarMetrics.controlHeight
    visible: plugins.length > 0

    function resolveIconUrl(icon) {
        if (!icon || typeof icon !== "string") return ""
        if (icon.startsWith("file://") || icon.startsWith("http://") || icon.startsWith("https://")) return Qt.url(icon)
        if (icon.startsWith("~/")) return Qt.url("file://" + root.homeDir + icon.slice(1))
        if (icon.startsWith("/")) return Qt.url("file://" + icon)
        return Qt.url(root.appleIconsDir + icon)
    }

    function toJsArray(v) { return MenuBarExtrasState.toJsArray(v) }
    function expandCmd(cmd) { return MenuBarExtrasState.expandCmd(cmd) }

    function isItemInteractive(item) {
        if (!item) return false
        const kind = String(item.type || "item")
        if (kind === "separator" || kind === "header" || kind === "info") return false
        if (item.enabled === false) return false
        return !!(item.command || item.settingsRoute)
    }

    // The rows can change while one is chosen: stay on that one, or Return would run another.
    function takeItems(items) {
        const id = item => JSON.stringify([item.label, item.command, item.settingsRoute]), at = activeMenuItems[keyboardIndex]
        const next = at ? items.findIndex(item => item && id(item) === id(at)) : -1
        keyboardIndex = -1
        activeMenuItems = items
        keyboardIndex = next
    }

    signal keyboardMoved(int index)
    MenuPointer { id: pointer }
    function moveKeyboardSelection(delta) {
        pointer.byKeys = true
        const items = root.activeMenuItems
        if (!items || !items.length) return
        const n = items.length
        let idx = root.keyboardIndex
        for (let step = 0; step < n; step++) {
            idx = idx < 0 ? (delta > 0 ? 0 : n - 1) : ((idx + delta + n) % n)
            if (isItemInteractive(items[idx])) {
                root.keyboardIndex = idx
                root.keyboardMoved(idx)
                return
            }
        }
    }

    function closeMenu() {
        if (activePluginId !== "") {
            activePluginId = ""
            activePlugin = null
            menuLoading = false
            keyboardIndex = -1
            StatusMenuState.release(root)
        }
    }

    function openPlugin(plugin, anchorX) {
        if (!plugin) return
        if (activePluginId === plugin.id) {
            closeMenu()
            return
        }
        StatusMenuState.activate(root)
        activePluginId = plugin.id
        activePlugin = plugin
        activeAnchorX = anchorX
        keyboardIndex = -1
        activeMenuItems = toJsArray(plugin.items)

        const dynCmd = expandCmd(plugin.menuCommand)
        if (dynCmd.length > 0) {
            menuLoading = true
            menuLoaderProc.running = false
            menuLoaderProc.targetPluginId = plugin.id
            menuLoaderProc.command = dynCmd
            menuLoaderProc.running = true
        } else {
            menuLoading = false
        }
    }

    function runItemCommand(item) {
        if (!item) return
        if (item.settingsRoute && String(item.settingsRoute).length > 0) {
            SettingsLauncher.open(String(item.settingsRoute))
            closeMenu()
            return
        }
        if (item.command) {
            const argv = expandCmd(item.command)
            if (argv.length > 0) {
                Quickshell.execDetached(argv)
            }
        }
        if (item.keepOpen && activePlugin && activePlugin.menuCommand) {
            refreshTimer.restart()
        } else {
            closeMenu()
        }
    }

    function openById(id) {
        for (let i = 0; i < pluginRepeater.count; i++) {
            const slot = pluginRepeater.itemAt(i)
            if (slot && slot.pluginData && slot.pluginData.id === id) {
                root.openPlugin(slot.pluginData, slot.mapToItem(null, slot.width / 2, 0).x)
                return true
            }
        }
        return false
    }

    Timer {
        id: refreshTimer
        interval: 220
        repeat: false
        onTriggered: {
            if (root.activePlugin && root.activePlugin.menuCommand) {
                const dynCmd = root.expandCmd(root.activePlugin.menuCommand)
                if (dynCmd.length > 0) {
                    menuLoaderProc.running = false
                    menuLoaderProc.targetPluginId = root.activePlugin.id
                    menuLoaderProc.command = dynCmd
                    menuLoaderProc.running = true
                }
            }
        }
    }

    Connections {
        target: WorkspaceWatcher
        function onChanged() { root.closeMenu() }
    }

    Connections {
        target: StatusMenuState
        function onActiveMenuChanged() {
            if (StatusMenuState.activeMenu !== root && root.activePluginId !== "") {
                root.activePluginId = ""
                root.activePlugin = null
                root.menuLoading = false
                root.keyboardIndex = -1
            }
        }
    }

    Component.onDestruction: { MenuBarExtrasState.detach(root); StatusMenuState.release(root) }
    Component.onCompleted: MenuBarExtrasState.attach(root)

    Process {
        id: menuLoaderProc
        property string targetPluginId: ""
        onExited: if (targetPluginId === root.activePluginId) root.menuLoading = false
        stdout: StdioCollector {
            onStreamFinished: {
                if (menuLoaderProc.targetPluginId !== root.activePluginId) return
                root.menuLoading = false
                const raw = text.trim()
                if (!raw) return
                try {
                    const parsed = JSON.parse(raw)
                    if (Array.isArray(parsed)) {
                        root.takeItems(parsed)
                    } else if (parsed && Array.isArray(parsed.items)) {
                        root.takeItems(parsed.items)
                    }
                } catch (e) {
                    console.warn("MenuBarExtras: failed to parse dynamic menu:", e)
                }
            }
        }
    }

    RowLayout {
        id: extrasRow
        anchors.verticalCenter: parent.verticalCenter
        spacing: MenuBarMetrics.controlGap

        Repeater {
            id: pluginRepeater
            model: root.plugins
            delegate: Item {
                id: slot
                required property var modelData
                readonly property var pluginData: modelData
                readonly property bool isOpen: root.activePluginId === pluginData.id

                // Optional live-polled status text / icon / visibility (only active if pollCommand + pollInterval > 0)
                readonly property var live: MenuBarExtrasState.live[pluginData.id] || ({})
                readonly property string liveText: String((live.text !== undefined ? live.text : pluginData.text) || "")
                readonly property string liveIcon: String((live.icon !== undefined ? live.icon : pluginData.icon) || "")
                readonly property bool liveVisible: live.visible !== false

                readonly property bool hasIcon: liveIcon.length > 0
                readonly property bool hasText: liveText.length > 0
                readonly property bool shouldTint: pluginData.tint !== false && root.needsTintLayer

                objectName: "menubar-extra-" + pluginData.id
                visible: liveVisible
                implicitWidth: liveVisible ? (contentRow.implicitWidth + 2 * MenuBarMetrics.controlPadding) : 0
                implicitHeight: MenuBarMetrics.controlHeight
                Layout.alignment: Qt.AlignVCenter

                BarMenuHighlight { active: slot.isOpen }

                Row {
                    id: contentRow
                    z: 1
                    anchors.centerIn: parent
                    spacing: 5

                    Image {
                        visible: slot.hasIcon
                        anchors.verticalCenter: parent.verticalCenter
                        width: Number(slot.pluginData.iconWidth) || 15
                        height: Number(slot.pluginData.iconHeight) || 14
                        source: root.resolveIconUrl(slot.liveIcon)
                        sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio * 2), Math.ceil(height * Screen.devicePixelRatio * 2))
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        mipmap: true
                        layer.enabled: slot.shouldTint
                        layer.smooth: true
                        layer.textureSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio * 2), Math.ceil(height * Screen.devicePixelRatio * 2))
                        layer.effect: ShaderEffect {
                            property var source
                            property color tint: root.rightTint
                            fragmentShader: Quickshell.shellDir + "/components/bar-tint.frag.qsb"
                        }
                    }

                    Text {
                        textFormat: Text.PlainText
                        visible: slot.hasText
                        anchors.verticalCenter: parent.verticalCenter
                        text: slot.liveText
                        color: root.rightTint
                        font.family: "SF Pro Text"
                        font.pixelSize: 13
                        font.weight: Font.Medium
                        font.hintingPreference: Font.PreferNoHinting
                        renderType: Text.NativeRendering
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: function(ev) {
                        const ax = slot.mapToItem(null, slot.width / 2, 0).x
                        root.openPlugin(slot.pluginData, ax)
                        ev.accepted = true
                    }
                }
            }
        }
    }

    // Native macOS Liquid Glass dropdown for the active menu bar plugin
    Loader {
        id: dropdownLoader
        active: root.activePluginId !== ""
        sourceComponent: Component {
            PanelWindow {
                id: menuWin
                screen: root.hostWindow?.screen || QsWindow.window?.screen || Quickshell.screens[0]
                anchors { left: true; right: true; top: true; bottom: true }
                exclusionMode: ExclusionMode.Ignore
                color: "transparent"
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.namespace: "quickshell:statusmenu"
                // Leave the bar strip click-through, so another menu bar item opens with
                // one click. Exclusive focus would pull the pointer back to this window.
                mask: Region { x: 0; y: MenuBarMetrics.barHeight; width: menuWin.width; height: Math.max(0, menuWin.height - MenuBarMetrics.barHeight) }
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

                Shortcut { sequence: "Escape"; onActivated: root.closeMenu() }
                Shortcut { sequence: "Down"; onActivated: root.moveKeyboardSelection(1) }
                Shortcut { sequence: "Up"; onActivated: root.moveKeyboardSelection(-1) }
                Shortcut {
                    sequences: ["Return", "Enter", "Space"]
                    onActivated: {
                        if (root.keyboardIndex >= 0 && root.keyboardIndex < root.activeMenuItems.length) {
                            const it = root.activeMenuItems[root.keyboardIndex]
                            if (root.isItemInteractive(it)) root.runItemCommand(it)
                        }
                    }
                }

                BackgroundEffect.blurRegion: Region {
                    item: MenuBarMetrics.glassEnabled ? menuCard : null
                    radius: 12
                }

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.AllButtons
                    onClicked: root.closeMenu()
                }

                Rectangle {
                    id: menuCard
                    readonly property int desiredWidth: Number(root.activePlugin?.width) || 264
                    width: Math.min(menuWin.width - 16, Math.max(216, desiredWidth))
                    height: Math.min(menuWin.height - MenuBarMetrics.panelTop - 12, menuCol.implicitHeight + 12)
                    x: Math.max(10, Math.min(menuWin.width - width - 10, Math.round(root.activeAnchorX - width / 2)))
                    y: MenuBarMetrics.panelTop
                    radius: 11
                    color: MenuBarMetrics.menuFill
                    border.color: MenuBarMetrics.menuBorder
                    border.width: 1
                    property bool entered: false
                    opacity: entered ? 1.0 : 0.0
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.duration(120); easing.type: Easing.OutCubic } }
                    Component.onCompleted: entered = true

                    RectangularShadow {
                        visible: !MenuBarMetrics.glassEnabled
                        anchors.fill: parent
                        z: -1
                        radius: parent.radius
                        blur: 22
                        offset.y: 6
                        color: "#59000000"
                    }

                    // Consume clicks inside the menu card so backdrop MouseArea doesn't swallow them
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.AllButtons
                    }

                    Flickable {
                        id: menuFlick
                        anchors.fill: parent
                        anchors.margins: 6
                        clip: true
                        contentWidth: width
                        contentHeight: menuCol.implicitHeight
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: menuCol
                            width: menuFlick.width
                            spacing: 1

                            Connections {
                                target: root
                                function onKeyboardMoved(index) {
                                    const row = menuRows.itemAt(index)
                                    if (row) menuFlick.contentY = MenuKeys.scroll(menuFlick.contentY, row.y, row.height, menuFlick.height)
                                }
                            }
                            Repeater {
                                id: menuRows
                                model: root.activeMenuItems
                                delegate: Item {
                                    id: entryRow
                                    required property int index
                                    required property var modelData
                                    readonly property string kind: String(modelData.type || "item")
                                    readonly property bool isSep: kind === "separator"
                                    readonly property bool isHeader: kind === "header"
                                    readonly property bool isInfo: kind === "info"
                                    readonly property bool isInteractive: root.isItemInteractive(modelData)
                                    readonly property bool isChecked: modelData.checked === true
                                    readonly property bool hasSub: !!(modelData.subtitle && String(modelData.subtitle).length > 0)
                                    readonly property bool hasRightBadge: !!(modelData.shortcut || modelData.detail || modelData.badge)
                                    readonly property bool hovered: root.keyboardIndex === index && isInteractive

                                    width: menuCol.width
                                    height: isSep ? 9 : (isHeader ? 22 : (isInfo ? 22 : (hasSub ? 38 : 26)))

                                    // Separator
                                    Rectangle {
                                        visible: entryRow.isSep
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        height: 1
                                        color: MenuBarMetrics.menuBorder
                                    }

                                    // macOS section header
                                    Item {
                                        visible: entryRow.isHeader
                                        anchors.fill: parent

                                        Text {
                                            textFormat: Text.PlainText
                                            anchors.left: parent.left
                                            anchors.leftMargin: 10
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: String(entryRow.modelData.label || "")
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 11
                                            font.weight: Font.DemiBold
                                            color: Theme.textSecondary
                                            renderType: Text.NativeRendering
                                        }

                                        Text {
                                            textFormat: Text.PlainText
                                            visible: !!(entryRow.modelData.detail && String(entryRow.modelData.detail).length > 0)
                                            anchors.right: parent.right
                                            anchors.rightMargin: 10
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: String(entryRow.modelData.detail || "")
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                            color: Theme.textSecondary
                                            opacity: 0.85
                                            renderType: Text.NativeRendering
                                        }
                                    }

                                    // Subtle info row
                                    Text {
                                        textFormat: Text.PlainText
                                        visible: entryRow.isInfo
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: String(entryRow.modelData.label || "")
                                        elide: Text.ElideRight
                                        font.family: "SF Pro Text"
                                        font.pixelSize: 12
                                        color: Theme.textSecondary
                                        renderType: Text.NativeRendering
                                    }

                                    // Hover / keyboard highlight pill
                                    Rectangle {
                                        visible: !entryRow.isSep && !entryRow.isHeader && !entryRow.isInfo
                                        anchors.fill: parent
                                        radius: 6
                                        color: entryRow.hovered ? MenuBarMetrics.menuHighlight : "transparent"
                                        Behavior on color { ColorAnimation { duration: ShellMotion.duration(70) } }
                                    }

                                    // Interactive item content
                                    Item {
                                        visible: !entryRow.isSep && !entryRow.isHeader && !entryRow.isInfo
                                        anchors.fill: parent

                                        // Checkmark column (only reserves space when menu has checked items, matching macOS NSMenu)
                                        Image {
                                            visible: entryRow.isChecked
                                            anchors.left: parent.left
                                            anchors.leftMargin: 9
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 10
                                            height: 10
                                            source: Qt.url(root.appleIconsDir + "menubar-checkmark.png")
                                            sourceSize: Qt.size(32, 32)
                                            fillMode: Image.PreserveAspectFit
                                            smooth: true
                                            mipmap: true
                                            layer.enabled: true
                                            layer.effect: ShaderEffect {
                                                property var source
                                                property color tint: entryRow.hovered ? Theme.onAccent : Theme.textPrimary
                                                fragmentShader: Quickshell.shellDir + "/components/bar-tint.frag.qsb"
                                            }
                                        }

                                        Column {
                                            anchors.left: parent.left
                                            anchors.leftMargin: root.menuHasChecks ? 24 : 10
                                            anchors.right: rightHint.visible ? rightHint.left : parent.right
                                            anchors.rightMargin: 10
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 1

                                            Text {
                                                textFormat: Text.PlainText
                                                width: parent.width
                                                text: String(entryRow.modelData.label || "")
                                                elide: Text.ElideRight
                                                font.family: "SF Pro Text"
                                                font.pixelSize: 13
                                                font.weight: entryRow.isChecked ? Font.Medium : Font.Normal
                                                color: !entryRow.isInteractive
                                                    ? Theme.textSecondary
                                                    : (entryRow.hovered ? Theme.onAccent : Theme.textPrimary)
                                                renderType: Text.NativeRendering
                                            }

                                            Text {
                                                textFormat: Text.PlainText
                                                visible: entryRow.hasSub
                                                width: parent.width
                                                text: String(entryRow.modelData.subtitle || "")
                                                elide: Text.ElideRight
                                                font.family: "SF Pro Text"
                                                font.pixelSize: 11
                                                color: entryRow.hovered ? Theme.onAccent : Theme.textSecondary
                                                opacity: entryRow.hovered ? 0.82 : 1.0
                                                renderType: Text.NativeRendering
                                            }
                                        }

                                        Text {
                                            textFormat: Text.PlainText
                                            id: rightHint
                                            visible: entryRow.hasRightBadge
                                            anchors.right: parent.right
                                            anchors.rightMargin: 10
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: String(entryRow.modelData.shortcut || entryRow.modelData.detail || entryRow.modelData.badge || "")
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 12
                                            color: entryRow.hovered ? Theme.onAccent : Theme.textSecondary
                                            opacity: entryRow.hovered ? 0.85 : 1.0
                                            renderType: Text.NativeRendering
                                        }

                                        MouseArea {
                                            id: rowHit
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: entryRow.isInteractive
                                            cursorShape: entryRow.isInteractive ? Qt.PointingHandCursor : Qt.ArrowCursor
                                            onEntered: if (pointer.moved(rowHit) && entryRow.isInteractive) root.keyboardIndex = entryRow.index
                                            // Moving the pointer takes the highlight back from the arrow keys.
                                            onPositionChanged: if (pointer.moved(rowHit) && entryRow.isInteractive) root.keyboardIndex = entryRow.index
                                            onExited: if (!pointer.byKeys && root.keyboardIndex === entryRow.index) root.keyboardIndex = -1
                                            onClicked: root.runItemCommand(entryRow.modelData)
                                        }
                                    }
                                }
                            }

                            // Subtle loading row only if no static/cached items exist yet
                            Text {
                                textFormat: Text.PlainText
                                visible: root.activeMenuItems.length === 0
                                leftPadding: 10
                                topPadding: 4
                                bottomPadding: 4
                                text: root.menuLoading ? I18n.tr("Loading…") : I18n.tr("Not available")
                                font.family: "SF Pro Text"
                                font.pixelSize: 12
                                color: Theme.textSecondary
                                renderType: Text.NativeRendering
                            }
                        }
                    }
                }
            }
        }
    }
}
