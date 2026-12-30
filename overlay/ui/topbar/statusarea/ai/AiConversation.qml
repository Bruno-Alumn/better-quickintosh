import QtQuick
import Quickshell
import qs.services
import "AiText.js" as AiText

// The conversation of an open window: what is shown, the reply on its way, tools awaiting approval and commands.
Scope {
    id: root

    required property AiSession session
    readonly property alias entries: shown
    readonly property alias tools: toolQueue
    property bool loading: false

    signal replyGrew()
    signal keyNeeded(string provider)

    property string _reply: ""
    property int _replyIndex: -1
    // Calls of the last reply that wait for the user, in the order of the queue, and the results of the others.
    // The services refuse a conversation in which a call has no result, or a result no call.
    property var _calls: []
    property var _results: []
    property string _refusal: ""
    property string _callFormat: ""
    property int _retry: 0 // 1: an action was written so that it cannot be read; 2: the assistant was told, once a question

    ListModel { id: shown }

    AiProvider {
        id: provider
        onReplied: text => root._extendReply(text)
        onFinished: (format, calls, cut) => root._endReply(format, calls, cut)
        onFailed: message => root.fail(message)
    }

    AiTools {
        id: toolQueue
        resultCallback: output => root._giveResult(output)
        blockedCallback: (command, reason, again) => root._refuse(command, reason, again)
    }

    Component.onCompleted: {
        session.entries.forEach(entry => shown.append(entry))
        AiConfig.refreshOllamaModels() // each time the assistant opens, not all day long
    }
    Component.onDestruction: {
        provider.abort()
        _keepReply()
        _settle()
        _save()
    }

    function send(text) {
        if (AiCommands.isSlashCommand(text)) {
            _command(text)
            return
        }
        _settle()
        root._retry = 0
        _show("user", text)
        session.messages.push({ role: "user", content: text })
        _request()
    }

    function fail(message) {
        _keepReply()
        root.loading = false
        _show("tool", message)
    }

    // Something went wrong beside the talk, for example with the microphone: an answer goes on.
    function note(message) { _show("tool", message) }

    // The button beside the dots.
    function stop() {
        if (!root.loading) return
        provider.abort()
        fail(I18n.tr("Stopped."))
    }

    // What a reply had said when it ended early stays, for the person and for the service.
    function _keepReply() {
        _flush()
        if (root._reply !== "") {
            const said = { role: "assistant", content: root._reply }
            session.entries.push(said)
            session.messages.push(said)
        }
        root._reply = ""
        root._replyIndex = -1
    }

    function _show(role, content) {
        const entry = { role, content }
        shown.append(entry)
        session.entries.push(entry)
    }

    // Who goes on without answering has declined.
    function _settle() {
        for (const call of root._calls) root._results.push({ id: call.id, name: call.name, output: I18n.tr("(action annulée)") })
        if (root._results.length > 0) session.messages.push(...provider.toolResults(root._callFormat, root._results))
        root._calls = []
        root._results = []
        root._callFormat = ""
        toolQueue.clearQueue()
    }

    function _save() {
        if (session.messages.length > 0) session.chatId = AiChats.saveChat(session.messages, AiConfig.cloudModel, session.chatId)
    }

    function _stop() {
        provider.abort()
        root.loading = false
        root._reply = ""
        root._replyIndex = -1
        root._calls = []
        root._results = []
        root._callFormat = ""
        toolQueue.clearQueue()
    }

    function _clear() {
        _stop()
        shown.clear()
        session.messages = []
        session.entries = []
        session.chatId = ""
    }

    function _load(id) {
        if (id === session.chatId) return // it is open, and what is on the disk is older
        AiChats.loadChat(id, chat => {
            if (!chat) {
                root._show("tool", I18n.tr("Impossible de charger cette conversation."))
                return
            }
            root._settle()
            root._save()
            root._stop()
            shown.clear()
            session.messages = chat.messages
            session.entries = AiText.entries(chat.messages)
            session.chatId = id
            for (const entry of session.entries) shown.append(entry)
        })
    }

    function _request() {
        root.loading = true
        root._reply = ""
        root._replyIndex = -1
        session.refresh()
        provider.send(session.messages, session.systemPrompt)
    }

    function _extendReply(text) {
        root._reply += text
        if (!_drawing.running) _drawing.start()
    }

    // The whole reply is laid out anew each time, so not for every word.
    Timer { id: _drawing; interval: 60; onTriggered: root._flush() }

    function _flush() {
        _drawing.stop()
        if (root._reply === "") return
        if (root._replyIndex >= 0) {
            shown.setProperty(root._replyIndex, "content", root._reply)
        } else {
            shown.append({ role: "assistant", content: root._reply })
            root._replyIndex = shown.count - 1
        }
        root.replyGrew()
    }

    function _endReply(format, calls, cut) {
        _flush()
        const content = root._reply
        root.loading = false
        root._reply = ""
        root._replyIndex = -1
        if (content !== "") session.entries.push({ role: "assistant", content })
        if (cut) _show("tool", I18n.tr("The answer reached the longest length and ends here."))
        if (calls.length === 0) {
            session.messages.push({ role: "assistant", content })
            toolQueue.parseActions(content)
            _name()
            if (root._retry === 1 && toolQueue.queue.length === 0) {
                root._retry = 2
                _request()
            }
            return
        }

        session.messages.push({ role: "assistant", content, nativeToolCalls: calls, nativeProvider: format })
        const waiting = []
        root._callFormat = format
        for (const call of calls) {
            // Sent back with each question from now on: a service refuses arguments that are no object.
            if (!call.args || typeof call.args !== "object" || Array.isArray(call.args)) call.args = {}
            root._refusal = I18n.tr("(not run: there is no such tool, or its arguments are missing or no text)")
            if (toolQueue.enqueueFromToolCall(call.name, call.args)) waiting.push(call)
            else _answer(call, root._refusal)
        }
        root._calls = waiting
        if (waiting.length === 0) _handOver()
    }

    function _name() {
        if (session.chatId !== "" || session.messages.length < 2) return
        const first = session.messages.find(message => message.role === "user")
        if (!first) return
        _save()
        const id = session.chatId
        provider.requestTitle(first.content, title => AiChats.updateChatTitle(id, title))
    }

    function _giveResult(output) {
        if (root._calls.length > 0) {
            _answer(root._calls[0], output)
            root._calls = root._calls.slice(1)
            if (root._calls.length === 0) _handOver()
            return
        }
        _show("tool", AiText.fenced(output))
        session.messages.push({ role: "user", content: "[Tool output]\n" + output + "\n\nPlease continue based on this output." })
        _request()
    }

    function _refuse(command, reason, again) {
        if (again) {
            _show("tool", I18n.tr("Not done: ") + command + "\n" + reason)
            session.messages.push({ role: "user", content: "[Not done, the block could not be read]\n" + command + "\n" + reason + "\nWrite the whole block again." })
            if (root._retry === 0) root._retry = 1
            return
        }
        const message = I18n.tr("Commande bloquée : ") + command + I18n.tr("\nRaison : ") + reason
        if (root._callFormat !== "") {
            root._refusal = message + I18n.tr("\n(Ne propose pas d'alternative dangereuse équivalente. Continue autrement si possible.)")
            return
        }
        _show("tool", message)
        session.messages.push({ role: "user", content: I18n.tr("[Action bloquée automatiquement par le système, pas par l'utilisateur]\nCommande refusée : ") + command + I18n.tr("\nRaison : ") + reason + I18n.tr("\nNe propose pas d'alternative dangereuse équivalente. Continue autrement si possible.") })
    }

    function _answer(call, output) {
        _show("tool", AiText.fenced(output))
        root._results.push({ id: call.id, name: call.name, output })
    }

    function _handOver() {
        _settle()
        _request()
    }

    function _command(line) {
        const { ok, error, cmd, rest } = AiCommands.validate(line)
        const action = cmd === "chat" ? "chat " + rest[0] : cmd
        let output = "", checkKey = false

        if (!ok) {
            output = error
        } else if (action === "help") {
            output = I18n.tr("Commandes disponibles :\n") + AiCommands.commands.map(command => "/" + command.name + " " + command.args + " — " + command.desc + "\n").join("")
        } else if (action === "model") {
            AiConfig.set(AiCommands.modelKey(AiConfig.provider), rest.slice(1).join(" "))
            output = I18n.tr("Modèle actif : ") + AiCommands.activeModel()
            checkKey = true
        } else if (action === "provider") {
            const id = AiCommands.providerId(rest[1])
            const models = AiCommands.modelsFor(id)
            AiConfig.set("provider", id)
            // Ollama keeps its own model, which is one of the installed ones.
            if (models.length > 0 && !(id === "ollama" && models.includes(AiConfig.ollamaModel))) AiConfig.set(AiCommands.modelKey(id), models[0])
            output = I18n.tr("Provider actif : ") + id + (models.length ? I18n.tr(" (modèle : ") + AiCommands.activeModel() + ")" : "")
            if (rest[2] === "key") {
                AiConfig.setKey(id, rest.slice(3).join(" "))
                output += I18n.tr("\nClé enregistrée.")
            }
            checkKey = true
        } else if (action === "key" && rest[0] === "remove") {
            AiConfig.removeKey(AiCommands.providerId(rest[1]))
            output = I18n.tr("Clé supprimée pour ") + rest[1]
        } else if (action === "key") {
            AiConfig.setKey(AiCommands.providerId(rest[1]), rest.slice(2).join(" "))
            output = I18n.tr("Clé enregistrée pour ") + rest[1]
        } else if (action === "add") {
            const id = AiCommands.providerId(rest[0]) || rest[0].toLowerCase(), endpoint = rest[1], format = rest[2]
            const model = rest.slice(3).join(" ")
            AiConfig.addCustomProvider(id, endpoint, format, model)
            output = I18n.tr("Provider ajouté : ") + id + " (" + format + I18n.tr(")\nModèle : ") + model + I18n.tr("\n\nActive-le avec /provider set ") + id
        } else if (action === "chat list") {
            output = AiChats.chats.length === 0
                ? I18n.tr("Aucune conversation sauvegardée.")
                : I18n.tr("Conversations sauvegardées :\n") + AiChats.chats.map(chat => "- " + chat.title + "\n").join("") + I18n.tr("\nUtilise /chat load pour en ouvrir une.")
        } else if (action === "chat new") {
            _settle()
            _save()
            _clear()
            return
        } else if (action === "chat load") {
            _load(rest[1])
            return
        } else if (action === "chat delete") {
            AiChats.deleteChat(rest[1])
            if (session.chatId === rest[1]) _clear() // or closing the window would save it again
            output = I18n.tr("Conversation supprimée.")
        } else if (action === "chat clear") {
            AiChats.clearAllChats()
            _clear()
            output = I18n.tr("Tout l'historique des conversations sauvegardées a été supprimé.")
        } else if (action === "clear") {
            _clear()
            return
        }

        const keyless = checkKey && AiCommands.needsKey(AiConfig.provider)
        if (keyless) output += I18n.tr("\n\nAucune clé API pour ") + AiConfig.provider + "."
        _show("tool", output)
        if (keyless) root.keyNeeded(AiConfig.provider)
    }
}
