pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Bluetooth
import qs.components.glass
import qs.components
import qs.services

Item {
    id: root

    readonly property bool needsKeyboard: !!_ctxDevice
    signal closeRequested()
    onVisibleChanged: if (!visible) closeContextMenu()
    readonly property bool connectivityPanel: true
    readonly property color separatorInk: Theme.ink(root, false)
    readonly property color divider: Qt.rgba(separatorInk.r, separatorInk.g, separatorInk.b, 0.14)


    readonly property int rowHeight: 30
    readonly property int iconSize:  13
    readonly property int maxScrollHeight: 240

    readonly property bool _btOn:    BluetoothState.enabled
    readonly property var  _devices: BluetoothState.devices
    readonly property bool _hasPaired: root._devices.some(function(d) { return d && d.paired })
    readonly property bool _hasOther:  root._devices.some(function(d) { return d && !d.paired })

    // The list follows the keys.
    function reveal(row) {
        const list = _btScrollArea.contentItem, y = row.mapToItem(list.contentItem, 0, 0).y
        list.contentY = Math.max(0, Math.min(y, Math.max(list.contentY, y + rowHeight - list.height)))
    }

    property bool _settled: false
    Timer { interval: 700; running: true; onTriggered: root._settled = true }

    property var _ctxDevice: null
    property real _ctxX: 0
    property real _ctxY: 0

    // The keys go on from the row the menu came from.
    property Item _menuFrom: null
    function leaveMenu() {
        const from = root._menuFrom
        closeContextMenu()
        root._menuFrom = null
        if (from && from.visible) from.forceActiveFocus(Qt.PopupFocusReason)
    }
    function openContextMenu(dev, x, y) {
        root._menuFrom = root.Window.activeFocusItem
        root._ctxDevice = dev
        root._ctxX = x
        root._ctxY = y
    }

    function closeContextMenu() {
        root._ctxDevice = null
    }

    implicitHeight: _content.implicitHeight + 6

    property bool panelOpen: false
    property bool registered: false
    function syncPanel() {
        if (registered === panelOpen) return
        registered = panelOpen
        BluetoothState.setDiscovering(registered)
    }
    onPanelOpenChanged: syncPanel()
    Component.onCompleted: syncPanel()
    Component.onDestruction: if (registered) BluetoothState.setDiscovering(false)

    Column {
        id: _content
        width:            parent.width
        anchors.top:      parent.top
        anchors.topMargin: 4
        spacing: 0

        Item {
            width:  parent.width
            height: 36

            CFText {
                text:           I18n.tr("Bluetooth")
                font.weight:    Font.DemiBold
                font.pixelSize: 13
                anchors.left:        parent.left
                anchors.leftMargin:  12
                anchors.verticalCenter: parent.verticalCenter
            }

            WifiSwitch {
                bluetooth: true
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        Rectangle {
            width:  parent.width - 24
            height: 1
            color: root.divider
            anchors.horizontalCenter: parent.horizontalCenter
        }

        Item { width: parent.width; height: 6 }

        CFText {
            width: parent.width
            height: 28
            topPadding: 0
            bottomPadding: 6
            visible: BluetoothState.panelStatus.length > 0
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.pixelSize: 12
            text: BluetoothState.panelStatus
        }

        ScrollView {
            visible: root._devices.length > 0
            id: _btScrollArea
            width: parent.width
            height: Math.min(_btCol.implicitHeight, root.maxScrollHeight)
            clip: true
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

            ScrollBar.vertical: ScrollBar {
                id: _btVbar
                parent: _btScrollArea
                x: _btScrollArea.width - width
                width: 4
                policy: ScrollBar.AsNeeded

                contentItem: Rectangle {
                    implicitWidth: 4
                    radius: 2
                    color: Theme.scrollbar
                    opacity: _btVbar.pressed ? 0.9 : (_btVbar.hovered ? 0.7 : 0.0)
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.effects(0.75) } }
                }
                background: Item {}
            }

            Column {
                id: _btCol
                width:   _btScrollArea.width
                spacing: 0

                CFText {
                    text:           I18n.tr("Mes appareils")
                    font.pixelSize: 11
                    font.weight:    Font.DemiBold
                    gray:           true
                    property bool shown: root._hasPaired
                    visible:        shown
                    opacity:        shown ? 1 : 0
                    clip:           true
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                    leftPadding:    12
                    bottomPadding:  3
                }

                Repeater {
                    model: ScriptModel { values: root._devices }
                    delegate: DeviceRow {
                        shown: modelData !== null && modelData.paired
                    }
                }

                Item {
                    width: parent.width
                    height: (root._hasPaired && root._hasOther) ? 8 : 0
                    visible: height > 0
                }

                CFText {
                    text:          I18n.tr("Autres appareils")
                    font.pixelSize: 11
                    font.weight:    Font.DemiBold
                    gray:           true
                    property bool shown: root._hasOther
                    visible:        shown
                    opacity:        shown ? 1 : 0
                    clip:           true
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                    leftPadding:    12
                    bottomPadding:  3
                }

                Repeater {
                    model: ScriptModel { values: root._devices }
                    delegate: DeviceRow {
                        shown: modelData !== null && !modelData.paired
                    }
                }

                Item { width: parent.width; height: 6 }
            }
        }

        Rectangle {
            width:   parent.width - 24
            height:  1
            color: root.divider
            anchors.horizontalCenter: parent.horizontalCenter
        }

        Item {
            width:   parent.width
            height:  30

            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: 6
                anchors.rightMargin: 6
                anchors.topMargin: 2
                anchors.bottomMargin: 2
                radius: 6
                color: _btSettingsMouse.containsMouse ? Theme.fillHover : "transparent"
            }

            CFText {
                text: I18n.lang === "pt_BR" ? "Ajustes de Bluetooth…" : I18n.tr("Paramètres Bluetooth…")
                font.pixelSize: 12
                anchors.left:        parent.left
                anchors.leftMargin:  12
                anchors.verticalCenter: parent.verticalCenter
            }

            MouseArea {
                id: _btSettingsMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape:  Qt.PointingHandCursor
                onClicked: padActivate()
function padActivate() {
                    SettingsLauncher.open("BluetoothPage")
                    root.closeRequested()
                }
            }
            KeyTarget { name: I18n.tr("Paramètres Bluetooth…"); radius: 6; onActivated: _btSettingsMouse.padActivate() }
        }
    }

    component DeviceRow: Item {
        id:             _dr
        required property BluetoothDevice modelData
        width:          parent.width
        property bool   shown:  modelData !== null
        property bool   _born:  !root._settled
        Component.onCompleted: _born = true
        height:         (shown && _born) ? root.rowHeight : 0
        opacity:        (shown && _born) ? 1 : 0
        visible:        height > 0.5
        clip:           true
        Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
        property bool   _hovered:      false
        readonly property bool _connecting:    modelData !== null && BluetoothState.isConnecting(_dr.modelData)
        readonly property bool _disconnecting: modelData !== null && BluetoothState.isDisconnecting(_dr.modelData)
        readonly property bool _pairing:       modelData !== null && _dr.modelData.pairing

        Rectangle {
            anchors.fill:    parent
            anchors.leftMargin: 6
            anchors.rightMargin: 6
            anchors.topMargin: 1
            anchors.bottomMargin: 1
            radius:          6
            color:           _dr._hovered ? Theme.fillHover : "transparent"
        }

        RowLayout {
            anchors.fill:        parent
            anchors.leftMargin:  12
            anchors.rightMargin: 12
            spacing: 8
            visible: _dr.modelData !== null

            Rectangle {
                width:  22
                height: 22
                radius: 11
                color:  _dr.modelData !== null && _dr.modelData.connected ? Theme.accent : (Theme.isLight ? Qt.rgba(0, 0, 0, 0.08) : "#25ffffff")

                ConnectionIcon {
                    anchors.centerIn: parent
                    icon:  _dr.modelData !== null ? BluetoothState.deviceIcon(_dr.modelData) : "bluetooth/bluetooth.svg"
                    size:  root.iconSize
                    color: _dr.modelData !== null && _dr.modelData.connected ? Theme.onAccent : (Theme.isLight ? Qt.rgba(0.08, 0.09, 0.11, 0.92) : "#fff")
                }
            }

            CFText {
                text:           _dr.modelData !== null ? _dr.modelData.name : ""
                font.pixelSize: 12
                font.weight:    Font.Medium
                Layout.fillWidth: true
                elide:            Text.ElideRight
            }

            CFText {
                text:           _dr.modelData !== null ? BluetoothState.statusText(_dr.modelData) : ""
                font.pixelSize: 11
                font.weight:    Font.Medium
                gray:           true
                visible:        _dr._connecting || _dr._disconnecting || _dr._pairing
            }

            Row {
                id: _battRow
                spacing: 4
                readonly property string _pct: _dr.modelData !== null ? BluetoothState.batteryText(_dr.modelData) : ""
                readonly property string _battIcon: _dr.modelData !== null ? BluetoothState.batteryIcon(_dr.modelData) : ""
                visible: _dr.modelData !== null && _dr.modelData.connected && !_dr._connecting && !_dr._disconnecting && _pct.length > 0

                CFText {
                    anchors.verticalCenter: parent.verticalCenter
                    text:           _battRow._pct
                    font.weight:    Font.Medium
                    font.pixelSize: 11
                    gray:           true
                }

                CFVI {
                    anchors.verticalCenter: parent.verticalCenter
                    icon:  _battRow._battIcon
                    size:  14
                    gray:  true
                }
            }
        }

        KeyTarget {
            visible: _dr.shown
            name: _dr.modelData ? _dr.modelData.name : ""
            details: _dr.modelData && _dr.modelData.connected ? I18n.tr("Connected") : ""
            radius: 6
            onActiveFocusChanged: if (activeFocus) root.reveal(_dr)
            onActivated: _drArea.padActivate()
            onMenuRequested: _drArea.padContext()
        }

        MouseArea {
            id: _drArea
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            enabled: _dr.modelData !== null
            onEntered:    _dr._hovered = true
            onExited:     _dr._hovered = false
            onClicked: function(mouse) {
                if (_dr.modelData === null) return
                if (mouse.button === Qt.RightButton) {
                    var pos = _dr.mapToItem(root, mouse.x, mouse.y)
                    root.openContextMenu(_dr.modelData, pos.x, pos.y)
                    return
                }
                padActivate()
            }
            function padContext() {
                if(!_dr.modelData)return
                const p=mapToItem(root,width/2,height/2)
                root.openContextMenu(_dr.modelData,p.x,p.y)
            }
            function padActivate() {
                if (_dr.modelData.connected) {
                    BluetoothState.disconnectDevice(_dr.modelData)
                } else {
                    BluetoothState.connectDevice(_dr.modelData)
                }
            }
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
        onDismissed: root.leaveMenu()
        onExecute: {
            if (root._ctxDevice) BluetoothState.toggleConnection(root._ctxDevice)
        }
        onForget: if (root._ctxDevice) BluetoothState.forgetDevice(root._ctxDevice)
    }

}
