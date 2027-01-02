pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import "wifi-policy.js" as Policy

// One instance in the shell, never in a Settings window or on each monitor.
Scope {
    id: root
    readonly property var prefs: ShellConfig.options.wifiJoin
    readonly property bool eligible: ShellConfig.ready && !SettingsPreferences.locked && !NetworkManager.simulating &&
        NetworkManager.wifiAvailable && NetworkManager.wifiEnabled &&
        !NetworkManager.active && !NetworkManager.ethernetConnected &&
        !Hotspot.active && !Hotspot.busy && !NetworkManager.busy &&
        !NetworkManager.marking && (prefs.notify || prefs.personal !== "never")
    property string handled: ""
    property string offered: ""
    property double lastAttempt: 0
    onEligibleChanged: {
        if (eligible) NetworkManager.refresh()
        else if (NetworkManager.active || !NetworkManager.wifiEnabled) handled = ""
    }
    Connections {
        target: root.prefs
        function onPersonalChanged() { root.handled = ""; settle.restart() }
        function onNotifyChanged() { root.handled = ""; settle.restart() }
    }
    Connections {
        target: NetworkManager
        function onProfilesRefreshed() { settle.restart() }
    }
    Timer {
        interval: 25000
        running: root.eligible
        repeat: true
        onTriggered: NetworkManager.refresh()
    }
    function choice() {
        if (!eligible || !NetworkManager.profilesReady || Date.now() < NetworkManager.holdUntil) return null
        return Policy.decide(NetworkManager.savedWifi, NetworkManager.networks, prefs.personal, prefs.notify)
    }
    function join(uuid) {
        const current = choice()
        if (!uuid || current?.uuid !== uuid || connectProcess.running) return
        lastAttempt = Date.now()
        connectProcess.command = NetworkManager.profileCommand.concat(["join", uuid])
        connectProcess.running = true
    }
    Timer {
        id: settle
        interval: 650
        onTriggered: {
            if (!root.eligible || prompt.running || connectProcess.running) return
            const item = root.choice()
            if (!item) { root.handled = ""; return }
            const key = item.action + item.uuid
            if (root.handled === key || Date.now() - root.lastAttempt < 30000) return
            root.handled = key
            if (item.action === "auto") { root.join(item.uuid); return }
            root.offered = item.uuid
            const action = item.uuid ? I18n.tr("Connect") : I18n.tr("Choose Network")
            const title = item.uuid ? I18n.tr("Connect to personal hotspot?") : I18n.tr("Wi-Fi networks available")
            prompt.command = ["notify-send", "-a", "Wi-Fi", "-t", "20000", "--action=choose=" + action,
                              "--", title, item.name.replace(/&/g, "&amp;").replace(/</g, "&lt;")]
            prompt.running = true
        }
    }
    Process {
        id: prompt
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.trim() !== "choose" || !root.eligible) return
                if (root.offered && root.prefs.personal === "ask") root.join(root.offered)
                else if (!root.offered && root.prefs.notify) SettingsLauncher.open("wifi")
            }
        }
    }
    Process {
        id: connectProcess
        onExited: code => {
            if (code !== 0 && root.eligible)
                Quickshell.execDetached(["notify-send", "-a", "Wi-Fi", I18n.tr("Could not connect to the personal hotspot.")])
            NetworkManager.refresh()
        }
    }
}
