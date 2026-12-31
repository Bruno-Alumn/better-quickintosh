import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Scope {
    id: store
    required property bool presented
    required property bool launcherOpen
    readonly property var options: ShellConfig.options.spotlight.clipboard
    readonly property var helper: ["/nix/store/b5bpi6zfajzzrwwpgba2q6li3nnya4bs-python3-3.14.7/bin/python3", Quickshell.shellPath("tools/clipboard-history.py")]
    readonly property bool recording: ShellConfig.ready && options.enabled && (options.enableText || options.enableImage)
    property var entries: []
    property string target: ""
    property bool pending: false
    property bool failed: false
    signal closeForPaste()

    function refresh() {
        if (!presented || !recording) {
            entries = []
            return
        }
        if (listing.running) pending = true
        else listing.running = true
    }

    function run(action, key) {
        if (operation.running) return
        operation.action = action
        operation.key = key || ""
        operation.command = helper.concat([action, operation.key, target])
        operation.running = true
        if (action === "paste") closeForPaste()
    }

    onLauncherOpenChanged: {
        target = ""
        if (launcherOpen && !targetProcess.running) targetProcess.running = true
    }
    onPresentedChanged: refresh()
    // Keep both surfaces current after actions in Settings or the Island.
    FileView {
        path: Quickshell.env("HOME") + "/.local/state/quickintosh/island-shelf/clipboard-meta.json"
        watchChanges: true
        onFileChanged: if (store.presented) debounce.restart()
    }
    onRecordingChanged: refresh()
    Connections {
        target: store.options
        function onMaxEntriesChanged() { debounce.restart() }
        function onEnableTextChanged() { debounce.restart() }
        function onEnableImageChanged() { debounce.restart() }
        function onRetentionMinutesChanged() { debounce.restart() }
    }
    Timer { id: debounce; interval: 100; onTriggered: store.refresh() }
    Timer {
        // Out of sight it is only about what is too old; an hour kept may be a quarter of an hour more.
        interval: store.presented && store.recording ? 60000 : !store.recording ? 3600000 : Math.max(60000, Math.min(900000, (store.options.retentionMinutes || 60) * 15000))
        repeat: true
        running: ShellConfig.ready // what is kept gets too old also when nothing more is recorded
        triggeredOnStart: true
        onTriggered: {
            if (store.presented && store.recording) store.refresh()
            else if (!prune.running) prune.running = true
        }
    }
    Process { id: prune; command: store.helper.concat(["prune"]) }
    Process {
        id: watcher
        running: store.recording
        command: ["wl-paste", "--no-newline", "--watch"].concat(store.helper, ["store"])
        stdout: SplitParser { onRead: if (store.presented) debounce.restart() }
        onExited: watchAgain.restart()
    }
    Timer { id: watchAgain; interval: 2000; onTriggered: watcher.running = Qt.binding(() => store.recording) }
    Process {
        id: targetProcess
        command: store.helper.concat(["target"])
        stdout: StdioCollector { onStreamFinished: if (store.launcherOpen) store.target = text.trim() }
    }
    Process {
        id: listing
        command: store.helper.concat(["list"])
        stdout: StdioCollector { id: result }
        onExited: code => {
            store.failed = code !== 0
            try {
                const rows = !code && store.presented && store.recording ? JSON.parse(result.text) : []
                if (JSON.stringify(rows) !== JSON.stringify(store.entries)) store.entries = rows
            } catch (error) {
                store.entries = []
                store.failed = true
            }
            if (store.pending) {
                store.pending = false
                debounce.restart()
            }
        }
    }
    Process {
        id: operation
        property string action
        property string key
        onExited: code => {
            if (code) {
                const message = code === 2 ? I18n.tr("Copied. Paste in the original window.") : I18n.tr("Couldn't update clipboard history.")
                Quickshell.execDetached(["notify-send", I18n.tr("Clipboard", "clipboard"), message])
            }
            store.refresh()
        }
    }
}
