import QtQuick
import Quickshell.Services.Pipewire
import qs.components
import qs.services

// The music tile grown to the full grid. It follows the position only while it is open.
Item {
    id: root
    required property bool opened
    required property string art
    required property string title
    property real position: 0
    property real length: 0
    readonly property var speaker: Pipewire.defaultAudioSink
    signal closeRequested()
    signal outputsRequested()
    implicitHeight: column.implicitHeight + 32

    function formatTime(s) {
        const t = Math.max(0, Math.floor(s))
        return Math.floor(t / 60) + ":" + String(t % 60).padStart(2, "0")
    }

    // Read the player that is on display, not whichever one playerctl would pick.
    function refresh() {
        const player = MprisState.activePlayer
        root.position = player && player.positionSupported ? Math.max(0, player.position) : 0
        root.length = player && player.lengthSupported ? Math.max(0, player.length) : 0
    }
    Timer {
        interval: 1000
        running: root.opened
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    component Slider: Item {
        id: slider
        property real value: 0
        property string name: ""
        activeFocusOnTab: true
        Accessible.role: Accessible.Slider
        Accessible.name: name
        Accessible.description: Math.round(value * 100) + " %"
        Accessible.focusable: true
        Accessible.onIncreaseAction: padStep(1)
        Accessible.onDecreaseAction: padStep(-1)
        Keys.onLeftPressed: padStep(-1)
        Keys.onRightPressed: padStep(1)
        onVisibleChanged: if (!visible) focus = false
        readonly property real trackHeight: 4
        signal moved(real value)
        height: 16
        function padStep(dx) { moved(Math.max(0, Math.min(1, value + dx * .05))) }
        function moveTo(x) {
            // Never assign value here: that would destroy the caller's binding.
            moved(Math.min(Math.max(x / area.width, 0), 1))
        }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            height: slider.trackHeight
            radius: height / 2
            color: Theme.pick(Qt.rgba(0, 0, 0, 0.14), Qt.rgba(1, 1, 1, 0.25))
        }
        Rectangle {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(slider.trackHeight, slider.value * parent.width)
            height: slider.trackHeight
            radius: height / 2
            color: slider.activeFocus ? Theme.accent : Theme.pick("#007AFF", "#fff")
        }
        Rectangle {
            width: 12
            height: 12
            radius: 6
            color: Theme.pick("#007AFF", "#fff")
            visible: area.pressed || slider.activeFocus
            anchors.verticalCenter: parent.verticalCenter
            x: Math.min(Math.max(slider.value * parent.width - width / 2, 0), parent.width - width)
        }
        MouseArea {
            id: area
            anchors.fill: parent
            anchors.topMargin: -8
            anchors.bottomMargin: -8
            onPressed: mouse => slider.moveTo(mouse.x)
            onPositionChanged: mouse => { if (pressed) slider.moveTo(mouse.x) }
        }
    }

    component Transport: CFVI {
        id: transport
        property string name: ""
        signal activated()
        anchors.verticalCenter: parent?.verticalCenter
        width: 30
        height: 26
        MouseArea {
            anchors.fill: parent
            anchors.margins: -10
            onClicked: padActivate()
            function padActivate() { transport.activated() }
        }
        KeyTarget {
            anchors.margins: -6
            name: transport.name
            radius: 10
            ring: Theme.accent
            onActivated: transport.activated()
        }
    }

    MouseArea {
        anchors.fill: parent
        preventStealing: true
        onClicked: root.closeRequested()
    }

    Column {
        id: column
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: 16
        spacing: 14

        CFClippingRect {
            width: parent.width
            height: width
            radius: 20
            color: Theme.pick(Qt.rgba(0, 0, 0, 0.08), Qt.rgba(1, 1, 1, 0.18))

            Image {
                anchors.fill: parent
                source: root.art
                fillMode: Image.PreserveAspectCrop
                visible: root.art !== ""
            }
            CFText {
                anchors.centerIn: parent
                text: I18n.tr("♪")
                font.pixelSize: 44
                gray: true
                visible: root.art === ""
            }
        }

        Column {
            width: parent.width
            spacing: 2
            CFText {
                width: parent.width
                text: root.title
                font.pixelSize: 16
                font.weight: Font.Bold
                elide: Text.ElideRight
            }
            CFText {
                width: parent.width
                text: MprisState.trackArtist
                font.pixelSize: 12
                gray: true
                elide: Text.ElideRight
            }
        }

        Column {
            width: parent.width
            spacing: 4

            Slider {
                width: parent.width
                name: I18n.tr("Position")
                value: root.length > 0 ? root.position / root.length : 0
                onMoved: value => {
                    if (!MprisState.canSeek || root.length <= 0) return
                    root.position = value * root.length
                    MprisState.seek(root.position)
                }
            }

            Item {
                width: parent.width
                height: 14
                CFText {
                    anchors.left: parent.left
                    text: root.formatTime(root.position)
                    font.pixelSize: 10
                    gray: true
                }
                CFText {
                    anchors.right: parent.right
                    text: root.formatTime(root.length)
                    font.pixelSize: 10
                    gray: true
                }
            }
        }

        Item {
            width: parent.width
            height: 44

            Row {
                anchors.centerIn: parent
                spacing: 42
                Transport {
                    icon: "music/backward.svg"
                    name: I18n.tr("Previous track")
                    onActivated: MprisState.previous()
                }
                Transport {
                    width: 40
                    height: 40
                    icon: MprisState.isPlaying ? "music/pause.svg" : "music/play.svg"
                    name: MprisState.isPlaying ? I18n.tr("Pause") : I18n.tr("Play")
                    onActivated: MprisState.togglePlaying()
                }
                Transport {
                    icon: "music/forward.svg"
                    name: I18n.tr("Next track")
                    onActivated: MprisState.next()
                }
            }
        }

        Item {
            width: parent.width
            height: 24

            SoundLevelIcon {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                tintColor: Theme.ink(root, false)
                quiet: true
                size: 12
            }
            Slider {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 22
                anchors.rightMargin: 22
                name: I18n.tr("Volume")
                value: root.speaker?.audio && !root.speaker.audio.muted ? root.speaker.audio.volume : 0
                onMoved: value => {
                    if (!root.speaker?.audio) return
                    root.speaker.audio.muted = false
                    root.speaker.audio.volume = value
                }
            }
            SoundLevelIcon {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                tintColor: Theme.ink(root, false)
                quiet: false
                size: 16
            }
        }

        Item {
            width: parent.width
            height: output.height

            Rectangle {
                id: output
                anchors.horizontalCenter: parent.horizontalCenter
                width: outputName.implicitWidth + 28
                height: 30
                radius: 15
                color: Theme.pick(Qt.rgba(0, 0, 0, 0.08), Qt.rgba(1, 1, 1, 0.10))

                Row {
                    id: outputName
                    anchors.centerIn: parent
                    spacing: 6
                    CFVI {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: String(root.speaker?.name || "").startsWith("bluez_") ? "bluetooth/bluetooth.svg" : "volume/audio-volume-3.svg"
                        size: 12
                    }
                    CFText {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, output.parent.width - 46)
                        text: root.speaker?.description || I18n.tr("Sortie audio")
                        font.pixelSize: 11
                        font.weight: Font.Bold
                        elide: Text.ElideRight
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: padActivate()
                    function padActivate() { root.outputsRequested() }
                }
                KeyTarget {
                    name: I18n.tr("Output")
                    details: root.speaker?.description || ""
                    radius: 15
                    ring: Theme.accent
                    onActivated: root.outputsRequested()
                }
            }
        }
    }
}
