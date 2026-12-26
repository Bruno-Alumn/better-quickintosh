import qs.services as RenderPolicy
import QtQuick
import QtQuick.Effects
import qs.services

Item {
    id: m

    property string text: I18n.tr("")
    property color color: "white"
    property string fam: "SF Pro Text"
    property int pixelSize: 16
    property int weight: Font.Medium
    property real fade: 18
    property real startPad: 0
    property real speed: 34
    property bool animate: true

    height: Math.ceil(pixelSize * 1.3)
    readonly property real gap: pixelSize * 3
    readonly property bool overflow: probe.implicitWidth > width - startPad
    property real scrollX: 0

    Text {
        id: probe
        visible: false
        text: m.text
        textFormat: Text.PlainText
        font.family: m.fam
        font.pixelSize: m.pixelSize
        font.weight: m.weight
    }

    Item {
        id: strip
        anchors.fill: parent
        visible: false
        clip: true
        Row {
            x: m.startPad + m.scrollX
            spacing: m.gap
            Text {
                text: m.text
                textFormat: Text.PlainText
                color: m.color
                height: strip.height
                verticalAlignment: Text.AlignVCenter
                font.family: m.fam
                font.pixelSize: m.pixelSize
                font.weight: m.weight
            }
            Text {
                visible: m.overflow
                text: m.text
                textFormat: Text.PlainText
                color: m.color
                height: strip.height
                verticalAlignment: Text.AlignVCenter
                font.family: m.fam
                font.pixelSize: m.pixelSize
                font.weight: m.weight
            }
        }
    }

    Rectangle {
        id: edgeMask
        anchors.fill: parent
        visible: false
        layer.enabled: true
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "transparent" }
            GradientStop { position: Math.min(0.45, m.fade / Math.max(1, m.width)); color: "black" }
            GradientStop { position: Math.max(0.55, 1 - m.fade / Math.max(1, m.width)); color: "black" }
            GradientStop { position: 1.0; color: "transparent" }
        }
    }
    MultiEffect {
        anchors.fill: parent
        source: strip
        maskEnabled: m.overflow
        maskSource: edgeMask
    }

    // A running loop keeps the distance of the text it started with.
    function restartScroll() { if (marquee.running) marquee.restart() }
    onTextChanged: { scrollX = 0; Qt.callLater(m.restartScroll) }
    SequentialAnimation {
        id: marquee
        running: m.overflow && m.animate && m.visible && RenderPolicy.RenderingState.ambientAnimations
        loops: Animation.Infinite
        onRunningChanged: if (!running) m.scrollX = 0
        PauseAnimation { duration: 2400 }
        NumberAnimation {
            target: m
            property: "scrollX"
            from: 0
            to: -(probe.implicitWidth + m.gap)
            duration: Math.max(1, (probe.implicitWidth + m.gap) / m.speed * 1000)
            easing.type: Easing.Linear
        }
    }
}
