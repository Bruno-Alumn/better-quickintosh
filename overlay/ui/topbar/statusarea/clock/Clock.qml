import Quickshell
import QtQuick
import qs.services

Item {
    id: root
    property color color: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null, "right")
    implicitWidth: label.implicitWidth
    implicitHeight: 24

    SystemClock {
        id: clock
        precision: String(ShellConfig.options.topbar.clockFormat).indexOf("s") !== -1
            ? SystemClock.Seconds
            : SystemClock.Minutes
    }

    Text {
        id: label
        anchors.verticalCenter: parent.verticalCenter
        text: {
            const raw = I18n.date(clock.date, ShellConfig.options.topbar.clockTextVisible ? ShellConfig.options.topbar.clockFormat : "HH:mm")
            return ShellConfig.options.topbar.clockTextVisible
                ? raw.replace(/ (\d{1,2}:\d{2}(?::\d{2})?(?: [AP]M)?)$/, "  $1")
                : raw
        }
        color: root.color
        font.family: "SF Pro Text"
        font.pixelSize: 13
        font.weight: Font.Medium
        font.letterSpacing: -0.15
        font.hintingPreference: Font.PreferNoHinting
        renderType: Text.NativeRendering
    }
}
