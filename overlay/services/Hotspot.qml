pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Mobile Hotspot state for the Control Center tile and the Settings page.
// services/hotspot.py talks to NetworkManager; this only asks it and keeps
// the last answer. Network events refresh it; the device list is polled only
// while someone looks at it and the hotspot is on.
Singleton {
    id: root

    property var state: ({})
    readonly property bool active: !!state.active
    readonly property bool available: !!state.available
    readonly property var clients: state.clients || []
    property string pending: ""        // "start", "stop" or "set" while hotspot.py works
    readonly property bool busy: pending !== ""
    readonly property bool starting: pending === "start" || !!state.starting
    property string error: ""
    property int viewers: 0
    // Settings shows it in the page; from Control Center the switch would only go back.
    onErrorChanged: if (error && viewers === 0)
        Quickshell.execDetached(["notify-send", I18n.tr("Mobile Hotspot"), error])

    function watch(on) {
        viewers = Math.max(0, viewers + (on ? 1 : -1))
        if (on) refresh()
    }

    function message(code) {
        const text = {
            "no-adapter": "No Wi-Fi adapter was found.",
            "no-ap": "This Wi-Fi adapter can't create a hotspot.",
            "no-source": "Connect to the internet with Ethernet, Wi-Fi or another network first.",
            "same-adapter": "This Wi-Fi adapter is in use for your internet connection. Connect with Ethernet or add a second Wi-Fi adapter to share it.",
            "source-offline": "The connection chosen for sharing isn't connected. Connect it or choose another one.",
            "source-route": "The chosen connection can't be shared. Choose another one.",
            "invalid-source": "Choose a connected network to share.",
            "no-channel": "Wireless rules for your region don't allow a hotspot on this adapter.",
            "dnsmasq": "The dnsmasq package is required to share a connection.",
            "band": "This band isn't available here. Choose another band.",
            "denied": "You aren't allowed to change network settings.",
            "invalid-ssid": "Enter a network name of 1 to 32 characters.",
            "invalid-password": "Enter a password of 8 to 63 characters, using letters, numbers and symbols.",
            "invalid-band": "Choose a network band.",
            "unavailable": "NetworkManager isn't available.",
            "failed": "The hotspot couldn't be turned on."
        }[code]
        return I18n.tr(text || "The hotspot couldn't be changed.")
    }
    readonly property string reasonText: state.reason ? message(state.reason) : ""
    readonly property string summary: {
        if (pending === "start") return I18n.tr("Turning on…")
        if (pending === "stop") return I18n.tr("Turning off…")
        if (active) return clients.length === 1 ? I18n.tr("1 device connected")
            : I18n.tr("%1 devices connected").arg(clients.length)
        return reasonText || I18n.tr("Share your internet connection with other devices.")
    }
    function kindLabel(kind) {
        return I18n.tr({ ethernet: "Ethernet", wifi: "Wi-Fi", cellular: "Cellular", bluetooth: "Bluetooth",
                         vpn: "VPN" }[kind] || "Network")
    }
    readonly property string sourceLabel: state.source
        ? connectionLabel(state.source) : I18n.tr("None")
    function connectionLabel(source) {
        return kindLabel(source.kind) + " · " + (source.connection || source.device)
    }
    // "Share my internet connection from": Automatic, then each connection, then a chosen one that's gone.
    readonly property var sourceOptions: {
        const devices = [""].concat((state.sources || []).map(s => s.device))
        const chosen = state.sourceChoice || ""
        if (chosen && devices.indexOf(chosen) < 0)
            devices.push(chosen)
        return devices
    }
    readonly property var sourceOptionLabels: sourceOptions.map(device => {
        if (!device)
            return I18n.tr("Automatic")
        const source = (state.sources || []).find(s => s.device === device)
        return source ? connectionLabel(source) : I18n.tr("%1 · Not connected").arg(device)
    })
    readonly property string adapterLabel: state.adapter ? "Wi-Fi · " + state.adapter : I18n.tr("None")

    function refresh() {
        if (query.running) queued = true
        else query.running = true
    }
    function setEnabled(on) {
        if (busy || on === active) return
        run(on ? "start" : "stop", [])
    }
    function toggle() { setEnabled(!active) }
    function configure(changes) {
        if (busy) return
        // With the password in it: not on the command line, where every user of the computer can read it.
        action.environment = ({ QI_HOTSPOT_CHANGES: JSON.stringify(changes) })
        run("set", [])
    }

    property bool queued: false
    function script() { return Quickshell.shellDir + "/services/hotspot.py" }
    function run(command, extra) {
        error = ""
        pending = command
        action.command = ["python3", script(), command].concat(extra)
        action.running = true
    }
    function absorb(text) {
        try {
            const reply = JSON.parse(text)
            if (reply.error) {
                if (reply.status) root.state = reply.status
                return reply.error
            }
            root.state = reply
        } catch (e) {
            return "failed"
        }
        return ""
    }

    Process {
        id: query
        running: true
        command: ["python3", root.script(), "status"]
        stdout: StdioCollector { onStreamFinished: root.absorb(text) }
        onExited: if (root.queued) { root.queued = false; Qt.callLater(root.refresh) }
    }
    Process {
        id: action
        stdout: StdioCollector {
            onStreamFinished: {
                const code = root.absorb(text)
                root.error = code ? root.message(code) : ""
            }
        }
        onExited: { root.pending = ""; environment = ({}); root.refresh() }
    }
    // Devices join without a NetworkManager event.
    Timer {
        interval: 5000
        repeat: true
        // Nor does a package that is installed while its absence is shown.
        running: root.viewers > 0 && (root.active || root.state.reason === "dnsmasq")
        onTriggered: root.refresh()
    }
}
