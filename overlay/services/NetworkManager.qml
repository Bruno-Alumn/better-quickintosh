pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick

Singleton {
    id: root

    reloadableId: "network"

    readonly property list<AccessPoint> realNetworks: []
    readonly property list<AccessPoint> realKnown: []
    property bool radioEnabled: false
    property bool adapterPresent: false
    onAdapterPresentChanged: if (adapterPresent) refreshKnownNetworks()
    property string preview: ""
    readonly property bool simulating: preview !== ""
    onSimulatingChanged: if (!simulating) radioCheck.restart() // signals were ignored meanwhile
    readonly property bool wifiAvailable: simulating || adapterPresent
    // nmcli monitor can miss radio changes when there is no Wi-Fi device.
    // Both shell processes follow NetworkManager's system bus directly. The
    // monitor also reports the service itself when either of them restarts.
    Process {
        id: radioEvents
        running: true
        command: ["setpriv", "--pdeathsig", "TERM", "gdbus", "monitor", "--system", "--dest", "org.freedesktop.NetworkManager",
                  "--object-path", "/org/freedesktop/NetworkManager"]
        environment: ({ LC_ALL: "C" })
        stdout: SplitParser {
            onRead: line => {
                if (root.simulating) return
                if (line.includes("PropertiesChanged") && line.includes("'WirelessEnabled'")) {
                    const value = line.match(/'WirelessEnabled': <(true|false)>/)
                    if (value) root.radioEnabled = value[1] === "true"
                    radioCheck.restart()
                } else if (line.includes(" is owned by ")) radioCheck.restart()
            }
        }
        onExited: radioReconnect.restart()
    }
    Timer {
        id: radioReconnect
        interval: 3000
        onTriggered: { interval = Math.min(60000, interval * 2); radioEvents.running = true }
    }
    Timer { interval: 60000; running: radioEvents.running; onTriggered: radioReconnect.interval = 3000 }
    Timer {
        id: radioCheck
        interval: 50
        onTriggered: Wired.refresh()
    }
    readonly property bool wifiEnabled: simulating ? preview !== "off" : radioEnabled
    readonly property list<AccessPoint> networks: !wifiEnabled || !wifiAvailable ? [] : simulating ? samples : realNetworks
    readonly property list<AccessPoint> networksKnown: !wifiEnabled || !wifiAvailable ? [] : simulating ? samples : realKnown
    readonly property string emptyMessage: {
        if (!wifiEnabled) return I18n.tr("Wi-Fi désactivé")
        if (!wifiAvailable) return I18n.tr("Aucune carte Wi-Fi disponible")
        if (scanning || !_getNetworks.scanned) return I18n.tr("Scanning…")
        return I18n.tr("No networks found")
    }
    readonly property list<AccessPoint> samples: [
        AccessPoint { lastIpcObject: root.sample("Casa_5G", 95) },
        AccessPoint { lastIpcObject: root.sample("Casa_2.4G", 78) },
        AccessPoint { lastIpcObject: root.sample("Visitantes", 54) },
        AccessPoint { lastIpcObject: root.sample("Apartamento_302", 28) }
    ]
    function sample(name, strength) {
        return {ssid:name, strength:strength, active:preview === name}
    }
    FileView {
        id: demo
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/quickintosh-wifi-demo"
        blockLoading: true
        watchChanges: true
        onFileChanged: reload()
        onLoadFailed: root.preview = ""
        onLoaded: {
            const name = text().trim()
            root.preview = ["off","idle"].includes(name) || root.samples.some(n => n.ssid === name) ? name : ""
        }
    }
    function selectPreview(name) {
        if (!simulating) return
        preview = name
        demo.setText(name + "\n")
    }
    readonly property AccessPoint active:              networks.find(function(n) { return n.active }) || null
    property string primaryLinkKind: "offline"
    readonly property bool scanning:                   _rescanBackground.running
    readonly property bool busy:                       _connect.running
                                                         || _connectFresh.running
                                                         || _disconnect.running
                                                         || _cleanup.running
                                                         || _forgetProfile.running

    readonly property bool   ethernetConnected: _ethernetInterface !== ""
    property string _ethernetInterface: ""
    property string _ethernetConnectionName: ""

    property string _pendingSSID: ""
    property bool   _hadProfile:  false
    property bool   _timedOut:    false
    property var    failures:     ({})

    readonly property string _findScript:
        "nmcli -t -f UUID,TYPE connection show | while IFS=: read -r u t; do " +
        "[ \"$t\" = 802-11-wireless ] || continue; " +
        "s=$(nmcli -e no -g 802-11-wireless.ssid connection show uuid \"$u\" 2>/dev/null); " +
        "[ \"$s\" = \"$LK_SSID\" ] && echo \"$u\"; done"

    readonly property string _deleteScript:
        _findScript + " | while read -r u; do nmcli connection delete uuid \"$u\" >/dev/null 2>&1; done; " +
        "[ -z \"$(" + _findScript + ")\" ]"

    readonly property string _upScript:
        "u=$(" + _findScript + " | head -n1); " +
        "if [ -n \"$u\" ]; then exec nmcli --wait 25 connection up uuid \"$u\"; fi; " +
        "exec nmcli --wait 25 device wifi connect \"$LK_SSID\" $LK_HIDDEN"

    readonly property string _downScript:
        "u=$(" + _findScript + " | head -n1); " +
        "if [ -n \"$u\" ]; then exec nmcli connection down uuid \"$u\"; fi; " +
        "exec nmcli connection down \"$LK_SSID\""

    readonly property string _freshScript:
        // The saved profile goes when the new password has worked, not before. "n" names the new one meanwhile:
        // under the name of the network, nmcli would write the password into the saved one.
        // First what an attempt left that was killed.
        "nmcli -e no -g NAME connection show | while IFS= read -r c; do case \"$c\" in \"$LK_SSID (new \"*) nmcli connection delete id \"$c\" >/dev/null 2>&1 ;; esac; done; " +
        "old=\" $(echo $(" + _findScript + ")) \"; n=\"$LK_SSID (new $$)\"; " +
        "drop() { for u in $(" + _findScript + "); do case \"$old\" in *\" $u \"*) ;; *) nmcli connection delete uuid \"$u\" >/dev/null 2>&1 ;; esac; done; }; " +
        "trap 'kill \"$p\" 2>/dev/null; drop; exit 143' TERM HUP INT; " +
        "nmcli --wait 25 device wifi connect \"$LK_SSID\" password \"$LK_PW\" name \"$n\" $LK_HIDDEN & p=$!; wait \"$p\"; rc=$?; " +
        "if [ \"$rc\" != 0 ]; then drop; exit \"$rc\"; fi; " +
        "for u in $old; do nmcli connection delete uuid \"$u\" >/dev/null 2>&1; done; " +
        "nmcli connection modify id \"$n\" connection.id \"$LK_SSID\" >/dev/null 2>&1; exit 0"

    function failureMessage(ssid) {
        return ssid ? (root.failures[ssid] || "") : ""
    }

    function _setFailure(ssid, message) {
        if (!ssid) return
        var next = Object.assign({}, root.failures)
        if (message) next[ssid] = message
        else delete next[ssid]
        root.failures = next
    }

    property string detailsSSID:       ""
    property string detailsIPv4Method: ""
    property string detailsIPv4:       ""
    property string detailsSubnet:     ""
    property string detailsRouter:     ""
    property string detailsIPv6Method: ""
    property string detailsIPv6:       ""
    property bool   detailsLoading:    false

    function fetchConnectionDetails(ssid) {
        if (simulating) return undefined
        if (!ssid) return
        root.detailsSSID    = ssid
        const profile = root.savedWifi.find(p => p.ssid === ssid && p.active)
        root.detailsLoading = true
        const show = "nmcli -t -f IP4.ADDRESS,IP4.GATEWAY,ipv4.method,IP6.ADDRESS,ipv6.method connection show uuid \"$u\""
        _connDetails.environment = ({ LANG: "C", LC_ALL: "C", LK_SSID: ssid, LK_UUID: profile?.uuid || "" })
        _connDetails.command = ["sh", "-c", "u=$LK_UUID; [ -n \"$u\" ] || u=$(" + root._findScript + " | head -n1); [ -n \"$u\" ] || exit 0; exec " + show]
        _connDetails.running = true
    }

    function clearConnectionDetails() {
        root.detailsSSID       = ""
        root.detailsIPv4Method = ""
        root.detailsIPv4       = ""
        root.detailsSubnet     = ""
        root.detailsRouter     = ""
        root.detailsIPv6Method = ""
        root.detailsIPv6       = ""
    }

    function renewDhcpLease(ssid) {
        if (simulating) return undefined
        if (!ssid) return
        _dhcpRenew.environment = ({ LANG: "C", LC_ALL: "C", LK_SSID: ssid })
        _dhcpRenew.command = ["sh", "-c", "u=$(" + root._findScript + " | head -n1); [ -n \"$u\" ] || exit 1; " +
            "nmcli connection down uuid \"$u\"; exec nmcli connection up uuid \"$u\""]
        _dhcpRenew.running = true
    }

    Process {
        id: _dhcpRenew
        onExited: {
            if (root.detailsSSID) root.fetchConnectionDetails(root.detailsSSID)
        }
    }

    Process {
        id: _connDetails
        environment: ({ LANG: "C", LC_ALL: "C" })
        stdout: StdioCollector {
            onStreamFinished: {
                // Read by name: unset fields are left out, and addresses can repeat.
                var fields = {}
                text.split("\n").forEach(function(line) {
                    var at = line.indexOf(":")
                    if (at < 0) return
                    var key = line.slice(0, at).replace(/\[\d+\]$/, "")
                    if (!fields[key]) fields[key] = line.slice(at + 1).replace(/\\([:\\])/g, "$1").trim()
                })
                var addr4   = fields["IP4.ADDRESS"] || ""
                var gw4     = fields["IP4.GATEWAY"] || ""
                var method4 = fields["ipv4.method"] || ""
                var addr6   = fields["IP6.ADDRESS"] || ""
                var method6 = fields["ipv6.method"] || ""

                var ipPart = addr4.split("/")
                root.detailsIPv4       = ipPart[0] || ""
                root.detailsSubnet     = ipPart.length > 1 ? _prefixToNetmask(parseInt(ipPart[1])) : ""
                root.detailsRouter     = gw4
                root.detailsIPv4Method = method4 === "auto" ? I18n.tr("Using DHCP") : method4
                root.detailsIPv6       = addr6.split("/")[0] || ""
                root.detailsIPv6Method = method6 === "auto" ? I18n.tr("Automatically") : method6

                root.detailsLoading = false
            }
        }
    }

    function _prefixToNetmask(prefix) {
        if (isNaN(prefix) || prefix < 0 || prefix > 32) return ""
        var mask = []
        for (var i = 0; i < 4; i++) {
            var n = Math.min(8, Math.max(0, prefix - i * 8))
            mask.push(256 - Math.pow(2, 8 - n))
        }
        return mask.join(".")
    }

    signal connectionFailed(string ssid, string reason, string message)
    signal passwordRequired(string ssid)
    signal attemptEnded(string ssid, string message)

    function _classify(raw, timedOut) {
        if (timedOut)
            return { reason: "timeout", message: I18n.tr("La connexion a expiré : le routeur ne répond pas") }
        var t = (raw || "").toLowerCase()
        if (t.indexOf("802-11-wireless-security.psk") !== -1)
            return { reason: "password", message: I18n.tr("Mot de passe invalide (8 à 63 caractères)") }
        if (t.indexOf("wi-fi is disabled") !== -1 || t.indexOf("wireless is disabled") !== -1 || t.indexOf("rfkill") !== -1)
            return { reason: "radio", message: I18n.tr("Le Wi-Fi est désactivé") }
        if (t.indexOf("no wi-fi device") !== -1 || t.indexOf("no suitable device") !== -1 || t.indexOf("not ready") !== -1)
            return { reason: "device", message: I18n.tr("Aucune carte Wi-Fi disponible") }
        if (t.indexOf("not authorized") !== -1 || t.indexOf("insufficient privileges") !== -1 || t.indexOf("permission") !== -1)
            return { reason: "denied", message: I18n.tr("Permission refusée par NetworkManager") }
        if (t.indexOf("no network with ssid") !== -1 || t.indexOf("could not be found") !== -1)
            return { reason: "notfound", message: I18n.tr("Réseau introuvable ou hors de portée") }
        if (t.indexOf("ip configuration") !== -1 || t.indexOf("dhcp") !== -1)
            return { reason: "dhcp", message: I18n.tr("Connecté au routeur mais aucune adresse IP attribuée (DHCP)") }
        if (t.indexOf("secrets were required") !== -1 || t.indexOf("no secrets") !== -1
            || t.indexOf("supplicant took too long") !== -1 || t.indexOf("authenticat") !== -1)
            return { reason: "password", message: I18n.tr("Mot de passe incorrect, réessayez") }
        if (t.indexOf("timeout expired") !== -1 || t.indexOf("timed out") !== -1 || t.indexOf("took too long") !== -1)
            return { reason: "timeout", message: I18n.tr("La connexion a expiré : le routeur ne répond pas") }
        var lines = (raw || "").split("\n")
        var line = ""
        for (var i = 0; i < lines.length; i++) {
            var l = lines[i].replace(/^\s*(Error|Erreur)\s*:\s*/i, "").trim()
            if (l) { line = l; break }
        }
        if (line.length > 120) line = line.substring(0, 117) + "…"
        return { reason: "unknown",
                 message: line ? I18n.tr("Échec de la connexion : ") + line : I18n.tr("Échec de la connexion (cause inconnue)") }
    }

    function _finishAttempt(exitCode, errText) {
        var ssid = root._pendingSSID
        _connectTimeoutTimer.stop()
        root._pendingSSID = ""
        if (exitCode === 0) {
            root._timedOut = false
            root._setFailure(ssid, "")
        } else {
            var f = root._classify(errText, root._timedOut)
            root._timedOut = false
            var passwordCause = f.reason === "password"
            // Only undo what this attempt created: a saved network stays saved.
            if (ssid && !root._hadProfile) {
                _cleanup.environment = ({ LANG: "C", LC_ALL: "C", LK_SSID: ssid })
                _cleanup.running = true
            }
            root._setFailure(ssid, f.message)
            if (passwordCause) root.passwordRequired(ssid)
            else root.connectionFailed(ssid, f.reason, f.message)
        }
        root.attemptEnded(ssid, root.failureMessage(ssid))
        _getNetworks.running = true
        root.refreshKnownNetworks()
    }

    function enableWifi(enabled) {
        if (simulating) return selectPreview(enabled ? "Casa_5G" : "off")
        if (_enableWifi.running) return
        _enableWifi.command = ["nmcli", "radio", "wifi", enabled ? "on" : "off"]
        _enableWifi.running = true
    }

    function connectToNetwork(ssid, password) {
        if (simulating) return selectPreview(ssid)
        if (!ssid || _connect.running || _connectFresh.running) return
        root._pendingSSID = ssid
        root._timedOut    = false
        root._setFailure(ssid, "")
        _connectTimeoutTimer.restart()
        // nmcli finds one that does not broadcast its name only when told so.
        const hidden = root.realNetworks.some(n => n.ssid === ssid) ? "" : "hidden yes"

        if (password === "") {
            // Without the list of profiles, take it for saved: a failure must not delete it.
            root._hadProfile = !root.profilesReady || root.networksKnown.some(function(n) { return n.ssid === ssid })
            _connect.environment = ({ LANG: "C", LC_ALL: "C", LK_SSID: ssid, LK_HIDDEN: hidden })
            _connect.command = ["sh", "-c", root._upScript]
            _connect.running = true
        } else {
            root._hadProfile = true // the script removes what it made
            _connectFresh.environment = ({ LANG: "C", LC_ALL: "C", LK_SSID: ssid, LK_PW: password, LK_HIDDEN: hidden })
            _connectFresh.command = ["sh", "-c", root._freshScript]
            _connectFresh.running = true
        }
    }

    function disconnectFromNetwork() {
        if (simulating) return selectPreview("idle")
        if (root.active) {
            root.holdUntil = Date.now() + 300000
            manualPause.setText(String(root.holdUntil))
            const profile = root.savedWifi.find(p => p.ssid === root.active.ssid && p.active)
            _disconnect.environment = ({ LANG: "C", LC_ALL: "C", LK_SSID: root.active.ssid })
            _disconnect.command = profile ? ["nmcli", "connection", "down", "uuid", profile.uuid] : ["sh", "-c", root._downScript]
            _disconnect.running = true
        }
    }

    function forgetNetwork(ssid) {
        if (simulating) return undefined
        if (!ssid) return
        root._setFailure(ssid, "")
        _forgetProfile.environment = ({ LANG: "C", LC_ALL: "C", LK_SSID: ssid })
        _forgetProfile.running = true
    }

    function refreshKnownNetworks() {
        if (!simulating && adapterPresent) profileBatch.restart()
    }

    function refresh() {
        if (simulating) return undefined
        if (!_getNetworks.running) _getNetworks.running = true
    }

    function rescan() {
        if (simulating) return undefined
        _getNetworks.running = true
        root.refreshKnownNetworks()
        _rescanBackground.running = true
    }

    Timer {
        id: _connectTimeoutTimer
        interval: 40000
        repeat: false
        onTriggered: {
            if (_connect.running || _connectFresh.running) {
                root._timedOut = true
                _connect.running = false
                _connectFresh.running = false
            }
        }
    }

    Process {
        id: _monitor
        running: true
        command: ["/nix/store/zwv3i1aawb8zmxj029x7lyd0an5q4nj6-util-linux-2.42.2-bin/bin/setpriv", "--pdeathsig", "TERM", "nmcli", "monitor"]
        stdout: SplitParser {
            onRead: {
                networkEventBatch.restart()
            }
        }
        onExited: _monitorRestartTimer.start()
    }

    // One event of the monitor comes as several lines.
    Timer{id:networkEventBatch;interval:180;onTriggered:{_getNetworks.running=true;Wired.refresh();Hotspot.refresh()}}

    Timer {
        id: _monitorRestartTimer
        interval: 2000
        repeat: false
        onTriggered: { interval = Math.min(60000, interval * 2); _monitor.running = true }
    }
    Timer { interval: 60000; running: _monitor.running; onTriggered: _monitorRestartTimer.interval = 2000 }

    // Wired.qml asks once for everything about devices, radio and routes.
    function _adoptStatus() {
        const status = Wired.answer
        if (!status) return
        root.radioEnabled = status.radio === true
        root.adapterPresent = status.adapter === true
        root._ethernetInterface = status.ethernet?.device || ""
        root._ethernetConnectionName = status.ethernet?.connection || ""
        root.primaryLinkKind = status.primary || "offline"
    }
    Connections { target: Wired; function onAnswerChanged() { root._adoptStatus() } }
    Component.onCompleted: root._adoptStatus()

    Process {
        id: _enableWifi
        onExited: {
            Wired.refresh()
            _getNetworks.running = true
            root.refreshKnownNetworks()
        }
    }

    Process {
        id: _rescanBackground
        command: ["nmcli", "dev", "wifi", "list", "--rescan", "yes"]
        onExited: {
            _getNetworks.running = true
            root.refreshKnownNetworks()
        }
    }

    Process {
        id: _connect
        stderr: StdioCollector { id: _connectErr }
        onExited: (exitCode, exitStatus) => root._finishAttempt(exitCode, _connectErr.text)
    }

    Process {
        id: _connectFresh
        stderr: StdioCollector { id: _connectFreshErr }
        onExited: (exitCode, exitStatus) => root._finishAttempt(exitCode, _connectFreshErr.text)
    }

    Process {
        id: _cleanup
        command: ["sh", "-c", root._deleteScript]
        onExited: root.refreshKnownNetworks()
    }

    Process {
        id: _forgetProfile
        command: ["sh", "-c", root._deleteScript]
        onExited: {
            root.refreshKnownNetworks()
            _getNetworks.running = true
        }
    }

    Process {
        id: _disconnect
        onExited: {
            _getNetworks.running = true
            root.refreshKnownNetworks()
        }
    }

    Process {
        id: _getNetworks
        // nmcli waits for a scan when the last one is old. The first answer is what NetworkManager
        // knows already, so that a window that just opened does not say "Not connected" meanwhile.
        property bool scanned: false
        running: true
        command: ["nmcli", "-g", "ACTIVE,SIGNAL,FREQ,SSID,BSSID,SECURITY", "d", "w", "list", "--rescan", "no"]
        environment: ({ LANG: "C", LC_ALL: "C" })
        onExited: {
            if (command.includes("no")) {
                command = command.slice(0, -1).concat("auto")
                running = true
            } else scanned = true
        }
        stdout: StdioCollector {
            onStreamFinished: {
                var PLACEHOLDER = "STRWHICHHOPEFULLYWONTBEUSED"
                var lines       = text.trim().split("\n")
                var allNets     = []
                for (var i = 0; i < lines.length; i++) {
                    var l    = lines[i].replace(/\\:/g, PLACEHOLDER)
                    var p    = l.split(":")
                    var ssid = p[3] ? p[3].replace(new RegExp(PLACEHOLDER, "g"), ":") : ""
                    var bssid = p[4] ? p[4].replace(new RegExp(PLACEHOLDER, "g"), ":") : ""
                    if (!ssid) continue
                    allNets.push({
                        active:    p[0] === "yes",
                        strength:  parseInt(p[1]) || 0,
                        frequency: parseInt(p[2]) || 0,
                        ssid:      ssid,
                        bssid:     bssid,
                        security:  p[5] || ""
                    })
                }

                var map = {}
                for (var j = 0; j < allNets.length; j++) {
                    var n = allNets[j]
                    var e = map[n.ssid]
                    if (!e || (n.active && !e.active) || (!e.active && n.strength > e.strength)) {
                        map[n.ssid] = n
                    }
                }

                var next    = Object.values(map)
                var current = root.realNetworks

                for (var k = current.length - 1; k >= 0; k--) {
                    var found = false
                    for (var m = 0; m < next.length; m++) {
                        if (next[m].ssid === current[k].ssid) { found = true; break }
                    }
                    if (!found) {
                        var removedObj = current[k]
                        var ki = root.realKnown.indexOf(removedObj)
                        if (ki !== -1) root.realKnown.splice(ki, 1)
                        current.splice(k, 1)
                        removedObj.destroy()
                    }
                }

                for (var q = 0; q < next.length; q++) {
                    var nx       = next[q]
                    var existing = null
                    for (var r = 0; r < current.length; r++) {
                        if (current[r].ssid === nx.ssid) { existing = current[r]; break }
                    }
                    if (existing) {
                        var old = existing.lastIpcObject
                        var meaningfullyChanged = !old
                            || old.active    !== nx.active
                            || old.ssid      !== nx.ssid
                            || old.bssid     !== nx.bssid
                            || old.security  !== nx.security
                            || old.frequency !== nx.frequency
                            || Math.abs((old.strength || 0) - nx.strength) >= 5
                        if (meaningfullyChanged) {
                            existing.lastIpcObject = nx
                        }
                    } else {
                        current.push(_apComp.createObject(root, { lastIpcObject: nx }))
                    }
                }

                root.refreshKnownNetworks()
            }
        }
    }

    readonly property var profileCommand: ["/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3", Quickshell.shellDir + "/services/wifi_profiles.py"]
    property var savedWifi: []
    signal profilesRefreshed()
    property bool profilesReady: false
    property bool profileError: false
    Timer {
        id: profileBatch
        interval: 120
        onTriggered: {
            if (root.simulating || !root.adapterPresent) return
            if (_getKnown.running || editProfile.running) restart()
            else _getKnown.running = true
        }
    }
    readonly property bool marking: editProfile.running
    property double holdUntil: 0
    FileView {
        id: manualPause
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/quickintosh-wifi-pause"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.holdUntil = Number(text()) || 0
    }
    function markPersonal(uuid, personal) {
        if (simulating || marking || !savedWifi.some(p => p.uuid === uuid)) return
        editProfile.command = profileCommand.concat([personal ? "mark" : "unmark", uuid])
        editProfile.running = true
    }
    Process {
        id: editProfile
        onExited: code => {
            if (code !== 0) root.profileError = true
            root.refreshKnownNetworks()
        }
    }
    Process {
        id: _getKnown
        command: root.profileCommand
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.simulating) return
                try {
                    const profiles = JSON.parse(text)
                    root.profileError = false
                    root.profilesReady = true
                    if (JSON.stringify(profiles) !== JSON.stringify(root.savedWifi)) root.savedWifi = profiles
                    root.profilesRefreshed()
                    const newKnown = root.realNetworks.filter(n => profiles.some(p => p.ssid === n.ssid))
                    const known = root.realKnown
                    if (known.length !== newKnown.length || newKnown.some((n,i) => known[i] !== n)) {
                        known.splice(0, known.length)
                        for (const network of newKnown) known.push(network)
                    }
                } catch (error) {
                    root.profilesReady = false
                    root.profileError = true
                }
            }
        }
    }

    component AccessPoint: QtObject {
        required property var lastIpcObject
        readonly property string ssid:      lastIpcObject.ssid     || ""
        readonly property string bssid:     lastIpcObject.bssid    || ""
        readonly property int    strength:  lastIpcObject.strength  || 0
        readonly property int    frequency: lastIpcObject.frequency || 0
        readonly property bool   active:    lastIpcObject.active    || false
        readonly property string security:  lastIpcObject.security  || ""
        readonly property bool   isSecure:  security.length > 0
    }

    Component {
        id: _apComp
        AccessPoint {}
    }
}
