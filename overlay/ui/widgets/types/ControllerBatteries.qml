pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs.services
import qs as PadUI

Item {
    id: root
    property string size: "s"
    property var widgetData: null
    property var look: null
    property bool isSnapshot: false
    property bool interactionPaused: false
    // White ink is for glass only. A widget without a material of its own is a pale solid card in the light look.
    readonly property bool brightGlass: !!look?.light && ((widgetData?.material || "auto")==="auto" ? look.glass : widgetData.material==="glass")
    readonly property color ink: brightGlass ? "#ffffff" : look?.primary ?? Theme.textPrimary
    readonly property color secondary: SettingsPreferences.accessibility.increaseContrast ? ink : brightGlass ? Qt.alpha(ink,.78) : look?.secondary ?? Qt.alpha(ink,.7)
    readonly property real factor:Math.min(large ? 1.25 : 1.15,SettingsPreferences.accessibility.textScale)
    readonly property var entries: Controllers.accessories
    readonly property bool small: size==="s"
    readonly property bool large: size==="l"
    readonly property int limit: large ? 6 : 4
    readonly property bool interactive: !isSnapshot && !interactionPaused && widgetData?.id!=="preview"
    function padActivate() {
        if (!interactive) return
        if (Controllers.devices.length) Controllers.open("controllers")
        else SettingsLauncher.open("bluetooth")
    }
    component Meter: PadUI.AccessoryRing {
        ink: root.ink
        track: root.brightGlass ? Qt.alpha(ink,.18) : root.look?.track ?? Qt.alpha(ink,.15)
        light: root.brightGlass ? false : root.look?.light ?? Theme.isLight
    }
    Column {
        visible: !root.entries.length
        anchors.centerIn: parent
        width: parent.width
        spacing: 8
        Meter { anchors.horizontalCenter: parent.horizontalCenter; accessory: null }
        Text {
            width: parent.width
            text: I18n.tr("No accessories connected")
            font.family:"SF Pro Text"
            font.pixelSize: Math.round((13)*root.factor)
            font.weight: Font.Medium
            color: root.secondary
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
        }
    }
    Grid {
        visible: root.small && root.entries.length>0
        anchors.centerIn: parent
        columns: 2
        spacing: 10
        Repeater {
            model: root.small && root.entries.length ? 4 : 0
            Meter {
                required property int index
                width: Math.min(root.width,root.height)/2-5
                height: width
                accessory: root.entries[index] || null
                empty: !accessory
                opacity: accessory ? 1 : .62
            }
        }
    }
    ColumnLayout {
        visible: !root.small && root.entries.length>0
        anchors.fill: parent
        spacing: 0
        Repeater {
            model: root.small ? [] : root.entries.slice(0,root.limit)
            RowLayout {
                id: row
                required property int index
                required property var modelData
                Layout.fillWidth: true
                Layout.preferredHeight: (root.height-2)/root.limit
                spacing: root.large ? 11 : 9
                Meter {
                    id: dial
                    Layout.preferredWidth: root.large ? 38 : 27
                    Layout.preferredHeight: Layout.preferredWidth
                    accessory: row.modelData
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    Text {
                        Layout.fillWidth: true
                        text: (row.modelData.player ? "P"+row.modelData.player+"  " : "")+row.modelData.name
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.family:"SF Pro Text"
                        font.pixelSize: Math.round((root.large ? 14 : 13)*root.factor)
                        font.weight: Font.Medium
                        color: root.ink
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: root.large
                        text: I18n.tr(row.modelData.connection || "Connected")+
                            (row.modelData.charging ? " · "+I18n.tr("Charging") : row.modelData.full ? " · "+I18n.tr("Fully charged") : "")
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.family:"SF Pro Text"
                        font.pixelSize: Math.round((12)*root.factor)
                        color: root.secondary
                    }
                }
                Text {
                    text: dial.level<0 ? "—" : dial.level+"%"
                    font.family:"SF Pro Text"
                    font.pixelSize: Math.round((root.large ? 17 : 14)*root.factor)
                    font.weight: Font.DemiBold
                    color: dial.level<0 ? root.secondary : root.ink
                }
            }
        }
        Item { Layout.fillHeight: true; visible: root.entries.length<root.limit }
    }
    TapHandler { enabled: root.interactive; onTapped:root.padActivate() }
}
