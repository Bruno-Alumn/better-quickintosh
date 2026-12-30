import qs.services as RenderPolicy
import QtQuick
import QtQuick.Layouts
import QtQuick.VectorImage
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.components
import qs.services

Item {
    id: root
    signal closeRequested()
    property bool needsKeyboard: false
    implicitHeight: content.implicitHeight + 18

    readonly property var sink: Pipewire.defaultAudioSink
    // Filtered sink names from switch-audio-output.sh --list (hides unplugged HDMI ports,
    // echo-cancel virtual sink, and raw speaker when HP ENVY B&O EQ sink is present).
    property var availableSinkNames: null

    Process {
        id: sinkFilterProc
        command: [Quickshell.env("HOME") + "/.config/quickintosh/hypr/switch-audio-output.sh", "--list"]
        onExited: if (root._probeAgain) { root._probeAgain = false; Qt.callLater(root.refreshAvailableSinks) }
        stdout: StdioCollector {
            onStreamFinished: {
                var set = {}
                var lines = text.split("\n")
                var count = 0
                for (var i = 0; i < lines.length; i++) {
                    var name = lines[i].trim()
                    if (name.length > 0) {
                        set[name] = true
                        count++
                    }
                }
                root.availableSinkNames = count > 0 ? set : null
            }
        }
    }

    function refreshAvailableSinks() {
        // A probe that is already running may have read the list too early.
        if (sinkFilterProc.running) { root._probeAgain = true; return }
        sinkFilterProc.running = true
    }
    property bool _probeAgain: false
    // The panel is kept alive between openings and HDMI port changes do not alter
    // the node count, so probe again each time it is shown.
    readonly property bool panelShown: visible && (QsWindow.window ? QsWindow.window.visible : false)
    onPanelShownChanged: if (panelShown) root.refreshAvailableSinks()

    Component.onCompleted: root.refreshAvailableSinks()

    // Every app that starts or stops playing changes the node count. The list is
    // probed again whenever the panel is shown, so a hidden panel has no use for it.
    readonly property int _nodeCount: Pipewire.nodes.values.length
    on_NodeCountChanged: if (root.panelShown) root.refreshAvailableSinks()

    readonly property var outputs: {
        var all = []
        var nodes = Pipewire.nodes.values
        var hasBo = false
        for (var i = 0; i < nodes.length; i++) {
            var n = nodes[i]
            if (n.audio && !n.isStream && n.isSink) {
                if (n.name === "effect_input.hp_envy_bo_speakers") hasBo = true
                all.push(n)
            }
        }
        var allowed = root.availableSinkNames
        var list = []
        for (var j = 0; j < all.length; j++) {
            var s = all[j]
            var isCurrent = root.sink && s.id === root.sink.id
            if (allowed) {
                if (allowed[s.name] || isCurrent) list.push(s)
            } else {
                // Immediate pre-probe filter: always hide echo-cancel & raw speaker when B&O EQ exists
                if (s.name.indexOf("echo_cancel_sink.") === 0) continue
                if (hasBo && s.name.indexOf("HiFi__Speaker__sink") >= 0 && !isCurrent) continue
                list.push(s)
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
        if (node && node.name) {
            Quickshell.execDetached([
                Quickshell.env("HOME") + "/.config/quickintosh/menubar.d/scripts/audio-set-sink.sh",
                node.name,
                "--quiet"
            ])
        }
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
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        anchors.topMargin: 10
        spacing: 8

        RowLayout {
            Layout.fillWidth: true

            CFText {
                text: I18n.tr("Sound")
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }

            Item {
                Layout.fillWidth: true
            }

            CFText {
                text: Math.round((root.muted ? 0 : root.volume) * 100) + "%"
                gray: root.muted
                font.pixelSize: 12
                font.weight: Font.Medium
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Item {
                width: 14
                height: 14
                Layout.alignment: Qt.AlignVCenter

                SoundLevelIcon {
                    objectName: 'volume-panel-level'
                    anchors.fill: parent
                    size: muted ? 14 : 10 // without its waves the picture is all speaker: as large as the one on the right
                    muted: root.muted || root.volume === 0
                    level: 'low'
                    tintColor: Theme.ink(parent, true)
                }

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: padActivate()
                    function padActivate() { root.toggleMute() }
                }
                KeyTarget { name: I18n.tr("Mute"); toggles: true; on: root.muted; radius: 6; onActivated: root.toggleMute() }
            }

            CFSlider {
                id: volSlider; autoHideHandle:true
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
                width: 14
                height: 14
                Layout.alignment: Qt.AlignVCenter

                SoundLevelIcon {
                    anchors.centerIn: parent
                    size: 14
                    tintColor: Theme.ink(parent, true)
                }
            }
        }

        Rectangle {
            visible: root.outputs.length > 1
            Layout.fillWidth: true
            height: 1
            color: Theme.separator
        }

        ColumnLayout {
            visible: root.outputs.length > 1
            Layout.fillWidth: true
            spacing: 4

            CFText {
                text: I18n.tr("Output")
                gray: true
                font.pixelSize: 11
                font.weight: Font.DemiBold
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
                        Layout.leftMargin: -6; Layout.rightMargin: -6 // the text is in line with the headings
                        height: 28
                        radius: 6
                        color: outputMouse.containsMouse ? Theme.fillHover : "transparent"

                        Behavior on color {
                            ColorAnimation { duration: RenderPolicy.ShellMotion.duration(150) }
                        }

                        readonly property bool isActive: root.sink && outputRow.modelData.id === root.sink.id

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            spacing: 8

                            Rectangle {
                                width: 22
                                height: 22
                                radius: 11
                                color: outputRow.isActive ? Theme.accent : Theme.fillControl
                                Layout.alignment: Qt.AlignVCenter

                                Behavior on color {
                                    ColorAnimation { duration: RenderPolicy.ShellMotion.duration(200) }
                                }

                                SoundLevelIcon {
                                    anchors.centerIn: parent
                                    size: 13
                                    tintColor: outputRow.isActive ? Theme.onAccent : Theme.ink(parent, false)
                                }
                            }

                            CFText {
                                text: root.outputLabel(outputRow.modelData)
                                font.pixelSize: 12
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
                            onClicked: padActivate()
                            function padActivate() { root.setDefaultOutput(outputRow.modelData) }
                        }
                        KeyTarget { name: root.outputLabel(outputRow.modelData); toggles: true; on: !!outputRow.isActive; radius: 6; onActivated: root.setDefaultOutput(outputRow.modelData) }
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
            Layout.leftMargin: -6; Layout.rightMargin: -6
            height: 26
            radius: 6
            color: soundSettingsMouse.containsMouse ? Theme.fillHover : "transparent"

            Behavior on color {
                ColorAnimation { duration: RenderPolicy.ShellMotion.duration(150) }
            }

            CFText {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 6
                anchors.rightMargin: 6
                text: I18n.tr("Sound Settings…")
                font.pixelSize: 12
                elide: Text.ElideRight
            }

            MouseArea {
                id: soundSettingsMouse
                objectName: "sound-settings-shortcut"
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: padActivate()
                function padActivate() {
                    SettingsLauncher.open("sound")
                    root.closeRequested()
                }
            }
            KeyTarget { name: I18n.tr("Sound Settings…"); radius: 6; onActivated: soundSettingsMouse.padActivate() }
        }
    }
}
