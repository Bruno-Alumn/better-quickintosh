import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import qs.services as RenderPolicy
import QtQuick
import qs.tahoedock as Dock
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.components.glass
import qs.components
import qs.services
import qs.ui.topbar.statusarea
import "../../tahoedock/AppIdentity.js" as AppIdentity

Scope {
    id: root

property bool individual:false
    property bool fromController:false
    Connections {
        target: PadServices.Controllers
        function onShowSwitcher(individual) {
            if(root.opened)root.cancel()
            root.individual=individual
            root.fromController=true
            root.step(1)
            if(!root.opened) {root.fromController=false;root.individual=false}
        }
        function onLockedChanged() {if(PadServices.Controllers.locked) root.cancel()}
    }
    onOpenedChanged:{
        if(!opened){fromController=false;individual=false}
        else if(StatusMenuState.activeMenu && typeof StatusMenuState.activeMenu.closeRequested==="function") StatusMenuState.activeMenu.closeRequested()
    }
    readonly property var appCatalog: AppRegistry.entries

    property bool opened: false
    // The panel takes the keyboard, so it only exists once a tap became a hold.
    property bool shown: false
    property var apps: []
    property int index: 0
    property var mru: []
    property string pending: ""
    readonly property bool titled: root.apps.some(entry => entry.caption !== entry.name)

    function normalize(address) {
        const value = String(address || "").toLowerCase()
        return value === "" || value.startsWith("0x") ? value : "0x" + value
    }

    function hyprFor(handle) {
        return Hyprland.toplevels.values.find(item => item.wayland === handle) || null
    }

    // lastIpcObject is as old as the last full refresh; `workspace` follows Hyprland's events.
    function workspaceName(native) {
        return String(native?.workspace?.name || native?.lastIpcObject?.workspace?.name || "")
    }

    // Cmd+M and Cmd+H park windows here; WindowManager only knows its own workspaces.
    function parked(name) {
        return /^special:(minimized|hidden_)/.test(name) && !WindowManager.rank(name)
    }

    function hasHiddenTag(native) {
        return Array.from(native?.lastIpcObject?.tags || []).some(tag => tag === "quickintosh-hidden" || tag === "quickintosh-hidden*")
    }

    function classOf(native) {
        return native?.wayland?.appId || native?.lastIpcObject?.class || ""
    }

    function track() {
        const active = ToplevelManager.activeToplevel
        if (active) root.mru = [active].concat(root.mru.filter(item => item && item !== active)).slice(0, 80)
    }

    // One entry per window: last used first, minimized ones after the visible.
    function build() {
        // Windows older than this shell are only ordered by the compositor.
        const used = handle => root.hyprFor(handle)?.lastIpcObject?.focusHistoryID ?? 999999
        const all = Array.from(ToplevelManager.toplevels.values).sort((a, b) => used(a) - used(b))
        const active = ToplevelManager.activeToplevel
        const order = Array.from(new Set([active].concat(root.mru, all))).filter(item => item && all.includes(item))
        const list = []
        for (const handle of order) {
            const native = root.hyprFor(handle)
            const ipc = native?.lastIpcObject || {}
            const game = [handle.appId, ipc.class, ipc.initialClass].find(id => /^steam_app_\d+$/i.test(id || ""))
            const process = AppRegistry.clients[[ipc.pid, ipc.class || "", ipc.initialClass || ""].join("|")] || AppRegistry.clients[String(ipc.pid)]
            const studio = [handle.appId, ipc.class, ipc.initialClass].find(id => Dock.DockIcons.isStudio(id))
            const cls = game || studio || handle.appId || ipc.class || ""
            if (cls === "") continue
            // A web app without a desktop file is named by its address, with the icon of its browser.
            const web = AppIdentity.webApp(cls)
            const steam = !!game || /^steam_app_/i.test(process?.key || "")
            const entry = (game && root.appCatalog[game.toLowerCase()]) || process || (web ? root.appCatalog[cls.toLowerCase()] : AppRegistry.lookup(cls))
            const fallback = (steam && Dock.DockIcons.byName("steam")) || (web?.browser && Dock.DockIcons.forAppId(web.browser)) || IconResolver.generic()
            list.push({
                cls: cls,
                name: studio && !game ? "Roblox Studio" : entry?.name || web?.name || cls,
                title: handle.title || "",
                entry: entry,
                fallback: fallback,
                rank: WindowManager.rank(root.workspaceName(native)) || Number(root.parked(root.workspaceName(native))),
                handle: handle,
                addr: root.normalize(native?.address)
            })
        }
        list.sort((a, b) => a.rank && b.rank ? b.rank - a.rank : Number(!!a.rank) - Number(!!b.rank))
        // The title only helps when the icon and name are not enough.
        for (const item of list)
            item.caption = item.title && list.some(other => other !== item && other.cls === item.cls) ? item.title : item.name
        if (root.fromController && !root.individual) {
            const seen = new Set()
            return list.filter(window => {
                if (seen.has(window.cls)) return false
                seen.add(window.cls)
                window.caption = window.name
                return true
            })
        }
        return list
    }

    function step(direction) {
        const forward = direction >= 0
        if (!root.opened) {
            // Fresh tags (which windows are hidden) by the time the choice is made.
            Hyprland.refreshToplevels()
            const list = root.build()
            if (list.length === 0) return
            root.pending = ""
            root.apps = list
            // No window is active while the Dock has the keyboard, but one still is where the user comes from.
            const active = ToplevelManager.activeToplevel, dock = root.normalize(WindowManager.keysFrom)
            root.index = (active ? list[0].handle === active : dock !== "" && list[0].addr === dock) ? 0 : forward ? -1 : list.length
            // As the quick tap in hypr/macos-keys.lua: to another app, if there is one. Cmd+` is for the windows of one.
            const other = forward && root.index === 0 && !root.fromController ? list.findIndex(item => item.cls !== list[0].cls) : -1
            if (other > 0) root.index = other - 1
            root.opened = true
            if(root.fromController) root.shown=true; else revealTimer.restart()
        }
        const count = root.apps.length
        root.index = (root.index + (forward ? 1 : count - 1)) % count
        if(!root.fromController) idleTimer.restart()
    }

    function cancel() {
        idleTimer.stop()
        revealTimer.stop()
        root.opened = false
        root.shown = false
    }

    function commit() {
        if (!root.opened) return
        const target = root.apps[root.index]
        // Our own panel had the keyboard, or the Dock is only now letting go of it.
        const grabbed = root.shown || WindowManager.keysFrom !== ""
        root.cancel()
        if (!target) return
        if (target.addr === "") { target.handle?.activate(); return }
        if (!grabbed) { root.activate(target.addr); return }
        root.pending = target.addr
        settleTimer.restart()
        expiryTimer.restart()
    }

    function activate(address) {
        if (StageManagerState.selectAddress(address)) return
        const value = JSON.stringify(address), selector = JSON.stringify("address:" + address)
        const native = Hyprland.toplevels.values.find(item => root.normalize(item.address) === address)
        if (root.workspaceName(native) === "special:desktop_reveal") {
            Quickshell.execDetached(["hyprctl", "eval", "if MACOS_REVEAL and MACOS_REVEAL.is_active() then MACOS_REVEAL.exit(" + value + ") end"])
            return
        }
        // The plain dispatches serve a compositor still running an older policy.
        Quickshell.execDetached(["hyprctl", "eval", root.bringBack(native, address) +
            "local wm=hl._quickintoshWM;if wm and wm.activate then wm.activate(" + value + ") else " +
            "hl.dispatch(hl.dsp.focus({window=" + selector + "}));" +
            "hl.dispatch(hl.dsp.window.alter_zorder({mode=\"top\",window=" + selector + "})) end"])
    }

    // Lua that moves a minimized window, or every window of a hidden application, to this workspace.
    function bringBack(native, address) {
        if (!native) return ""
        const workspace = Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.id > 0 ? Hyprland.focusedWorkspace.id : 1
        const hidden = root.hasHiddenTag(native)
        const group = Hyprland.toplevels.values.filter(item => item !== native && hidden && root.hasHiddenTag(item) && root.classOf(item) === root.classOf(native))
        let lua = ""
        for (const item of group.concat([native])) {
            const selector = JSON.stringify("address:" + (item === native ? address : root.normalize(item.address)))
            if (root.parked(root.workspaceName(item)))
                lua += "hl.dispatch(hl.dsp.window.move({workspace=" + workspace + ",window=" + selector + ",follow=false}));"
            if (root.hasHiddenTag(item))
                lua += "hl.dispatch(hl.dsp.window.tag({tag=\"-quickintosh-hidden\",window=" + selector + "}));"
        }
        return lua
    }

    // Quit and hide act on the whole application, like Cmd+Q and Cmd+H in the macOS switcher.
    function windowsOf(target) {
        const cls = target.handle?.appId || target.cls
        return Hyprland.toplevels.values.filter(item => item.address && root.classOf(item) === cls)
    }

    function removeApplication(target) {
        const cls = target.handle?.appId || target.cls
        const before = root.apps.slice(0, root.index).filter(item => (item.handle?.appId || item.cls) !== cls).length
        const next = root.apps.filter(item => (item.handle?.appId || item.cls) !== cls)
        if (next.length === 0) { root.cancel(); return }
        root.index = Math.min(before, next.length - 1)
        root.apps = next
        if (!root.fromController) idleTimer.restart()
    }

    function quitSelected() {
        const target = root.opened ? root.apps[root.index] : null
        if (!target) return
        for (const item of root.windowsOf(target))
            Hyprland.dispatch('hl.dsp.window.close({ window = "address:' + root.normalize(item.address) + '" })')
        root.removeApplication(target)
    }

    function hideSelected() {
        const target = root.opened ? root.apps[root.index] : null
        if (!target) return
        // Our own policy also knows them for Cmd+Option+M, and which window is next.
        let plain = ""
        for (const item of root.windowsOf(target)) {
            if (root.workspaceName(item).startsWith("special:")) continue
            const selector = JSON.stringify("address:" + root.normalize(item.address))
            plain += 'hl.dispatch(hl.dsp.window.tag({tag="+quickintosh-hidden",window=' + selector + '}));' +
                'hl.dispatch(hl.dsp.window.move({workspace="special:minimized",follow=false,window=' + selector + '}));'
        }
        Quickshell.execDetached(["hyprctl", "eval", target.addr === "" ? plain
            : "if MACOS_APP and MACOS_APP.hide then MACOS_APP.hide(" + JSON.stringify(target.addr) + ") else " + plain + " end"])
        root.removeApplication(target)
    }

    // Hyprland refuses window focus while a layer holds the keyboard exclusively,
    // and hands it to the previous window when that layer closes. Go after that.
    function layerClosed(namespace) {
        if (namespace !== "quickshell:switcher" || root.pending === "") return
        const address = root.pending
        root.pending = ""
        settleTimer.stop()
        root.activate(address)
    }

    function activeChanged() {
        root.track()
        if (ToplevelManager.activeToplevel) WindowManager.keysFrom = ""
        // Once the switch was attempted, a newer choice by the user wins.
        if (!settleTimer.running) root.pending = ""
    }

    // Our key bindings already waited 70 ms before the first step.
    Timer { id: revealTimer; interval: 30; onTriggered: root.shown = root.opened }
    // The panel may close before the compositor ever mapped it: no event then.
    Timer { id: settleTimer; interval: 150; onTriggered: if (root.pending !== "") root.activate(root.pending) }
    Timer { id: expiryTimer; interval: 1500; onTriggered: root.pending = "" }

    // Letting go of the key decides. This is only for a release that never came.
    Timer {
        id: idleTimer
        interval: 60000
        onTriggered: root.cancel()
    }

    Connections {
        target: ToplevelManager
        function onActiveToplevelChanged() { root.activeChanged() }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) { if (event.name === "closelayer") root.layerClosed(event.data) }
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
        Hyprland.refreshToplevels()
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

    // Cmd+Escape is a shortcut of the compositor, so the key does not arrive here.
    GlobalShortcut {
        name: "switcher-cancel"
        description: I18n.tr("Close the app switcher")
        onPressed: root.cancel()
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

    // The compositor reports the modifier going up, whoever has the keyboard.
    GlobalShortcut {
        name: "switcher-release"
        onPressed: root.commit()
        onReleased: root.commit()
    }
    FocusedScreen { id: panelScreen; held: root.opened || root.shown }
    Loader {
        active: root.shown

        sourceComponent: PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

            id: win

            screen: panelScreen.screen
            onClosed: if (root.opened) root.cancel()

            property var pointer: null
            readonly property int count: root.apps.length
            readonly property real maxWidth: Math.max(240, (screen ? screen.width : 1200) - 120)
            readonly property real cell: Math.max(1, Math.min(116, (maxWidth - 48) / Math.max(1, count)))
            readonly property real iconSize: cell * (108/116)

            WlrLayershell.namespace: "quickshell:switcher"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            implicitWidth: Math.min(maxWidth,Math.max(root.titled ? 420:0,count * cell + 48))
            implicitHeight: cell + 48

            GlassBackdrop { id: backdrop; element: "osd" }

            Item {
                id: panel

PadUI.ControllerScope {
        area: "switcher"
        scope: panel
        priority: 90
        active: root.opened
        onDismissed: { root.cancel() }
        autoSelect:false
        handler: code=>{
            if(code===1) root.cancel()
            else if(code===0) root.commit()
            else if(code===2 || code===6) {
                const next=!root.individual
                root.cancel()
                PadServices.Controllers.showSwitcher(next)
            } else if([9,10,11,12,13,14].includes(code)) root.step([9,11,13].includes(code)?-1:1)
            return true
        }
    }
                anchors.fill: parent
                focus: true
                opacity: 0
                scale: 0.96

                Component.onCompleted: {
                    forceActiveFocus()
                    opacity = 1
                    scale = 1
                }

                Behavior on opacity { NumberAnimation { duration:RenderPolicy.ShellMotion.duration(120); easing.type: Easing.OutCubic } }
                Behavior on scale { NumberAnimation { duration:RenderPolicy.ShellMotion.duration(140); easing.type: Easing.OutCubic } }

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
                    if ([Qt.Key_Alt, Qt.Key_Meta, Qt.Key_Super_L, Qt.Key_Super_R].includes(event.key)) {
                        if(event.key===Qt.Key_Alt && (event.modifiers & Qt.MetaModifier)) return
                        root.commit()
                        event.accepted = true
                    }
                }

                BoxGlass {
                    anchors.fill: parent
                    backdrop: backdrop
                    radius: 30
                    color: "#30000000"
                    light: "#55ffffff"
                    rimSize: 0.014
                    rimStrength: 1.1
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
                                radius: Math.min(28,win.cell*.25)
                                color: Theme.isLight ? "#30000000":"#3fffffff"
                                visible: cellItem.index === root.index
                            }

                            Image {
                                anchors.centerIn: parent
                                width: win.iconSize
                                height: win.iconSize
                                property bool failed: false
                                // Keep asynchronous renders and theme changes live while switching.
                                readonly property string candidate: cellItem.modelData.icon || Dock.DockIcons.forWindow(cellItem.modelData.cls, cellItem.modelData.entry)
                                onCandidateChanged: failed = false
                                source: failed || !candidate ? cellItem.modelData.fallback : candidate
                                onStatusChanged: if (status === Image.Error) failed = true
                                mipmap: true
                                sourceSize: Qt.size(Math.ceil(win.iconSize*(win.screen?.devicePixelRatio || 1)),Math.ceil(win.iconSize*(win.screen?.devicePixelRatio || 1)))
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                            }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                // The panel grows under a pointer that rests: only one that moves chooses.
                                onPositionChanged: mouse => {
                                    const at = mapToItem(null, mouse.x, mouse.y), from = win.pointer
                                    if (!from) { win.pointer = at; return }
                                    if (Math.abs(at.x - from.x) + Math.abs(at.y - from.y) < 2) return
                                    win.pointer = at
                                    if (root.index === cellItem.index) return
                                    root.index = cellItem.index
                                    if (!root.fromController) idleTimer.restart()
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
                    id:selectedCaption;objectName:"switcher-selected-label"
                    x:Math.max(8,Math.min(parent.width-width-8,row.x+root.index*win.cell+(win.cell-width)/2))
                    y:row.y+win.cell+3
                    width:Math.min(parent.width-16,Math.max(win.cell,labelMetrics.advanceWidth+8))
                    horizontalAlignment:Text.AlignHCenter
                    elide:Text.ElideRight
                    color:Theme.textPrimary
                    font.family:"SF Pro Text";font.pixelSize:13;font.weight:Font.DemiBold
                    text:root.apps[root.index]?.caption || ""
                    textFormat:Text.PlainText
                    TextMetrics{id:labelMetrics;font:selectedCaption.font;text:selectedCaption.text}
                }
            }
        }
    }
}
