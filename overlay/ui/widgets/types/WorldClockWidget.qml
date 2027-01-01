import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services

WidgetBase {
    id: root
    size: "m"

    readonly property bool isLarge: root.size === "l"
    readonly property bool isSmall: root.size === "s"
    readonly property real k: Math.min(root.width / (root.isSmall ? 140 : 330), root.height / (root.isLarge ? 326 : 140))
    readonly property color fg: root.look ? root.look.primary : "white"
    readonly property color fg2: root.look ? root.look.secondary : Qt.rgba(1, 1, 1, 0.6)

    readonly property var defaultCities: [
        { name: "Cupertino", tz: "America/Los_Angeles" },
        { name: I18n.tr("New York"), tz: "America/New_York" },
        { name: I18n.tr("London"), tz: "Europe/London" },
        { name: I18n.tr("Paris"), tz: "Europe/Paris" },
        { name: I18n.tr("Dubai"), tz: "Asia/Dubai" },
        { name: I18n.tr("Tokyo"), tz: "Asia/Tokyo" }
    ]
    readonly property var cities:widgetData?.worldCities?.length ? widgetData.worldCities:defaultCities
    readonly property bool dials: variant.startsWith("city")
    readonly property var shown:root.cities.slice(0,dials ? (size==="s" || variant==="cityQuarter" || variant==="cityDigital" ? 1:4) : root.isLarge ? 6:3)
    Row {
        anchors.fill:parent
        Repeater {
            model:root.dials ? root.shown:[]
            delegate: ZoneDial {
                required property var modelData
                width:root.width/Math.max(1,root.shown.length)
                height:root.height
                face:root.variant;ink:root.fg
                city:modelData.name
                reading:root.times[modelData.tz] || null
            }
        }
    }
    property bool repeatLookup:false
    function refreshZones() {
        if (refresh.running) repeatLookup=true
        else refresh.running=true
    }
    onShownChanged: Qt.callLater(refreshZones)
    Connections {target:root;function onWidgetDataChanged(){Qt.callLater(root.refreshZones)}}

    property var times: ({})
    // As in the menu bar, until this widget is told otherwise.
    readonly property bool twelve: widgetData?.world12Hour ?? !ShellConfig.timeFormat.startsWith("H")
    onTwelveChanged: Qt.callLater(refreshZones)

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
        onDateChanged: refresh.running = true
    }

    Process {
        id: refresh
        running: true
        command:['/nix/store/b5bpi6zfajzzrwwpgba2q6li3nnya4bs-python3-3.14.7/bin/python3',Quickshell.shellDir+'/tools/widget-zones.py',JSON.stringify(root.shown),String(root.twelve)]
        stdout: StdioCollector {
            id: out
        }
        onExited: {
            var map={};try{map=JSON.parse(out.text)}catch(error){}
            root.times = map
            if (root.repeatLookup) {
                root.repeatLookup=false
                Qt.callLater(root.refreshZones)
            }
        }
    }

    ColumnLayout {
        visible:!root.dials
        anchors.fill: parent
        spacing: 4 * root.k

        Text {
            text: I18n.tr("Horloge mondiale")
            color: "#ff9f0a"
            font.pixelSize: 14 * root.k
            font.weight: Font.DemiBold
            font.family:root.widgetData?.widgetFont || "SF Pro Text"
            renderType: Text.CurveRendering
        }

        Repeater {
            model: root.dials ? [] : root.shown

            delegate: RowLayout {
                id: row
                required property var modelData
                Layout.fillWidth: true
                Layout.fillHeight: true

                readonly property var t: root.times[row.modelData.tz]

                Text {
                    Layout.fillWidth: true
                    text: row.modelData.name
                    elide: Text.ElideRight
                    color: root.fg
                    font.pixelSize: (root.isSmall ? 13 : 15) * root.k
                    font.weight: Font.Medium
                    font.family:root.widgetData?.widgetFont || "SF Pro Text"
                    renderType: Text.CurveRendering
                }

                Text {
                    visible: !root.isSmall
                    text: !row.t ? "" : row.t.valid ? Qt.locale(I18n.localeName).dayName(row.t.weekday, Locale.ShortFormat) : I18n.tr(row.t.day)
                    color: root.fg2
                    font.pixelSize: 12 * root.k
                    font.family:root.widgetData?.widgetFont || "SF Pro Text"
                    renderType: root.widgetData?.id === "preview" ? Text.CurveRendering : Text.NativeRendering
                    font.hintingPreference: Font.PreferVerticalHinting
                }

                Text {
                    text: row.t ? row.t.time : "--:--"
                    color: root.fg
                    font.pixelSize: (root.isSmall ? 18 : 22) * root.k
                    font.weight: Font.Light
                    font.family:root.widgetData?.widgetFont || "SF Pro Display"
                    font.features: { "tnum": 1 }
                    renderType: Text.CurveRendering
                }
            }
        }
    }
}
