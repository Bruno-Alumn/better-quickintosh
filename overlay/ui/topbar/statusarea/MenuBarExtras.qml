import QtQuick
import QtQuick.Effects
import QtQuick.Window
import QtQuick.Layouts
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.components
import qs.services

Item {
    id: root
    property var hostWindow: null
    signal closeRequested()
    onCloseRequested: closeMenu()

    readonly property string homeDir: Quickshell.env("HOME") || ""
    readonly property string pluginDir: homeDir + "/.config/quickintosh/menubar.d"
    readonly property string appleIconsDir: "file://" + homeDir + "/.local/share/quickintosh/apple-icons/"
    readonly property color rightTint: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null, "right")
    readonly property bool needsTintLayer: !(rightTint.r > 0.96 && rightTint.g > 0.96 && rightTint.b > 0.96)

    property var plugins: []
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

    function expandPath(p) {
        if (!p || typeof p !== "string") return ""
        if (p === "~") return root.homeDir
        if (p.startsWith("~/")) return root.homeDir + p.slice(1)
        return p
    }

    function resolveIconUrl(icon) {
        if (!icon || typeof icon !== "string") return ""
        if (icon.startsWith("file://") || icon.startsWith("http://") || icon.startsWith("https://")) return Qt.url(icon)
        if (icon.startsWith("~/")) return Qt.url("file://" + root.homeDir + icon.slice(1))
        if (icon.startsWith("/")) return Qt.url("file://" + icon)
        return Qt.url(root.appleIconsDir + icon)
    }

    function toJsArray(v) {
        if (!v || typeof v === "string") return []
        if (Array.isArray(v)) return v
        if (typeof v.length === "number") {
            const out = []
            for (let i = 0; i < v.length; i++) out.push(v[i])
            return out
        }
        return []
    }

    function expandCmd(cmd) {
        if (!cmd) return []
        if (typeof cmd === "string") return ["bash", "-lc", cmd]
        const arr = toJsArray(cmd)
        if (arr.length > 0) {
            return arr.map(function(arg, idx) {
                const s = String(arg)
                return idx === 0 ? root.expandPath(s) : s.replace(/^~\//, root.homeDir + "/")
            })
        }
        return []
    }

    function isItemInteractive(item) {
        if (!item) return false
        const kind = String(item.type || "item")
        if (kind === "separator" || kind === "header" || kind === "info") return false
        if (item.enabled === false) return false
        return !!(item.command || item.settingsRoute)
    }

    function moveKeyboardSelection(delta) {
        const items = root.activeMenuItems
        if (!items || !items.length) return
        const n = items.length
        let idx = root.keyboardIndex
        for (let step = 0; step < n; step++) {
            idx = idx < 0 ? (delta > 0 ? 0 : n - 1) : ((idx + delta + n) % n)
            if (isItemInteractive(items[idx])) {
                root.keyboardIndex = idx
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

    function reloadPlugins() {
        manifestLoaderProc.running = false
        manifestLoaderProc.running = true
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

    Timer {
        id: reloadDebounce
        interval: 150
        repeat: false
        onTriggered: root.reloadPlugins()
    }

    // Native zero-polling directory watch for ~/.config/quickintosh/menubar.d/*.json
    FolderListModel {
        id: pluginDirWatch
        folder: Qt.url("file://" + root.pluginDir)
        nameFilters: ["*.json"]
        showDirs: false
        showDotAndDotDot: false
        onCountChanged: reloadDebounce.restart()
        onStatusChanged: if (status === FolderListModel.Ready) reloadDebounce.restart()
    }

    // Allow external apps / CLI (`quickintosh-menubar reload`) to trigger instant reload
    IpcHandler {
        target: "menubarExtras"
        function reload(): string {
            root.reloadPlugins()
            return "reloaded"
        }
        function list(): string {
            return JSON.stringify(root.plugins.map(function(p) { return { id: p.id, title: p.title, order: p.order } }))
        }
        function open(id: string): string {
            for (let i = 0; i < pluginRepeater.count; i++) {
                const slot = pluginRepeater.itemAt(i)
                if (slot && slot.pluginData && slot.pluginData.id === id) {
                    const ax = slot.mapToItem(null, slot.width / 2, 0).x
                    root.openPlugin(slot.pluginData, ax)
                    return "opened:" + id
                }
            }
            return "not-found:" + id
        }
        function close(): string {
            root.closeMenu()
            return "closed"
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

    Component.onDestruction: StatusMenuState.release(root)
    Component.onCompleted: reloadPlugins()

    Process {
        id: manifestLoaderProc
        command: [
            "python3", "-c",
            "import glob, json, os\n" +
            "d = os.path.expanduser('~/.config/quickintosh/menubar.d')\n" +
            "out = []\n" +
            "if os.path.isdir(d):\n" +
            "    for p in sorted(glob.glob(os.path.join(d, '*.json'))):\n" +
            "        try:\n" +
            "            with open(p, 'r', encoding='utf-8') as f:\n" +
            "                obj = json.load(f)\n" +
            "            if not isinstance(obj, dict) or obj.get('enabled', True) is False:\n" +
            "                continue\n" +
            "            obj.setdefault('id', os.path.splitext(os.path.basename(p))[0])\n" +
            "            obj.setdefault('order', 100)\n" +
            "            obj.setdefault('title', obj['id'])\n" +
            "            obj.setdefault('tint', True)\n" +
            "            obj.setdefault('iconWidth', 15)\n" +
            "            obj.setdefault('iconHeight', 14)\n" +
            "            obj.setdefault('pollInterval', 0)\n" +
            "            out.append(obj)\n" +
            "        except Exception:\n" +
            "            pass\n" +
            "def _order(x):\n" +
            "    try:\n" +
            "        return float(x.get('order', 100))\n" +
            "    except (TypeError, ValueError):\n" +
            "        return 100.0\n" +
            "out.sort(key=lambda x: (_order(x), str(x.get('id', ''))))\n" +
            "print(json.dumps(out))\n"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                // "[]" is printed when there are no plugins. Nothing at all means the
                // run failed or was replaced by a newer reload: keep what is shown.
                const raw = text.trim()
                if (!raw) return
                try {
                    const parsed = JSON.parse(raw)
                    if (Array.isArray(parsed)) root.plugins = parsed
                } catch (e) {
                    console.warn("MenuBarExtras: failed to parse manifests:", e)
                }
            }
        }
    }

    Process {
        id: menuLoaderProc
        property string targetPluginId: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (menuLoaderProc.targetPluginId !== root.activePluginId) return
                root.menuLoading = false
                const raw = text.trim()
                if (!raw) return
                try {
                    const parsed = JSON.parse(raw)
                    if (Array.isArray(parsed)) {
                        root.activeMenuItems = parsed
                    } else if (parsed && Array.isArray(parsed.items)) {
                        root.activeMenuItems = parsed.items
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
                property string liveText: String(pluginData.text || "")
                property string liveIcon: String(pluginData.icon || "")
                property bool liveVisible: true

                readonly property bool hasIcon: liveIcon.length > 0
                readonly property bool hasText: liveText.length > 0
                readonly property bool shouldTint: pluginData.tint !== false && root.needsTintLayer
                readonly property var pollArgv: root.expandCmd(pluginData.pollCommand)
                readonly property int pollSecs: Math.max(0, Number(pluginData.pollInterval) || 0)

                objectName: "menubar-extra-" + pluginData.id
                visible: liveVisible
                implicitWidth: liveVisible ? (contentRow.implicitWidth + 2 * MenuBarMetrics.controlPadding) : 0
                implicitHeight: MenuBarMetrics.controlHeight
                Layout.alignment: Qt.AlignVCenter

                Process {
                    id: slotPollProc
                    command: slot.pollArgv
                    stdout: StdioCollector {
                        onStreamFinished: {
                            const raw = text.trim()
                            if (!raw) return
                            if (raw.startsWith("{")) {
                                try {
                                    const obj = JSON.parse(raw)
                                    if (obj.text !== undefined) slot.liveText = String(obj.text)
                                    if (obj.icon !== undefined) slot.liveIcon = String(obj.icon)
                                    if (obj.visible !== undefined) slot.liveVisible = !!obj.visible
                                    return
                                } catch (_) {}
                            }
                            slot.liveText = raw.split(/\r?\n/)[0]
                        }
                    }
                }

                Timer {
                    interval: Math.max(1000, slot.pollSecs * 1000)
                    running: slot.pollSecs > 0 && slot.pollArgv.length > 0
                    repeat: true
                    triggeredOnStart: true
                    onTriggered: {
                        if (!slotPollProc.running) slotPollProc.running = true
                    }
                }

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
                    sequence: "Return"
                    onActivated: {
                        if (root.keyboardIndex >= 0 && root.keyboardIndex < root.activeMenuItems.length) {
                            const it = root.activeMenuItems[root.keyboardIndex]
                            if (root.isItemInteractive(it)) root.runItemCommand(it)
                        }
                    }
                }
                Shortcut {
                    sequence: "Enter"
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

                            Repeater {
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
                                            onEntered: if (entryRow.isInteractive) root.keyboardIndex = entryRow.index
                                            // Moving the pointer takes the highlight back from the arrow keys.
                                            onPositionChanged: if (entryRow.isInteractive) root.keyboardIndex = entryRow.index
                                            onExited: if (root.keyboardIndex === entryRow.index) root.keyboardIndex = -1
                                            onClicked: root.runItemCommand(entryRow.modelData)
                                        }
                                    }
                                }
                            }

                            // Subtle loading row only if no static/cached items exist yet
                            Text {
                                visible: root.menuLoading && root.activeMenuItems.length === 0
                                leftPadding: 10
                                topPadding: 4
                                bottomPadding: 4
                                text: I18n.tr("Loading…")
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
