pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    reloadableId: "tasksState"

    // Not in ~/.cache, where they were: "Clean up" and every other cleaner empties that.
    readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/quickintosh"
    readonly property string filePath: root.stateDir + "/tasks.json"
    readonly property string oldPath: Quickshell.env("HOME") + "/.cache/quickshell/spotlight_todos.json"
    property bool unreadable: false
    property bool loaded: false

    property var tasks: []

    readonly property var pending: root.tasks.filter(function(t) { return !t.done })
    readonly property var done:    root.tasks.filter(function(t) { return t.done })

    function parse(raw) {
        try {
            var data = JSON.parse(raw && raw.trim() !== "" ? raw : "[]")
            root.tasks = Array.isArray(data) ? data : []
        } catch (e) {
            root.tasks = []
        }
    }

    function save() {
        if (root.unreadable) return // there are tasks in it that nobody could read
        tasksFile.setText(JSON.stringify(root.tasks))
    }

    function addTask(text) {
        if (!text || text.trim() === "") return
        var list = root.tasks.slice()
        list.unshift({ id: Date.now(), text: text, done: false })
        root.tasks = list
        root.save()
    }

    function toggleTask(id) {
        var list = []
        for (var i = 0; i < root.tasks.length; i++) {
            var t = root.tasks[i]
            list.push(t.id === id ? { id: t.id, text: t.text, done: !t.done } : t)
        }
        root.tasks = list
        root.save()
    }

    function removeTask(id) {
        root.tasks = root.tasks.filter(function(t) { return t.id !== id })
        root.save()
    }

    Process {
        running: true
        command: ["mkdir", "-p", root.stateDir]
    }

    FileView {
        id: tasksFile
        path: root.filePath
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            root.unreadable = false
            root.loaded = true
            DamagedFile.keep(tasksFile, true)
            root.parse(text())
        }
        onLoadFailed: error => {
            // Read before: what is in memory is right, and the next change saves it.
            if (root.loaded && error !== FileViewError.FileNotFound) return
            root.unreadable = error !== FileViewError.FileNotFound
            root.tasks = []
            if (!root.unreadable) oldFile.path = root.oldPath
        }
    }

    // Copied, not moved: an older version of the shell still finds its own.
    FileView {
        id: oldFile
        printErrors: false
        onLoaded: {
            if (root.tasks.length) return
            DamagedFile.keep(oldFile, true)
            root.parse(text())
            if (root.tasks.length) root.save()
        }
    }
}
