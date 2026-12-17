import QtQuick
import QtQuick.Controls
import qs.services

AbstractButton {
    id: control
    implicitWidth: 32
    implicitHeight: 22
    Accessible.role: Accessible.CheckBox
    property bool ethernet: false
    signal ethernetRequested()
    property bool bluetooth: false
    readonly property bool powered: ethernet ? !!Wired.first?.connected : bluetooth ? BluetoothState.enabled : NetworkManager.wifiEnabled
    enabled: bluetooth ? !!BluetoothState.adapter : NetworkManager.simulating || NetworkManager.adapterPresent
    opacity: enabled ? 1 : 0.55
    activeFocusOnTab: true
    Accessible.name: ethernet ? "Ethernet" : bluetooth ? "Bluetooth" : "Wi-Fi"
    Accessible.checked: control.powered
    onClicked: {
        if (ethernet) ethernetRequested()
        else if (!bluetooth) NetworkManager.enableWifi(!powered)
        else if (BluetoothState.adapter) BluetoothState.adapter.enabled = !powered
    }
    contentItem: Item {
        Rectangle {
            anchors.centerIn: parent
            width: 32
            height: 18
            radius: 9
            border.width: control.visualFocus ? 2 : 0
            border.color: "white"
            color: control.powered ? "#1c7aff" : "#88888888"
            Behavior on color {
                ColorAnimation {
                    duration: ShellMotion.duration(150)
                }
            }
            Rectangle {
                x: control.powered ? 16 : 2
                y: 2
                width: 14
                height: 14
                radius: 7
                color: control.down ? "#eeeeee" : "white"
                Behavior on x {
                    NumberAnimation {
                        duration: ShellMotion.duration(150)
                        easing.type: Easing.OutCubic
                    }
                }
            }
        }
    }
}
