pragma Singleton
import QtQuick
import Quickshell

// For whoever starts applications: the Dock knows which ones are open and brings them to the front.
Singleton {
    property QtObject dock: null

    // Brings an application to the front, and starts it when it is not open, or nobody knows.
    function open(entry) {
        if (dock !== null && dock.raiseRunning(entry)) return
        expect(entry.id)
        entry.execute()
    }

    // When the person last asked for a window of an application, by its identity.
    property var asked: ({})
    function expect(name) { asked[WorkspaceOverviewState.assignmentKey(name)] = Date.now() }
    // Whether the window that opens now is the one that was asked for. Only once: the next ones come by themselves.
    function expected(key) {
        const since = Date.now() - (asked[key] || 0)
        delete asked[key]
        return since < 20000
    }
}
