import QtQuick
import qs.services
import "Providers.js" as Providers
import "AiText.js" as AiText

// The provider chosen in AiConfig. A sent conversation is answered by any number of `replied`,
// then `finished`, with the calls the model asks for and whether the answer was cut short, or `failed`.
// One request at a time.
Item {
    id: root

    signal replied(string text)
    signal finished(string format, var calls, bool cut)
    signal failed(string message)

    // How long a service may say nothing, in milliseconds.
    property int patience: 120000
    property var _xhr: null
    property var _giveUp: null
    Timer { id: _silence; onTriggered: { root.abort(); root._giveUp() } }

    readonly property var _builtin: [
        { id: "anthropic", endpoint: "https://api.anthropic.com/v1/messages",            format: "anthropic" },
        { id: "openai",    endpoint: "https://api.openai.com/v1/chat/completions",       format: "openai" },
        { id: "google",    endpoint: "https://generativelanguage.googleapis.com/v1beta", format: "gemini" }
    ]

    function _target() {
        const id = AiConfig.provider
        if (id === "ollama")
            return { id, format: id, adapter: Providers.formats.ollama, key: "", model: AiConfig.ollamaModel, endpoint: AiConfig.ollamaHost, tools: null }
        const known = _builtin.concat(AiConfig.customProviders)
        const provider = known.find(provider => provider.id === id) || known[0]
        const format = Providers.formats[provider.format] ? provider.format : "openai"
        return {
            id, format, adapter: Providers.formats[format], key: AiConfig.getKey(id), model: AiConfig.cloudModel, endpoint: provider.endpoint,
            // Not every server that speaks OpenAI's format accepts tools.
            tools: format === "openai" && id !== "openai" ? null : AiToolSchema.tools
        }
    }

    function _post(target, stream, body) {
        const headers = target.adapter.headers(target.key)
        const xhr = new XMLHttpRequest()
        xhr.open("POST", target.adapter.url(target.endpoint, target.model, target.key, stream))
        xhr.setRequestHeader("Content-Type", "application/json")
        for (const name in headers) xhr.setRequestHeader(name, headers[name])
        xhr.send(JSON.stringify(body))
        return xhr
    }

    function send(messages, system) {
        const target = _target()
        if (AiCommands.needsKey(target.id)) {
            root.failed(I18n.tr("Clé API ") + target.id + I18n.tr(" is missing — ") + "/key set " + target.id + I18n.tr(" <ta clé>"))
            return
        }
        const adapter = target.adapter
        const reply = { calls: {}, stop: "", failure: "", said: false }
        reply.text = chunk => { reply.said = true; root.replied(chunk) }
        reply.error = message => reply.failure = String(message || I18n.tr("erreur pendant la génération"))
        abort()
        const xhr = _post(target, true, adapter.body(target.model, system, AiText.prepare(messages, target.format, !!target.tools), target.tools))
        let taken = 0, over = false
        root._xhr = xhr
        root._giveUp = () => root.failed(target.id + ": " + I18n.tr("no answer for %1 seconds").arg(_silence.interval / 1000))
        // A model on this computer may have to be read from the disk first.
        _silence.interval = target.format === "ollama" ? root.patience * 3 : root.patience
        _silence.restart()
        xhr.onreadystatechange = () => {
            if (xhr.readyState < XMLHttpRequest.LOADING || root._xhr !== xhr) return
            _silence.restart()
            const done = xhr.readyState === XMLHttpRequest.DONE
            // Whole lines only: the last one may end in the middle of a character, which is then read as another.
            const text = xhr.responseText
            const end = done ? text.length : text.lastIndexOf("\n") + 1
            const lines = text.substring(taken, end).split("\n")
            taken = Math.max(taken, end)
            for (const line of lines.map(line => line.trim())) {
                if (!line.startsWith(adapter.prefix)) continue
                const data = line.substring(adapter.prefix.length)
                if (data === "[DONE]") over = true
                try { adapter.read(JSON.parse(data), reply) } catch (error) {}
            }
            if (!done) return
            _silence.stop()
            root._xhr = null
            if (xhr.status !== 200) {
                root.failed(_explain(target, xhr))
                return
            }
            const calls = target.tools && reply.stop && (!adapter.toolStop || reply.stop === adapter.toolStop) ? Object.values(reply.calls) : []
            const custom = !["anthropic", "openai", "google", "ollama"].includes(target.id) // not all of them say that they are done
            let failure = reply.failure
            if (!failure && !reply.stop && !over && !(custom && reply.said)) failure = I18n.tr("the connection was lost before the end of the answer")
            if (!failure && !reply.said && calls.length === 0)
                failure = reply.stop === adapter.full ? I18n.tr("the answer was too long") : I18n.tr("the answer was empty") + " (" + (reply.stop || "stop") + ")"
            if (failure) {
                root.failed(target.id + ": " + failure)
                return
            }
            root.finished(target.format, calls.map(_call), reply.stop === adapter.full)
        }
    }

    // Nothing of the request that was on its way arrives after this.
    function abort() {
        const xhr = root._xhr
        root._xhr = null
        _silence.stop()
        if (xhr) xhr.abort()
    }

    function toolResults(format, results) {
        return Providers.formats[format].results(results)
    }

    function requestTitle(message, callback) {
        const target = _target()
        if (AiCommands.needsKey(target.id)) return
        const question = "Summarize this message as a very short title of 3 to 5 words, in the language of the message, without quotes or final punctuation. Answer only with the title.\n\nMessage: " + message.substring(0, 500)
        const xhr = _post(target, false, target.adapter.question(target.model, question))
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            let title = ""
            try { title = target.adapter.answer(JSON.parse(xhr.responseText)).trim() } catch (error) {}
            if (title) callback(title)
        }
    }

    function _call(call) {
        let args = call.args || {}
        try { if (call.json) args = JSON.parse(call.json) } catch (error) {}
        return Object.assign({ id: call.id || "", name: call.name, args }, call.signature ? { signature: call.signature } : {})
    }

    function _explain(target, xhr) {
        if (target.format === "ollama" && xhr.status === 0)
            return "Ollama: " + I18n.tr("cannot reach ") + AiConfig.ollamaHost + I18n.tr(" — vérifie qu'ollama tourne (`ollama serve`)")

        const status = xhr.status
        let reason = I18n.tr("unexpected error")
        if (status === 401 || status === 403) reason = I18n.tr("clé API invalide ou refusée")
        else if (status === 404) reason = I18n.tr("modèle ou endpoint introuvable — vérifie /model set")
        else if (status === 429) reason = I18n.tr("trop de requêtes envoyées d'un coup, attends un peu avant de réessayer")
        else if (status === 400) reason = I18n.tr("requête mal formée (souvent : modèle incompatible avec ce provider)")
        else if (status >= 500) reason = I18n.tr("the server of ") + target.id + I18n.tr(" a un problème de son côté, réessaie plus tard")
        else if (status === 0) reason = I18n.tr("impossible de joindre le serveur (réseau coupé ou domaine bloqué)")

        try {
            const body = JSON.parse(xhr.responseText)
            const { error, message } = Array.isArray(body) ? body[0] : body // Gemini's stream is a list
            const detail = error && (error.message || error) || message
            if (detail && typeof detail === "string") reason += " — " + detail.slice(0, 500)
        } catch (error) {}
        return target.id + ": " + reason
    }
}
