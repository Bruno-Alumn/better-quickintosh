import QtQuick.Window
import Quickshell
import QtQuick
import QtQuick.Layouts
import QtQuick.VectorImage
import Quickshell.Services.UPower
import qs.services

RowLayout {
    id: root
    spacing: 4
    visible: ShellConfig.options.topbar.batteryVisible

    signal toggleBattery(int xPos)


    readonly property bool onBattery:     UPower.onBattery
    readonly property real batPercentage: UPower.displayDevice.isLaptopBattery ? UPower.displayDevice.percentage : 1
    readonly property bool charging:      onBattery ? (UPower.displayDevice.state === 1) : true
    readonly property string batIcon: {
        if (charging) return "battery-charging.png"
        if (batPercentage >= 0.88) return "battery-100.png"
        if (batPercentage >= 0.63) return "battery-75.png"
        if (batPercentage >= 0.38) return "battery-50.png"
        if (batPercentage >= 0.13) return "battery-25.png"
        return "battery-0.png"
    }

    Item {
        id: _batBtn
        width:  24
        height: 18
        Layout.alignment: Qt.AlignVCenter
        visible: ShellConfig.options.topbar.batteryIconVisible

        Image {
            anchors.fill: parent
            source: Qt.url("file://" + Quickshell.env("HOME") + "/.local/share/quickintosh/apple-icons/" + root.batIcon)
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
            sourceSize: Qt.size(128, 96)
            layer.enabled: true
            layer.smooth: true
            layer.mipmap: true
            layer.textureSize: Qt.size(Math.max(64, Math.ceil(width * Screen.devicePixelRatio * 3)), Math.max(48, Math.ceil(height * Screen.devicePixelRatio * 3)))
            layer.effect: ShaderEffect {
                property var source
                property color tint: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null, "right")
                fragmentShader: Quickshell.shellDir + "/components/bar-tint.frag.qsb"
            }
        }

        MouseArea {
            anchors.fill:    parent
            anchors.margins: -4
            cursorShape:     Qt.PointingHandCursor
            onClicked:       root.toggleBattery(root.mapToItem(null, root.width / 2, 0).x)
        }
    }

    Text {
        id: _pctText
        text:           Math.round(root.batPercentage * 100) + "%"
        color:          TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null,"right")
        font.family:    "SF Pro Text"
        font.pixelSize: 13
        renderType:     Text.NativeRendering
        Layout.alignment: Qt.AlignVCenter
        visible: ShellConfig.options.topbar.batteryTextVisible

        MouseArea {
            anchors.fill:    parent
            anchors.margins: -4
            cursorShape:     Qt.PointingHandCursor
            onClicked:       root.toggleBattery(root.mapToItem(null, root.width / 2, 0).x)
        }
    }
}
