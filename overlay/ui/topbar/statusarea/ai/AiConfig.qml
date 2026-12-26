pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property string provider:    "anthropic"
    property string cloudModel:  "claude-sonnet-5"
    property string ollamaModel: ""
    property string ollamaHost:  "http://localhost:11434"
    property var    ollamaModels: []

    property var keys: ({})
    property bool keyringAvailable: false
    property bool keysLoaded: false

    property var customProviders: []

    property string whisperModel: "base"
    property string whisperLang:  "auto"
    property string whisperModelPath: ""

    property string systemPrompt: ""

    readonly property string keyringSchemeAttr: "quickshell-ai-provider"
    readonly property string keyringLabel: "Quickshell AI panel key"

    function getKey(pid) {
        return root.keys[pid] || ""
    }

    // Keys that the keyring did not take, for example without a login keyring, and "" for one that it did not
    // give up. They are in the settings file and newer than what the keyring has.
    property var unkept: ({})
    // When a key was last changed. The shell and the Settings app are two programs with one keyring: this is
    // in the file they both watch.
    property double keysChanged: 0

    function setKey(pid, val) {
        val = String(val).trim()
        if (val === root.getKey(pid)) return
        if (val === "") return root.removeKey(pid)
        var k = Object.assign({}, root.keys)
        k[pid] = val
        root.keys = k
        if (root.keyringAvailable) {
            _storeKeyInKeyring(pid, val)
        } else {
            _keysMoved()
        }
    }

    function removeKey(pid) {
        var k = Object.assign({}, root.keys)
        delete k[pid]
        root.keys = k
        if (root.keyringAvailable) {
            _forget(pid)
            _removeKeyFromKeyring(pid)
        } else {
            _keysMoved()
        }
    }

    function _forget(pid) {
        var kept = Object.assign({}, root.unkept)
        delete kept[pid]
        root.unkept = kept
    }

    function _keysMoved() {
        root.keysChanged = Date.now()
        _saveTimer.restart()
    }

    function set(key, value) {
        root[key] = value
        _saveTimer.restart()
    }

    function addCustomProvider(id, endpoint, format, model) {
        var list = root.customProviders.filter(function(p) { return p.id !== id })
        list.push({ id: id, endpoint: endpoint, format: format, model: model })
        root.customProviders = list
        _saveTimer.restart()
    }

    function removeCustomProvider(id) {
        root.customProviders = root.customProviders.filter(function(p) { return p.id !== id })
        _saveTimer.restart()
    }

    FileView {
        path:root.keysLoaded ? root._path:""
        watchChanges:true
        onFileChanged:reload()
        onLoaded:{
            if(_saveTimer.running)return
            try{const value=JSON.parse(text());for(const key of ['provider','cloudModel','ollamaModel','ollamaHost','whisperModel','whisperLang','systemPrompt'])if(value[key]!==undefined && root[key]!==value[key])root[key]=value[key]
                if(value.customProviders && JSON.stringify(value.customProviders)!==JSON.stringify(root.customProviders))root.customProviders=value.customProviders
                if(value.keysChanged && value.keysChanged!==root.keysChanged){root.keysChanged=value.keysChanged;root._readKeys(value.keys || ({}))}
            }catch(error){}
        }
    }
    property string _home: ""
    property string _path: _home !== "" ? _home + "/.config/macos-shell/ai.json" : ""

    Process {
        id: _getHome
        command: ["sh", "-c", "echo $HOME"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                root._home = text.trim()
                _checkKeyring.running = true
            }
        }
    }

    Process {
        id: _checkKeyring
        command: ["sh", "-c", "command -v secret-tool >/dev/null 2>&1 && echo yes || echo no"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                root.keyringAvailable = text.trim() === "yes"
                _load.running = true
            }
        }
    }

    Process {
        id: _load
        command: ["sh", "-c",
            "mkdir -p \"$(dirname '" + root._path + "')\" && cat '" + root._path + "' 2>/dev/null || echo '{}'"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                var o = ({})
                try {
                    o = JSON.parse(text) || ({})
                    if (o.provider)         root.provider         = o.provider
                    if (o.cloudModel)       root.cloudModel       = o.cloudModel
                    if (o.ollamaModel)      root.ollamaModel      = o.ollamaModel
                    if (o.ollamaHost)       root.ollamaHost       = o.ollamaHost
                    if (o.customProviders)  root.customProviders  = o.customProviders
                    if (o.whisperModel)     root.whisperModel     = o.whisperModel
                    if (o.whisperLang)      root.whisperLang      = o.whisperLang
                    if (o.systemPrompt !== undefined) root.systemPrompt = o.systemPrompt
                    if (o.keysChanged)      root.keysChanged      = o.keysChanged
                } catch(e) {
                    // Not to be written over with the defaults: it may hold providers and keys.
                    Quickshell.execDetached(["cp", "--", root._path, root._path + ".broken"])
                }
                root._readKeys(o.keys || ({}))
                if (root.keyringAvailable)
                    for (const pid in root.unkept) if (root.unkept[pid] === "") root._removeKeyFromKeyring(pid)
            }
        }
    }

    function _allProviderIdsForKeyring() {
        var ids = ["anthropic", "openai", "google"]
        for (var i = 0; i < root.customProviders.length; i++) ids.push(root.customProviders[i].id)
        return ids
    }

    // The keys of the keyring, and over them those of the settings file.
    function _readKeys(own) {
        if (root.keyringAvailable) {
            root.unkept = own
            _loadKeysFromKeyring()
        } else {
            root._haveKeys(own)
        }
    }

    function _haveKeys(all) {
        const some = {}
        for (const pid in all) if (all[pid] !== "") some[pid] = all[pid]
        root.keys = some
        root.keysLoaded = true
    }

    function _loadKeysFromKeyring() {
        var ids = root._allProviderIdsForKeyring()
        _keyringLoadQueue = ids.slice()
        _loaded = Object.assign({}, root.unkept)
        if (!_keyringGet.running) _loadNextKeyringEntry()
    }

    property var _keyringLoadQueue: []
    property var _loaded: ({})

    function _loadNextKeyringEntry() {
        if (root._keyringLoadQueue.length === 0) {
            root._haveKeys(root._loaded)
            return
        }
        var pid = root._keyringLoadQueue.shift()
        _keyringGet.command = ["secret-tool", "lookup", root.keyringSchemeAttr, pid]
        _keyringGet._pid = pid
        _keyringGet.running = true
    }

    Process {
        id: _keyringGet
        property string _pid: ""
        property bool _settled: false
        command: []
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                if (_keyringGet._settled) return
                _keyringGet._settled = true
                var v = text.replace(/\n$/, "")
                if (v !== "" && !(_keyringGet._pid in root.unkept)) root._loaded[_keyringGet._pid] = v
                root._loadNextKeyringEntry()
            }
        }
        onExited: function(exitCode) {
            if (_keyringGet._settled) return
            _keyringGet._settled = true
            root._loadNextKeyringEntry()
        }
        onRunningChanged: {
            if (running) _keyringGet._settled = false
        }
    }

    function _storeKeyInKeyring(pid, val) {
        // Through the pipe: everybody can read the arguments of a program.
        var proc = _keyStoreComponent.createObject(root, { command: ["secret-tool", "store", "--label=" + root.keyringLabel, root.keyringSchemeAttr, pid], pid: pid, secret: val })
        proc.running = true
    }

    function _removeKeyFromKeyring(pid) {
        var proc = _keyStoreComponent.createObject(root, { command: ["secret-tool", "clear", root.keyringSchemeAttr, pid], pid: pid })
        proc.running = true
    }

    property Component _keyStoreComponent: Component {
        Process {
            id: storeProc
            property string pid: ""
            property string secret: ""
            stdinEnabled: true
            onStarted: {
                if (secret !== "") write(secret)
                stdinEnabled = false
            }
            onExited: function(code) {
                const known = root.unkept[pid]
                if (code === 0) root._forget(pid)
                else root.unkept = Object.assign({}, root.unkept, { [pid]: secret })
                if (secret !== "" || known !== "" || code === 0) root._keysMoved()
                storeProc.destroy()
            }
        }
    }

    AiFiles { id: files }

    Timer {
        id: _saveTimer
        interval: 800
        repeat:   false
        onTriggered: {
            if (!root.keysLoaded) { restart(); return }
            var o = {
                provider:         root.provider,
                cloudModel:       root.cloudModel,
                ollamaModel:      root.ollamaModel,
                ollamaHost:       root.ollamaHost,
                customProviders:  root.customProviders,
                whisperModel:     root.whisperModel,
                whisperLang:      root.whisperLang,
                systemPrompt:     root.systemPrompt
            }
            var kept = root.keyringAvailable ? root.unkept : root.keys
            if (Object.keys(kept).length > 0) o.keys = kept
            if (root.keysChanged) o.keysChanged = root.keysChanged
            files.save(root._path, JSON.stringify(o))
        }
    }

    function refreshOllamaModels() {
        _ollamaList.running = true
    }

    Process {
        id: _ollamaList
        command: ["sh", "-c", "ollama list 2>/dev/null | tail -n +2 | awk '{print $1}'"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = text.trim().split("\n").filter(function(l) { return l !== "" })
                root.ollamaModels = lines
                if (lines.length > 0 && root.ollamaModel === "")
                    root.set("ollamaModel", lines[0])
                if (lines.length > 0 && root.ollamaModel !== "" && lines.indexOf(root.ollamaModel) === -1)
                    root.set("ollamaModel", lines[0])
            }
        }
    }

    Timer { interval: 500; running: true; repeat: false; onTriggered: root.refreshOllamaModels() }
    Timer { interval: 30000; running: true; repeat: true; onTriggered: root.refreshOllamaModels() }
}
