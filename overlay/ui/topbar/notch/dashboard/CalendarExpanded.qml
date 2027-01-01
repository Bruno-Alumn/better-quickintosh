import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services

Item {
    id: root

    signal closeRequested()

    property int monthOffset: 0

    readonly property date today: clock.date
    SystemClock { id: clock; precision: SystemClock.Minutes }
    readonly property date shown: new Date(root.today.getFullYear(), root.today.getMonth() + root.monthOffset, 1)
    readonly property int firstDay: Qt.locale(I18n.localeName).firstDayOfWeek % 7
    readonly property int firstOffset: (root.shown.getDay() - root.firstDay + 7) % 7
    readonly property int daysInMonth: new Date(root.shown.getFullYear(), root.shown.getMonth() + 1, 0).getDate()
    readonly property int rows: Math.ceil((root.firstOffset + root.daysInMonth) / 7)
    readonly property var weekdays: [0, 1, 2, 3, 4, 5, 6].map(day => (day + root.firstDay) % 7)
    readonly property var events: CalendarState.upcoming(clock.date).slice(0, 4)
    readonly property string monthTitle: {
        var n = Qt.locale(I18n.lang).monthName(root.shown.getMonth(), Locale.LongFormat)
        return n.charAt(0).toUpperCase() + n.slice(1)
    }

    component Divider: Rectangle {
        Layout.preferredWidth: 1
        Layout.fillHeight: true
        Layout.topMargin: 4
        Layout.bottomMargin: 4
        color: "#262626"
    }

    component NavButton: Item {
        id: nav
        property string label: ""
        property bool pill: false
        signal clicked()

        implicitWidth: navText.implicitWidth + (nav.pill ? 16 : 8)
        implicitHeight: 24

        Rectangle {
            anchors.fill: parent
            radius: 12
            color: nav.pill ? "#1F1F1F" : "transparent"
        }
        Text {
            id: navText
            anchors.centerIn: parent
            text: nav.label
            color: "#FFFFFF"
            font.pixelSize: nav.pill ? 12 : 18
            font.family: "SF Pro Text"
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: nav.clicked()
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.margins: 8
        spacing: 14

        ColumnLayout {
            Layout.preferredWidth: 170
            Layout.maximumWidth: 170
            Layout.fillWidth: false
            Layout.fillHeight: true
            spacing: 2

            Item { Layout.fillHeight: true }

            Text {
                Layout.fillWidth: true
                text: root.monthTitle
                color: "#FFFFFF"
                font.pixelSize: 28
                font.bold: true
                font.family: "SF Pro Text"
                elide: Text.ElideRight
            }
            Text {
                text: root.shown.getFullYear()
                color: "#8A8A8A"
                font.pixelSize: 15
                font.family: "SF Pro Text"
            }

            RowLayout {
                Layout.topMargin: 8
                spacing: 4

                NavButton { label: I18n.tr("‹"); onClicked: root.monthOffset -= 1 }
                NavButton { label: I18n.tr("Aujourd'hui"); pill: true; onClicked: root.monthOffset = 0 }
                NavButton { label: I18n.tr("›"); onClicked: root.monthOffset += 1 }
            }

            Item { Layout.fillHeight: true }
        }

        Divider {}

        Item {
            id: gridArea
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.fillHeight: true

            readonly property real cellH: gridArea.height / (root.rows + 1)

            Row {
                id: header
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: gridArea.cellH

                Repeater {
                    model: root.weekdays

                    delegate: Item {
                        required property int modelData
                        width: header.width / 7
                        height: header.height

                        Text {
                            anchors.centerIn: parent
                            text: Qt.locale(I18n.localeName).dayName(parent.modelData, Locale.ShortFormat).slice(0, 1).toUpperCase()
                            color: parent.modelData % 6 === 0 ? "#EC4899" : "#8A8A8A"
                            font.pixelSize: 11
                            font.bold: true
                            font.family: "SF Pro Text"
                        }
                    }
                }
            }

            Grid {
                id: grid
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: header.bottom
                anchors.bottom: parent.bottom
                columns: 7

                Repeater {
                    model: root.rows * 7

                    delegate: Item {
                        id: cell
                        required property int index
                        readonly property date cellDate: new Date(root.shown.getFullYear(), root.shown.getMonth(), 1 - root.firstOffset + cell.index)
                        readonly property bool inMonth: cell.cellDate.getMonth() === root.shown.getMonth()
                        readonly property bool isToday: cell.cellDate.toDateString() === root.today.toDateString()
                        readonly property bool isWeekend: cell.cellDate.getDay() % 6 === 0

                        width: grid.width / 7
                        height: gridArea.cellH

                        Rectangle {
                            anchors.centerIn: parent
                            width: Math.min(parent.height, 24)
                            height: width
                            radius: width / 2
                            color: Theme.accent
                            visible: cell.isToday
                        }
                        Text {
                            anchors.centerIn: parent
                            text: cell.cellDate.getDate()
                            color: cell.isToday ? "#FFFFFF" : (!cell.inMonth ? "#4A4A4A" : (cell.isWeekend ? "#EC4899" : "#FFFFFF"))
                            font.pixelSize: 12
                            font.bold: cell.isToday
                            font.family: "SF Pro Text"
                        }
                    }
                }
            }
        }

        Divider {}

        ColumnLayout {
            Layout.preferredWidth: 190
            Layout.maximumWidth: 190
            Layout.fillWidth: false
            Layout.fillHeight: true
            spacing: 6

            RowLayout {
                Layout.fillWidth: true

                Text {
                    text: I18n.tr("Agenda")
                    color: "#8A8A8A"
                    font.pixelSize: 12
                    font.bold: true
                    font.family: "SF Pro Text"
                }
                Item { Layout.fillWidth: true }
                CtrlButton {
                    icon: "notch/minimize-2.svg"
                    size: 14
                    onClicked: root.closeRequested()
                }
            }

            Text {
                Layout.fillWidth: true
                visible: root.events.length === 0
                text: I18n.tr("Rien de prévu aujourd'hui")
                color: "#C0C0C0"
                font.pixelSize: 12
                font.family: "SF Pro Text"
                elide: Text.ElideRight
            }

            Repeater {
                model: root.events

                delegate: Item {
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: 18

                    Text {
                        anchors.fill: parent
                        text: CalendarState.whenText(parent.modelData, clock.date) + "  " + parent.modelData.title
                        color: "#FFFFFF"
                        font.pixelSize: 12
                        font.family: "SF Pro Text"
                        elide: Text.ElideRight
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }

            Item { Layout.fillHeight: true }
        }
    }
}
