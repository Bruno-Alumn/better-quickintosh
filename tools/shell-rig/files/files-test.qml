import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// The services that keep the user's files, without the rest of the shell; test_files.py drives them.
ShellRoot {
    id: root
    // Prefer: load each only when the test asks.
    readonly property var kinds: ({ tasks: () => TasksState, notes: () => NotesState, alarms: () => AlarmState,
        settings: () => SettingsPreferences, config: () => ShellConfig })

    IpcHandler {
        target: "files"
        function add(kind: string, text: string): void {
            if (kind === "tasks") TasksState.addTask(text)
            else if (kind === "notes") NotesState.addNote(text)
            else AlarmState.addAlarm(7, 30, text, [])
        }
        function page(name: string): void { SettingsPreferences.lastPage = name }
        function duration(value: int): void { SettingsPreferences.notifications.duration = value }
        function server(name: string): void { SettingsPreferences.servers = [{ name: name }] }
        function font(value: real): void { ShellConfig.options.dock.pinnedFiles = [{ path: String(value) }] }
        function state(): string {
            return JSON.stringify({
                tasks: TasksState.tasks.map(task => task.text), notes: NotesState.notes.map(note => note.text), alarms: AlarmState.alarms.map(alarm => alarm.label),
                ready: ShellConfig.ready && SettingsPreferences.ready, unreadable: ShellConfig.unreadable,
                page: SettingsPreferences.lastPage, duration: SettingsPreferences.notifications.duration, servers: SettingsPreferences.servers,
                files: ShellConfig.options.dock.pinnedFiles
            })
        }
    }
}
