import QtQuick
import QtQuick.Layouts
import qs.services

// What the menu entry about a file says of it. A click outside closes it.
Item {
    id: root

    anchors.fill: parent
    visible: DesktopFiles.infoTarget !== null
    z: 900

    MouseArea {
        anchors.fill: parent
        onPressed: DesktopFiles.infoTarget = null
    }

    Rectangle {
        anchors.centerIn: parent
        width: 320
        height: infoColumn.implicitHeight + 36
        radius: 18
        color: Qt.rgba(0.16, 0.16, 0.18, 0.97)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.12)

        MouseArea {
            anchors.fill: parent
        }

        ColumnLayout {
            id: infoColumn
            anchors.fill: parent
            anchors.margins: 18
            spacing: 8

            Text {
                Layout.fillWidth: true
                text: DesktopFiles.infoTarget ? DesktopFiles.labelFor(DesktopFiles.infoTarget.name) : ""
                textFormat: Text.PlainText
                elide: Text.ElideMiddle
                color: "#ffffff"
                font.pixelSize: 16
                font.weight: Font.Bold
                font.family: "SF Pro Text"
                renderType: Text.NativeRendering
            }

            Repeater {
                model: DesktopFiles.infoTarget ? [
                    { key: "Kind", value: DesktopFiles.kindFor(DesktopFiles.infoTarget.name, DesktopFiles.infoTarget.isDir) },
                    { key: "Size", value: DesktopFiles.infoTarget.isDir ? "—" : DesktopFiles.formatSize(DesktopFiles.infoTarget.size) },
                    { key: "Modified", value: I18n.date(DesktopFiles.infoTarget.modified, "d MMM yyyy, " + ShellConfig.timeFormat) },
                    { key: "Where", value: DesktopFiles.infoTarget.path.slice(0, DesktopFiles.infoTarget.path.lastIndexOf("/")) }
                ] : []

                delegate: RowLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        Layout.preferredWidth: 64
                        text: modelData.key
                        color: Qt.rgba(1, 1, 1, 0.55)
                        font.pixelSize: 12
                        font.family: "SF Pro Text"
                        renderType: Text.NativeRendering
                    }

                    Text {
                        Layout.fillWidth: true
                        text: modelData.value
                        elide: Text.ElideMiddle
                        color: "#ffffff"
                        font.pixelSize: 12
                        font.family: "SF Pro Text"
                        renderType: Text.NativeRendering
                    }
                }
            }
        }
    }
}
