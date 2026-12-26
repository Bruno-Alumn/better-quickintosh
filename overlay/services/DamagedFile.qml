pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "SavedJson.js" as Saved

// A file with an error in it loads like an empty one, and the next change writes the defaults over
// it: notes, alarms and settings gone for one missing bracket. Call keep() first in onLoaded.
Singleton {
    id: root

    // True for a damaged file, which now has a copy beside it.
    function keep(view) {
        const raw = view.text()
        if (!Saved.damaged(raw)) return false
        const copy = writer.createObject(root, { path: view.path + ".broken" })
        copy.setText(raw)
        copy.destroy()
        console.warn("damaged file, kept as " + view.path + ".broken")
        return true
    }

    Component {
        id: writer
        FileView { blockLoading: true; blockWrites: true; printErrors: false }
    }
}
