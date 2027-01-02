pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.services
import qs.components.glass
import "../workspaceoverview/StageModel.js" as Model

Singleton {
    id: root
    readonly property var prefs: SettingsPreferences.stageManager
    readonly property bool enabled: SettingsPreferences.ready && prefs.enabled
    readonly property var clients: GlassTracker.workspaceInventory.clients
    property var links: ({})
    property var recent: []
    property bool overview: false
    property bool recovering: true
    readonly property bool tracking: enabled || recovering
    property bool subscribed: false
    function sync() {
        if (subscribed === tracking) return
        subscribed = tracking
        GlassTracker.inventoryUsers += subscribed ? 1 : -1
    }
    onTrackingChanged: sync()
    Component.onCompleted: { sync(); settle.restart() }
    Component.onDestruction: {
        if (enabled) restore()
        if (subscribed) GlassTracker.inventoryUsers--
    }
    // The normal settle timer is a trailing debounce. Activation cannot depend
    // on a quiet period: focus and inventory events may keep arriving.
    property var startupFrames: null
    onEnabledChanged: {
        recovering = true
        if (enabled && !overview) {
            settle.stop()
            startupFrames = new Set()
            captureDeadline.restart()
            Qt.callLater(tryStart)
        } else {
            cancelStart()
            settle.restart()
        }
    }
    onClientsChanged: {
        if (startupFrames) Qt.callLater(tryStart)
        else settle.restart()
    }
    onOverviewChanged: {
        cancelStart()
        if (overview) {
            overlay.stop()
            restore()
        }
        settle.restart()
    }
    function cancelStart() {
        captureDeadline.stop()
        startupFrames = null
    }
    function frameReady(address) {
        if (!startupFrames) return
        startupFrames.add(address)
        Qt.callLater(tryStart)
    }
    function tryStart() {
        if (!startupFrames || !enabled || overview) return
        // Subscribing to GlassTracker requests an inventory. A result from
        // before a workspace change must never move windows on the new desk.
        if (!GlassTracker.snapshotSerial || GlassTracker.workspaceInventory.epoch !== GlassTracker.workspaceEpoch) {
            if (!captureDeadline.running) GlassTracker.captureSnapshot()
            return
        }
        if (captureDeadline.running) {
            for (const monitor of Hyprland.monitors.values) {
                const space = monitor.activeWorkspace?.id
                if (!(space > 0)) continue
                const rows = groups(space)
                const slots = new Set(Model.snapshotAddresses(rows))
                // Only wait for textures about to lose their live source.
                for (const row of rows.filter(r => r.active).slice(1))
                    for (const c of row.windows)
                        if (!Model.origin(c) && slots.has(c.address) && !startupFrames.has(c.address)) return
            }
        }
        cancelStart()
        settle.stop()
        reconcile()
    }
    Timer {
        id: captureDeadline
        interval: 80
        onTriggered: root.tryStart()
    }
    Connections {
        target: GlassTracker
        enabled: !!root.startupFrames
        function onSnapshotSerialChanged() { Qt.callLater(root.tryStart) }
    }
    Connections {
        target: root.prefs
        function onTogetherChanged() { root.links = ({}); settle.restart() }
    }
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (!root.enabled) return
            // An app in the rail that comes to the front by itself, a browser with a link: Hyprland shows the
            // hidden workspace over the desktop for it, with all that is parked there.
            if (!root.overview && event.name === "activespecial" && event.data.startsWith("special:qistage_")) {
                overlay.name = event.data.split(",")[0].slice(8)
                overlay.restart()
            }
            if (["workspacev2","focusedmon","monitorremoved","monitoradded"].includes(event.name)) settle.restart()
            if (event.name === "activewindowv2") {
                const addr = "0x" + event.data.replace(/^0x/, "")
                if (/^0x[0-9a-f]+$/i.test(addr)) root.recent = [addr, ...root.recent.filter(x => x !== addr)].slice(0,256)
                GlassTracker.clientsUpdated = 0
                GlassTracker.captureSnapshot()
                settle.restart()
            }
        }
    }
    Timer {
        id: overlay
        property string name: ""
        interval: 30
        onTriggered: {
            const wanted = root.recent[0]
            Hyprland.dispatch(Hyprland.usingLua ? 'hl.dsp.workspace.toggle_special("' + name + '")' : "togglespecialworkspace " + name)
            root.selectAddress(wanted)
        }
    }
    function groups(space) { return Model.groups(clients, space, links, prefs.together, recent) }
    function move(c, target) {
        if (!Model.eligible(c)) return
        const address = "address:" + c.address
        Hyprland.dispatch(Hyprland.usingLua
            ? 'hl.dsp.window.move({workspace=' + JSON.stringify(target) + ',window="' + address + '",follow=false})'
            : 'movetoworkspacesilent ' + target + ',' + address)
    }
    // To the rail, the most recent first: an open dialog belongs to that one.
    function park(space, rows) {
        const dialogs = rows.length ? clients.filter(c => Model.eligible(c) && c.workspace.id === space && Model.loose(c, links)) : []
        if (dialogs.length) {
            const next = Object.assign({}, links)
            for (const c of dialogs) next[c.address] = rows[0].key
            links = next
        }
        for (const c of dialogs) move(c, "special:qistage_" + space)
        for (const r of rows) for (const c of r.windows)
            if (!Model.origin(c)) move(c, "special:qistage_" + space)
    }
    function restore() {
        for (const c of clients) if (Model.origin(c)) move(c, Model.origin(c))
    }
    function selectAddress(address) {
        if (!enabled || overview) return false
        const c = clients.find(item => item.address === address)
        if (!c || !Model.origin(c)) return false
        const space = Model.origin(c)
        const row = groups(space).find(r => r.windows.some(w => w.address === address))
        if (!row) return false
        activate(space, row, false, address)
        return true
    }
    function activate(space, row, join, focusAddress) {
        if (!enabled || overview || !row) return
        const all = groups(space)
        const active = all.find(r => r.active)
        if (join && active) {
            const next = Object.assign({}, links)
            for (const c of active.windows.concat(row.windows)) next[c.address] = active.key
            links = next
        }
        const chosen = row.windows.find(c => c.address === focusAddress) || row.windows[0]
        for (const c of row.windows) if (Model.origin(c)) move(c, space)
        if (!join) park(space, all.filter(r => r.active && r.key !== row.key))
        recent = [chosen.address, ...recent.filter(a => a !== chosen.address)]
        show(chosen.address)
        settle.restart()
    }
    // The focus alone leaves a window behind the others of its app.
    function show(address) {
        Hyprland.dispatch(Hyprland.usingLua ? 'hl.dsp.focus({window="address:' + address + '"})' : 'focuswindow address:' + address)
        Hyprland.dispatch(Hyprland.usingLua ? 'hl.dsp.window.alter_zorder({mode="top",window="address:' + address + '"})' : 'alterzorder top,address:' + address)
    }
    function detach(c) {
        if (!enabled || !Model.eligible(c) || Model.origin(c)) return
        const next = Object.assign({}, links)
        const members = groups(c.workspace.id).find(r => r.windows.some(w => w.address === c.address))
        if (!members || members.windows.length < 2) return
        for (const w of members.windows) next[w.address] = w.address === c.address ? "solo:" + c.address : "group:" + members.windows.find(x => x.address !== c.address).address
        links = next
        move(c, "special:qistage_" + c.workspace.id)
    }
    Timer {
        id: settle
        interval: 210
        onTriggered: root.startupFrames ? root.tryStart() : root.reconcile()
    }
    function reconcile() {
        if (!SettingsPreferences.ready || GlassTracker.snapshotSerial < 1) { settle.restart(); return }
        if (!enabled || overview) {
            restore()
            if (!clients.some(c => Model.origin(c))) recovering = false
            if (!enabled) { links = ({}); recent = [] }
            return
        }
        recovering = false
        const revealed = clients.filter(c => c.workspace?.name === "special:desktop_reveal").map(c => c.monitor)
        const ids = new Set(clients.map(c => c.address))
        if (Object.keys(links).some(a => !ids.has(a))) {
            const next = Object.assign({}, links)
            for (const a in next) if (!ids.has(a)) delete next[a]
            links = next
        }
        for (const monitor of Hyprland.monitors.values) {
            const space = monitor.activeWorkspace?.id
            if (!(space > 0) || revealed.includes(monitor.id)) continue // Show Desktop: it is empty on purpose
            const rows = groups(space)
            const visible = rows.filter(r => r.active)
            const front = visible[0] || rows[0]
            if (!front) continue
            const back = visible.length ? [] : front.windows.filter(c => Model.origin(c))
            for (const c of front.windows) if (Model.origin(c)) move(c, space)
            // The last window here was closed: the next one gets the keyboard too.
            if (back.length && !ToplevelManager.activeToplevel && Hyprland.focusedMonitor?.name === monitor.name)
                show(back[0].address)
            park(space, visible.slice(1))
        }
    }
}
