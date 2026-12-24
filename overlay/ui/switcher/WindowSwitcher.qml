import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services
import qs.tahoedock
import "../../tahoedock/AppIdentity.js" as AppIdentity

Scope {
    id: root

    property bool opened: false
    onOpenedChanged: if (opened && StatusMenuState.activeMenu && typeof StatusMenuState.activeMenu.closeRequested === "function") StatusMenuState.activeMenu.closeRequested()
    property var apps: []
    property int index: 0
    property var mru: []
    property var appMetaCache: ({})
    property bool prewarmed: false

    Timer {
        interval: 600
        running: true
        repeat: false
        onTriggered: root.prewarmed = true
    }

    function normalize(address) {
        var a = String(address || "").toLowerCase()
        if (a === "") return ""
        return a.indexOf("0x") === 0 ? a : "0x" + a
    }

    function hyprFor(handle) {
        var list = Hyprland.toplevels.values
        for (var i = 0; i < list.length; i++) {
            if (list[i].wayland === handle) return list[i]
        }
        return null
    }

    function metaFor(cls) {
        var cached = root.appMetaCache[cls]
        if (cached) return cached
        // The Dock's catalog first: it knows web apps, Steam games and odd window classes.
        var web = AppIdentity.webApp(cls)
        var entry = web ? AppRegistry.entries[cls.toLowerCase()] : AppRegistry.lookup(cls)
        var icon = DockIcons.forApp(entry)
        if (icon === "" && web && web.browser) icon = DockIcons.forAppId(web.browser)
        if (icon === "") icon = IconResolver.byName(cls)
        if (icon === "") icon = IconResolver.byName(cls.toLowerCase())
        if (icon === "") icon = IconResolver.generic()
        var meta = {
            name: entry && entry.name ? entry.name : web && web.name ? web.name : cls,
            icon: icon
        }
        root.appMetaCache[cls] = meta
        return meta
    }

    // Installed or removed applications: look the names and icons up again.
    Connections {
        target: AppRegistry
        function onEntriesChanged() { root.appMetaCache = ({}) }
    }

    function track() {
        var t = ToplevelManager.activeToplevel
        if (!t) return
        var list = [t]
        for (var i = 0; i < root.mru.length && list.length < 80; i++) {
            if (root.mru[i] !== t) list.push(root.mru[i])
        }
        root.mru = list
        if (t.appId) root.metaFor(t.appId)
    }

    function build() {
        var all = []
        var vals = ToplevelManager.toplevels.values
        for (var i = 0; i < vals.length; i++) all.push(vals[i])

        var order = []
        var active = ToplevelManager.activeToplevel
        if (active && all.indexOf(active) >= 0) order.push(active)
        for (var m = 0; m < root.mru.length; m++) {
            if (all.indexOf(root.mru[m]) >= 0 && order.indexOf(root.mru[m]) < 0) order.push(root.mru[m])
        }
        // Windows not used since the shell started: Hyprland remembers their order.
        var rest = []
        for (var j = 0; j < all.length; j++) {
            if (order.indexOf(all[j]) >= 0) continue
            var known = root.hyprFor(all[j])
            var place = known && known.lastIpcObject ? known.lastIpcObject.focusHistoryID : undefined
            rest.push({ window: all[j], place: place === undefined ? 1e6 + j : Number(place) })
        }
        rest.sort(function(a, b) { return a.place - b.place })
        for (var r = 0; r < rest.length; r++) order.push(rest[r].window)

        var seen = {}
        var out = []
        for (var k = 0; k < order.length; k++) {
            var t = order[k]
            var cls = t.appId || ""
            if (cls === "") continue
            if (seen[cls] !== undefined) {
                out[seen[cls]].count++
                continue
            }
            var meta = root.metaFor(cls)
            var h = root.hyprFor(t)
            seen[cls] = out.length
            out.push({
                cls: cls,
                name: meta.name,
                icon: meta.icon,
                handle: t,
                addr: h ? root.normalize(h.address) : "",
                ws: root.workspaceOf(h),
                count: 1
            })
        }
        return out
    }

    // lastIpcObject is as old as the last full refresh; `workspace` follows Hyprland's events.
    function workspaceOf(h) {
        if (!h) return 0
        if (h.workspace && h.workspace.id) return h.workspace.id
        var ipc = h.lastIpcObject || {}
        return ipc.workspace && ipc.workspace.id ? ipc.workspace.id : 0
    }

    function step(direction) {
        if (!root.opened) {
            // Fresh tags (which windows are hidden) by the time the choice is made.
            try { Hyprland.refreshToplevels() } catch (e) {}
            var list = root.build()
            if (list.length === 0) return
            root.apps = list
            root.index = 0
            root.prewarmed = true
            root.opened = true
        }
        var n = root.apps.length
        if (n === 0) return
        root.index = (root.index + (direction >= 0 ? 1 : n - 1)) % n
        idleTimer.restart()
    }

    function cancel() {
        idleTimer.stop()
        root.opened = false
    }

    property string _pendingFocusAddr: ""
    Timer {
        id: postCommitFocusTimer
        interval: 35
        repeat: false
        onTriggered: {
            if (!root.opened && root._pendingFocusAddr !== "") {
                var a = root._pendingFocusAddr
                root._pendingFocusAddr = ""
                Hyprland.dispatch('hl.dsp.focus({ window = "address:' + a + '" })')
                Hyprland.dispatch('hl.dsp.window.alter_zorder({ mode = "top", window = "address:' + a + '" })')
            }
        }
    }

    function _hasHiddenTag(ipc) {
        if (!ipc || !ipc.tags || !ipc.tags.length) return false
        for (var i = 0; i < ipc.tags.length; i++) {
            var t = String(ipc.tags[i])
            if (t === "quickintosh-hidden" || t === "quickintosh-hidden*") return true
        }
        return false
    }

    function commit() {
        if (!root.opened) return
        idleTimer.stop()
        var target = root.apps[root.index]
        root.opened = false
        if (!target) return
        if (target.addr !== "") {
            target.ws = root.workspaceOf(Hyprland.toplevels.values.find(function(h) { return root.normalize(h.address) === target.addr })) || target.ws
            var curWs = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1
            var list = Hyprland.toplevels.values
            var restoredAnyHidden = false
            for (var i = 0; i < list.length; i++) {
                var h = list[i]
                var ipc = h && h.lastIpcObject ? h.lastIpcObject : {}
                var cls = ipc["class"] || (h.wayland ? h.wayland.appId : "")
                if (cls === target.cls && h.address && root._hasHiddenTag(ipc)) {
                    var a = root.normalize(h.address)
                    var wsId = root.workspaceOf(h)
                    if (wsId < 0) {
                        Hyprland.dispatch('hl.dsp.window.move({ workspace = "' + curWs + '", follow = false, window = "address:' + a + '" })')
                        restoredAnyHidden = true
                    }
                    Hyprland.dispatch('hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = "address:' + a + '" })')
                }
            }
            if (target.ws < 0) {
                Hyprland.dispatch('hl.dsp.window.move({ workspace = "' + curWs + '", window = "address:' + target.addr + '" })')
            } else if (!restoredAnyHidden && target.ws > 0 && target.ws !== curWs) {
                Hyprland.dispatch('hl.dsp.focus({ workspace = "' + target.ws + '" })')
            }
            Hyprland.dispatch('hl.dsp.focus({ window = "address:' + target.addr + '" })')
            Hyprland.dispatch('hl.dsp.window.alter_zorder({ mode = "top", window = "address:' + target.addr + '" })')
            root._pendingFocusAddr = target.addr
            postCommitFocusTimer.restart()
        } else if (target.handle) {
            target.handle.activate()
        }
    }

    function _removeCurrentFromList() {
        var next = []
        for (var i = 0; i < root.apps.length; i++) {
            if (i !== root.index) next.push(root.apps[i])
        }
        root.apps = next
        if (next.length === 0) {
            idleTimer.stop()
            root.opened = false
        } else {
            root.index = Math.min(root.index, next.length - 1)
            idleTimer.restart()
        }
    }

    function quitSelected() {
        if (!root.opened) return
        var target = root.apps[root.index]
        if (!target) return
        var list = Hyprland.toplevels.values
        var closedAny = false
        for (var i = 0; i < list.length; i++) {
            var h = list[i]
            var ipc = h && h.lastIpcObject ? h.lastIpcObject : {}
            var cls = ipc["class"] || (h.wayland ? h.wayland.appId : "")
            if (cls === target.cls && h.address) {
                Hyprland.dispatch('hl.dsp.window.close({ window = "address:' + root.normalize(h.address) + '" })')
                closedAny = true
            }
        }
        if (!closedAny && target.addr !== "") {
            Hyprland.dispatch('hl.dsp.window.close({ window = "address:' + target.addr + '" })')
        }
        root._removeCurrentFromList()
    }

    function hideSelected() {
        if (!root.opened) return
        var target = root.apps[root.index]
        if (!target) return
        var list = Hyprland.toplevels.values
        var hidAny = false
        for (var i = 0; i < list.length; i++) {
            var h = list[i]
            var ipc = h && h.lastIpcObject ? h.lastIpcObject : {}
            var cls = ipc["class"] || (h.wayland ? h.wayland.appId : "")
            var wsId = root.workspaceOf(h)
            if (cls === target.cls && h.address && wsId >= 0) {
                var a = root.normalize(h.address)
                Hyprland.dispatch('hl.dsp.window.tag({ tag = "+quickintosh-hidden", window = "address:' + a + '" })')
                Hyprland.dispatch('hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = "address:' + a + '" })')
                hidAny = true
            }
        }
        if (!hidAny && target.addr !== "") {
            Hyprland.dispatch('hl.dsp.window.tag({ tag = "+quickintosh-hidden", window = "address:' + target.addr + '" })')
            Hyprland.dispatch('hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = "address:' + target.addr + '" })')
        }
        root._removeCurrentFromList()
    }

    Timer {
        id: idleTimer
        interval: 6000
        onTriggered: root.commit()
    }

    Connections {
        target: ToplevelManager
        function onActiveToplevelChanged() { root.track() }
    }

    IpcHandler {
        target: "switcher"
        function next(): void { root.step(1) }
        function prev(): void { root.step(-1) }
        function commit(): void { root.commit() }
        function cancel(): void { root.cancel() }
    }

    Component.onCompleted: {
        root.track()
        try { Hyprland.refreshToplevels() } catch (e) {}
    }

    GlobalShortcut {
        name: "switcher-next"
        description: I18n.tr("Next application")
        onPressed: root.step(1)
    }

    GlobalShortcut {
        name: "switcher-prev"
        description: I18n.tr("Previous application")
        onPressed: root.step(-1)
    }

    GlobalShortcut {
        name: "switcher-commit"
        description: I18n.tr("Commit application switch")
        onPressed: root.commit()
    }

    GlobalShortcut {
        name: "switcher-quit"
        description: I18n.tr("Quit selected application in switcher")
        onPressed: root.quitSelected()
    }

    GlobalShortcut {
        name: "switcher-hide"
        description: I18n.tr("Hide selected application in switcher")
        onPressed: root.hideSelected()
    }

    // Pre-warmed instant PanelWindow using native Hyprland GPU blur (zero GlassBackdrop capture delay!).
    Loader {
        active: root.prewarmed || root.opened

        sourceComponent: PanelWindow {
            id: win
            visible: root.opened

            screen: {
                var focused = Hyprland.focusedMonitor
                if (focused) {
                    var s = Quickshell.screens.find(function(sc) { return sc.name === focused.name })
                    if (s) return s
                }
                return Quickshell.screens[0]
            }

            readonly property int count: Math.max(1, root.apps.length)
            readonly property real maxWidth: Math.max(240, (screen ? screen.width : 1200) - 120)
            readonly property real cell: Math.max(1, Math.min(116, (maxWidth - 48) / count))
            readonly property real iconSize: cell * (108 / 116)

            WlrLayershell.namespace: "quickshell:switcher"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            BackgroundEffect.blurRegion: Region { item: panel }
            implicitWidth: Math.min(maxWidth, count * cell + 48)
            implicitHeight: cell + 48

            onVisibleChanged: {
                if (visible) panel.forceActiveFocus()
            }

            Item {
                id: panel
                anchors.fill: parent
                focus: true

                Keys.onPressed: function(event) {
                    if (event.key === Qt.Key_Tab) root.step(1)
                    else if (event.key === Qt.Key_Backtab) root.step(-1)
                    else if (event.key === Qt.Key_Right) root.step(1)
                    else if (event.key === Qt.Key_Left) root.step(-1)
                    else if (event.key === Qt.Key_Q) root.quitSelected()
                    else if (event.key === Qt.Key_H) root.hideSelected()
                    else if (event.key === Qt.Key_Escape) root.cancel()
                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.commit()
                    else return
                    event.accepted = true
                }

                Keys.onReleased: function(event) {
                    if (event.key === Qt.Key_Alt || event.key === Qt.Key_Meta
                        || event.key === Qt.Key_Super_L || event.key === Qt.Key_Super_R) {
                        root.commit()
                        event.accepted = true
                    }
                }

                // Authentic macOS Liquid Glass card backed by Hyprland's native GPU hyprglass (0ms gate!)
                Rectangle {
                    anchors.fill: parent
                    radius: 28
                    color: Theme.isLight ? Qt.rgba(0.95, 0.96, 0.98, 0.38) : Qt.rgba(0.08, 0.09, 0.11, 0.42)
                    border.width: 1
                    border.color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(1, 1, 1, 0.24)

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 1.5
                        radius: 26.5
                        color: "transparent"
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.09)
                    }
                }

                Row {
                    id: row
                    anchors.top: parent.top
                    anchors.topMargin: 20
                    anchors.horizontalCenter: parent.horizontalCenter

                    Repeater {
                        model: root.apps

                        Item {
                            id: cellItem
                            required property var modelData
                            required property int index
                            width: win.cell
                            height: win.cell

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 5
                                radius: Math.min(24, win.cell * 0.22)
                                color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(1, 1, 1, 0.22)
                                border.width: 1
                                border.color: Qt.rgba(1, 1, 1, 0.22)
                                visible: cellItem.index === root.index
                            }

                            Image {
                                anchors.centerIn: parent
                                width: win.iconSize
                                height: win.iconSize
                                source: cellItem.modelData.icon
                                sourceSize: Qt.size(Math.ceil(win.iconSize * (win.screen?.devicePixelRatio || 1)), Math.ceil(win.iconSize * (win.screen?.devicePixelRatio || 1)))
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                cache: true
                            }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                onPositionChanged: {
                                    if (root.index !== cellItem.index) {
                                        root.index = cellItem.index
                                        idleTimer.restart()
                                    }
                                }
                                onClicked: {
                                    root.index = cellItem.index
                                    root.commit()
                                }
                            }
                        }
                    }
                }

                Text {
                    id: selectedCaption; objectName: "switcher-selected-label"
                    x: Math.max(8, Math.min(parent.width - width - 8, row.x + root.index * win.cell + (win.cell - width) / 2))
                    y: row.y + win.cell + 3
                    width: Math.min(parent.width - 16, Math.max(win.cell, labelMetrics.advanceWidth + 8))
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    color: Theme.textPrimary
                    font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.DemiBold
                    text: root.apps[root.index]?.name || ""
                    textFormat: Text.PlainText
                    TextMetrics { id: labelMetrics; font: selectedCaption.font; text: selectedCaption.text }
                }
            }
        }
    }
}
