import QtQuick
import qs.services

TahoeSwitch {
    id: control
    // Small enough for the compact menu rows. TahoeSwitch owns the track and the disabled appearance.
    implicitWidth: 38
    implicitHeight: 22
    Accessible.role: Accessible.CheckBox
    property bool ethernet: false
    signal ethernetRequested()
    property bool bluetooth: false
    readonly property bool powered: ethernet ? !!Wired.first?.connected : bluetooth ? BluetoothState.enabled : NetworkManager.wifiEnabled
    enabled: !bluetooth || !!BluetoothState.adapter
    activeFocusOnTab: true
    Accessible.name: ethernet ? "Ethernet" : bluetooth ? "Bluetooth" : "Wi-Fi"
    checked: powered
    onToggled: {
        if (ethernet) ethernetRequested()
        else if (!bluetooth) NetworkManager.enableWifi(checked)
        else if (BluetoothState.adapter) BluetoothState.adapter.enabled = checked
    }
    Binding {
        target: control
        property: "checked"
        value: control.powered
        when: !control.down
    }
}
