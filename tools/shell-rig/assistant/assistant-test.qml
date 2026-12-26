import QtQuick
import Quickshell
import Quickshell.Io
import qs.ui.topbar.statusarea.ai

// The assistant without its window, for test_assistant.py, which puts this beside shell.qml and drives it.
ShellRoot {
    id: root
    property string keyless: ""

    AiSession { id: kept }
    Loader {
        id: open
        active: true
        sourceComponent: AiConversation {
            session: kept
            onKeyNeeded: provider => root.keyless = provider
        }
    }

    IpcHandler {
        target: "assistant"
        function send(text: string): void { open.item.send(text) }
        function stop(): void { open.item.stop() }
        function note(message: string): void { open.item.note(message) }
        function approve(): void { open.item.tools.approveCurrent() }
        function reject(): void { open.item.tools.rejectCurrent() }
        function close(): void { open.active = false }
        function reopen(): void { open.active = true }
        function configure(key: string, value: string): void { AiConfig.set(key, value) }
        function key(provider: string, value: string): void { AiConfig.setKey(provider, value) }
        function state(): string {
            const talk = open.item, entries = []
            for (let i = 0; talk && i < talk.entries.count; i++) {
                const { role, content } = talk.entries.get(i)
                entries.push([role, content.length > 30000 ? content.length + " characters" : content]) // an answer of `ipc` is short
            }
            return JSON.stringify({
                ready: AiConfig.keysLoaded && AiChats.loaded, loading: !!talk && talk.loading, entries, keyless: root.keyless,
                item: talk && talk.tools.current ? talk.tools.current.type : "", busy: !!talk && talk.tools.busy,
                messages: kept.messages.map(message => message.role), chatId: kept.chatId, chats: AiChats.chats,
                keys: AiConfig.keys, unkept: AiConfig.unkept, provider: AiConfig.provider, custom: AiConfig.customProviders.map(provider => provider.id)
            })
        }
    }
}
