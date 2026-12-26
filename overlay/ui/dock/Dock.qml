import qs.tahoedock
import QtQuick
import "../../tahoedock/AppIdentity.js" as AppIdentity
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.services

Scope {
    id: dockRoot
    // A click immediately after the animation must see the new workspace.
    Connections { target: WindowManager; function onWindowStateChanged() { refreshMinimized.restart() } }
    Timer {
        id: refreshMinimized
        interval: 40
        onTriggered: dockRoot.refreshWindows()
    }

    property string focusedAddress:""
    property string activeClientKey: ""
    property string activeAppId: ""
    property var  clientList:     []
    property string _clientsSignature: ""
    property bool fullscreenActive: false

    property bool   menuVisible:    false
    property real   menuX:          0
    property real   menuY:          0
    property string menuAppName:    ""
    property var menuEntry: null
    property string menuGroupKey:   ""
    property var    menuInstances:  []
    property string menuIconPath:   ""

    property var hiddenDestinations: ({})
    property var pinnedFiles: []

    property var pinnedApps: [
        { name: "Launchpad", cmd: "__launchpad__", icon: "", iconPath: "", autostart: false },
        { name: "Finder",   cmd: "quickintosh-finder",   icon: "system-file-manager", iconPath: "", autostart: false },
        { name: "Terminal", cmd: "kitty",      icon: "kitty",               iconPath: "", autostart: false },
        { name: "Browser",  cmd: "brave",      icon: "brave-browser",      iconPath: "", autostart: false },
        { name: "Settings", cmd: "__settings-app__", icon: "preferences-system", iconPath: "", autostart: false }
    ]

    readonly property string _stateDir:  "$HOME/.config/quickintosh/dock"
    readonly property string _statePath: dockRoot._stateDir + "/dock-state.json"
    property bool _stateLoaded: false
    property bool _launchpadSeeded: false

    onPinnedAppsChanged: {
        if (!dockRoot._stateLoaded) return
        dockRoot.saveState()
    }

    onPinnedFilesChanged: {
        if (!dockRoot._stateLoaded) return
        dockRoot.saveState()
    }

    function saveState() {
        if (_stateSave.running) { _stateSave.again = true; return } // it has its command already: once more after it
        var data    = JSON.stringify({ pinnedApps: dockRoot.pinnedApps, pinnedFiles: dockRoot.pinnedFiles, hiddenDestinations:dockRoot.hiddenDestinations, launchpadSeeded: true })
        var escaped = data.replace(/'/g, "'\\''")
        _stateSave.command = ["sh", "-c",
            "mkdir -p " + dockRoot._stateDir + " && printf '%s' '" + escaped + "' > " + dockRoot._statePath + ".tmp && mv -f " + dockRoot._statePath + ".tmp " + dockRoot._statePath]
        _stateSave.running = true
    }

    function resolveIcon(appId) {
        return DockIcons.forAppId(appId)
    }

    function _isThemeName(s) {
        return !!s && s.charAt(0) !== "/" && s.indexOf("image://") !== 0
    }

    function pinnedIconFor(entry) {
        if (dockRoot.pinnedKey(entry) === "launchpad")
            return LayeredIcons.resolve("file://" + Quickshell.shellDir + "/assets/pngs/launchpad.png","launchpad")
        if (dockRoot.pinnedKey(entry) === "settings-app")
            return LayeredIcons.resolve("", "preferences-system", true)
        if (dockRoot._isThemeName(entry.icon)) {
            var byName = DockIcons.byName(entry.icon)
            if (byName !== "") return byName
        }
        var de = entry.cmd ? DesktopEntries.heuristicLookup(entry.cmd) : null
        var live = DockIcons.forApp(de)
        if (live !== "") return live
        if (entry.iconPath) return IconResolver.retheme(entry.iconPath)
        return IconResolver.generic()
    }

    function _findDesktopEntry(name) {
        var entries = DesktopEntries.applications.values
        var lower   = name.toLowerCase().trim()
        for (var i = 0; i < entries.length; i++) {
            if (entries[i].name && entries[i].name.toLowerCase() === lower) return entries[i]
        }
        // Electron titles follow "<document> - <App>" (e.g. "Settings - Obsidian").
        // Check the last segment (app name) first, then the first segment, before falling back.
        var parts = lower.split(/\s[—–-]\s/)
        if (parts.length > 1) {
            var lastSeg = parts[parts.length - 1].trim()
            if (lastSeg !== "") {
                for (var j = 0; j < entries.length; j++) {
                    if (entries[j].name && entries[j].name.toLowerCase() === lastSeg) return entries[j]
                }
            }
            var firstSeg = parts[0].trim()
            if (firstSeg !== "") {
                for (var k = 0; k < entries.length; k++) {
                    if (entries[k].name && entries[k].name.toLowerCase() === firstSeg) return entries[k]
                }
            }
        }
        var firstWord = lower.split(/\s/)[0]
        if (firstWord !== "") {
            for (var m = 0; m < entries.length; m++) {
                if (entries[m].name && entries[m].name.toLowerCase() === firstWord) return entries[m]
            }
        }
        return null
    }

    // One process can own windows of several applications (a browser and its web apps),
    // so an identity belongs to a process and a class. The Dock's worker echoes this key.
    function windowKey(c) {
        return String(c.pid) + "|" + String(c.cls || c["class"] || "") + "|" + String(c.initialClass || "")
    }

    function resolveAppId(c) {
        if((c.title || c.initialTitle)==="Quickintosh Calculator")return "org.quickintosh.Calculator"
        const process=tahoeSurface.processIdentities[dockRoot.windowKey(c)];if(process)return process.key
        var cls    = c.cls          || ""
        var icls   = c.initialClass || ""
        var ititle = c.initialTitle || ""
        var clsLow = cls.toLowerCase()
        if (clsLow === "org.quickintosh.settings" ||
            (clsLow.indexOf("org.quickshell") === 0 &&
             ["Settings", I18n.tr("Réglages"), "Ajustes", "Configurações"].indexOf(c.title || ititle) !== -1)) return "settings-app"
        var electronLike = (clsLow === "electron" ||
                            icls.toLowerCase() === "electron" ||
                            clsLow.indexOf("electron") === 0)
        if (!electronLike)
            return icls !== "" ? icls : cls
        if (ititle && ititle !== "") {
            var entry = dockRoot._findDesktopEntry(ititle)
            if (entry && entry.name) return entry.name
            var parts = ititle.split(/\s[—–-]\s/)
            var seg = parts[parts.length - 1].trim()
            if (seg.length > 1) return seg
        }
        return cls
    }

    function resolveIconForClient(c) {
        const process=tahoeSurface.processIdentities[dockRoot.windowKey(c)]
        if(process?.icon){const resolved=DockIcons.byName(process.icon);if(resolved)return resolved}
        var clsLow  = (c.cls          || "").toLowerCase()
        var iclsLow = (c.initialClass || "").toLowerCase()
        var electronLike = (clsLow === "electron" || iclsLow === "electron" ||
                            clsLow.indexOf("electron") === 0)
        if (electronLike) {
            var ititle = (c.initialTitle || "").trim()
            if (ititle !== "") {
                var entry = dockRoot._findDesktopEntry(ititle)
                var fromEntry = DockIcons.forApp(entry)
                if (fromEntry !== "") return fromEntry
            }
        }
        var own = ({ "installer-app": "system-software-install", "settings-app": "preferences-system" })[resolveAppId(c).toLowerCase()]
        if (own) {
            var ownPath = DockIcons.byName(own)
            if (ownPath !== "") return ownPath
        }
        var id = resolveAppId(c)
        var icon = resolveIcon(id)
        // A web app that was never installed has no desktop file: show its browser.
        var web = icon === "" ? AppIdentity.webApp(id) : null
        return web && web.browser ? resolveIcon(web.browser) : icon
    }

    property var groupedClients: []
    property var groupOrder: []

    function stableOrder(previous, current) {
        return previous.filter(key => current.includes(key)).concat(current.filter(key => !previous.includes(key)))
    }

    function _rebuildGroupedClients() {
        var groups = {}
        var order  = []
        for (var i = 0; i < clientList.length; i++) {
            var c     = clientList[i]
            var appId = resolveAppId(c)
            var key   = appId.toLowerCase()
            if (!groups[key]) {
                groups[key] = {
                    key:         key,
                    displayName: tahoeSurface.processIdentities[dockRoot.windowKey(c)]?.name || AppIdentity.webApp(appId)?.name || appId,
                    iconPath:    resolveIconForClient(c),
                    instances:   []
                }
                order.push(key)
            }
            groups[key].instances.push({
                address: c.address,
                cls:     c.cls,
                title:   c.title,
                pid:     c.pid,
                ws:      c.ws,
                focusOrder:c.focusOrder, wsName:  c.wsName,
                w:       c.w,
                h:       c.h,
                pinned:  c.pinned,
                floating: c.floating,
                hidden:  c.hidden
            })
        }
        order = stableOrder(dockRoot.groupOrder, order)
        dockRoot.groupOrder = order
        var result = []
        for (var j = 0; j < order.length; j++)
            result.push(groups[order[j]])
        if(JSON.stringify(dockRoot.groupedClients)!==JSON.stringify(result))dockRoot.groupedClients = result
    }

    CompositorQuery {
        id: _hyprClients
        queries: ["clients"]
        hiddenWindows: true
        command: (Quickshell.env("QUICKINTOSH_ISOLATED")==="1" ? ["/nix/store/3wb1qkzr90r0hwcss26kgl8ncp11pfnk-quickintosh-query/bin/quickintosh-query","--dock"] : []).concat(["/nix/store/vq4nai7cxppipd3qgirdnma27hxm0m8y-python3-3.14.7-env/bin/python3",Quickshell.shellDir+"/tahoedock/window_state.py","clients"])
        onFinished: text => dockRoot._parseClients(text)
        onExited: if (dockRoot._queryAgain) dockRoot.queryWindows()
    }

    CompositorQuery {
        id: _hyprActive
        queries: ["activewindow"]
        command: (Quickshell.env("QUICKINTOSH_ISOLATED")==="1" ? ["/nix/store/3wb1qkzr90r0hwcss26kgl8ncp11pfnk-quickintosh-query/bin/quickintosh-query","activewindow","-j"] : ["sh", "-c", "hyprctl activewindow -j 2>/dev/null"])
        onFinished: text => dockRoot._parseActiveWindow(text)
    }

    Process {
        id: _activeWsQuery
        property var pendingAddresses: []
        command: ["sh", "-c", "hyprctl activeworkspace -j 2>/dev/null"]
        stdout: StdioCollector { id: _activeWsOut }
        onExited: {
            try {
                var d    = JSON.parse(_activeWsOut.text)
                var wsId = d.id
                for (var i = 0; i < _activeWsQuery.pendingAddresses.length; i++) {
                    dockRoot.dispatchLua('hl.dsp.window.move({ workspace = ' + wsId + ', window = "address:' +
                                          _activeWsQuery.pendingAddresses[i] + '", follow = true })')
                    dockRoot.dispatchLua('hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = "address:' +
                                          _activeWsQuery.pendingAddresses[i] + '" })')
                }
            } catch (e) {}
        }
    }

    Process {
        id: _stateSave
        property bool again: false
        command: ["true"]
        onExited: if (again) { again = false; Qt.callLater(dockRoot.saveState) }
    }

    Process {
        id: _stateLoad
        command: ["sh", "-c", "cat " + dockRoot._statePath + " 2>/dev/null"]
        stdout: StdioCollector { id: _stateLoadOut }
        onExited: {
            var text = _stateLoadOut.text.trim()
            if (text !== "") {
                try {
                    var data = JSON.parse(text)
                    if (Array.isArray(data.pinnedApps)) dockRoot.pinnedApps = data.pinnedApps
                    if (data.hiddenDestinations) dockRoot.hiddenDestinations=data.hiddenDestinations
                    if (data.pinnedFiles) dockRoot.pinnedFiles = data.pinnedFiles
                    dockRoot._launchpadSeeded = data.launchpadSeeded === true
                } catch (e) {
                    // The next change saves the Dock as it is now, without what was pinned.
                    Quickshell.execDetached(["sh", "-c", "cp -- " + dockRoot._statePath + " " + dockRoot._statePath + ".broken"])
                }
            }
            var needSave = false
            if (text !== "" && !dockRoot._launchpadSeeded) {
                var has = dockRoot.pinnedApps.some(function(a) { return a.cmd === "__launchpad__" })
                if (!has) {
                    dockRoot.pinnedApps = [{ name: "Launchpad", cmd: "__launchpad__", icon: "", iconPath: "", autostart: false }].concat(dockRoot.pinnedApps)
                    needSave = true
                }
            }
            dockRoot._stateLoaded = true
            if (needSave) dockRoot.saveState()
        }
    }

    Process {
        id: _dropStatCheck
        property string pendingPath: ""
        stdout: StdioCollector { id: _dropStatOut }
        onExited: {
            var isDir = _dropStatOut.text.trim() === "dir"
            dockRoot.pinFile(_dropStatCheck.pendingPath, isDir)
            Qt.callLater(dockRoot._checkNextDrop)
        }
    }

    Timer {
        id: _pollTimer
        // Hyprland events drive updates; this only catches anything they miss.
        interval: 10000
        running:  true
        repeat:   true
        onTriggered: dockRoot.refreshWindows()
    }

    // Normally the Dock's worker answers, without a new process. While it is away, or when it
    // cannot reach Hyprland, the two queries run as processes of their own.
    function refreshWindows() {
        if (!tahoeSurface.requestWindows()) queryWindows()
    }

    property bool _queryAgain: false
    function queryWindows() {
        // An event during a query is newer than what the query reads: ask once more after it.
        _queryAgain = _hyprClients.running
        if (!_queryAgain) _hyprClients.running = true
        _hyprActive.running = true
    }

    function applyWindows(clients, active) {
        _parseClients(clients)
        _parseActiveWindow(active)
    }

    Timer {
        id: _eventRefreshTimer
        interval: 60
        repeat:   false
        onTriggered: dockRoot.refreshWindows()
    }

    // Titles only matter for menus and minimized windows, and a terminal or a player can
    // change its title many times a second.
    Timer {
        id: _titleRefreshTimer
        interval: 1000
        repeat:   false
        onTriggered: dockRoot.refreshWindows()
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (["openwindow", "closewindow", "activewindow", "activewindowv2",
                 "movewindow", "movewindowv2", "workspace", "workspacev2",
                 "activespecial", "activespecialv2", "fullscreen", "pin", "changefloatingmode"].indexOf(event.name) !== -1) {
                // Not restart(): a steady stream of events would put the refresh off for good.
                if (!_eventRefreshTimer.running) _eventRefreshTimer.start()
            } else if (event.name === "windowtitlev2" && !_titleRefreshTimer.running) {
                _titleRefreshTimer.start()
            }
        }
    }

    Component.onCompleted: {
        dockRoot.refreshWindows()
        _stateLoad.running   = true
    }

    function _parseClients(json) {
        try {
            var data   = typeof json === "string" ? JSON.parse(json) : json
            tahoeSurface.identifyClients(data)
            var result = []
            for (var i = 0; i < data.length; i++) {
                var c = data[i]
                if(AppRegistry.lookup(c.class || c.initialClass)?.utility)continue
                if(/^(?:Quickintosh|Quickintosh) Quick Look(?: —|$)/.test(String(c.title || c.initialTitle || "")))continue
                if (!c.class || c.class === "") continue
                result.push({
                    cls:          c.class,
                    initialClass: c.initialClass || "",
                    title:        c.title        || "",
                    initialTitle: c.initialTitle || "",
                    address:      c.address,
                    pid:          c.pid,
                    ws:           c.workspace ? c.workspace.id   : -1,
                    focusOrder: c.focusHistoryID ?? 999999, wsName:       c.workspace ? c.workspace.name : "",
                    w:            c.size ? c.size[0] : 0,
                    h:            c.size ? c.size[1] : 0,
                    floating:     c.floating === true,
                    pinned:       c.pinned === true,
                    hidden:       Array.isArray(c.tags) && c.tags.some(function(t) { return t === "quickintosh-hidden" || t === "quickintosh-hidden*" })
                })
            }
            var signature = JSON.stringify(result)
            if (signature === dockRoot._clientsSignature) return
            dockRoot._clientsSignature = signature
            dockRoot.clientList = result
            dockRoot._rebuildGroupedClients()
        } catch (e) {}
    }

    function _parseActiveWindow(json) {
        try {
            var d = typeof json === "string" ? JSON.parse(json) : json
            dockRoot.focusedAddress=d.address || ""
            dockRoot.activeClientKey=dockRoot.windowKey(d)
            dockRoot.activeAppId=dockRoot.resolveAppId({pid:d.pid,cls:d.class,initialClass:d.initialClass,title:d.title,initialTitle:d.initialTitle}).toLowerCase()
            var wasFullscreen = dockRoot.fullscreenActive
            // A fullscreen window on another display does not cover the Dock.
            var owner = Hyprland.monitors.values.find(function(m) { return m.id === d.monitor })
            var elsewhere = owner && tahoeSurface.dockScreen && owner.name !== tahoeSurface.dockScreen.name
            dockRoot.fullscreenActive = !elsewhere && (d.fullscreen === 1 || d.fullscreen === 2)
            if (!wasFullscreen && dockRoot.fullscreenActive)
                dockRoot.closeContextMenu()
            if (dockRoot.fullscreenActive && ShellConfig.options.dockAppearance.hoverToReveal)
                _fullscreenMenuClose.restart()
        } catch (e) {
            dockRoot.fullscreenActive = false
        }
    }

    function dispatchLua(expr) {
        Hyprland.dispatch(expr)
    }

    function focusWindow(address) {if(address)tahoeSurface.focusWindow(address)}

    function cycleWindow(groupKey, instances) {
        if (!instances || instances.length === 0) return
        var inst = instances.slice().sort(function(a, b) { return a.focusOrder - b.focusOrder })[0]
        // Focus the owning workspace; never relocate scratchpad windows.
        // The windows of an application that was hidden come back together.
        for (const w of inst.hidden ? instances.filter(function(i) { return i.hidden && i.cls === inst.cls }) : [inst]) {
            const parked = String(w.wsName || "").indexOf("special:hidden_") === 0 && dockRoot.hiddenDestinations[w.address]
            const home = parked || (w.hidden && w.ws < 0 && Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0)
            if (home) dockRoot.dispatchLua('hl.dsp.window.move({workspace='+home+',window="address:'+w.address+'",follow=false})')
            if (w.hidden) dockRoot.dispatchLua('hl.dsp.window.tag({tag="-quickintosh-hidden",window="address:'+w.address+'"})')
        }
        tahoeSurface.focusWindow(inst.address)
    }

    // exec_cmd runs its argument through `sh -c`, and some callers fall back to
    // a window class / app_id, which any client (Flatpak, remote X11) chooses
    // itself. Only plain words, paths and flags get through: no shell
    // metacharacters, quotes or control characters.
    function isSafeCommand(cmd) {
        return /^[A-Za-z0-9_@%+=:,.\/ -]+$/.test(cmd)
    }

    function launchDetached(cmd) {
        cmd = String(cmd || "").trim()
        if (cmd === "") return
        if (!isSafeCommand(cmd)) {
            console.warn("Dock: refusing to launch unsafe command " + JSON.stringify(cmd))
            return
        }
        // JSON string == valid Lua string here (no control chars, see above).
        dockRoot.dispatchLua('hl.dsp.exec_cmd(' + JSON.stringify(cmd) + ')')
    }

    function pinnedKey(entry) { return AppIdentity.pinnedKey(entry) }

    function pinnedMatchesAppId(entry, appId) {
        if (!entry || !appId) return false
        var id = String(appId).toLowerCase()
        var key = dockRoot.pinnedKey(entry)
        if (key !== "" && AppIdentity.same(id, key)) return true
        var tok = AppIdentity.commandName(entry.cmd)
        if (tok !== "" && AppIdentity.same(id, tok)) return true
        var icon = entry.icon ? String(entry.icon).trim().toLowerCase() : ""
        if (icon !== "" && icon.indexOf("/") < 0 && AppIdentity.same(id, icon)) return true
        return false
    }

    function pinnedGroupInstances(entry) {
        if (!entry) return []
        var result = []
        for (var i = 0; i < clientList.length; i++) {
            var c     = clientList[i]
            var appId = resolveAppId(c).toLowerCase()
            if (dockRoot.pinnedMatchesAppId(entry, appId))
                result.push({ address: c.address, cls: c.cls, title: c.title, pid: c.pid, ws: c.ws, focusOrder:c.focusOrder, wsName: c.wsName, w: c.w, h: c.h, pinned: c.pinned, floating: c.floating, hidden: c.hidden })
        }
        return result
    }

    // An auto-hiding Dock does not keep a menu open over a fullscreen window.
    Timer {
        id: _fullscreenMenuClose
        interval: 800
        onTriggered: dockRoot.closeContextMenu()
    }

    function openContextMenu(x, y, appName, groupKey, instances, iconPath) {
        dockRoot.menuAppName    = appName
        dockRoot.menuGroupKey   = groupKey
        dockRoot.menuInstances  = instances
        dockRoot.menuIconPath   = iconPath
        dockRoot.menuX          = x
        dockRoot.menuY          = y
        dockRoot.menuVisible    = true
        _fullscreenMenuClose.stop()
    }

    function closeContextMenu() { dockRoot.menuVisible = false }

    function toggleKeepInDock() {
        var key  = dockRoot.menuGroupKey
        var list = dockRoot.pinnedApps.slice()
        var idx  = -1
        for (var i = 0; i < list.length; i++) {
            if (dockRoot.pinnedKey(list[i]) === key) { idx = i; break }
        }
        if (idx >= 0) {
            list.splice(idx, 1)
        } else {
            var de = DesktopEntries.heuristicLookup(key)
            var themeName = (de && dockRoot._isThemeName(de.icon)) ? de.icon : ""
            list.push({ name: dockRoot.menuAppName, cmd: key, icon: themeName, iconPath: dockRoot.menuIconPath, autostart: false })
        }
        dockRoot.pinnedApps = list
    }

    Process {
        id: _loginItems
        command: ["sh", "-c", 'm="$XDG_RUNTIME_DIR/quickintosh-login-items-$HYPRLAND_INSTANCE_SIGNATURE"; [ -n "$HYPRLAND_INSTANCE_SIGNATURE" ] && [ ! -e "$m" ] && : > "$m"']
        onExited: code => { if (code === 0) for (const entry of dockRoot.pinnedApps) if (entry.autostart && !dockRoot.pinnedGroupInstances(entry).length) tahoeSurface.launchApplication(entry) }
    }
    // The first client inventory tells which of them are already open.
    Timer { interval: 2500; running: dockRoot._stateLoaded; onTriggered: _loginItems.running = true }

    function toggleAutostart() {
        var key  = dockRoot.menuGroupKey
        var list = dockRoot.pinnedApps.slice()
        for (var i = 0; i < list.length; i++) {
            if (dockRoot.pinnedKey(list[i]) === key) {
                var entry = list[i]
                list[i] = { name: entry.name, cmd: entry.cmd, icon: entry.icon, iconPath: entry.iconPath, autostart: !entry.autostart }
                dockRoot.pinnedApps = list
                return
            }
        }
    }

    function pinFile(path, isDir) {
        if (!path || path === "") return
        var list = dockRoot.pinnedFiles.slice()
        for (var i = 0; i < list.length; i++) {
            if (list[i].path === path) return
        }
        list.push({ path: path, isDir: isDir })
        dockRoot.pinnedFiles = list
    }

    function unpinFile(path) {
        var list = dockRoot.pinnedFiles.slice()
        for (var i = 0; i < list.length; i++) {
            if (list[i].path === path) { list.splice(i, 1); break }
        }
        dockRoot.pinnedFiles = list
    }

    function reorderPinnedApps(fromIndex, toIndex) {
        if (fromIndex === toIndex || fromIndex < 0 || toIndex < 0) return
        var list = dockRoot.pinnedApps.slice()
        if (fromIndex >= list.length || toIndex >= list.length) return
        var moved = list.splice(fromIndex, 1)[0]
        list.splice(toIndex, 0, moved)
        dockRoot.pinnedApps = list
    }

    function pinDroppedPath(path) {
        if (!path || path === "") return
        // One drop can carry several files, but there is a single checker process.
        _dropQueue.push(path)
        _checkNextDrop()
    }

    property var _dropQueue: []
    function _checkNextDrop() {
        if (_dropStatCheck.running || _dropQueue.length === 0) return
        var path = _dropQueue.shift()
        _dropStatCheck.pendingPath = path
        _dropStatCheck.command = ["sh", "-c", 'test -d "$1" && echo dir || echo file', "_", path]
        _dropStatCheck.running = true
    }

    function fileIconPath(entry) {
        if (entry.isDir) return IconResolver.forFolder()
        return IconResolver.forFile(entry.path.split("/").pop())
    }

    function emptyTrash() {
        tahoeSurface.requestEmptyTrash()
    }

    function hiddenWorkspaceName(groupKey) {
        return "hidden_" + groupKey.replace(/[^a-z0-9]/gi, "")
    }

    function hideWindows() {
        const destinations=Object.assign({},dockRoot.hiddenDestinations)
        for(const inst of dockRoot.menuInstances)if(inst.ws>0)destinations[inst.address]=inst.ws
        dockRoot.hiddenDestinations=destinations;dockRoot.saveState()

        var wsName = "special:" + dockRoot.hiddenWorkspaceName(dockRoot.menuGroupKey)
        for (var i = 0; i < dockRoot.menuInstances.length; i++) {
            // Same tag as Cmd+H, so a click on the icon brings back every window.
            dockRoot.dispatchLua('hl.dsp.window.tag({ tag = "+quickintosh-hidden", window = "address:' +
                                  dockRoot.menuInstances[i].address + '" })')
            dockRoot.dispatchLua('hl.dsp.window.move({ workspace = "' + wsName + '", window = "address:' +
                                  dockRoot.menuInstances[i].address + '", follow = false })')
        }
    }

    function unhideWindows() {
        var addrs = []
        for (const inst of dockRoot.menuInstances) {
            if(inst.address.indexOf('shell-minimized:')===0)
                Quickshell.execDetached(["/nix/store/vq4nai7cxppipd3qgirdnma27hxm0m8y-python3-3.14.7-env/bin/python3",Quickshell.shellDir+'/tahoedock/window_state.py','restore-hidden',inst.address])
            else if(inst.address.indexOf('finder-minimized:')===0)
                Quickshell.execDetached(["/nix/store/vq4nai7cxppipd3qgirdnma27hxm0m8y-python3-3.14.7-env/bin/python3",Quickshell.shellDir+'/tahoedock/finder_windows.py','restore-hidden',inst.address])
            else addrs.push(inst.address)
        }
        if(addrs.length){_activeWsQuery.pendingAddresses=addrs;_activeWsQuery.running=true}
    }

    function quitWindows() {
        for (const inst of dockRoot.menuInstances) {
            if(inst.address.indexOf('shell-minimized:')===0)
                Quickshell.execDetached(["/nix/store/vq4nai7cxppipd3qgirdnma27hxm0m8y-python3-3.14.7-env/bin/python3",Quickshell.shellDir+'/tahoedock/window_state.py','close-hidden',inst.address])
            else if(inst.address.indexOf('finder-minimized:')===0)
                Quickshell.execDetached(["/nix/store/vq4nai7cxppipd3qgirdnma27hxm0m8y-python3-3.14.7-env/bin/python3",Quickshell.shellDir+'/tahoedock/finder_windows.py','close-hidden',inst.address])
            else dockRoot.dispatchLua('hl.dsp.window.close({window='+JSON.stringify('address:'+inst.address)+'})')
        }
    }

    property var floatedForDesktops: ({})
    function setWindow(address, what, enabled) {
        dockRoot.dispatchLua('hl.dsp.window.' + what + '({ action = "' + (enabled ? 'enable' : 'disable') + '", window = "address:' + address + '" })')
    }
    function assignAllDesktops() {
        for (const inst of dockRoot.menuInstances.filter(w => !w.pinned && /^0x/.test(w.address))) {
            if (!inst.floating) dockRoot.floatedForDesktops[inst.address] = true
            dockRoot.setWindow(inst.address, 'float', true)
            dockRoot.setWindow(inst.address, 'pin', true)
        }
    }
    function assignThisDesktop() {
        for (const inst of dockRoot.menuInstances.filter(w => w.pinned)) {
            dockRoot.setWindow(inst.address, 'pin', false)
            if (dockRoot.floatedForDesktops[inst.address]) dockRoot.setWindow(inst.address, 'float', false)
            delete dockRoot.floatedForDesktops[inst.address]
        }
    }

    TahoeDockSurface {id:tahoeSurface;controller:dockRoot}

    DockMenu {controller:dockRoot;surface:tahoeSurface}
}
