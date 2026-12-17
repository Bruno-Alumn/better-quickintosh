pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root
    property var links: []
    property var wifi: null
    readonly property bool cableError: !!first?.carrier && (first.failed || first.limited)
    readonly property bool wifiError: !!wifi && (wifi.failed || wifi.limited)
    // Connectivity may change without an association change.
    Timer { interval: 30000; repeat: true; running: true; onTriggered: root.refresh() }
    property bool pending: false
    onLinksChanged: if (!first) failed = false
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
        if (busy || !d || !links.some(link => link === d) || d.busy || !d.managed) return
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
                    root.links = state.links
                    root.wifi = state.wifi
                }
                catch(e) { root.links = []; root.wifi = null }
            }
        }
        onExited: if (root.pending) { root.pending = false; Qt.callLater(root.refresh) }
    }
    Process {
        id: action
        onExited: code => { root.failed = code !== 0; root.refresh() }
    }
}
