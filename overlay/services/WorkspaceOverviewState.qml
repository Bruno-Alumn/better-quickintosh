pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.services
import qs.components.glass
import "../workspaceoverview/OverviewModel.js" as Model

// Shared by the Control Center button and the full-screen overview.
Singleton {
    id: root
    property bool opened: false
    property bool raiseDock: false
    onOpenedChanged: if (!opened) raiseDock = false
    property var reserved: []
    // Hyprland discards empty workspaces. Keep explicit additions across shell reloads.
    FileView {
        id: session
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/quickintosh-desktops-" + Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
        printErrors: false
        onLoaded: {
            try {
                const ids = JSON.parse(text())
                if (Array.isArray(ids)) root.reserved = ids.filter(id => Number.isSafeInteger(id) && id > 0)
            } catch (_) { root.reserved = [] }
        }
    }
    function reserve(ids) {
        reserved = ids
        session.setText(JSON.stringify(ids))
    }
    readonly property int transitionMs: ShellMotion.duration(320)
    readonly property var order: SettingsPreferences.spaceOrder
    readonly property bool canAdd: desktops.filter(r => r.id > 0 && !r.full).length < 16
    function reorder(source, target) {
        if (!opened || !target || target === "new" || source === target) return
        SettingsPreferences.spaceOrder = Model.reorder(desktops, source, target)
    }
    function addDesktop(address) {
        if (!canAdd) return ""

        const id = Model.freeNumber(desktops.concat(Hyprland.workspaces.values))
        reserve(reserved.concat([id]))
        if (order.length) SettingsPreferences.spaceOrder = order.filter(k => k !== String(id)).concat([String(id)])
        if (address) moveWindow(address, id)
        return String(id)
    }
    // The output is fixed while open, so focus changes cannot move the overview.
    property string output: ""
    property int menuBarZone: 0
    property bool tileShown: false

    readonly property bool tracking: opened || tileShown
    onTrackingChanged: GlassTracker.inventoryUsers = Math.max(0, GlassTracker.inventoryUsers + (tracking ? 1 : -1))

    // Only retain small strip images in memory between nearby openings.
    // No compositor captures or polling while the overview is closed.
    property var thumbnails: []
    function thumbnail(key) {
        return thumbnails.find(entry => entry.key === key)?.source ?? ""
    }
    function remember(key, source) {
        if (!opened || SettingsPreferences.locked) return
        thumbnails = [{key, source}].concat(thumbnails.filter(entry => entry.key !== key).slice(0, 7))
        expireThumbnails.restart()
    }
    Timer { id: expireThumbnails; interval: 30000; onTriggered: root.thumbnails = [] }

    property var hints: ({})
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "openwindow") {
                const fields = event.data.split(",")
                root.applyAssignment(fields[2], fields[0], fields[1])
            }
            if (event.name === "closewindow" && (root.opened || leave.running)) root.closedHere = true
            if (root.opened && event.name === "monitorremoved" && event.data === root.output) root.leaveThen(null) // nothing left to show, nor to go back to
            // A cached inventory can briefly predate the compositor event.
            if (/^(openwindow|closewindow|movewindow|moveworkspace|renameworkspace|minimized|pin)/.test(event.name))
                root.thumbnails = []
            const next = Model.track(root.hints, event.name, event.data, Hyprland.focusedMonitor?.name)
            if (next !== root.hints) root.hints = next
        }
    }
    function currentOn(name) {
        return hints[name] || Hyprland.monitors.values.find(monitor => monitor.name === name)?.activeWorkspace || null
    }
    readonly property var current: currentOn(Hyprland.focusedMonitor?.name)
    readonly property string label: Model.label(current)
    readonly property bool gaming: !!current && current.name === "gaming"

    readonly property var desktops: tracking
        ? Model.spaces(GlassTracker.workspaceInventory.clients, opened ? currentOn(output) : current, reserved, order) : []
    property string filterClass: ""
    property var filterAddresses: []
    function openApp(addresses) {
        if (opened) { close(); return }
        const app = Hyprland.activeToplevel?.wayland?.appId || GlassTracker.workspaceInventory.clients.find(c => c.focusHistoryID === 0)?.class || ""
        open()
        if (addresses?.length) filterAddresses = addresses
        else filterClass = app
    }
    // The inventory is empty or old while nothing on the screen follows the windows.
    function windowsNow() {
        if (GlassTracker.inventoryUsers > 0 && GlassTracker.snapshotSerial > 0) return GlassTracker.workspaceInventory.clients
        return Hyprland.toplevels.values.filter(t => t.workspace).map(t => {
            const ipc = t.lastIpcObject || {}, rank = ipc.focusHistoryID ?? -1
            return {
                address: "0x" + String(t.address).replace(/^0x/, ""), class: t.wayland?.appId || ipc.class || "", title: t.title || "",
                workspace: {id: t.workspace.id, name: t.workspace.name},
                fullscreen: t.wayland?.fullscreen ? 2 : 0,
                focusHistoryID: t.activated ? 0 : rank < 0 ? -1 : rank + 1
            }
        })
    }
    function step(delta) {
        if (SettingsPreferences.locked) return
        const rows = Model.spaces(windowsNow(), current, [], order).filter(r => !r.gaming && (r.active || r.windows.length))
        const index = rows.findIndex(r => r.active)
        if (index < 0 || rows.length < 2) return
        const row = rows[(index + delta + rows.length) % rows.length]
        if (row.full) showWindow(row.full)
        else selectDesktop(row)
    }
    function selectDesktop(row) {
        if (row.full) { showWindow(row.full); return }
        const full = windowsNow().find(c => c.workspace?.id === row.id && (c.fullscreen & 2))
        if (full) exitFull(full.address)
        showWorkspace(row.target)
    }
    function exitFull(address) {
        const win = Model.selector(address)
        if (win) dispatch('hl.dsp.window.fullscreen_state({internal=0,client=0,action="set",layout_aware=false,window="' + win + '"})', 'fullscreenstate 0 0,' + win)
    }
    function assignmentKey(name) {
        return Model.identity(DesktopEntries.heuristicLookup(name)?.id || name)
    }
    function assign(name, value, instances) {
        const key = assignmentKey(name), id = current?.id
        if (!key || (value === "this" && !(id > 0))) return
        const rules = Object.assign({}, SettingsPreferences.spaceAssignments)
        if (value === "none") delete rules[key]
        else rules[key] = value === "all" ? "all" : id
        SettingsPreferences.spaceAssignments = rules
        if (value === "this") for (const w of instances)
            if (!String(w.wsName).startsWith("special:")) moveWindow(w.address, id)
    }
    // Only act on creation so manually moving an existing window always wins.
    function applyAssignment(name, address, workspace) {
        if (!Object.keys(SettingsPreferences.spaceAssignments).length || !name || !Model.selector(address) || !/^\d+$/.test(workspace)) return
        const key = assignmentKey(name), target = SettingsPreferences.spaceAssignments[key], wanted = RunningApps.expected(key)
        if (Number.isSafeInteger(target) && target > 0 && target !== Number(workspace)) {
            moveWindow(address, target)
            // Whoever opened it goes along. A window that comes by itself takes nobody to another Space.
            const window = Model.selector(address)
            if (wanted) dispatch('hl.dsp.focus({window="' + window + '"})', 'focuswindow ' + window)
        }
        if (target === "all") for (const action of ["float", "pin"])
            dispatch('hl.dsp.window.' + action + '({action="enable",window="' + Model.selector(address) + '"})',
                (action === "float" ? "setfloating " : "pin ") + Model.selector(address))
    }
    readonly property int windowCount: desktops.find(desktop => desktop.active)?.windows.length || 0

    property int requestedSnapshot: 0
    property bool closedHere: false
    function open() {
        if (opened || SettingsPreferences.locked || !Hyprland.focusedMonitor) return
        filterClass = ""
        filterAddresses = []
        closedHere = false
        output = Hyprland.focusedMonitor.name
        // Before the picture is taken: Stage Manager puts its windows back first. Before the timer
        // stops, too: `opened || leaving` stays true when this is opened again while it closes.
        opened = true
        leave.stop()
        pending = null
        Hyprland.refreshToplevels()
        // The button may already be tracking; never start from its last poll.
        GlassTracker.clientsUpdated = 0
        requestedSnapshot = GlassTracker.captureSnapshot()
    }
    function targetOn(name) { return Model.desktops([], currentOn(name))[0]?.target }
    function close() {
        if (!opened) return
        // After the last window of a workspace is closed here, Hyprland focuses one
        // elsewhere as the overview leaves. Dismissing must not change workspace.
        // Without that it was the user, who is on the way to another one already.
        const name = output, stay = targetOn(name)
        leaveThen(() => { if (closedHere && stay !== undefined && targetOn(name) !== stay) focusWorkspace(stay) })
    }
    function toggle() { if (opened) close(); else open() }
    Connections {
        target: SettingsPreferences
        function onLockedChanged() {
            if (SettingsPreferences.locked) {
                root.thumbnails = []
                root.close()
            }
        }
    }

    function dispatch(lua, legacy) { Hyprland.dispatch(Hyprland.usingLua ? lua : legacy) }
    // Closing a layer returns keyboard focus to the previous window, which would
    // undo a switch made too early. Leave first, then change workspace or window.
    property var pending: null
    readonly property bool leaving: leave.running
    Timer {
        id: leave
        interval: root.transitionMs + 30
        onTriggered: {
            const action = root.pending
            root.pending = null
            if (action) action()
        }
    }
    function leaveThen(action) {
        if (!opened && !leave.running) { action(); return }
        pending = action
        leave.restart()
        opened = false
    }
    function focusWorkspace(target) {
        dispatch('hl.dsp.focus({workspace=' + JSON.stringify(target) + '})', 'workspace ' + target)
    }
    function showWorkspace(target) { leaveThen(() => focusWorkspace(target)) }
    function showWindow(address) {
        const window = Model.selector(address)
        if (!window) return
        leaveThen(() => {
            dispatch('hl.dsp.focus({window="' + window + '"})', 'focuswindow ' + window)
            dispatch('hl.dsp.window.bring_to_top()', 'bringactivetotop')
        })
    }
    function moveWindow(address, target) {
        const window = Model.selector(address)
        if (window) dispatch('hl.dsp.window.move({workspace=' + JSON.stringify(target) + ',window="' + window + '",follow=false})',
            'movetoworkspacesilent ' + target + ',' + window)
    }
    function removeDesktop(row) {
        // Hyprland disposes of an empty workspace when focus leaves it.
        if (row.full) { exitFull(row.full); return }
        const dest = Model.neighbor(desktops, row.key)
        if (!dest || row.gaming) return
        const rules = Object.assign({}, SettingsPreferences.spaceAssignments)
        for (const key in rules) if (rules[key] === row.id) delete rules[key]
        SettingsPreferences.spaceAssignments = rules
        SettingsPreferences.spaceOrder = order.filter(key => key !== row.key)
        for (const full of desktops.filter(r => r.owner === row.key)) {
            exitFull(full.full)
            moveWindow(full.full, dest.target)
        }
        reserve(reserved.filter(id => id !== row.id))
        for (const client of row.windows) moveWindow(client.address, dest.target)
        if (row.id === currentOn(output)?.id) showWorkspace(dest.target)
    }
    // Disconnect both preview streams before Hyprland destroys their source.
    // If an app asks to save a document, allow its preview to resume.
    property var pendingCloses: []
    property var closing: []
    function closeWindow(address) {
        if (!Model.selector(address) || closing.includes(address)) return
        closing = closing.concat([address])
        pendingCloses = pendingCloses.concat([address])
        if (!releaseFrames.running) releaseFrames.start()
    }
    Timer {
        id: releaseFrames
        interval: 80
        onTriggered: {
            for (const address of root.pendingCloses) {
                const window = Model.selector(address)
                if (!window || !root.desktops.some(d => d.windows.some(c => c.address === address))) continue
                root.dispatch('hl.dsp.window.close({window="' + window + '"})', 'closewindow ' + window)
            }
            root.pendingCloses = []
            resumeFrames.restart()
        }
    }
    Timer {
        id: resumeFrames
        interval: 750
        onTriggered: root.closing = root.pendingCloses
    }
}
