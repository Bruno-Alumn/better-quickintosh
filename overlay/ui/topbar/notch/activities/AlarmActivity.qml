import QtQuick
import QtQuick.Layouts
import qs.services

Item {
    id: root

    readonly property var _firing: {
        for (var i = 0; i < AlarmState.alarms.length; i++) {
            if (AlarmState.alarms[i].id === AlarmState.firingAlarmId) return AlarmState.alarms[i]
        }
        return null
    }

    ColumnLayout {
        anchors.centerIn: parent
        spacing: 10

        Text {
            Layout.alignment: Qt.AlignHCenter
            text: root._firing && root._firing.label ? root._firing.label : I18n.tr("Alarme")
            color: "#FFFFFF"
            font.pixelSize: 18
            font.bold: true
            font.family: "SF Pro Text"
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: root._firing ? AlarmState.timeText(root._firing) : ""
            color: "#B0B0B0"
            font.pixelSize: 22
            font.family: "SF Mono"
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 6
            spacing: 12

            Rectangle {
                Layout.preferredWidth: Math.max(100, snoozeLabel.implicitWidth + 24)
                Layout.preferredHeight: 30
                radius: 15
                color: "#2A2A2A"
                Text { id: snoozeLabel; anchors.centerIn: parent; text: I18n.tr("Répéter (9 min)"); color: "#FFFFFF"; font.pixelSize: 11; font.family: "SF Pro Text" }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: AlarmState.snoozeFiringAlarm(9) }
            }
            Rectangle {
                Layout.preferredWidth: 100
                Layout.preferredHeight: 30
                radius: 15
                color: Theme.accent
                Text { anchors.centerIn: parent; text: I18n.tr("Arrêter"); color: "#FFFFFF"; font.pixelSize: 12; font.family: "SF Pro Text" }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: AlarmState.dismissFiringAlarm() }
            }
        }
    }
}
