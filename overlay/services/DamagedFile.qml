pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "SavedJson.js" as Saved

// A file with an error in it loads like an empty one, and the next change writes the defaults over
// it: notes, alarms and settings gone for one missing bracket. Call keep() first in onLoaded.
Singleton {
    id: root

    // True for a damaged file. It gets a copy beside it, and an earlier copy stays: that one may be the
    // good one. `list`: the file holds a list, not an object.
    function keep(view, list) {
        const raw = view.text()
        if (!Saved.damaged(raw, list) && !(raw.includes("\ufffd") && Saved.notText(new Uint8Array(view.data())))) return false
        for (let n = 1; n < 100; n++) {
            const path = view.path + ".broken" + (n > 1 ? "-" + n : "")
            const copy = writer.createObject(root, { path: path })
            const old = copy.text()
            let failed = false
            if (!old) {
                copy.saveFailed.connect(() => failed = true)
                copy.setData(view.data())
            }
            copy.destroy()
            if (old && old !== raw) continue
            console.warn("damaged file, " + (failed ? "NOT kept: " : "kept as ") + path)
            break
        }
        return true
    }

    // The same as a script, for a file that a program reads: sh -c copier sh FILE
    readonly property string copier: "for n in \"\" -2 -3 -4 -5 -6 -7 -8 -9; do b=\"$1.broken$n\"; if [ ! -e \"$b\" ]; then cp -- \"$1\" \"$b\"; exit; fi; cmp -s -- \"$1\" \"$b\" && exit; done"

    Component {
        id: writer
        FileView { blockLoading: true; blockWrites: true; printErrors: false }
    }
}
