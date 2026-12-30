pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import QtQml.Models
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.services

// What the menu bar plugins share between the bars of all monitors: the manifests, the
// folder watch, the polled text and the IPC target. A bar only draws them. With one copy
// per bar every poll ran once per monitor, and IPC reached a single bar.
Singleton {
    id: root

    readonly property string homeDir: Quickshell.env("HOME") || ""
    property var plugins: []
    // Plugin id -> the last { text, icon, visible } its pollCommand gave.
    property var live: ({})
    // The MenuBarExtras items on screen, one per bar.
    property var bars: []
    property string _lastManifests: ""

    function attach(bar) { if (root.bars.indexOf(bar) === -1) root.bars = root.bars.concat([bar]) }
    function detach(bar) { root.bars = root.bars.filter(b => b !== bar) }

    // The bar on the focused monitor, or any bar.
    function currentBar() {
        const name = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
        return root.bars.find(b => b.screenName === name) || root.bars[0] || null
    }

    function expandPath(p) {
        if (!p || typeof p !== "string") return ""
        if (p === "~") return root.homeDir
        if (p.startsWith("~/")) return root.homeDir + p.slice(1)
        return p
    }

    function toJsArray(v) {
        if (!v || typeof v === "string") return []
        if (Array.isArray(v)) return v
        if (typeof v.length === "number") {
            const out = []
            for (let i = 0; i < v.length; i++) out.push(v[i])
            return out
        }
        return []
    }

    function expandCmd(cmd) {
        if (!cmd) return []
        if (typeof cmd === "string") return ["bash", "-lc", cmd]
        return root.toJsArray(cmd).map((arg, idx) => {
            const s = String(arg)
            return idx === 0 ? root.expandPath(s) : s.replace(/^~\//, root.homeDir + "/")
        })
    }

    function pollSeconds(plugin) { return Math.max(0, Number(plugin.pollInterval) || 0) }

    function acceptPoll(id, raw) {
        if (!raw) return
        let next = null
        if (raw.startsWith("{")) {
            try {
                const obj = JSON.parse(raw)
                next = Object.assign({}, root.live[id])
                if (obj.text !== undefined) next.text = String(obj.text)
                if (obj.icon !== undefined) next.icon = String(obj.icon)
                if (obj.visible !== undefined) next.visible = !!obj.visible
            } catch (_) { next = null }
        }
        if (!next) next = Object.assign({}, root.live[id], { text: raw.split(/\r?\n/)[0] })
        if (JSON.stringify(next) === JSON.stringify(root.live[id])) return
        const all = Object.assign({}, root.live)
        all[id] = next
        root.live = all
    }

    // An app that asks for a reload also wants its polled text looked at again.
    signal pollNow()
    function reloadPlugins() {
        manifestLoaderProc.running = false
        manifestLoaderProc.running = true
    }

    Timer {
        id: reloadDebounce
        interval: 150
        repeat: false
        onTriggered: root.reloadPlugins()
    }

    // Native zero-polling directory watch for ~/.config/quickintosh/menubar.d/*.json
    FolderListModel {
        folder: Qt.url("file://" + root.homeDir + "/.config/quickintosh/menubar.d")
        nameFilters: ["*.json"]
        showDirs: false
        showDotAndDotDot: false
        onCountChanged: reloadDebounce.restart()
        onStatusChanged: if (status === FolderListModel.Ready) reloadDebounce.restart()
    }

    Component.onCompleted: reloadDebounce.restart()

    // Allow external apps / CLI (`quickintosh-menubar reload`) to trigger instant reload
    IpcHandler {
        target: "menubarExtras"
        function reload(): string {
            root.reloadPlugins()
            root.pollNow()
            return "reloaded"
        }
        function list(): string {
            return JSON.stringify(root.plugins.map(function(p) { return { id: p.id, title: p.title, order: p.order } }))
        }
        function open(id: string): string {
            const bar = root.currentBar()
            return bar && bar.openById(id) ? "opened:" + id : "not-found:" + id
        }
        function close(): string {
            root.bars.forEach(bar => bar.closeMenu())
            return "closed"
        }
    }

    Process {
        id: manifestLoaderProc
        command: [
            "python3", "-c",
            "import glob, json, os\n" +
            "d = os.path.expanduser('~/.config/quickintosh/menubar.d')\n" +
            "out = []\n" +
            "if os.path.isdir(d):\n" +
            "    for p in sorted(glob.glob(os.path.join(d, '*.json'))):\n" +
            "        try:\n" +
            "            with open(p, 'r', encoding='utf-8') as f:\n" +
            "                obj = json.load(f)\n" +
            "            if not isinstance(obj, dict) or obj.get('enabled', True) is False:\n" +
            "                continue\n" +
            "            obj.setdefault('id', os.path.splitext(os.path.basename(p))[0])\n" +
            "            obj.setdefault('order', 100)\n" +
            "            obj.setdefault('title', obj['id'])\n" +
            "            obj.setdefault('tint', True)\n" +
            "            obj.setdefault('iconWidth', 15)\n" +
            "            obj.setdefault('iconHeight', 14)\n" +
            "            obj.setdefault('pollInterval', 0)\n" +
            "            out.append(obj)\n" +
            "        except Exception:\n" +
            "            pass\n" +
            "def _order(x):\n" +
            "    try:\n" +
            "        return float(x.get('order', 100))\n" +
            "    except (TypeError, ValueError):\n" +
            "        return 100.0\n" +
            "out.sort(key=lambda x: (_order(x), str(x.get('id', ''))))\n" +
            "print(json.dumps(out))\n"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                // "[]" is printed when there are no plugins. Nothing at all means the
                // run failed or was replaced by a newer reload: keep what is shown.
                const raw = text.trim()
                if (!raw || raw === root._lastManifests) return
                try {
                    const parsed = JSON.parse(raw)
                    if (!Array.isArray(parsed)) return
                    root._lastManifests = raw
                    // A plugin that was edited starts from its manifest again.
                    root.live = ({})
                    root.plugins = parsed
                } catch (e) {
                    console.warn("MenuBarExtras: failed to parse manifests:", e)
                }
            }
        }
    }

    // One poll per plugin however many monitors there are, and none while no bar is
    // shown or the screen is locked. Unlocking polls at once.
    Instantiator {
        model: root.plugins.filter(p => root.pollSeconds(p) > 0 && root.expandCmd(p.pollCommand).length > 0)
        delegate: Scope {
            id: poll
            required property var modelData
            Process {
                id: pollProc
                command: root.expandCmd(poll.modelData.pollCommand)
                stdout: StdioCollector { onStreamFinished: root.acceptPoll(poll.modelData.id, text.trim()) }
            }
            Timer {
                // A command that never returns, such as curl without a time limit, would be the last one.
                interval: Math.max(10000, root.pollSeconds(poll.modelData) * 1000)
                running: pollProc.running
                onTriggered: pollProc.running = false
            }
            Connections {
                target: root
                function onPollNow() { pollProc.running = true }
            }
            Timer {
                interval: Math.max(1000, root.pollSeconds(poll.modelData) * 1000)
                running: root.bars.length > 0 && !SettingsPreferences.locked
                repeat: true
                triggeredOnStart: true
                onTriggered: if (!pollProc.running) pollProc.running = true
            }
        }
    }
}
