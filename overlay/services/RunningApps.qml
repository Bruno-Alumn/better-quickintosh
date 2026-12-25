pragma Singleton
import Quickshell

// For whoever starts applications: the Dock knows which ones are open and brings them to the front.
Singleton {
    property var dock: null

    // False when it is not open, or nobody knows: start it.
    function raise(entry) {
        return dock !== null && dock.raiseRunning(entry)
    }
}
