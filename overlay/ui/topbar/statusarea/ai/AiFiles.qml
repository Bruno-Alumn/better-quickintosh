import QtQuick
import Quickshell
import Quickshell.Io

// Writes the files of the assistant one after the other, whole or not at all, readable by their owner only.
// The text goes in by a pipe: an argument of a program ends at 128 KB, and everybody can read it in /proc.
Scope {
    id: root

    property var _waiting: []

    // The newest text for a path is the one that counts.
    function save(path, text) {
        root._waiting = root._waiting.filter(file => file.path !== path).concat([{ path, text }])
        _next()
    }

    function remove(paths) {
        root._waiting = root._waiting.filter(file => !paths.includes(file.path)).concat(paths.map(path => ({ path, text: null })))
        _next()
    }

    function _next() {
        if (writer.running || root._waiting.length === 0) return
        const file = root._waiting[0]
        root._waiting = root._waiting.slice(1)
        writer.text = file.text
        writer.command = file.text === null ? ["rm", "-f", "--", file.path] : ["sh", "-c", root.script, "sh", file.path]
        writer.stdinEnabled = true
        writer.running = true
    }

    readonly property string script: "umask 077; f=$(readlink -f -- \"$1\" || printf %s \"$1\"); mkdir -p -- \"$(dirname -- \"$f\")\" && cat > \"$f.new\" && mv -f -- \"$f.new\" \"$f\""

    Process {
        id: writer
        property var text: null
        onStarted: {
            if (text !== null) write(text)
            stdinEnabled = false
        }
        onExited: code => {
            if (code !== 0) console.warn("assistant: a file was not written, exit status " + code)
            Qt.callLater(root._next)
        }
    }
}
