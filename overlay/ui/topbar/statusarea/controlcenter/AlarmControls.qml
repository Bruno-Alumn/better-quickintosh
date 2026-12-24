import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.components
import qs.services

ColumnLayout {
    spacing: 8

    RowLayout {
        Layout.fillWidth: true

        CFText {
            text: I18n.tr("Alarmes")
            font.pixelSize: 15
            font.weight: Font.Bold
            color: Theme.ink(parent, false)
            Layout.fillWidth: true
        }

        Rectangle {
            width: 26
            height: 26
            radius: 13
            color: addArea.containsMouse ? Theme.pick(Qt.rgba(0, 0, 0, 0.14), "#28ffffff") : Theme.pick(Qt.rgba(0, 0, 0, 0.08), "#18ffffff")
            CFVI {
                anchors.centerIn: parent
                width: 12
                height: 12
                icon: "notch/plus.svg"
            }
            MouseArea {
                id: addArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: padActivate()
                function padActivate() {
                    const now = new Date()
                    now.setMinutes(now.getMinutes() + 5)
                    AlarmState.addAlarm(now.getHours(), now.getMinutes(), "", [])
                }
            }
        }
    }

    ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true

        ColumnLayout {
            width: parent.width
            spacing: 4

            Repeater {
                model: AlarmState.alarms

                RowLayout {
                    id: row
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 8

                    CFText {
                        text: [row.modelData.hour, row.modelData.minute].map(n => String(n).padStart(2, "0")).join(":")
                        font.pixelSize: 16
                        font.weight: Font.Bold
                        color: Theme.ink(row, !row.modelData.enabled)
                        Layout.fillWidth: true
                    }

                    Rectangle {
                        width: 40
                        height: 22
                        radius: 11
                        color: row.modelData.enabled ? "#34c759" : Theme.pick(Qt.rgba(0, 0, 0, 0.16), "#40ffffff")
                        Rectangle {
                            width: 18
                            height: 18
                            radius: 9
                            color: "#ffffff"
                            anchors.verticalCenter: parent.verticalCenter
                            x: row.modelData.enabled ? parent.width - width - 2 : 2
                            Behavior on x { NumberAnimation { duration: ShellMotion.duration(150) } }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: padActivate()
                            function padActivate() { AlarmState.setAlarmEnabled(row.modelData.id, !row.modelData.enabled) }
                        }
                    }

                    Rectangle {
                        width: 22
                        height: 22
                        radius: 11
                        color: deleteArea.containsMouse ? "#40ff453a" : "transparent"
                        CFVI {
                            anchors.centerIn: parent
                            width: 10
                            height: 10
                            icon: "notch/x.svg"
                        }
                        MouseArea {
                            id: deleteArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: padActivate()
                            function padActivate() { AlarmState.removeAlarm(row.modelData.id) }
                        }
                    }
                }
            }

            CFText {
                visible: AlarmState.alarms.length === 0
                text: I18n.tr("Aucune alarme")
                font.pixelSize: 12
                gray: true
            }
        }
    }
}
