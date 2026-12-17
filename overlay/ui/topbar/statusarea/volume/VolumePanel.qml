import qs.services as RenderPolicy
import QtQuick
import QtQuick.Layouts
import QtQuick.VectorImage
import Quickshell.Services.Pipewire
import qs.components
import qs.services

Item {
    id: root
    signal closeRequested()
    property bool needsKeyboard: false
    implicitHeight: content.implicitHeight + 24

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var outputs: {
        var list = []
        var nodes = Pipewire.nodes.values
        for (var i = 0; i < nodes.length; i++) {
            var n = nodes[i]
            if (n.audio && !n.isStream && n.isSink) {
                list.push(n)
            }
        }
        return list
    }

    PwObjectTracker {
        objects: (root.sink ? [root.sink] : []).concat(root.outputs)
    }

    readonly property real volume: {
        const v = root.sink && root.sink.audio ? Number(root.sink.audio.volume) : 0
        return isFinite(v) ? Math.max(0, Math.min(1, v)) : 0
    }
    readonly property bool muted: {
        return !!(root.sink && root.sink.audio && root.sink.audio.muted)
    }


    function toggleMute() {
        if (root.sink && root.sink.audio) {
            root.sink.audio.muted = !root.sink.audio.muted
        }
    }

    function setVolume(v) {
        if (root.sink && root.sink.audio) {
            root.sink.audio.muted = false
            root.sink.audio.volume = v
        }
    }

    function setDefaultOutput(node) {
        Pipewire.preferredDefaultAudioSink = node
    }

    function outputLabel(node) {
        if (node.description && node.description.length > 0) return node.description
        if (node.nickname && node.nickname.length > 0) return node.nickname
        return node.name
    }

    ColumnLayout {
        id: content
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        anchors.topMargin: 12
        spacing: 12

        RowLayout {
            Layout.fillWidth: true

            CFText {
                text: I18n.tr("Sound")
                font.pixelSize: 15
                font.weight: Font.Bold
            }

            Item {
                Layout.fillWidth: true
            }

            CFText {
                text: Math.round((root.muted ? 0 : root.volume) * 100) + "%"
                gray: root.muted
                font.pixelSize: 15
                font.weight: Font.Bold
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Item {
                width: 18
                height: 18
                Layout.alignment: Qt.AlignVCenter

                SoundLevelIcon {
                    objectName: 'volume-panel-level'
                    anchors.fill: parent
                    size: 18
                    muted: root.muted || root.volume === 0
                    level: root.volume < 0.33 ? 'low' : root.volume < 0.66 ? 'medium' : 'high'
                    tintColor: Theme.ink(parent, true)
                }

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.toggleMute()
                }
            }

            CFSlider {
                id: volSlider
                Layout.fillWidth: true
                from: 0
                to: 1
                stepSize: 0.01
                onMoved: root.setVolume(value)

                Binding {
                    target: volSlider
                    property: "value"
                    value: root.muted ? 0 : root.volume
                    when: !volSlider.pressed
                }
            }

            Item {
                width: 18
                height: 18
                Layout.alignment: Qt.AlignVCenter

                SoundLevelIcon {
                    anchors.centerIn: parent
                    size: 18
                    tintColor: Theme.ink(parent, true)
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: Theme.separator
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 6

            CFText {
                text: I18n.tr("Output")
                gray: true
                font.pixelSize: 11
                font.weight: Font.Bold
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Repeater {
                    model: root.outputs

                    Rectangle {
                        id: outputRow
                        required property var modelData
                        Layout.fillWidth: true
                        height: 40
                        radius: 8
                        color: outputMouse.containsMouse ? Theme.fillHover : "transparent"

                        Behavior on color {
                            ColorAnimation { duration: RenderPolicy.ShellMotion.duration(150) }
                        }

                        readonly property bool isActive: root.sink && outputRow.modelData.id === root.sink.id

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 10

                            Rectangle {
                                width: 28
                                height: 28
                                radius: 14
                                color: outputRow.isActive ? Theme.accent : Theme.fillControl
                                Layout.alignment: Qt.AlignVCenter

                                Behavior on color {
                                    ColorAnimation { duration: RenderPolicy.ShellMotion.duration(200) }
                                }

                                SoundLevelIcon {
                                    anchors.centerIn: parent
                                    size: 16
                                    tintColor: outputRow.isActive ? Theme.onAccent : Theme.ink(parent, false)
                                }
                            }

                            CFText {
                                text: root.outputLabel(outputRow.modelData)
                                font.pixelSize: 13
                                Layout.alignment: Qt.AlignVCenter
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }

                        MouseArea {
                            id: outputMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.setDefaultOutput(outputRow.modelData)
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: Theme.separator
        }

        Rectangle {
            Layout.fillWidth: true
            height: 32
            radius: 8
            color: soundSettingsMouse.containsMouse ? Theme.fillHover : "transparent"

            Behavior on color {
                ColorAnimation { duration: RenderPolicy.ShellMotion.duration(150) }
            }

            CFText {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                text: I18n.tr("Sound Settings…")
                font.pixelSize: 13
                elide: Text.ElideRight
            }

            MouseArea {
                id: soundSettingsMouse
                objectName: "sound-settings-shortcut"
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    SettingsLauncher.open("sound")
                    root.closeRequested()
                }
            }
        }
    }
}
