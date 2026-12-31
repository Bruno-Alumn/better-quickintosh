import QtQuick
import Quickshell
import qs.services

WidgetBase {
    id: root
    fullBleed: true

    readonly property bool isSmall: root.size === "s"
    readonly property bool isMedium: root.size === "m"
    readonly property bool isLarge: root.size === "l"

    readonly property bool dark: root.look ? !root.look.light : true
    readonly property string fam: "SF Pro Text"
    readonly property string famDisplay: "SF Pro Display"
    readonly property var loc: Qt.locale(I18n.lang)

    readonly property real k: Math.min(root.width / (root.isSmall ? 158 : root.isMedium ? 338 : 354), root.height / (root.isLarge ? 354 : 158))
    readonly property real pad: 15 * root.k

    function fa(a) { return root.dark ? Qt.rgba(1, 1, 1, a) : Qt.rgba(0, 0, 0, a) }
    readonly property color fg: root.fa(root.dark ? 0.96 : 0.86)
    readonly property color fgSub: root.fa(root.dark ? 0.55 : 0.45)
    readonly property color red: root.dark ? "#FF453A" : "#FF3B30"
    readonly property color line: root.fa(root.dark ? 0.16 : 0.12)

    readonly property date today: clock.date
    readonly property int firstDay:widgetData?.calendarFirstDay>=0 ? widgetData.calendarFirstDay:root.loc.firstDayOfWeek % 7
    readonly property int monthOffset: (new Date(root.today.getFullYear(), root.today.getMonth(), 1).getDay() - root.firstDay + 7) % 7
    readonly property int monthDays: new Date(root.today.getFullYear(), root.today.getMonth() + 1, 0).getDate()
    readonly property var events: CalendarState.available ? root.upcoming(CalendarState.events, root.today) : []
    // Without those of today that are over.
    function upcoming(events, now) {
        const day = Qt.formatDate(now, "yyyy-MM-dd"), time = Qt.formatTime(now, "HH:mm"), clock = /^\d\d:\d\d$/
        return events.filter(event => {
            const [start, end] = (event.time || "").split("–")
            if (event.day !== day) return event.day > day
            // One that ends after midnight has an end before its start.
            return !clock.test(start) || !clock.test(end || start) || (end || start) > time || !!end && end <= start
        })
    }
    function whenText(event, now) {
        const time = event.allDay ? I18n.tr("All day") : event.time
        if (event.day === Qt.formatDate(now, "yyyy-MM-dd")) return time
        const [year, month, day] = event.day.split("-").map(Number)
        const next = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1)
        const name = next.getMonth() === month - 1 && next.getDate() === day ? I18n.tr("Tomorrow")
            : root.loc.dayName(new Date(year, month - 1, day).getDay(), Locale.ShortFormat)
        return name + " · " + time
    }
    readonly property bool showEvents: root.isMedium && root.events.length > 0 && widgetData?.calendarEvents!==false

    readonly property var gridSpec: root.isSmall ? { x: 12, y: 32, w: 134, wdH: 16, rowH: 16.7, wdPx: 10.5, dayPx: 11.5, circ: 17 }
                                  : (root.isMedium ? { x: 172, y: 11, w: 152, wdH: 18, rowH: 19.5, wdPx: 11, dayPx: 12.5, circ: 18 }
                                                   : { x: 15, y: 58, w: 308, wdH: 24, rowH: 44, wdPx: 13, dayPx: 19, circ: 33 })

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    Item {
        id: grid
        visible: !root.showEvents
        x: root.isLarge ? Math.round(root.pad) : Math.round(root.gridSpec.x * root.k)
        y: Math.round(root.gridSpec.y * root.k)
        width: root.isLarge ? Math.round(root.width - 2 * root.pad) : Math.round(root.gridSpec.w * root.k)
        height: grid.wdH + 6 * grid.rowH

        readonly property real cw: grid.width / 7
        readonly property int wdH: Math.round(root.gridSpec.wdH * root.k)
        readonly property int rowH: Math.round(root.gridSpec.rowH * root.k)
        readonly property real wdPx: root.gridSpec.wdPx * root.k
        readonly property real dayPx: root.gridSpec.dayPx * root.k
        readonly property int circ: 2 * Math.round(root.gridSpec.circ * root.k / 2)

        Repeater {
            model: 7

            delegate: Text {
                required property int index
                x: Math.round((index + 0.5) * grid.cw - implicitWidth / 2)
                y: Math.round((grid.wdH - implicitHeight) / 2)
                text: root.loc.dayName((root.firstDay + index) % 7, Locale.NarrowFormat).toUpperCase()
                color: root.fgSub
                font.family:root.widgetData?.widgetFont || root.fam
                font.pixelSize: grid.wdPx
                font.weight: Font.DemiBold
                renderType: Text.CurveRendering
            }
        }

        Repeater {
            model: 42

            delegate: Item {
                id: cell
                required property int index
                readonly property int day: cell.index - root.monthOffset + 1
                readonly property bool valid: cell.day >= 1 && cell.day <= root.monthDays
                readonly property bool isToday: cell.valid && cell.day === root.today.getDate()

                visible: cell.valid
                x: Math.round((cell.index % 7 + 0.5) * grid.cw) - grid.circ / 2
                y: grid.wdH + Math.floor(cell.index / 7) * grid.rowH + Math.round((grid.rowH - grid.circ) / 2)
                width: grid.circ
                height: grid.circ

                Rectangle {
                    visible: cell.isToday
                    anchors.fill: parent
                    radius: width / 2
                    color: root.red
                }

                Text {
                    anchors.fill: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: cell.day
                    color: cell.isToday ? "#ffffff" : root.fg
                    font.family:root.widgetData?.widgetFont || root.fam
                    font.pixelSize: grid.dayPx
                    font.weight: cell.isToday ? Font.Bold : Font.DemiBold
                    renderType: Text.CurveRendering
                }
            }
        }
    }

    Text {
        visible: root.isSmall
        x: 13 * root.k
        y: 10 * root.k
        width: root.width - 26 * root.k
        elide: Text.ElideRight
        text: root.loc.standaloneMonthName(root.today.getMonth(), Locale.LongFormat).toUpperCase()
        color: root.red
        font.family:root.widgetData?.widgetFont || root.fam
        font.pixelSize: 13 * root.k
        font.weight: Font.Bold
        renderType: Text.CurveRendering
    }

    Rectangle {
        visible: root.isMedium
        x: 164 * root.k
        y: 16 * root.k
        width: 1
        height: root.height - 32 * root.k
        color: root.line
    }

    Text {
        visible: root.isMedium
        x: root.pad
        y: 14 * root.k
        width: 142 * root.k
        elide: Text.ElideRight
        text: root.loc.dayName(root.today.getDay(), Locale.LongFormat).toUpperCase()
        color: root.red
        font.family:root.widgetData?.widgetFont || root.fam
        font.pixelSize: 13 * root.k
        font.weight: Font.Bold
        renderType: Text.CurveRendering
    }

    Text {
        visible: root.isMedium
        x: root.pad - 1 * root.k
        y: 30 * root.k
        text: root.today.getDate()
        color: root.fg
        font.family:root.widgetData?.widgetFont || root.famDisplay
        font.pixelSize: 58 * root.k
        font.weight: Font.Light
        renderType: Text.CurveRendering
    }

    Text {
        visible: root.isMedium
        x: root.pad
        y: root.height - root.pad + 1 * root.k - implicitHeight
        width: 142 * root.k
        elide: Text.ElideRight
        text: root.loc.standaloneMonthName(root.today.getMonth(), Locale.LongFormat) + " " + root.today.getFullYear()
        color: root.fgSub
        font.family:root.widgetData?.widgetFont || root.fam
        font.pixelSize: 14 * root.k
        font.weight: Font.DemiBold
        renderType: Text.CurveRendering
    }

    Column {
        visible: root.showEvents
        x: 178 * root.k
        y: 16 * root.k
        width: root.width - 178 * root.k - root.pad
        spacing: 7 * root.k

        Repeater {
            model: root.events.slice(0, 3)

            delegate: Row {
                required property var modelData
                width: parent.width
                spacing: 8 * root.k

                Rectangle {
                    width: 3 * root.k
                    height: 30 * root.k
                    radius: width / 2
                    color: Theme.accent
                }

                Column {
                    width: parent.width - 11 * root.k
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                        width: parent.width
                        text: modelData.title
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: root.fg
                        font.family:root.widgetData?.widgetFont || root.fam
                        font.pixelSize: Math.round(12.5 * root.k)
                        font.weight: Font.DemiBold
                        renderType: Text.CurveRendering
                    }

                    Text {
                        width: parent.width
                        text: root.whenText(modelData, root.today)
                        elide: Text.ElideRight
                        color: root.fgSub
                        font.family:root.widgetData?.widgetFont || root.fam
                        font.pixelSize: 11 * root.k
                        font.weight: Font.DemiBold
                        renderType: Text.CurveRendering
                    }
                }
            }
        }
    }

    Row {
        visible: root.isLarge
        x: root.pad
        y: 13 * root.k
        width: root.width - 2 * root.pad
        spacing: 7 * root.k

        Text {
            text: root.loc.standaloneMonthName(root.today.getMonth(), Locale.LongFormat)
            color: root.red
            font.family:root.widgetData?.widgetFont || root.famDisplay
            font.pixelSize: 26 * root.k
            font.weight: Font.DemiBold
            renderType: Text.CurveRendering
        }

        Text {
            text: root.today.getFullYear()
            color: root.fgSub
            font.family:root.widgetData?.widgetFont || root.famDisplay
            font.pixelSize: 26 * root.k
            font.weight: Font.DemiBold
            renderType: Text.CurveRendering
        }
    }

    Rectangle {
        visible: root.isLarge
        x: root.pad
        y: grid.y + grid.wdH
        width: root.width - 2 * root.pad
        height: 1
        color: root.line
    }
}
