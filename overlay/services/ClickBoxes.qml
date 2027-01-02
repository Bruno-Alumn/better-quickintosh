pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Where the shell takes clicks in front of the windows, for macos-windows.lua. Hyprland tells its Lua of every click:
// one on the Dock was also one on the window behind it, or showed the desktop.
Singleton {
    id: root
    property var taken: ({})
    property bool dirty: false
    // Hyprland's units: ours are larger by the Shell Scale of Settings.
    readonly property real scale: Number(Quickshell.env("QT_SCALE_FACTOR")) || 1
    // `boxes` from the corner of the surface; none when it takes no clicks.
    function put(owner, layer, display, boxes) {
        let lines = ""
        for (let i = 0; i < (boxes ? boxes.length : 0); i++) {
            const box = boxes[i]
            const x0 = Math.floor(box.x * scale), y0 = Math.floor(box.y * scale)
            const w = Math.max(0, Math.ceil((box.x + box.width) * scale) - x0)
            const h = Math.max(0, Math.ceil((box.y + box.height) * scale) - y0)
            if (w > 0 && h > 0) lines += [layer, display, x0, y0, w, h].join("\t") + "\n"
        }
        if ((taken[owner] || "") === lines) return
        const next = Object.assign({}, taken)
        if (lines) next[owner] = lines
        else delete next[owner]
        taken = next
        dirty = true
        if (!writing.running) writing.start()
    }
    function flush() {
        if (!dirty) return
        dirty = false
        file.setText(Object.values(root.taken).join(""))
    }
    Component.onDestruction: flush()
    // Coalesce rapid animation frames without starving writes.
    Timer {
        id: writing
        interval: 40
        onTriggered: root.flush()
    }
    FileView {
        id: file
        path: Quickshell.env("XDG_RUNTIME_DIR") ? Quickshell.env("XDG_RUNTIME_DIR") + "/quickintosh-click-boxes.tsv" : ""
        printErrors: false
    }
}
