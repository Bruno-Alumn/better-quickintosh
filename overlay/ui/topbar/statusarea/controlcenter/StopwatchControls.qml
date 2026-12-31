import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.components
import qs.services

ColumnLayout {
    spacing: 10
    readonly property bool watched: visible && !!QsWindow.window?.visible
    onWatchedChanged: StopwatchState.watchers += watched ? 1 : -1
    Component.onDestruction: if (watched) StopwatchState.watchers--

    CFText {
        text: I18n.tr("Chronomètre")
        font.pixelSize: 15
        font.weight: Font.Bold
        color: Theme.ink(parent, false)
    }

    CFText {
        text: StopwatchState.formatElapsed(StopwatchState.elapsedMs)
        font.pixelSize: 30
        font.weight: Font.Bold
        color: Theme.ink(parent, false)
        Layout.alignment: Qt.AlignHCenter
    }

    RowLayout {
        Layout.alignment: Qt.AlignHCenter
        spacing: 8

        ClockButton {
            text: StopwatchState.running ? I18n.tr("Arrêter") : I18n.tr("Démarrer")
            onActivated: StopwatchState.toggle()
        }
        ClockButton {
            text: I18n.tr("Réinitialiser")
            danger: true
            onActivated: StopwatchState.reset()
        }
    }
}
