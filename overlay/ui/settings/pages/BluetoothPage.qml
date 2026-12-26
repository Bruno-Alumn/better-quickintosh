pragma ComponentBehavior: Bound

import qs.settingsapp
import qs.services as RenderPolicy
import QtQuick
import QtQuick.Layouts
import Quickshell.Bluetooth
import qs.services
import qs.components
import qs.ui.settings.widgets

ContentPage {
    id: root

    readonly property int rowHeight: 44
    readonly property int iconSize:  22

    Component.onCompleted: BluetoothState.setDiscovering(true)
    Component.onDestruction: BluetoothState.setDiscovering(false)

    ContentSection {
        title: I18n.tr("")

        SettingsFormRow {
            Layout.fillWidth: true
            spacing: 12
            ColumnLayout {
                Layout.fillWidth: true
                Text { text: "Bluetooth"; font.family: "SF Pro Text"; font.pixelSize: 13; color: Theme.textPrimary }
                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    font.family: "SF Pro Text"; color: Theme.textSecondary
                    font.pixelSize: 12
                    text: BluetoothState.panelStatus || I18n.tr("Mes appareils")
                }
            }
            WifiSwitch { bluetooth: true }
        }

    }

    ContentSection {
        title: I18n.tr("Mes appareils")
        visible: BluetoothState.enabled && BluetoothState.pairedDevices.length > 0

        Repeater {
            model: BluetoothState.pairedDevices
            delegate: DeviceRow {
                required property BluetoothDevice modelData
                Layout.fillWidth: true
                dev: modelData
            }
        }
    }

    ContentSection {
        title: I18n.tr("Appareils à proximité")
        visible: BluetoothState.enabled

        Repeater {
            model: BluetoothState.otherDevices
            delegate: DeviceRow {
                required property BluetoothDevice modelData
                Layout.fillWidth: true
                dev: modelData
            }
        }

        SettingsFormRow {
            Layout.fillWidth: true
            spacing: 10

            CFVI {
                icon: "search.svg"
                size: 13
                gray: true
            }

            CFText {font.family:'SF Pro Text';
                text: BluetoothState.isScanning ? I18n.tr("Recherche…") : I18n.tr("Aucun appareil trouvé")
                font.pixelSize: 13
                gray: true
                Layout.fillWidth: true
                elide: Text.ElideRight
            }

            Rectangle {
                Layout.preferredWidth: 78
                Layout.preferredHeight: 24
                opacity: BluetoothState.isScanning ? 0.4 : 1.0
                Behavior on opacity { NumberAnimation { duration:RenderPolicy.ShellMotion.duration(150) } }
                radius: 6
                color: _rescanMouse.containsMouse ? "#22ffffff" : (Theme.isLight ? '#10000000':'#18ffffff')
                border.color: "#14ffffff"
                border.width: 1
                Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(100) } }

                CFText {font.family:'SF Pro Text';
                    anchors.centerIn: parent
                    text: I18n.tr("Rechercher")
                    font.pixelSize: 11
                    color: Theme.textPrimary
                }

                MouseArea {
                    id: _rescanMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: !BluetoothState.isScanning
                    onClicked: BluetoothState.rescan()
                }
                KeyTarget { name: I18n.tr("Rechercher"); radius: 7; enabled: _rescanMouse.enabled; onActivated: BluetoothState.rescan() }
            }
        }
    }

    property var  _ctxDevice: null
    property real _ctxX: 0
    property real _ctxY: 0

    function openContextMenu(dev, x, y) {
        root._ctxDevice = dev
        root._ctxX = x
        root._ctxY = y
    }

    function closeContextMenu() {
        root._ctxDevice = null
    }

    component DeviceRow: Item {
        id: _dr
        property var dev: null
        property bool _hovered: false

        readonly property bool _connecting:    dev !== null && BluetoothState.isConnecting(dev)
        readonly property bool _disconnecting: dev !== null && BluetoothState.isDisconnecting(dev)
        readonly property bool _pairing:       dev !== null && dev.pairing

        Layout.preferredHeight: root.rowHeight

        Rectangle {
            anchors.fill: parent
            anchors.margins: 2
            radius: 10
            color: _dr._hovered ? "#12ffffff" : "transparent"
            Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(100) } }
        }

        KeyTarget {
            name: _dr.dev ? _dr.dev.name : ""
            details: _dr.dev ? BluetoothState.statusText(_dr.dev) : ""
            radius: 10
            onActivated: if (_dr.dev) BluetoothState.toggleConnection(_dr.dev)
            onMenuRequested: _dr.openOptions()
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            spacing: 14

            Rectangle {
                Layout.preferredWidth: 34
                Layout.preferredHeight: 34
                radius: 17
                color: _dr.dev && _dr.dev.connected ? "#fff" : (Theme.isLight ? "#18000000" : "#25ffffff")

                ConnectionIcon {
                    anchors.centerIn: parent
                    icon: _dr.dev ? BluetoothState.deviceIcon(_dr.dev) : "bluetooth/bluetooth.svg"
                    size: root.iconSize
                    color: _dr.dev && _dr.dev.connected ? ConnectionIconContrast.activeInk : (Theme.isLight ? "#202125" : "#fff")
                }
            }

            Column {
                Layout.fillWidth: true
                spacing: 1

                CFText {font.family:'SF Pro Text';
                    text: _dr.dev ? _dr.dev.name : ""
                    font.pixelSize: 14
                    color: Theme.textPrimary
                    elide: Text.ElideRight
                    width: parent.width
                }

                RowLayout {
                    spacing: 6
                    visible: statusLabel.text.length > 0

                    CFText {font.family:'SF Pro Text';
                        id: statusLabel
                        text: _dr.dev ? BluetoothState.statusText(_dr.dev) : ""
                        font.pixelSize: 12
                        color: _dr.dev && _dr.dev.connected ? "#4CD964" : "#888"
                    }

                    CFText {font.family:'SF Pro Text';
                        text: _dr.dev ? BluetoothState.batteryText(_dr.dev) : ""
                        font.pixelSize: 12
                        color: "#888"
                        visible: text.length > 0
                    }
                }
            }

            CFVI {
                icon: _dr.dev ? BluetoothState.batteryIcon(_dr.dev) : ""
                size: 20
                gray: true
                visible: _dr.dev && _dr.dev.connected && BluetoothState.batteryText(_dr.dev).length > 0
            }

            Rectangle {
                id: _optBtn
                Layout.preferredWidth: 84
                Layout.preferredHeight: 26
                radius: 7
                color: _optBtnMouse.containsMouse ? "#22ffffff" : (Theme.isLight ? '#10000000':'#18ffffff')
                border.color: "#14ffffff"
                border.width: 1
                Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(100) } }

                CFText {font.family:'SF Pro Text';
                    anchors.centerIn: parent
                    text: I18n.tr("Options…")
                    font.pixelSize: 12
                    color: Theme.textPrimary
                }

                MouseArea {
                    id: _optBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: _dr.openOptions()
                }
                KeyTarget { name: I18n.tr("Options…"); details: _dr.dev ? _dr.dev.name : ""; radius: 7; onActivated: _dr.openOptions() }
            }
        }

        MouseArea {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.rightMargin: 84 + 14 + 10
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onEntered: _dr._hovered = true
            onExited:  _dr._hovered = false
            onClicked: function(mouse) {
                if (!_dr.dev) return
                if (mouse.button === Qt.RightButton) {
                    var pos = _dr.mapToItem(root, mouse.x, mouse.y)
                    root.openContextMenu(_dr.dev, pos.x, pos.y)
                    return
                }
                BluetoothState.toggleConnection(_dr.dev)
            }
        }

        function openOptions() {
            if (!_dr.dev) return
            var pos = _optBtn.mapToItem(root, 0, _optBtn.height)
            root.openContextMenu(_dr.dev, pos.x, pos.y)
        }
    }

    ConnectionMenu {
        parent: root
        visible: !!root._ctxDevice
        pointerX: root._ctxX
        pointerY: root._ctxY
        command: root._ctxDevice?.connected ? I18n.tr("Déconnecter") : I18n.tr("Connecter")
        removable: !!root._ctxDevice && root._ctxDevice.paired
        removal: (I18n.lang === "pt_BR" ? "Esquecer dispositivo" : I18n.tr("Supprimer"))
        onDismissed: root.closeContextMenu()
        onExecute: {
            if (root._ctxDevice) BluetoothState.toggleConnection(root._ctxDevice)
        }
        onForget: if (root._ctxDevice) BluetoothState.forgetDevice(root._ctxDevice)
    }

}
