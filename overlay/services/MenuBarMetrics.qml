pragma Singleton
import QtQuick
import qs.services

QtObject {
    readonly property int barHeight: 32
    readonly property int controlHeight: 26
    readonly property int controlPadding: 8
    readonly property int actionMenuWidth: 204
    readonly property int controlGap: 2
    readonly property int panelGap: 6
    readonly property int tooltipGap: 10
    readonly property int panelTop: barHeight + panelGap
    readonly property int tooltipTop: barHeight + tooltipGap
    readonly property bool glassEnabled: RenderingState.options.glassEnabled
        && !SettingsPreferences.accessibility.reduceTransparency
    readonly property color menuFill: glassEnabled
        ? (Theme.isLight ? '#65f4f4f7' : '#701b1b20')
        : (Theme.isLight ? '#fcfcfd' : '#29292e')
    readonly property color menuHighlight: Theme.accent
    readonly property int menuRowHeight: 22
    function menuWidth(column, minimum, maximum) {
        let result = minimum
        for (const row of column.children)
            if (row.visible) result = Math.max(result, row.implicitWidth + 12)
        return Math.min(maximum, Math.ceil(result))
    }
    readonly property color menuBorder: Theme.isLight ? '#29000000' : '#35ffffff'
    readonly property color selectedFill: Theme.isLight ? '#35000000' : '#40ffffff'
    // Whitelist: native anchored status menus. Search, Siri-like AI, clock,
    // custom stats and privacy indicators do not inherit a generic pill.
    function supportsHighlight(key) {
        return ['ccOpened','wifiOpened','ethernetOpened','bluetoothOpened','batteryOpened','volumeOpened'].includes(key)
    }
}
