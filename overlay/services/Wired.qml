pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root
    property var links: []
    property var wifi: null
    property string _lastLinksJson: ""
    property string _lastWifiJson: ""
    readonly property bool cableError: !!first?.carrier && (first.failed || first.limited)
    readonly property bool wifiError: !!wifi && (wifi.failed || wifi.limited)
    // The whole answer of network-status.py. NetworkManager.qml takes its part from here.
    // Not called `status`: a property of that name would hide the function status(d) below.
    property var answer: null
    // NetworkManager.qml listens to `nmcli monitor` and refreshes this on every event. The
    // monitor reports the best connectivity of all links only, so one of two links can lose the
    // internet unnoticed: look now and then, more often while there are two.
    readonly property int connectedLinks: links.filter(link => link.connected).length + (wifi?.connected ? 1 : 0)
    Timer { interval: root.connectedLinks > 1 ? 60000 : 300000; repeat: true; running: root.connectedLinks > 0 && !GameMode.quickGaming; onTriggered: root.refresh() }
    Component.onCompleted: Qt.callLater(() => NetworkManager.refreshKnownNetworks())
    property bool pending: false
    onLinksChanged: if (!first || (first.connected && !first.failed)) failed = false
    property bool failed: false
    readonly property bool busy: action.running
    readonly property var first: links[0] || null
    function tr(pt,en,es) { return I18n.tr(en) }
    function status(d) {
        if (!d || !d.managed) return I18n.tr("Unavailable")
        if (d.busy) return I18n.tr("Updating…")
        if (d.connected) return d.limited ? I18n.tr("No internet") : I18n.tr("Connected")
        return d.carrier ? I18n.tr("Disconnected") : I18n.tr("Cable unplugged")
    }
    function refresh() {
        if (query.running) pending = true
        else query.running = true
    }
    function change(d,remove) {
        if (busy || !d || !links.some(link => link.device === d.device) || d.busy || !d.managed) return
        if (remove && !d.uuid) return
        failed = false
        action.command = remove ? ["nmcli","connection","delete","uuid",d.uuid]
            : ["nmcli","--wait","30","device",d.connected ? "disconnect" : "connect",d.device]
        action.running = true
    }
    Process {
        id: query
        running: true
        command: ["python3",Quickshell.shellDir+"/services/network-status.py"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (!text.trim()) return
                try {
                    const state = JSON.parse(text)
                    root.answer = state
                    const linksJson = JSON.stringify(state.links || [])
                    const wifiJson = JSON.stringify(state.wifi || null)
                    if (linksJson !== root._lastLinksJson) {
                        root._lastLinksJson = linksJson
                        root.links = state.links || []
                    }
                    if (wifiJson !== root._lastWifiJson) {
                        root._lastWifiJson = wifiJson
                        root.wifi = state.wifi || null
                    }
                }
                catch(e) {
                    root.answer = ({})
                    if (root._lastLinksJson !== "[]") { root._lastLinksJson = "[]"; root.links = [] }
                    if (root._lastWifiJson !== "null") { root._lastWifiJson = "null"; root.wifi = null }
                }
            }
        }
        onExited: if (root.pending) { root.pending = false; Qt.callLater(root.refresh) }
    }
    Process {
        id: action
        onExited: code => { root.failed = code !== 0; root.refresh() }
    }
}
