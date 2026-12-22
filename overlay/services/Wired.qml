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
    // Connectivity may change without an association change.
    Timer { interval: 30000; repeat: true; running: true; onTriggered: root.refresh() }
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
        command: ["python3",Quickshell.shellDir+"/services/wired.py"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const state = JSON.parse(text)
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
