import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import QtMultimedia
import Quickshell
import Quickshell.Io
import qs.services

FocusScope {
    id: preview
    objectName: "file-preview"
    required property string path
    palette.windowText: Theme.textPrimary
    palette.buttonText: Theme.textPrimary
    palette.button: Theme.window
    palette.highlight: AppearanceState.wallpaperAccent
    palette.base: Theme.panel
    signal back()
    signal step(int direction)
    signal launch(bool reveal)
    property int page: 1
    property var metadata: ({})
    property bool failed: false
    readonly property string kind: metadata.kind || ""
    property int serial: 0
    function load() {
        ++serial
        metadata = {}
        failed = false
        if (reader.running) reader.running = false
        schedule.restart()
    }
    onPathChanged: { page = 1; load() }
    onPageChanged: load()
    Component.onCompleted: { forceActiveFocus(); load() }
    Timer {
        id: schedule
        interval: 65
        onTriggered: {
            if (!preview.path) return
            if (reader.running) { restart(); return }
            reader.ticket = preview.serial
            reader.command = ["/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3", Quickshell.shellPath("tools/spotlight-inspect.py"), preview.path, String(preview.page)]
            reader.running = true
        }
    }
    Process {
        id: reader
        property int ticket
        stdout: StdioCollector { id: response }
        onExited: code => {
            if (ticket !== preview.serial) return
            try {
                const value = JSON.parse(response.text)
                if (value.path === preview.path) preview.metadata = value
                else preview.failed = true
            } catch (_) { preview.failed = true }
        }
    }
    Keys.priority: Keys.BeforeItem
    Keys.onPressed: e => {
        if (e.key === Qt.Key_Escape || e.key === Qt.Key_Space || (e.key === Qt.Key_Y && e.modifiers & Qt.ControlModifier)) back()
        else if ([Qt.Key_Left, Qt.Key_Up].includes(e.key)) step(-1)
        else if ([Qt.Key_Right, Qt.Key_Down].includes(e.key)) step(1)
        else if (e.key === Qt.Key_PageUp && page > 1) --page
        else if (e.key === Qt.Key_PageDown && page < metadata.pages) ++page
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) launch(false)
        else return
        e.accepted = true
    }
    Rectangle { anchors.fill: parent; radius: 27; color: Theme.plainSurfaces ? Theme.panel : "transparent" }
    MouseArea { anchors.fill: parent }
    component Caption: Text {
        color: Theme.textPrimary
        textFormat: Text.PlainText
        font.family: "SF Pro Text"; font.pixelSize: 12
        elide: Text.ElideMiddle
    }
    ColumnLayout {
        anchors.fill: parent; anchors.margins: 14; spacing: 10
        RowLayout {
            Layout.fillWidth: true
            SpotlightButton { symbol: "back"; text: I18n.tr("Back"); onClicked: preview.back() }
            Caption {
                Layout.fillWidth: true
                text: preview.path.split("/").pop()
                font.pixelSize: 15; font.weight: Font.DemiBold
            }
            SpotlightButton { symbol: "location"; text: I18n.tr("Reveal in Finder"); onClicked: preview.launch(true) }
            SpotlightButton { symbol: "open"; text: I18n.tr("Open"); caption: text; onClicked: preview.launch(false) }
        }
        Rectangle {
            Layout.fillWidth: true; Layout.fillHeight: true
            radius: 13; color: Theme.fillSubtle
            Image {
                id: image
                anchors.fill: parent; anchors.margins: 8
                source: preview.metadata.preview || ""
                fillMode: Image.PreserveAspectFit
                sourceSize: Qt.size(1600, 1600)
                asynchronous: true; autoTransform: true
            }
            Loader {
                id: player
                anchors.fill: parent; anchors.margins: 8
                active: ["video", "audio"].includes(preview.kind)
                sourceComponent: Component {
                    Item {
                        MediaPlayer {
                            id: media
                            source: preview.metadata.url || ""
                            videoOutput: output
                            audioOutput: AudioOutput {}
                            objectName: "spotlight-media"
                            onErrorOccurred: preview.failed = true
                            onMediaStatusChanged: {
                                if (mediaStatus === MediaPlayer.LoadedMedia && preview.kind === "video")
                                    position = Math.min(duration / 2, 300)
                            }
                        }
                        VideoOutput { id: output; anchors.fill: parent; anchors.bottomMargin: 42 }
                        RowLayout {
                            anchors.bottom: parent.bottom; width: parent.width
                            Button {
                                focusPolicy: Qt.NoFocus
                                text: media.playing ? I18n.tr("Pause") : I18n.tr("Play")
                                onClicked: media.playing ? media.pause() : media.play()
                            }
                            Slider {
                                Layout.fillWidth: true
                                to: media.duration; value: media.position
                                onMoved: media.position = value
                            }
                        }
                    }
                }
            }
            ScrollView {
                anchors.fill: parent; anchors.margins: 14; clip: true
                visible: !!preview.metadata.text
                contentWidth: availableWidth
                TextArea {
                    text: preview.metadata.text || ""
                    selectionColor: AppearanceState.wallpaperAccent
                    readOnly: true; selectByMouse: true
                    textFormat: TextEdit.PlainText; wrapMode: TextEdit.WrapAnywhere
                    font.family: "monospace"; font.pixelSize: 13; color: Theme.textPrimary
                    background: null
                    Keys.forwardTo: [preview]
                    onTextChanged: cursorPosition = 0
                }
            }
            Caption {
                anchors.centerIn: parent
                visible: preview.failed || image.status === Image.Error || (!preview.metadata.text && !preview.metadata.preview && !player.active)
                text: !preview.kind && !preview.failed ? I18n.tr("Loading…") : I18n.tr("Preview unavailable")
            }
        }
        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                Layout.fillWidth: true
                Caption { Layout.fillWidth: true; text: preview.path; opacity: .8 }
                Caption {
                    Layout.fillWidth: true; opacity: .7
                    text: preview.metadata.modified ? Qt.locale(I18n.localeName).formattedDataSize(preview.metadata.size)
                          + "  ·  " + preview.metadata.mime + "  ·  " + I18n.date(preview.metadata.modified, "dd/MM/yyyy " + ShellConfig.timeFormat) : ""
                }
            }
            Row {
                visible: preview.metadata.pages > 1
                SpotlightButton { symbol: "back"; text: I18n.tr("Previous page"); enabled: preview.page > 1; onClicked: --preview.page }
                Caption { anchors.verticalCenter: parent.verticalCenter; text: preview.page + " / " + (preview.metadata.pages || 1) }
                SpotlightButton { symbol: "back"; flipped: true; text: I18n.tr("Next page"); enabled: preview.page < preview.metadata.pages; onClicked: ++preview.page }
            }
        }
    }
}
