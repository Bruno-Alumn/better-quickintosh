import qs.services as RenderPolicy
import qs.components
import qs.tahoedock
import QtQuick
import "../../tahoedock/AppIdentity.js" as AppIdentity
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import qs.services
import qs.components.glass

Scope {
    id: dockRoot

    readonly property int  baseIconSize: Math.round(ShellConfig.options.dockAppearance.iconSize * ShellConfig.options.dockAppearance.iconScale)
    readonly property int  dockPadH:     14
    readonly property int  dockPadV:     10
    readonly property int  dockHeight:   baseIconSize + dockPadV * 2 + 12
    readonly property int  dockRadius:   20
    readonly property int  iconSpacing:  8
    readonly property real magScale1:    ShellConfig.options.dockAppearance.magnificationEnabled ? ShellConfig.options.dockAppearance.magnification : 1.0
    readonly property real magScale2:    ShellConfig.options.dockAppearance.magnificationEnabled ? (1.0 + (ShellConfig.options.dockAppearance.magnification - 1.0) * 0.5) : 1.0
    readonly property real magScale3:    ShellConfig.options.dockAppearance.magnificationEnabled ? (1.0 + (ShellConfig.options.dockAppearance.magnification - 1.0) * 0.16) : 1.0
    readonly property int  hoverRegionH: 4

    property string activeClientKey: ""
    property string activeAppId: ""
    property string activeWindowAddress: ""
    property string _pendingFocusAddr: ""
    property bool pinned:         !ShellConfig.options.dockAppearance.hoverToReveal
    property var  clientList:     []
    property string _clientsSignature: ""
    property bool fullscreenActive: false
    property var  cycleIndex:     ({})
    property string tooltipText:    ""
    property real   tooltipCenterX: 0
    property bool   tooltipVisible: false

    property bool   menuVisible:    false
    property string menuMode:       "app"
    property real   menuX:          0
    property real   menuY:          0
    property string menuAppName:    ""
    property string menuRecentKey: ""
    property string menuGroupKey:   ""
    property string menuLaunchCmd:  ""
    property bool   menuIsPinned:   false
    property var    menuInstances:  []
    property string menuIconPath:   ""

    property bool   submenuVisible: false
    property string submenuKind:    ""
    property real   submenuX:       0
    property real   submenuY:       0

    property int  dragListId:       0
    property int  dragFromIndex:    -1
    property int  dragToIndex:      -1
    property bool reorderDragActive: false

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
        dockRoot._syncAutostartFile()
    }

    onPinnedFilesChanged: {
        if (!dockRoot._stateLoaded) return
        dockRoot.saveState()
    }

    function saveState() {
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
                address:        c.address,
                cls:            c.cls,
                title:          c.title,
                pid:            c.pid,
                ws:             c.ws,
                wsName:         c.wsName,
                w:              c.w,
                h:              c.h,
                pinned:         c.pinned,
                hidden:         c.hidden,
                focusHistoryID: c.focusHistoryID
            })
        }
        var result = []
        for (var j = 0; j < order.length; j++) {
            var grp = groups[order[j]]
            grp.instances = dockRoot._sortInstances(grp.instances)
            result.push(grp)
        }
        if(JSON.stringify(dockRoot.groupedClients)!==JSON.stringify(result))dockRoot.groupedClients = result
    }

    Process {
        id: _hyprClients
        command: (Quickshell.env("QUICKINTOSH_ISOLATED")==="1" ? ["/nix/store/3wb1qkzr90r0hwcss26kgl8ncp11pfnk-quickintosh-query/bin/quickintosh-query","--dock"] : []).concat(["/nix/store/vq4nai7cxppipd3qgirdnma27hxm0m8y-python3-3.14.7-env/bin/python3",Quickshell.shellDir+"/tahoedock/window_state.py","clients"])
        stdout: StdioCollector { id: _clientsOut }
        onExited: { dockRoot._parseClients(_clientsOut.text); if (dockRoot._queryAgain) dockRoot.queryWindows() }
    }

    Process {
        id: _hyprActive
        command: (Quickshell.env("QUICKINTOSH_ISOLATED")==="1" ? ["/nix/store/3wb1qkzr90r0hwcss26kgl8ncp11pfnk-quickintosh-query/bin/quickintosh-query","activewindow","-j"] : ["sh", "-c", "hyprctl activewindow -j 2>/dev/null"])
        stdout: StdioCollector { id: _activeOut }
        onExited: dockRoot._parseActiveWindow(_activeOut.text)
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
        id: _clipCopy
        command: ["wl-copy", ""]
    }

    Process {
        id: _autostartWrite
        command: ["true"]
    }

    Process {
        id: _stateSave
        command: ["true"]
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
                    if (data.pinnedApps && data.pinnedApps.length > 0) dockRoot.pinnedApps = data.pinnedApps
                    if (data.hiddenDestinations) dockRoot.hiddenDestinations=data.hiddenDestinations
                    if (data.pinnedFiles) dockRoot.pinnedFiles = data.pinnedFiles
                    dockRoot._launchpadSeeded = data.launchpadSeeded === true
                } catch (e) {}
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
            dockRoot._syncAutostartFile()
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

    Process {
        id: _trashEmpty
        command: ["sh", "-c", "gio trash --empty 2>/dev/null"]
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
                 "activespecial", "activespecialv2", "fullscreen", "pin"].indexOf(event.name) !== -1) {
                // Not restart(): a steady stream of events would put the refresh off for good.
                if (!_eventRefreshTimer.running) _eventRefreshTimer.start()
            } else if (event.name === "windowtitlev2" && !_titleRefreshTimer.running) {
                _titleRefreshTimer.start()
            }
        }
    }

    Timer {
        id: _postFocusTimer
        interval: 35
        repeat:   false
        onTriggered: {
            if (dockRoot._pendingFocusAddr !== "") {
                var a = dockRoot._pendingFocusAddr
                dockRoot._pendingFocusAddr = ""
                dockRoot.dispatchLua('hl.dsp.focus({ window = "address:' + a + '" })')
                dockRoot.dispatchLua('hl.dsp.window.alter_zorder({ mode = "top", window = "address:' + a + '" })')
            }
        }
    }

    Component.onCompleted: {
        dockRoot.refreshWindows()
        _stateLoad.running   = true
        if (!dockRoot.pinned) _hideTimer.restart()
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
                    cls:            c.class,
                    initialClass:   c.initialClass || "",
                    title:          c.title        || "",
                    initialTitle:   c.initialTitle || "",
                    address:        c.address,
                    pid:            c.pid,
                    ws:             c.workspace ? c.workspace.id   : -1,
                    wsName:         c.workspace ? c.workspace.name : "",
                    w:              c.size ? c.size[0] : 0,
                    h:              c.size ? c.size[1] : 0,
                    pinned:         c.pinned === true,
                    hidden:         Array.isArray(c.tags) && c.tags.some(function(t) { return t === "quickintosh-hidden" || t === "quickintosh-hidden*" }),
                    focusHistoryID: (c.focusHistoryID !== undefined && c.focusHistoryID !== null) ? Number(c.focusHistoryID) : 999999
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
            dockRoot.activeClientKey=dockRoot.windowKey(d)
            dockRoot.activeWindowAddress=String(d.address || "").toLowerCase()
            dockRoot.activeAppId=dockRoot.resolveAppId({pid:d.pid,cls:d.class,initialClass:d.initialClass,title:d.title,initialTitle:d.initialTitle}).toLowerCase()
            var wasFullscreen = dockRoot.fullscreenActive
            // A fullscreen window on another display does not cover the Dock.
            var owner = Hyprland.monitors.values.find(function(m) { return m.id === d.monitor })
            var elsewhere = owner && tahoeSurface.dockScreen && owner.name !== tahoeSurface.dockScreen.name
            dockRoot.fullscreenActive = !elsewhere && (d.fullscreen === 1 || d.fullscreen === 2)
            if (!wasFullscreen && dockRoot.fullscreenActive)
                dockRoot.closeContextMenu()
            if (!dockRoot.pinned && dockRoot.fullscreenActive && !dockRoot.menuVisible)
                _hideTimer.restart()
        } catch (e) {
            dockRoot.fullscreenActive = false
        }
    }

    function dispatchLua(expr) {
        Hyprland.dispatch(expr)
    }

    function _execToken(cmd) {
        var tokens = String(cmd || "").trim().split(/\s+/)
        for (var i = 0; i < tokens.length; i++) {
            var t = tokens[i]
            if (!t || t === "env" || t.indexOf("=") >= 0) continue
            if (t === "-u" || t === "--unset") { i++; continue }
            if (t.charAt(0) === "-") continue
            var slash = t.lastIndexOf("/")
            return (slash >= 0 ? t.slice(slash + 1) : t).toLowerCase()
        }
        return ""
    }

    function _isMinimizedOrHidden(inst) {
        if (!inst) return true
        var addr = String(inst.address || "")
        if (addr.indexOf("shell-minimized:") === 0 || addr.indexOf("finder-minimized:") === 0) return true
        var wsName = String(inst.wsName || "")
        return inst.ws < 0 || wsName.indexOf("special:") === 0
    }

    function _sortInstances(list) {
        return list.slice().sort(function(a, b) {
            var ha = dockRoot._isMinimizedOrHidden(a) ? 1 : 0
            var hb = dockRoot._isMinimizedOrHidden(b) ? 1 : 0
            if (ha !== hb) return ha - hb
            var fa = (a.focusHistoryID !== undefined && a.focusHistoryID !== null) ? Number(a.focusHistoryID) : 999999
            var fb = (b.focusHistoryID !== undefined && b.focusHistoryID !== null) ? Number(b.focusHistoryID) : 999999
            return fa - fb
        })
    }

    function focusInstance(inst) {
        if (!inst || !inst.address) return
        var addr = String(inst.address)
        if (addr.indexOf("shell-minimized:") === 0 || addr.indexOf("finder-minimized:") === 0) {
            tahoeSurface.focusWindow(addr)
            return
        }
        if (inst.wsName === "special:desktop_reveal") {
            Quickshell.execDetached(["hyprctl", "eval",
                "if MACOS_REVEAL and MACOS_REVEAL.is_active() then MACOS_REVEAL.exit(" + JSON.stringify(addr) + ") end"])
            return
        }
        var curWs = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1
        if (inst.hidden && inst.cls) {
            for (var si = 0; si < clientList.length; si++) {
                var sib = clientList[si]
                if (sib && sib.hidden && sib.cls === inst.cls && String(sib.address).toLowerCase() !== addr.toLowerCase()) {
                    if (sib.ws < 0) {
                        var sibHome = String(sib.wsName || "").indexOf("special:hidden_") === 0 && dockRoot.hiddenDestinations[sib.address] || curWs
                        dockRoot.dispatchLua('hl.dsp.window.move({ workspace = ' + sibHome + ', window = "address:' + sib.address + '", follow = false })')
                    }
                    dockRoot.dispatchLua('hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = "address:' + sib.address + '" })')
                }
            }
        }
        if (inst.wsName && inst.wsName.indexOf("special:hidden_") === 0) {
            var home = dockRoot.hiddenDestinations[addr] || curWs
            dockRoot.dispatchLua('hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = "address:' + addr + '" })')
            dockRoot.dispatchLua('hl.dsp.window.move({ workspace = ' + home + ', window = "address:' + addr + '", follow = false })')
            if (home !== curWs)
                dockRoot.dispatchLua('hl.dsp.focus({ workspace = ' + home + ' })')
        } else if (inst.ws < 0 || (inst.wsName && inst.wsName.indexOf("special:") === 0)) {
            dockRoot.dispatchLua('hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = "address:' + addr + '" })')
            dockRoot.dispatchLua('hl.dsp.window.move({ workspace = ' + curWs + ', window = "address:' + addr + '", follow = false })')
        } else if (inst.ws > 0 && inst.ws !== curWs) {
            dockRoot.dispatchLua('hl.dsp.focus({ workspace = ' + inst.ws + ' })')
        }
        dockRoot.dispatchLua('hl.dsp.focus({ window = "address:' + addr + '" })')
        dockRoot.dispatchLua('hl.dsp.window.alter_zorder({ mode = "top", window = "address:' + addr + '" })')
        dockRoot._pendingFocusAddr = addr
        _postFocusTimer.restart()
    }

    function focusWindow(address) {
        if (!address) return
        for (var i = 0; i < clientList.length; i++) {
            if (String(clientList[i].address).toLowerCase() === String(address).toLowerCase()) {
                dockRoot.focusInstance(clientList[i])
                return
            }
        }
        tahoeSurface.focusWindow(address)
    }

    function cycleWindow(groupKey, instances) {
        if (!instances || instances.length === 0) return
        var sorted = dockRoot._sortInstances(instances)
        dockRoot.focusInstance(sorted[0])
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

    function launchSettingsApp() {
        SettingsLauncher.open("")
    }

    function pinnedKey(entry) {
        if (!entry) return ""
        const channel = AppIdentity.discordKey(entry.cmd) || AppIdentity.discordKey(entry.name)
        if (channel) return channel
        var cmd = entry.cmd ? String(entry.cmd).trim().toLowerCase() : ""
        if (cmd === "__settings-app__" || (cmd === "" && entry.name === "Settings")) return "settings-app"
        if (cmd === "__launchpad__") return "launchpad"
        if (cmd === "quickintosh-finder") return "org.gnome.nautilus"
        var icon = entry.icon ? String(entry.icon).trim().toLowerCase() : ""
        if (icon.indexOf(".") > 0 && icon.indexOf("/") < 0) return icon
        var tok = dockRoot._execToken(entry.cmd)
        return tok !== "" ? tok : cmd
    }

    function pinnedMatchesAppId(entry, appId) {
        if (!entry || !appId) return false
        var id = String(appId).toLowerCase()
        var key = dockRoot.pinnedKey(entry)
        if (key !== "" && AppIdentity.same(id, key)) return true
        var tok = dockRoot._execToken(entry.cmd)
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
                result.push({
                    address:        c.address,
                    cls:            c.cls,
                    title:          c.title,
                    pid:            c.pid,
                    ws:             c.ws,
                    wsName:         c.wsName,
                    w:              c.w,
                    h:              c.h,
                    pinned:         c.pinned,
                    hidden:         c.hidden,
                    focusHistoryID: c.focusHistoryID
                })
        }
        return dockRoot._sortInstances(result)
    }

    property bool _dockReveal: true
    property bool hoverActive: false

    onPinnedChanged: {
        if (!dockRoot.pinned && !dockRoot.hoverActive) {
            _hideTimer.restart()
        } else if (dockRoot.pinned) {
            _hideTimer.stop()
            dockRoot._dockReveal = true
        }
    }

    Timer {
        id: _hideTimer
        interval: 800
        repeat:   false
        onTriggered: {
            if (!dockRoot.pinned) {
                dockRoot._dockReveal = false
                dockRoot.closeContextMenu()
            }
        }
    }

    function openContextMenu(x, y, appName, groupKey, isPinned, instances, iconPath, mode, launchCmd) {
        dockRoot.menuAppName    = appName
        dockRoot.menuGroupKey   = groupKey
        dockRoot.menuLaunchCmd  = launchCmd ? String(launchCmd) : ""
        dockRoot.menuIsPinned   = isPinned
        dockRoot.menuInstances  = instances
        dockRoot.menuIconPath   = iconPath
        dockRoot.menuMode       = mode ? mode : "app"
        dockRoot.menuX          = x
        dockRoot.menuY          = y
        dockRoot.menuVisible    = true
        dockRoot.submenuVisible = false
        if (!dockRoot.pinned) {
            _hideTimer.stop()
            dockRoot._dockReveal = true
        }
    }

    function closeContextMenu() {
        dockRoot.menuVisible    = false
        dockRoot.submenuVisible = false
        if (!dockRoot.pinned && !dockRoot.hoverActive)
            _hideTimer.restart()
    }

    function toggleKeepInDock() {
        var key  = dockRoot.menuGroupKey
        var list = dockRoot.pinnedApps.slice()
        var idx  = -1
        for (var i = 0; i < list.length; i++) {
            if (dockRoot.pinnedKey(list[i]) === key || list[i].cmd.toLowerCase() === key) { idx = i; break }
        }
        if (idx >= 0) {
            list.splice(idx, 1)
        } else {
            var de = DesktopEntries.heuristicLookup(key)
            var themeName = (de && dockRoot._isThemeName(de.icon)) ? de.icon : ""
            var cmdToPin = dockRoot.menuLaunchCmd || key
            list.push({ name: dockRoot.menuAppName, cmd: cmdToPin, icon: themeName, iconPath: dockRoot.menuIconPath, autostart: false })
        }
        dockRoot.pinnedApps = list
    }

    function _syncAutostartFile() {
        var cmdLines = []
        for (var i = 0; i < dockRoot.pinnedApps.length; i++) {
            var e = dockRoot.pinnedApps[i]
            if (e.autostart && e.cmd && dockRoot.isSafeCommand(String(e.cmd)))
                cmdLines.push('    hl.exec_cmd(' + JSON.stringify(String(e.cmd)) + ')')
        }
        var content = '-- Généré automatiquement par le Dock — ne pas éditer à la main\n' +
                      'hl.on("hyprland.start", function()\n' +
                      cmdLines.join("\n") + (cmdLines.length ? "\n" : "") +
                      'end)\n'
        var escaped = content.replace(/'/g, "'\\''")
        _autostartWrite.command = ["sh", "-c",
            "mkdir -p $HOME/.config/quickintosh/dock-autostart && printf '%s' '" + escaped +
            "' > $HOME/.config/quickintosh/dock-autostart/dock-autostart.lua"]
        _autostartWrite.running = true
    }

    function toggleAutostart() {
        var key  = dockRoot.menuGroupKey
        var list = dockRoot.pinnedApps.slice()
        for (var i = 0; i < list.length; i++) {
            if (dockRoot.pinnedKey(list[i]) === key || list[i].cmd.toLowerCase() === key) {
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

    function reorderPinnedFiles(fromIndex, toIndex) {
        if (fromIndex === toIndex || fromIndex < 0 || toIndex < 0) return
        var list = dockRoot.pinnedFiles.slice()
        if (fromIndex >= list.length || toIndex >= list.length) return
        var moved = list.splice(fromIndex, 1)[0]
        list.splice(toIndex, 0, moved)
        dockRoot.pinnedFiles = list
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

    function copyCommand() {
        if (dockRoot.menuGroupKey === "") return
        _clipCopy.command = ["wl-copy", dockRoot.menuGroupKey]
        _clipCopy.running = true
    }

    function showAllWindows() {
        var addrs = []
        for (var i = 0; i < dockRoot.menuInstances.length; i++) {
            var a = String(dockRoot.menuInstances[i].address || "")
            if (/^0x[0-9a-fA-F]+$/.test(a))
                addrs.push(JSON.stringify(a))
        }
        var arg = addrs.length > 0 ? ("{" + addrs.join(",") + "}") : "nil"
        Quickshell.execDetached(["hyprctl", "eval",
            "if MACOS_EXPOSE then MACOS_EXPOSE.enter(" + arg + ") end"])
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

    function assignAllDesktops() {
        for (var i = 0; i < dockRoot.menuInstances.length; i++) {
            if (!dockRoot.menuInstances[i].pinned) {
                var addr = String(dockRoot.menuInstances[i].address || "")
                if (!/^0x[0-9a-fA-F]+$/.test(addr)) continue
                // "enable", not "set": Hyprland reads an unknown action as toggle, which would tile a floating window.
                dockRoot.dispatchLua('hl.dsp.window.float({ action = "enable", window = "address:' + addr + '" })')
                dockRoot.dispatchLua('hl.dsp.window.pin({ window = "address:' + addr + '" })')
            }
        }
    }

    function assignThisDesktop() {
        for (var i = 0; i < dockRoot.menuInstances.length; i++) {
            if (dockRoot.menuInstances[i].pinned) {
                var addr = String(dockRoot.menuInstances[i].address || "")
                if (!/^0x[0-9a-fA-F]+$/.test(addr)) continue
                dockRoot.dispatchLua('hl.dsp.window.pin({ window = "address:' + addr + '" })')
            }
        }
    }

    TahoeDockSurface {id:tahoeSurface;controller:dockRoot}

    Loader {
        active: dockRoot.menuVisible || dockRoot.submenuVisible
        sourceComponent: Component {
            PanelWindow {
                // The menu's position is relative to the Dock's display.
                screen: tahoeSurface.dockScreen

                WlrLayershell.layer:         WlrLayer.Overlay
                WlrLayershell.namespace:     "quickshell:dock-catcher"
                // Not Exclusive: Hyprland refuses to focus the window a menu item
                // picks while an exclusive layer is mapped.
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
                Shortcut {
                    sequence: "Escape"
                    onActivated: {
                        if (dockRoot.submenuVisible) dockRoot.submenuVisible = false
                        else dockRoot.closeContextMenu()
                    }
                }

                anchors { top: true; bottom: true; left: true; right: true }
                exclusiveZone: 0
                color:         "transparent"

                BackgroundEffect.blurRegion:Region{
                    Region{item:MenuBarMetrics.glassEnabled ? _ctxMenu:null;radius:12}
                    Region{item:MenuBarMetrics.glassEnabled && _ctxSubmenu.visible ? _ctxSubmenu:null;radius:12}
                }
                mask: Region { item: _catcherArea }

                MouseArea {
                    id: _catcherArea
                    anchors.fill:    parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: dockRoot.closeContextMenu()
                }

                Rectangle {
                    id: _ctxMenu
                    visible:      dockRoot.menuVisible
                    z:            10000
                    width: MenuBarMetrics.menuWidth(_ctxCol, 204, Math.min(280, parent.width - 8))
                    height:       _ctxCol.implicitHeight + 12
                    radius:12
                    color:MenuBarMetrics.menuFill
                    border.color:MenuBarMetrics.menuBorder
                    border.width: 1
                    x: Math.max(4, Math.min(dockRoot.menuX - width / 2, parent.width - width - 4))
                    y: Math.max(38,Math.min(parent.height-height-12,dockRoot.menuY-height-45))

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                    }

                    Column {
                        id: _ctxCol
                        anchors {
                            top: parent.top; left: parent.left; right: parent.right
                            topMargin: 6; leftMargin: 6; rightMargin: 6
                        }
                        spacing: 1

                        Repeater {
                            model: dockRoot.menuMode === "app" ? dockRoot.menuInstances.slice(0, 8) : []
                            delegate: DockMenuItem {
                                required property var modelData
                                label:   (modelData.title && modelData.title !== "") ? modelData.title : dockRoot.menuAppName
                                checked: dockRoot.activeWindowAddress !== "" && String(modelData.address || "").toLowerCase() === dockRoot.activeWindowAddress
                                onHoveredIn: dockRoot.submenuVisible = false
                                onActivated: {
                                    dockRoot.focusInstance(modelData)
                                    dockRoot.closeContextMenu()
                                }
                            }
                        }

                        DockMenuDivider {
                            visible: dockRoot.menuMode === "app" && dockRoot.menuInstances.length > 0
                        }

                        DockMenuItem {
                            visible: dockRoot.menuMode === "app" && dockRoot.menuGroupKey !== "launchpad" && dockRoot.menuGroupKey !== "settings-app"
                            label:   dockRoot.menuInstances.length > 0 ? I18n.tr("New Window") : I18n.tr("Open")
                            onHoveredIn: dockRoot.submenuVisible = false
                            onActivated: {
                                tahoeSurface.launchNewWindow(dockRoot.menuLaunchCmd, dockRoot.menuGroupKey)
                                dockRoot.closeContextMenu()
                            }
                        }

                        DockMenuDivider {
                            visible: dockRoot.menuMode === "app" && dockRoot.menuGroupKey !== "launchpad" && dockRoot.menuGroupKey !== "settings-app"
                        }

                        DockMenuItem {
                            visible:dockRoot.menuRecentKey !== ""
                            label:I18n.tr("Remove from Recents")
                            onHoveredIn: dockRoot.submenuVisible = false
                            onActivated:{tahoeSurface.removeRecent(dockRoot.menuRecentKey,dockRoot.menuAppName,false);dockRoot.closeContextMenu()}
                        }
                        DockMenuItem {
                            visible:dockRoot.menuRecentKey !== ""
                            label:I18n.tr("Never Show in Recents")
                            onHoveredIn: dockRoot.submenuVisible = false
                            onActivated:{tahoeSurface.removeRecent(dockRoot.menuRecentKey,dockRoot.menuAppName,true);dockRoot.closeContextMenu()}
                        }
                        DockMenuDivider {visible:dockRoot.menuRecentKey !== ""}
                        DockMenuItem {
                            id: _optionsItem
                            visible:    dockRoot.menuMode === "app"
                            label:      I18n.tr("Options")
                            hasSubmenu: true
                            onHoveredIn: {
                                var pt = _optionsItem.mapToItem(null, 0, 0)
                                dockRoot.submenuY    = pt.y - 6
                                dockRoot.submenuKind = "options"
                                dockRoot.submenuVisible = true
                            }
                        }

                        DockMenuDivider { visible: dockRoot.menuMode === "app" && dockRoot.menuInstances.length > 0 }

                        DockMenuItem {
                            visible: dockRoot.menuMode === "app" && dockRoot.menuInstances.length > 0
                            label:   I18n.tr("Afficher toutes les fenêtres")
                            enabled: dockRoot.menuInstances.length > 0
                            onHoveredIn: dockRoot.submenuVisible = false
                            onActivated: {
                                dockRoot.showAllWindows()
                                dockRoot.closeContextMenu()
                            }
                        }

                        DockMenuItem {
                            id: _hideItem
                            visible: dockRoot.menuMode === "app" && dockRoot.menuInstances.length > 0
                            property bool _isHidden: dockRoot.menuInstances.length > 0 &&
                                                      dockRoot.menuInstances.every(inst => inst.hidden === true ||
                                                          inst.wsName === "special:" + dockRoot.hiddenWorkspaceName(dockRoot.menuGroupKey))
                            label:   _hideItem._isHidden ? I18n.tr("Afficher") : I18n.tr("Masquer")
                            enabled: dockRoot.menuInstances.length > 0
                            onHoveredIn: dockRoot.submenuVisible = false
                            onActivated: {
                                if (_hideItem._isHidden)
                                    dockRoot.unhideWindows()
                                else
                                    dockRoot.hideWindows()
                                dockRoot.closeContextMenu()
                            }
                        }

                        DockMenuItem {
                            visible:     dockRoot.menuMode === "app" && dockRoot.menuInstances.length > 0
                            label:       I18n.tr("Quitter")
                            enabled:     dockRoot.menuInstances.length > 0
                            destructive: true
                            onHoveredIn: dockRoot.submenuVisible = false
                            onActivated: {
                                dockRoot.quitWindows()
                                dockRoot.closeContextMenu()
                            }
                        }

                        DockMenuDivider { visible: dockRoot.menuMode === "app" && dockRoot.menuInstances.length > 0 }

                        DockMenuItem {
                            id: _assignItem
                            visible:    dockRoot.menuMode === "app" && dockRoot.menuInstances.length > 0
                            label:      I18n.tr("Assigner à")
                            hasSubmenu: true
                            enabled:    dockRoot.menuInstances.length > 0
                            onHoveredIn: {
                                var pt = _assignItem.mapToItem(null, 0, 0)
                                dockRoot.submenuY    = pt.y - 6
                                dockRoot.submenuKind = "assign"
                                dockRoot.submenuVisible = true
                            }
                        }

                        DockMenuItem {
                            visible: dockRoot.menuMode === "file"
                            label:   I18n.tr("Ouvrir")
                            onHoveredIn: dockRoot.submenuVisible = false
                            onActivated: {
                                Quickshell.execDetached(["xdg-open", dockRoot.menuGroupKey])
                                dockRoot.closeContextMenu()
                            }
                        }

                        DockMenuItem {
                            visible: dockRoot.menuMode === "file"
                            label:   I18n.tr("Copier le chemin")
                            onHoveredIn: dockRoot.submenuVisible = false
                            onActivated: {
                                dockRoot.copyCommand()
                                dockRoot.closeContextMenu()
                            }
                        }

                        DockMenuDivider { visible: dockRoot.menuMode === "file" }

                        DockMenuItem {
                            visible:     dockRoot.menuMode === "file"
                            label:       I18n.tr("Retirer du Dock")
                            destructive: true
                            onHoveredIn: dockRoot.submenuVisible = false
                            onActivated: {
                                dockRoot.unpinFile(dockRoot.menuGroupKey)
                                dockRoot.closeContextMenu()
                            }
                        }

                        DockMenuItem {
                            visible: dockRoot.menuMode === "trash"
                            label:   I18n.tr("Ouvrir la corbeille")
                            onHoveredIn: dockRoot.submenuVisible = false
                            onActivated: {
                                Quickshell.execDetached(["quickintosh-finder", "trash:///"])
                                dockRoot.closeContextMenu()
                            }
                        }

                        DockMenuItem {
                            visible:dockRoot.menuMode === "trash"
                            label:I18n.tr("Remove from Dock")
                            onActivated:{ShellConfig.options.dockAppearance.showTrash=false;dockRoot.closeContextMenu()}
                        }
                        DockMenuDivider { visible: dockRoot.menuMode === "trash" }

                        DockMenuItem {
                            visible:     dockRoot.menuMode === "trash"
                            label:       I18n.tr("Vider la corbeille")
                            destructive: true
                            onHoveredIn: dockRoot.submenuVisible = false
                            onActivated: {
                                dockRoot.emptyTrash()
                                dockRoot.closeContextMenu()
                            }
                        }
                    }
                }

                Rectangle {
                    id: _ctxSubmenu
                    visible:      dockRoot.submenuVisible
                    z:            10001
                    width: MenuBarMetrics.menuWidth(_subCol,192,parent.width-8)
                    height:       _subCol.implicitHeight + 12
                    radius:12
                    color:MenuBarMetrics.menuFill
                    border.color:MenuBarMetrics.menuBorder
                    border.width: 1
                    x: {
                        var rightX = _ctxMenu.x + _ctxMenu.width + 6
                        if (rightX + width <= parent.width - 4) return rightX
                        return Math.max(4, _ctxMenu.x - width - 6)
                    }
                    y: Math.max(4, Math.min(dockRoot.submenuY, parent.height - height - 4))

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                    }

                    Column {
                        id: _subCol
                        anchors {
                            top: parent.top; left: parent.left; right: parent.right
                            topMargin: 6; leftMargin: 6; rightMargin: 6
                        }
                        spacing: 1

                        DockMenuItem {
                            visible: dockRoot.submenuKind === "options"
                            height:  visible ? 26 : 0
                            label:   dockRoot.menuIsPinned ? I18n.tr("Retirer du Dock") : I18n.tr("Garder dans le Dock")
                            checked: dockRoot.menuIsPinned
                            onActivated: {
                                dockRoot.toggleKeepInDock()
                                dockRoot.closeContextMenu()
                            }
                        }

                        DockMenuItem {
                            id: _autostartItem
                            visible: dockRoot.submenuKind === "options"
                            height:  visible ? 26 : 0
                            property bool _isAutostart: {
                                for (var i = 0; i < dockRoot.pinnedApps.length; i++) {
                                    if (dockRoot.pinnedKey(dockRoot.pinnedApps[i]) === dockRoot.menuGroupKey ||
                                        dockRoot.pinnedApps[i].cmd.toLowerCase() === dockRoot.menuGroupKey)
                                        return !!dockRoot.pinnedApps[i].autostart
                                }
                                return false
                            }
                            label:   I18n.tr("Ouvrir à la connexion")
                            checked: _autostartItem._isAutostart
                            enabled: dockRoot.menuIsPinned && dockRoot.menuGroupKey !== ""
                            onActivated: {
                                dockRoot.toggleAutostart()
                                dockRoot.closeContextMenu()
                            }
                        }

                        DockMenuItem {
                            visible: dockRoot.submenuKind === "assign"
                            height:  visible ? 26 : 0
                            label:   I18n.tr("Tous les bureaux")
                            checked: dockRoot.menuInstances.length > 0 && dockRoot.menuInstances[0].pinned === true
                            onActivated: {
                                dockRoot.assignAllDesktops()
                                dockRoot.closeContextMenu()
                            }
                        }

                        DockMenuItem {
                            visible: dockRoot.submenuKind === "assign"
                            height:  visible ? 26 : 0
                            label:   I18n.tr("Ce bureau")
                            checked: !(dockRoot.menuInstances.length > 0 && dockRoot.menuInstances[0].pinned === true)
                            onActivated: {
                                dockRoot.assignThisDesktop()
                                dockRoot.closeContextMenu()
                            }
                        }
                    }
                }
            }
        }
    }

    component DockMenuItem: Item {
        id: menuItem
        implicitWidth: labelMetrics.advanceWidth + 48
        TextMetrics{id:labelMetrics;text:menuItem.label;font.pixelSize:13}
        GalleryPngIcon{
            anchors.right:parent.right;anchors.rightMargin:8;anchors.verticalCenter:parent.verticalCenter
            visible:menuItem.checked;size:14;iconName:"check"
            foreground:_mi.containsMouse && menuItem.enabled ? Theme.onAccent:Theme.textPrimary
        }

        property string label:       ""
        property bool   hasSubmenu:  false
        property bool   enabled:     true
        property bool   destructive: false
        property bool   checked:     false

        signal activated()
        signal hoveredIn()

        width:  parent ? parent.width : 190
        height: visible ? 26 : 0

        Rectangle {
            anchors.fill: parent
            radius:       6
            color:        _mi.containsMouse && menuItem.enabled ? MenuBarMetrics.menuHighlight : "transparent"
        }

        Text {
            anchors {
                left:           parent.left
                leftMargin:     10
                right:          parent.right
                rightMargin:    menuItem.hasSubmenu || menuItem.checked ? 24 : 10
                verticalCenter: parent.verticalCenter
            }
            elide:          Text.ElideRight
            text:           menuItem.label
            color:          menuItem.enabled ? (_mi.containsMouse ? Theme.onAccent:menuItem.destructive ? (Theme.isLight ? "#d70015":"#ff6b6b"):Theme.textPrimary) : Theme.textSecondary
            font.pixelSize: 13
            renderType:     Text.NativeRendering
        }

        Text {
            visible: menuItem.hasSubmenu
            anchors {
                right:          parent.right
                rightMargin:    8
                verticalCenter: parent.verticalCenter
            }
            text:           I18n.tr("›")
            color:          _mi.containsMouse && menuItem.enabled ? Theme.onAccent:Theme.textSecondary
            font.pixelSize: 14
            renderType:     Text.NativeRendering
        }

        MouseArea {
            id: _mi
            anchors.fill: parent
            hoverEnabled: true
            enabled:      menuItem.enabled
            cursorShape:  Qt.PointingHandCursor
            onClicked: if (!menuItem.hasSubmenu) menuItem.activated()
            onContainsMouseChanged: if (containsMouse) menuItem.hoveredIn()
        }
    }

    component DockMenuDivider: Item {
        width:  parent ? parent.width : 190
        height: visible ? 9 : 0

        Rectangle {
            anchors {
                left:           parent.left
                right:          parent.right
                verticalCenter: parent.verticalCenter
            }
            height: 1
            color:  Theme.separator
        }
    }

    component DockIcon: Item {
        id: iconItem

        property string appName:       ""
        property string appCmd:        ""
        property string appIconPath:   ""
        property int    instanceCount: 0
        property int    iconIndex:     0
        property int    totalIcons:    1
        property bool   dockHovered:   false
        property real   mouseXInDock:  0
        property Item   tooltipTarget: null
        property Item   menuTarget:    null
        property string groupKey:      ""
        property bool   isPinnedApp:   false
        property var    instances:     []
        property string menuMode:      "app"
        property real   menuYOffset:   0
        property bool   reorderable:   false
        property int    orderIndex:    -1
        property int    dragGroupId:   0
        property int    maxOrderIndex: 0

        readonly property int _visualShiftSlots: {
            if (!iconItem.reorderable || dockRoot.dragListId !== iconItem.dragGroupId || dockRoot.dragFromIndex < 0)
                return 0
            var from = dockRoot.dragFromIndex
            var to   = dockRoot.dragToIndex
            var idx  = iconItem.orderIndex
            if (idx === from) return to - from
            if (from < to && idx > from && idx <= to) return -1
            if (from > to && idx >= to && idx < from) return 1
            return 0
        }

        transform: Translate {
            x: iconItem._visualShiftSlots * (dockRoot.baseIconSize + dockRoot.iconSpacing)
        }

        z: (iconItem.reorderable && dockRoot.dragListId === iconItem.dragGroupId &&
            dockRoot.dragFromIndex === iconItem.orderIndex && dockRoot.dragFromIndex >= 0) ? 100 : 0

        signal clicked()
        signal reorderRequested(int fromIndex, int toIndex)

        readonly property real iconCenterX: x + dockRoot.baseIconSize / 2
        readonly property real slotWidth:   dockRoot.baseIconSize + dockRoot.iconSpacing
        readonly property real distSlots: {
            if (!dockHovered) return 999
            return Math.abs(mouseXInDock - iconCenterX) / slotWidth
        }
        readonly property real magFactor: {
            if (dockRoot.reorderDragActive) return 1.0
            if (!dockHovered) return 1.0
            var d       = distSlots
            var maxDist = 2.6
            if (d >= maxDist) return 1.0
            var t       = d / maxDist
            var falloff = (Math.cos(t * Math.PI) + 1) / 2
            return 1.0 + falloff * (dockRoot.magScale1 - 1.0)
        }

        width:  dockRoot.baseIconSize * magFactor
        height: dockRoot.baseIconSize + 14

        Behavior on width {
            NumberAnimation { duration:RenderPolicy.ShellMotion.duration(90); easing.type: Easing.OutQuad }
        }

        Behavior on x {
            enabled: !_iconMa.pressed
            NumberAnimation { duration:RenderPolicy.ShellMotion.duration(220); easing.type: Easing.OutCubic }
        }

        Item {
            id: _iconContainer
            anchors {
                bottom:           parent.bottom
                bottomMargin:     12 + (iconItem.magFactor - 1) * 34
                horizontalCenter: parent.horizontalCenter
            }
            width:           dockRoot.baseIconSize
            height:          dockRoot.baseIconSize
            transformOrigin: Item.Bottom
            scale:           iconItem.magFactor

            Behavior on anchors.bottomMargin {
                NumberAnimation { duration:RenderPolicy.ShellMotion.duration(90); easing.type: Easing.OutQuad }
            }

            Behavior on scale {
                NumberAnimation { duration:RenderPolicy.ShellMotion.duration(90); easing.type: Easing.OutQuad }
            }

            Image {
                id: _iconImg
                anchors.fill:    parent
                anchors.margins: -ShellConfig.options.dockAppearance.iconOverflow
                source:          LayeredIcons.resolve(iconItem.appIconPath,iconItem.groupKey || iconItem.appName,true)
                fillMode:        Image.PreserveAspectFit
                sourceSize:      Qt.size(256, 256)
                smooth:          true
                mipmap:          true
                antialiasing:    true
                visible:         status === Image.Ready && source !== ""
                layer.enabled:false
                layer.effect:IconTreatment{}
            }

            Rectangle {
                anchors.fill:    parent
                anchors.margins: 2
                radius:          14
                visible:         !_iconImg.visible
                color: {
                    var pal = ["#FF6B6B","#FF9F43","#FECA57","#48DBFB",
                               "#1DD1A1","#54A0FF","#5F27CD","#FF9FF3","#00D2D3","#C8D6E5"]
                    var idx = 0
                    for (var i = 0; i < iconItem.appName.length; i++)
                        idx = (idx + iconItem.appName.charCodeAt(i)) % pal.length
                    return pal[idx]
                }
                Text {
                    anchors.centerIn: parent
                    text:             iconItem.appName.length > 0
                                      ? iconItem.appName[0].toUpperCase() : "?"
                    color: Theme.ink(parent, false)
                    font.pixelSize:   22
                    font.weight:      Font.Bold
                    renderType:       Text.NativeRendering
                }
            }

            Rectangle {
                anchors.fill:    parent
                anchors.margins: 2
                radius:          14
                color:           "#28ffffff"
                visible:         _iconMa.containsMouse
            }

            MouseArea {
                id: _iconMa
                property bool _dragArmed: false
                anchors.fill:    parent
                hoverEnabled:    true
                cursorShape:     Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton
                property real _pressLocalX:    0
                property int  _dragStartIndex: -1
                property real _appliedOffsetPx: 0
                onClicked: iconItem.clicked()
                onPressed: function(mouse) {
                    _dragArmed       = false
                    _pressLocalX     = mouse.x
                    _dragStartIndex  = iconItem.orderIndex
                    _appliedOffsetPx = 0
                }
                onCanceled: {
                    _dragArmed = false
                    dockRoot.reorderDragActive = false
                    dockRoot.dragListId        = 0
                    dockRoot.dragFromIndex     = -1
                    dockRoot.dragToIndex       = -1
                }
                onPositionChanged: function(mouse) {
                    if (!iconItem.reorderable || !pressed) return
                    if (!_dragArmed) {
                        if (Math.abs(mouse.x - _pressLocalX) < 6) return
                        _dragArmed = true
                        dockRoot.reorderDragActive = true
                        dockRoot.dragListId        = iconItem.dragGroupId
                        dockRoot.dragFromIndex      = _dragStartIndex
                        dockRoot.dragToIndex        = _dragStartIndex
                    }
                    var correctedX  = mouse.x + _appliedOffsetPx
                    var deltaX      = correctedX - _pressLocalX
                    var rawSlots    = deltaX / iconItem.slotWidth
                    var currentSlots = dockRoot.dragToIndex - _dragStartIndex
                    var margin      = 0.18
                    var newSlots    = currentSlots
                    if (rawSlots > currentSlots + 0.5 + margin || rawSlots < currentSlots - 0.5 - margin)
                        newSlots = Math.round(rawSlots)
                    var rawTarget  = _dragStartIndex + newSlots
                    var clamped    = Math.max(0, Math.min(rawTarget, iconItem.maxOrderIndex))
                    dockRoot.dragToIndex = clamped
                    _appliedOffsetPx = (clamped - _dragStartIndex) * iconItem.slotWidth
                }
                onReleased: function(mouse) {
                    var doReorder = _dragArmed && iconItem.reorderable && dockRoot.dragToIndex !== _dragStartIndex
                    var fromIdx   = _dragStartIndex
                    var toIdx     = dockRoot.dragToIndex
                    var groupId   = iconItem.dragGroupId
                    _dragArmed = false
                    dockRoot.reorderDragActive = false
                    dockRoot.dragListId        = 0
                    dockRoot.dragFromIndex     = -1
                    dockRoot.dragToIndex       = -1
                    if (doReorder) {
                        Qt.callLater(function() {
                            if (groupId === 1) dockRoot.reorderPinnedApps(fromIdx, toIdx)
                            else if (groupId === 2) dockRoot.reorderPinnedFiles(fromIdx, toIdx)
                        })
                    }
                }
                onContainsMouseChanged: {
                    if (containsMouse) {
                        _tipDelay.restart()
                    } else {
                        _tipDelay.stop()
                        dockRoot.tooltipVisible = false
                    }
                }
            }

            MouseArea {
                id: _iconMaRight
                anchors.fill:    parent
                acceptedButtons: Qt.RightButton
                cursorShape:     Qt.PointingHandCursor
                onClicked: {
                    var pt = iconItem.mapToItem(null, iconItem.width / 2, 0)
                    dockRoot.openContextMenu(pt.x, pt.y + iconItem.menuYOffset, iconItem.appName, iconItem.groupKey,
                                              iconItem.isPinnedApp, iconItem.instances, iconItem.appIconPath,
                                              iconItem.menuMode)
                }
            }

            Timer {
                id: _tipDelay
                interval: 500
                repeat:   false
                onTriggered: {
                    if (iconItem.tooltipTarget) {
                        var pt = iconItem.mapToItem(iconItem.tooltipTarget,
                                                    iconItem.width / 2, 0)
                        dockRoot.tooltipCenterX = pt.x
                    }
                    dockRoot.tooltipText = iconItem.instanceCount > 1
                        ? iconItem.appName + "  (" + iconItem.instanceCount + ")"
                        : iconItem.appName
                    dockRoot.tooltipVisible = true
                }
            }
        }

        Row {
            anchors {
                bottom:           parent.bottom
                horizontalCenter: parent.horizontalCenter
                bottomMargin:     1
            }
            spacing: 3
            visible: iconItem.instanceCount > 0
            Repeater {
                model: Math.min(iconItem.instanceCount, 4)
                delegate: Rectangle {
                    width: 5; height: 5; radius: 2.5
                    color: Theme.pick(Theme.textPrimary, "#e8e8e8"); opacity: 0.88
                }
            }
        }
    }
}
