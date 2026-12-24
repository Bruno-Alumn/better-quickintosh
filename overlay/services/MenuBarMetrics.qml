pragma Singleton
import qs.rosa.services as Rosa
import QtQuick
import qs.services

QtObject {
    readonly property bool islandInUse: ShellConfig.options.topbar.notchVisible &&
        (ShellConfig.options.topbar.islandProvider !== "rosa" || Rosa.IslandConfig.s("enabled"))
    function setIslandVisible(show) {
        // Hide the master surface first. When restoring, prepare the provider
        // before showing it so the island and the strip never share a frame.
        if (!show) ShellConfig.options.topbar.notchVisible = false
        if (ShellConfig.options.topbar.islandProvider === "rosa")
            Rosa.IslandConfig.setStyle("enabled", show)
        if (show) ShellConfig.options.topbar.notchVisible = true
    }
    readonly property bool showWorkspaceManager: !islandInUse && ShellConfig.options.topbar.showWorkspaceManager

    readonly property var hideModes: ['always','desktop','fullscreen','never']
    readonly property string hideMode: ShellConfig.options.menuBar.hideMode ||
        (ShellConfig.options.menuBar.autoHide ? 'always' : 'never')
    function hides(mode, fullscreen) {
        return mode === 'always' || (fullscreen ? mode === 'fullscreen' : mode === 'desktop')
    }
    readonly property int barHeight: 32
    readonly property int controlHeight: 26
    readonly property int controlPadding: 8
    readonly property int actionMenuWidth: 204
    readonly property int controlGap: 2
    readonly property int panelGap: 6
    readonly property int tooltipGap: 10
    readonly property int panelTop: barHeight + panelGap
    readonly property int tooltipTop: barHeight + tooltipGap
    // The Appearance slider stores 0..0.9. Only the backing plate changes
    // opacity, so the menu contents and the pointer stay fully legible.
    readonly property bool glassEnabled: RenderingState.options.glassEnabled
        && !SettingsPreferences.accessibility.reduceTransparency && !Theme.gameMode
        && SettingsPreferences.inputOverrides['native-glass:menus:enabled'] !== false
    readonly property bool solidMenu: !glassEnabled || SettingsPreferences.accessibility.increaseContrast
    readonly property real menuDensity: solidMenu ? 1 : Math.max(0, Math.min(1, Theme.glassValue('menus', 'tintAlpha') / .9))
    readonly property bool blurMenus: !solidMenu && menuDensity < 1
    readonly property color lightSurface: "#fcfcfd"
    readonly property color darkSurface: "#1b1b20"
    function material(light, nested) {
        // In-window popups sit over other labels and need a denser starting tint.
        const base = nested ? .72 : (light ? .52 : .38)
        const alpha = base + (1 - base) * menuDensity
        const surface = light ? lightSurface : darkSurface
        return Qt.rgba(surface.r, surface.g, surface.b, alpha)
    }
    readonly property color menuFill: solidMenu ? (Theme.isLight ? '#fcfcfd' : '#29292e') : material(Theme.isLight, false)
    readonly property color submenuFill: solidMenu ? (Theme.isLight ? '#fcfcfd' : '#242428') : material(Theme.isLight, true)
    readonly property color darkPopupFill: material(false, true)
    readonly property color submenuBorder: SettingsPreferences.accessibility.increaseContrast ? Theme.textSecondary : menuBorder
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
