import QtQuick
import QtQuick.Effects
import QtQuick.Window
import Quickshell

Item {
    id: root
    property int size: 16
    property bool pixelAligned: false
    property color tintColor: "white"
    property bool quiet: false
    property bool muted: false
    property string level: ""
    readonly property string resolvedLevel: muted ? "muted" : level || (quiet ? "low" : "high")
    readonly property bool needsTint: !(tintColor.r > 0.96 && tintColor.g > 0.96 && tintColor.b > 0.96)
    width: size
    height: size
    Accessible.ignored: true

    Image {
        objectName: "sound-level-png"
        anchors.centerIn: parent
        width: root.size
        height: root.size
        source: Qt.url("file://" + Quickshell.env("HOME") + "/.local/share/quickintosh/apple-icons/" +
            (root.resolvedLevel === "muted" ? "volume-muted.png"
             : root.resolvedLevel === "medium" ? "volume-medium.png"
             : root.resolvedLevel === "low" ? "volume-low.png"
             : "volume-high.png"))
        sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio * 2), Math.ceil(height * Screen.devicePixelRatio * 2))
        fillMode: Image.PreserveAspectFit
        smooth: true
        mipmap: true
        opacity: root.tintColor.a // the effect does not take it from the colour
        layer.enabled: root.needsTint
        layer.textureSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio * 2), Math.ceil(height * Screen.devicePixelRatio * 2))
        layer.effect: MultiEffect {
            colorization: 1
            colorizationColor: Qt.rgba(root.tintColor.r, root.tintColor.g, root.tintColor.b, 1)
        }
    }
}
