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
        var level = (batPercentage > 0.95) ? "100" :
                    (batPercentage > 0.85) ? "090" :
                    (batPercentage > 0.75) ? "080" :
                    (batPercentage > 0.65) ? "070" :
                    (batPercentage > 0.55) ? "060" :
                    (batPercentage > 0.45) ? "050" :
                    (batPercentage > 0.35) ? "040" :
                    (batPercentage > 0.25) ? "030" :
                    (batPercentage > 0.15) ? "020" :
                    (batPercentage > 0.05) ? "010" : "000"
        return "battery-" + level + (charging ? "-charging.svg" : ".svg")
    }

    Item {
        id: _batBtn
        width:  16
        height: 16
        Layout.alignment: Qt.AlignVCenter
        visible: ShellConfig.options.topbar.batteryIconVisible

        VectorImage {
        // Keep icon textures above physical resolution without reducing the existing 64px budget.
        layer.smooth: true
        layer.mipmap: true
        layer.textureSize: Qt.size(Math.max(64,Math.ceil(width*Screen.devicePixelRatio*3)), Math.max(64,Math.ceil(height*Screen.devicePixelRatio*3)))

            source: "../../../../assets/icons/battery/" + root.batIcon
            anchors.fill: parent
            preferredRendererType: VectorImage.CurveRenderer
            layer.enabled:true
            layer.effect:ShaderEffect {property var source;property color tint:TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null,"right");fragmentShader:Quickshell.shellDir+"/components/bar-tint.frag.qsb"}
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
