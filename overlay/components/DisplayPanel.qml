import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.components
import qs.services

Item {
    id: panel
    signal closeRequested()
    readonly property int panelWidth: 312
    readonly property var outputs: Quickshell.screens
    implicitHeight: body.implicitHeight + 22
    function settings() {
        StatusMenuState.brightnessOpened = false
        SettingsLauncher.open("displays")
    }
    ColumnLayout {
        id: body
        x: 15; y: 12; width: parent.width - 30
        spacing: 7
        Repeater {
            model: panel.outputs
            delegate: ColumnLayout {
                id: row
                required property var modelData
                readonly property string name: modelData.model && modelData.model.toLowerCase() !== "unknown"
                    ? modelData.model : modelData.name || I18n.tr("Display")
                readonly property bool shared: panel.outputs.length === 1 || modelData.name === BrightnessController.outputName
                readonly property bool supported: shared ? BrightnessController.available : endpoint.ready
                Process {
                    id: endpoint
                    property bool ready: false
                    property real level: 0
                    property real pending: -1
                    function send() {
                        if (running || row.shared) return
                        const cmd = ["python3",Quickshell.shellDir+"/tools/monitor_light.py",row.modelData.name]
                        if (pending >= 0) cmd.push(String(pending))
                        pending = -1
                        command = cmd
                        running = true
                    }
                    stdout: StdioCollector {
                        onStreamFinished: {
                            try {
                                const result = JSON.parse(text)
                                endpoint.ready = !!result.available
                                if (endpoint.ready && endpoint.pending < 0) endpoint.level = result.value
                            } catch(e) { endpoint.ready = false }
                        }
                    }
                    onExited: if (pending >= 0) delay.restart()
                }
                Timer { id: delay; interval: 160; onTriggered: endpoint.send() }
                onSharedChanged: if (!shared) delay.restart()
                Component.onCompleted: if (!shared) delay.restart()
                Layout.fillWidth: true
                spacing: 2
                AbstractButton {
                    Layout.fillWidth: true
                    implicitHeight: 36
                    Accessible.name: row.name
                    onClicked: panel.settings()
                    contentItem: Column {
                        Text {
                            width: parent.width - 22; text: row.name; elide: Text.ElideRight
                            font.pixelSize: 14; font.weight: Font.DemiBold; color: Theme.textPrimary
                        }
                        Text {
                            text: row.modelData.name + " · " + row.modelData.width + " × " + row.modelData.height
                            font.pixelSize: 12; color: Theme.textSecondary
                        }
                    }
                    GalleryPngIcon {
                        anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                        iconName: "back"; rotation: 0; size: 14; foreground: Theme.textSecondary
                    }
                }
                RowLayout {
                    Layout.fillWidth: true; spacing: 6
                    opacity: row.supported ? 1 : .47
                    GalleryPngIcon { iconName: "brightness"; size: 13 }
                    TahoeSlider {
                        objectName: "display-brightness-slider"
                        Layout.fillWidth: true
                        Accessible.name: row.name
                        value: row.supported ? (row.shared ? BrightnessController.value : endpoint.level) : 0
                        enabled: row.supported
                        onMoved: {
                            if (!row.supported) return
                            if (row.shared) BrightnessController.set(value)
                            else {endpoint.pending=value;endpoint.level=value;delay.restart()}
                        }
                    }
                    GalleryPngIcon { iconName: "brightness"; size: 19 }
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true; spacing: 3
            Repeater {
                model: ["contrast", "evening", "ambient"]
                delegate: AbstractButton {
                    id: action
                    required property int index
                    required property string modelData
                    Layout.fillWidth: true; Layout.preferredWidth: 88
                    Layout.alignment: Qt.AlignTop
                    enabled: index === 0 || (index === 1 && NightShift.available) || (index === 2 && AmbientDisplay.ready)
                    readonly property bool selected: index === 0 ? Theme.isDark : index === 1 ? NightShift.enabled : enabled && AmbientDisplay.trueTone
                    text: index === 0 ? I18n.tr("Dark Mode") : index === 1 ? "Night Shift" : "True Tone"
                    Accessible.name: text + " " + stateText.text
                    onClicked: {
                        if (index === 0) AppearanceState.chooseAppearance(Theme.isDark ? "light" : "dark")
                        if (index === 1) NightShift.toggle()
                        if (index === 2) AmbientDisplay.toggleTrueTone()
                    }
                    opacity: enabled ? 1 : .55
                    contentItem: Column {
                        spacing: 4
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 39; height: width; radius: width/2
                            color: action.down ? "#007aff" : action.selected ? "white" : Theme.fillControl
                            GalleryPngIcon {
                                anchors.centerIn: parent
                                iconName: action.modelData; size: 22
                                foreground: action.down ? "white" : action.selected ? "#306bcc" : Theme.textPrimary
                            }
                        }
                        Text {
                            width: parent.width; horizontalAlignment: Text.AlignHCenter
                            text: action.text; font.pixelSize: 12; font.weight: Font.DemiBold
                            color: Theme.textPrimary; wrapMode: Text.WordWrap
                        }
                        Text {
                            id: stateText
                            width: parent.width; horizontalAlignment: Text.AlignHCenter
                            text: action.enabled ? I18n.tr(action.selected ? "On" : "Off") : I18n.tr("Unavailable")
                            font.pixelSize: 11; color: Theme.textSecondary; wrapMode: Text.WordWrap
                        }
                    }
                }
            }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.textSecondary; opacity: .24 }
        AbstractButton {
            Layout.fillWidth: true; implicitHeight: 25
            leftPadding: 8; rightPadding: 8
            text: I18n.tr("Display Settings…")
            background: Rectangle { radius: 6; color: parent.hovered ? Theme.fillHover : "transparent" }
            contentItem: Text { text: parent.text; color: Theme.textPrimary; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter }
            onClicked: panel.settings()
        }
    }
}
