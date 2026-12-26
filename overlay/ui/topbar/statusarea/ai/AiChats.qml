pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root

    property var chats: []
    property bool loaded: false

    property string _home: ""
    property string _dir: _home !== "" ? _home + "/.config/macos-shell/ai-chats" : ""
    property string _indexPath: _dir !== "" ? _dir + "/index.json" : ""

    Process {
        id: _getHome
        command: ["sh", "-c", "echo $HOME"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                root._home = text.trim()
                _loadIndex.running = true
            }
        }
    }

    Process {
        id: _loadIndex
        command: ["sh", "-c",
            "mkdir -p '" + root._dir + "' && cat '" + root._indexPath + "' 2>/dev/null || echo '[]'"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    var arr = JSON.parse(text)
                    if (!Array.isArray(arr)) throw new Error("no list")
                    root.chats = arr
                } catch(e) {
                    // The next save would lose the list of all conversations.
                    Quickshell.execDetached(["cp", "--", root._indexPath, root._indexPath + ".broken"])
                }
                root.loaded = true
            }
        }
    }

    AiFiles { id: files }

    function _saveIndex() {
        if (root._indexPath !== "" && root.loaded) files.save(root._indexPath, JSON.stringify(root.chats))
    }

    function _newId() {
        return "chat_" + Date.now() + "_" + Math.floor(Math.random() * 10000)
    }

    function _chatPath(id) {
        return root._dir + "/" + id + ".json"
    }

    function _titleFrom(messages) {
        for (var i = 0; i < messages.length; i++) {
            if (messages[i].role === "user") {
                var t = String(messages[i].content || "").trim().replace(/\s+/g, " ")
                return t.length > 48 ? t.substring(0, 48) + "…" : (t || I18n.tr("Untitled"))
            }
        }
        return I18n.tr("New conversation")
    }

    function saveChat(messages, model, existingId) {
        if (!messages || messages.length === 0) return ""
        var id = existingId || root._newId()
        var now = Date.now()

        var existing = root.chats.find(function(c) { return c.id === id })
        var title = existing ? existing.title : root._titleFrom(messages)

        var meta = { id: id, title: title, updatedAt: now, messageCount: messages.length, titlePending: !existing }
        var list = root.chats.filter(function(c) { return c.id !== id })
        list.unshift(meta)
        root.chats = list
        root._saveIndex()

        var body = { messages: messages, model: model || "", savedAt: now }
        files.save(root._chatPath(id), JSON.stringify(body))
        return id
    }

    function updateChatTitle(id, title) {
        var t = title.trim().replace(/\s+/g, " ").replace(/^["'“”]+|["'“”]+$/g, "")
        if (t.length > 48) t = t.substring(0, 48) + "…"
        if (t === "") return
        root.chats = root.chats.map(function(c) {
            if (c.id !== id) return c
            var updated = Object.assign({}, c)
            updated.title = t
            updated.titlePending = false
            return updated
        })
        root._saveIndex()
    }

    function deleteChat(id) {
        root.chats = root.chats.filter(function(c) { return c.id !== id })
        root._saveIndex()
        files.remove([root._chatPath(id)])
    }

    function clearAllChats() {
        var ids = root.chats.map(function(c) { return c.id })
        root.chats = []
        root._saveIndex()
        files.remove(ids.map(function(id) { return root._chatPath(id) }))
    }

    function loadChat(id, callback) {
        var proc = _readChatComponent.createObject(root, { _path: root._chatPath(id), _callback: callback })
        proc.running = true
    }

    property Component _readChatComponent: Component {
        Process {
            id: readProc
            property string _path: ""
            property var _callback: null
            command: ["sh", "-c", "cat '" + _path + "' 2>/dev/null || echo '{}'"]
            stdout: StdioCollector {
                onStreamFinished: {
                    var result = null
                    try {
                        var o = JSON.parse(text)
                        if (o.messages) result = o
                    } catch(e) {}
                    if (readProc._callback) readProc._callback(result)
                    readProc.destroy()
                }
            }
        }
    }
}
