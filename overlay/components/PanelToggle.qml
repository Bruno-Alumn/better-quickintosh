pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Bluetooth
import qs.components
import qs.services
import qs.ui.topbar.statusarea.notifcenter

Item {
    id: tile
    enum Kind { Network, BluetoothRadio, Focus }
    required property int kind
    required property bool active
    property bool wired: false
    readonly property string networkLabel: !active ? I18n.tr("Désactivé")
        : NetworkManager.active?.ssid || (Hotspot.active ? I18n.tr("Mobile Hotspot") : I18n.tr("Non connecté"))
    readonly property bool compact: width < 100

    readonly property color ink: Theme.ink(tile, false)
    readonly property color activeFill: Theme.isLight ? "#007AFF" : "#0A84FF"
    readonly property bool compactFocus: compact && kind === PanelToggle.Focus

    function activate() {
        switch (kind) {
        case PanelToggle.Network:
            if (!wired) NetworkManager.enableWifi(!NetworkManager.wifiEnabled)
            break
        case PanelToggle.BluetoothRadio:
            if (Bluetooth.defaultAdapter) Bluetooth.defaultAdapter.enabled = !Bluetooth.defaultAdapter.enabled
            break
        case PanelToggle.Focus:
            NotifService.dndEnabled = !NotifService.dndEnabled
            break
        }
    }
    Rectangle {
        visible: tile.kind === PanelToggle.BluetoothRadio
        anchors.fill: parent
        radius: Math.min(32, width / 2)
        color: tile.activeFill
        opacity: tile.active ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: ShellMotion.fade() } }
    }
    Rectangle {
        id: badge
        width: tile.compactFocus ? tile.width : 38
        height: tile.compactFocus ? tile.height : 38
        radius: width / 2
        x: tile.compact ? (tile.width - width) / 2 : 11
        anchors.verticalCenter: parent.verticalCenter
        color: tile.kind === PanelToggle.BluetoothRadio || tile.compactFocus && !tile.active ? "transparent"
               : tile.kind === PanelToggle.Focus && tile.active ? "#5E5CE6"
               : tile.kind !== PanelToggle.Focus && (tile.active || tile.wired) ? tile.activeFill
               : Theme.themed(tile) && Theme.isLight ? Qt.rgba(0, 0, 0, 0.08) : "#2effffff"
        GalleryPngIcon {
            anchors.centerIn: parent
            visible: !tile.wired
            size: tile.compactFocus ? 32 : tile.kind === PanelToggle.BluetoothRadio ? 29 : tile.kind === PanelToggle.Focus ? 25 : 26
            colored: tile.compactFocus && !tile.active
            iconName: tile.compactFocus ? "moon" : tile.kind === PanelToggle.BluetoothRadio ? "nearby_bt" : tile.kind === PanelToggle.Focus ? "quiet" : "nearby_wifi"
            foreground: tile.active ? "#ffffff" : tile.ink
        }
        ConnectionIcon {
            anchors.centerIn: parent
            visible: tile.wired
            size: 24
            icon: "ethernet.png"
            color: "#ffffff"
        }
    }
    Column {
        visible: !tile.compact && tile.kind !== PanelToggle.BluetoothRadio
        anchors.left: badge.right
        anchors.leftMargin: 9
        anchors.right: parent.right
        anchors.rightMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        spacing: 1
        CFText {
            width: parent.width
            text: tile.kind === PanelToggle.Focus ? (tile.active ? I18n.tr("Do Not Disturb") : I18n.tr("Focus"))
                  : (tile.wired ? I18n.tr("Ethernet") : I18n.tr("Wi-Fi"))
            wrapMode: Text.WordWrap
            fontSizeMode: text.includes(" ") ? Text.FixedSize : Text.HorizontalFit // one long word has nowhere to wrap
            minimumPixelSize: 9
            font.family: "SF Pro Text"
            font.pixelSize: 13
            font.weight: Font.DemiBold
            color: Theme.ink(parent, false)
        }
        CFText {
            visible: tile.kind !== PanelToggle.Focus || tile.active
            width: parent.width
            text: tile.kind === PanelToggle.Focus ? I18n.tr("On") : tile.wired ? I18n.tr("Connected") : tile.networkLabel
            font.family: "SF Pro Text"
            font.weight: Font.DemiBold
            font.pixelSize: tile.kind === PanelToggle.Focus ? 11 : 12
            color: Theme.themed(tile) && Theme.isLight ? Qt.rgba(0.10, 0.11, 0.14, 0.65) : tile.kind === PanelToggle.Focus ? "#bfffffff" : "#8cffffff"
            fontSizeMode: tile.active && NetworkManager.active?.ssid ? Text.FixedSize : Text.HorizontalFit
            minimumPixelSize: 9
            elide: Text.ElideRight
        }
    }
}
