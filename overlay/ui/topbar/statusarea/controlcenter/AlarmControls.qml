import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.components
import qs.services

ColumnLayout {
    id: root
    spacing: 8

    // The panel takes the keyboard back, or Escape does nothing any more.
    signal editingDone()
    property bool editing: false
    // Every change makes the rows anew: the switch pressed with a key takes the focus again.
    property string keyedAlarm: ""
    function done() {
        editing = false
        editingDone()
    }
    // Every change makes the rows anew, the one being typed in too.
    Connections {
        target: AlarmState
        function onAlarmsChanged() { if (root.editing) Qt.callLater(root.done) }
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.rightMargin: 28 // the close button of the panel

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
            KeyTarget {
                id: addKey
                name: I18n.tr("Add")
                details: I18n.tr("Alarm")
                radius: 13
                ring: Theme.accent
                onActivated: addArea.padActivate()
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

                    // Click the time to type another one.
                    TextInput {
                        id: time
                        readonly property string shown: AlarmState.timeText(row.modelData)
                        text: shown
                        font.family: "SF Pro Display"
                        font.pixelSize: 16
                        font.weight: Font.Bold
                        color: Theme.ink(row, !row.modelData.enabled)
                        selectionColor: AppearanceState.highlight
                        selectByMouse: true
                        maximumLength: 12
                        inputMethodHints: Qt.ImhTime
                        Accessible.name: I18n.tr("Alarm")
                        Layout.fillWidth: true
                        // Return takes "7" for 7:00. Clicking elsewhere saves only a whole time.
                        function finish(typed) {
                            const at = AlarmState.parseTime(typed), alarm = row.modelData
                            text = Qt.binding(() => shown)
                            if (at && (at[0] !== alarm.hour || at[1] !== alarm.minute)) AlarmState.setAlarmTime(alarm.id, at[0], at[1])
                        }
                        onActiveFocusChanged: {
                            if (activeFocus) { root.editing = true; selectAll() }
                            else {
                                const panel = root // a new time makes this row anew
                                finish(/^\s*\d\d?\D\d\d\s*([ap]\.?\s*m\.?\s*)?$/i.test(text) ? text : "")
                                panel.editing = false
                            }
                        }
                        Keys.onEscapePressed: { text = Qt.binding(() => shown); root.done() }
                        onAccepted: {
                            const typed = text
                            text = Qt.binding(() => shown)
                            root.done()
                            finish(typed)
                        }
                    }

                    Rectangle {
                        id: toggle
                        function flip() { AlarmState.setAlarmEnabled(row.modelData.id, !row.modelData.enabled) }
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
                            function padActivate() { toggle.flip() }
                        }
                        KeyTarget {
                            id: toggleKey
                            name: I18n.tr("Alarm") + " " + time.shown
                            toggles: true
                            on: row.modelData.enabled
                            radius: 11
                            ring: Theme.accent
                            onActivated: { root.keyedAlarm = row.modelData.id; toggle.flip() }
                            Component.onCompleted: if (root.keyedAlarm === row.modelData.id) {
                                root.keyedAlarm = ""
                                Qt.callLater(() => toggleKey.forceActiveFocus(Qt.TabFocusReason))
                            }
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
                        KeyTarget {
                            name: I18n.tr("Delete") + " " + time.shown
                            radius: 11
                            ring: Theme.accent
                            onActivated: { const id = row.modelData.id; addKey.forceActiveFocus(Qt.TabFocusReason); AlarmState.removeAlarm(id) }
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
