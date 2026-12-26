pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    reloadableId: "notesState"

    readonly property string filePath: Quickshell.env("HOME") + "/.config/quickintosh/core/notes.json"
    property alias notes: notesAdapter.list

    FileView {
        id: notesFileView
        path: root.filePath
        watchChanges: true
        onFileChanged: reload()
        onLoaded: DamagedFile.keep(notesFileView)
        onAdapterUpdated: writeAdapter()
        onLoadFailed: function(error) {
            if (error === FileViewError.FileNotFound) writeAdapter()
        }

        JsonAdapter {
            id: notesAdapter
            property list<var> list: []
        }
    }

    function addNote(text) {
        if (!text || text.trim() === "") return
        var list = root.notes.slice()
        var id = "note_" + Date.now() + "_" + Math.random().toString(36).slice(2)
        list.unshift({ id: id, text: text, createdAt: Date.now(), updatedAt: Date.now() })
        root.notes = list
        return id
    }

    function updateNoteView(id, view) {
        var list = root.notes.slice()
        var index = list.findIndex(function(note) { return note.id === id })
        if (index < 0 || JSON.stringify(list[index].view || {}) === JSON.stringify(view)) return
        list[index] = Object.assign({}, list[index], { view: view })
        root.notes = list
    }

    function removeNote(id) {
        root.notes = root.notes.filter(function(n) { return n.id !== id })
    }

    function updateNote(id, text) {
        var list = root.notes.slice()
        for (var i = 0; i < list.length; i++) {
            if (list[i].id === id) {
                list[i] = Object.assign({}, list[i], { text: text, updatedAt: Date.now() })
                list.sort(function(a,b) { return (b.updatedAt || b.createdAt || 0)-(a.updatedAt || a.createdAt || 0) })
                root.notes = list
                return
            }
        }
    }
}
