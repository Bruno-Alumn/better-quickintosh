import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

Item {
    id: root
    property bool active: false
    readonly property var sink: active ? Pipewire.defaultAudioSink : null
    readonly property var source: active ? Pipewire.defaultAudioSource : null
    readonly property var nodes: active ? Pipewire.nodes.values : []
    PwObjectTracker { objects: [root.sink, root.source].filter(node => !!node) }
    // The outputs one can hear something from: no unplugged HDMI ports and no parts of the speakers' equalizer.
    // The menu bar asks the same script.
    property var audible: null
    property bool askAgain: false
    function ask() {
        if (!active) return
        if (outputList.running) askAgain = true
        else outputList.running = true
    }
    readonly property int nodeCount: nodes.length
    onNodeCountChanged: ask()
    onActiveChanged: ask()
    Process {
        id: outputList
        command: [Quickshell.env("HOME") + "/.config/quickintosh/hypr/switch-audio-output.sh", "--list"]
        stdout: StdioCollector {
            onStreamFinished: {
                const names = text.split("\n").map(line => line.trim()).filter(line => line)
                root.audible = names.length ? names : null
            }
        }
        onExited: if (root.askAgain) { root.askAgain = false; Qt.callLater(root.ask) }
    }
    function endpoint(node) {
        return {id: node?.id || 0, volume: node?.audio ? Number(node.audio.volume) : 0,
            muted: !!node?.audio?.muted, available: !!node?.audio}
    }
    function devices(output) {
        return nodes.filter(node => node.audio && !node.isStream && (output ? node.isSink : !node.isSink))
            .filter(node => !output || !audible || node.id === sink?.id || audible.includes(node.name))
            .map(node => ({id:node.id, name:node.description || node.nickname || node.name}))
    }
    readonly property var snapshot: ({output:endpoint(sink), input:endpoint(source), outputs:devices(true), inputs:devices(false)})
}
