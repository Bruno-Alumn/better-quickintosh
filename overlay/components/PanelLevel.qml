pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import Qt5Compat.GraphicalEffects
import qs.services
import qs.components

// One set of measurements and actions for both Control Centers.
Item {
    id: level
    required property bool sound
    required property Item backdrop
    property bool restricted: false
    readonly property bool onLight: Theme.isLight && Theme.themed(level)
    readonly property var audio: sound ? Pipewire.defaultAudioSink?.audio ?? null : null
    readonly property real current: sound ? (audio && !audio.muted ? audio.volume : 0) : BrightnessController.value

    CFText {
        x: 14; y: 10
        text: level.sound ? I18n.tr("Sound") : I18n.tr("Display")
        font.pixelSize: 13
        font.weight: Font.DemiBold
        color: level.restricted ? "white" : Theme.ink(parent, false)
    }
    CFSlider {
        id: slider
        objectName: level.sound ? "volume-track" : "brightness-track"
        Accessible.name: level.sound ? I18n.tr("Sound") : I18n.tr("Display")
        anchors.fill: parent
        anchors.topMargin: 24
        anchors.bottomMargin: 6
        anchors.leftMargin: 40
        anchors.rightMargin: 40
        fillColor: level.onLight ? "#007AFF" : "#f5f5f7"
        autoHideHandle: level.restricted
        glassBackdrop: level.backdrop
        focusPolicy: level.restricted ? Qt.NoFocus : Qt.StrongFocus
        enabled: level.sound ? !!level.audio : BrightnessController.available
        value: enabled ? level.current : 0
        onMoved: {
            if (!level.sound) BrightnessController.set(value)
            else if (level.audio) {
                level.audio.muted = false
                level.audio.volume = value
            }
        }
    }
    component Endpoint: Image {
        required property bool maximum
        objectName: maximum ? "maximum-icon" : "minimum-icon"
        anchors.verticalCenter: slider.verticalCenter
        x: (maximum ? level.width - 22 : 22) - width / 2
        width: level.sound ? (maximum ? 21 : 11) : (maximum ? 16 : 14)
        height: level.sound ? (maximum ? 15 : 14) : (maximum ? 16 : 14)
        fillMode: Image.PreserveAspectFit
        smooth: true
        mipmap: true
        source: Quickshell.shellDir + "/assets/control-gallery/slider-" +
                (level.sound ? (maximum ? "maximum" : "minimum") : (maximum ? "sun-huge" : "sun-small")) + ".png"
        layer.enabled: level.onLight
        layer.textureSize: Qt.size(Math.ceil(width * 4), Math.ceil(height * 4))
        layer.effect: ColorOverlay { color: Theme.ink(level, false) }
    }
    Endpoint { maximum: false }
    Endpoint { maximum: true }
}
