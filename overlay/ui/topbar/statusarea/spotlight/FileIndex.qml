import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import "SpotlightRank.js" as Rank

// The user's files, newest first. The complete list stays on disk, where a worker searches it.
Scope {
    id: root

    property var newest: []
    // The search for a query has finished; its files are in matches(query).
    signal found(string query)

    readonly property var options: ShellConfig.options.spotlight
    readonly property int kept: 300
    readonly property string cache: "~/.cache/quickintosh/spotlight_file_index.txt"
    readonly property string excluded: {
        const names = Array.from(options.indexing.excludePaths, name => String(name).replace(/'/g, "")).filter(Boolean)
        return "\\( " + [".*", ...names].map(name => "-name '" + name + "'").join(" -o ") + " \\) -prune -o"
    }
    property bool loaded: false
    // What the worker answered last; `query` is null while it searches.
    property var answer: ({query: null, paths: []})

    function search(query, types) {
        const allowed = options.sources.files
        const extensions = allowed ? types : []
        const comparable = allowed && String(extensions) === String(worker.extensions)
        worker.extensions = extensions
        worker.excludes = Array.from(options.indexing.excludePaths)
        answer = {query: null, paths: comparable ? answer.paths : []}
        worker.queue(allowed ? query : "")
    }
    function matches(query) {
        if (query === answer.query) return answer.paths
        // Until the worker answers, keep what still matches: the list must not empty and
        // fill again, with another top hit, on every key.
        const words = Rank.normalize(query).split(/\s+/).filter(Boolean)
        return words.length ? answer.paths.filter(path => { const text = Rank.normalize(path); return words.every(word => text.includes(word)) }) : []
    }
    function rebuild() { scan.running = true }

    // Nothing reads the index until Spotlight is opened, and many sessions never do. The first
    // opening loads the saved list, and each one catches up from the walk before it. A full walk,
    // which drops deleted files, waits until Spotlight closes.
    property double lastFull: 0
    property double lastWalk: Date.now()
    property int walkMinutes: 2
    function refresh() {
        if (loaded) catchUp()
        else if (!saved.running && !scan.running) saved.running = true
    }
    function catchUp() {
        if (scan.running || recentScan.running) return
        walkMinutes = Math.max(2, Math.ceil((Date.now() - lastWalk) / 60000) + 1)
        lastWalk = Date.now()
        recentScan.running = true
    }
    function rebuildWhenDue() {
        if (!loaded || scan.running || recentScan.running) return
        const hours = Math.max(1, options.indexing.fullReindexHours)
        if (Date.now() - lastFull >= hours * 3600000) rebuild()
    }
    property bool launcherOpen: false
    onLauncherOpenChanged: if (!launcherOpen) rebuildWhenDue()

    function load(text) {
        newest = text.trim().split("\n").filter(Boolean)
        loaded = true
    }
    function merge(text) {
        if (!loaded) return
        const fresh = new Set(text.trim().split("\n").filter(Boolean))
        if (fresh.size) newest = [...fresh, ...newest.filter(path => !fresh.has(path))].slice(0, kept)
    }

    onNewestChanged: worker.invalidate()
    onExcludedChanged: if (loaded) rebuild()

    SpotlightSearch {
        id: worker
        onResults: (query, paths) => {
            root.answer = {query, paths}
            root.found(query)
        }
    }

    Process {
        id: saved
        // First line: when the list was last touched and when the last full walk ended.
        command: ["bash", "-c", "idx=" + root.cache + "; [ -s \"$idx\" ] || { echo __EMPTY__; exit; }; " +
            "echo \"$(stat -c %Y \"$idx\") $(stat -c %Y \"$idx.full\" 2>/dev/null || echo 0)\"; head -n " + root.kept + " \"$idx\""]
        stdout: StdioCollector { id: stored }
        onExited: {
            const text = stored.text, end = text.indexOf("\n")
            const times = (end < 0 ? "" : text.slice(0, end)).split(" ")
            if (times.length !== 2 || !(Number(times[0]) > 0)) {
                root.rebuild()
                return
            }
            root.lastWalk = Number(times[0]) * 1000
            root.lastFull = Number(times[1]) * 1000
            root.load(text.slice(end + 1))
            root.catchUp()
        }
    }

    Process {
        id: scan
        // Written beside the list and moved over it: a walk that is cut short keeps the old one.
        command: ["nice", "-n", "19", "bash", "-c",
            "idx=" + root.cache + "; mkdir -p ~/.cache/quickintosh; " +
            "find ~ " + root.excluded + " -type f -printf '%T@ %p\\n' 2>/dev/null | sort -rn | cut -d' ' -f2- > \"$idx.new\" && " +
            "mv -f \"$idx.new\" \"$idx\" && touch \"$idx.full\" && head -n " + root.kept + " \"$idx\""
        ]
        stdout: StdioCollector { id: scanned }
        onExited: code => {
            if (code !== 0) return
            root.lastFull = Date.now()
            root.load(scanned.text)
        }
    }

    Process {
        id: recentScan
        command: ["bash", "-c",
            "idx=" + root.cache + "; mkdir -p ~/.cache/quickintosh; touch \"$idx\"; " +
            "new=$(find ~ " + root.excluded + " -type f \\( -mmin -" + root.walkMinutes + " -o -cmin -" + root.walkMinutes + " \\) -printf '%T@ %p\\n' 2>/dev/null | sort -rn | cut -d' ' -f2-); " +
            "if [ -n \"$new\" ]; then " +
            "tmp=$(mktemp \"$idx.XXXXXX\"); printf '%s\\n' \"$new\" > \"$tmp\"; " +
            "grep -vFxf <(printf '%s\\n' \"$new\") \"$idx\" >> \"$tmp\"; " +
            "mv \"$tmp\" \"$idx\"; " +
            "head -n " + root.kept + " \"$idx\"; " +
            "fi"
        ]
        stdout: StdioCollector { id: recentlyScanned }
        onExited: {
            root.merge(recentlyScanned.text)
            if (!root.launcherOpen) root.rebuildWhenDue()
        }
    }

    Timer {
        interval: root.options.indexing.incrementalMinutes * 60 * 1000
        running: root.launcherOpen
        repeat: true
        onTriggered: root.refresh()
    }
}
