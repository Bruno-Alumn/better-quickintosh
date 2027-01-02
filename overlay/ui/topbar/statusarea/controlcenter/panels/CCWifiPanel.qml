import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import qs.services
import qs.components.glass
import qs.components

Item {
    id: root

    signal closeRequested()
    onVisibleChanged: if (!visible) { closeContextMenu(); cancelPrompt() }
    // Set by the host: a prepared panel in a closed window still counts as visible.
    property bool opened: false
    onOpenedChanged: if (!opened) { closeContextMenu(); cancelPrompt() }
    readonly property bool connectivityPanel: true
    readonly property color separatorInk: Theme.ink(root, false)
    readonly property color divider: Qt.rgba(separatorInk.r, separatorInk.g, separatorInk.b, 0.14)


    readonly property int rowHeight:       30
    readonly property int iconSize:        13
    readonly property int maxScrollHeight: _passwordForSSID !== "" ? 308 : 240 // the password field does not push a row half out

    // The list follows the keys.
    function reveal(row) {
        const list = _scrollArea.contentItem, y = row.mapToItem(list.contentItem, 0, 0).y
        list.contentY = Math.max(0, Math.min(y, Math.max(list.contentY, y + rowHeight - list.height)))
    }

    property bool _settled: false
    Timer { interval: 700; running: true; onTriggered: root._settled = true }

    property string _passwordForSSID:  ""
    property string _connectingSSID:   ""
    property string _disconnectingSSID: ""
    property bool needsKeyboard:       !!_ctxNet || _passwordForSSID !== ""
    property var  _failedSSIDs:        ({})

    property var  _ctxNet: null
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
    function openContextMenu(net, x, y) {
        root._menuFrom = root.Window.activeFocusItem
        root._ctxNet = net
        root._ctxX = x
        root._ctxY = y
    }

    // Closing the panel abandons an unanswered password prompt.
    function cancelPrompt() {
        root._passwordForSSID = ""
    }

    function closeContextMenu() {
        root._ctxNet = null
    }

    Timer {
        interval: 5000
        running:  root.visible && root.opened
        repeat:   true
        triggeredOnStart: true
        onTriggered: {
            // A weak network must not drop out of the list while its password is typed.
            if (!NetworkManager.busy && root._passwordForSSID === "") {
                NetworkManager.refresh()
            }
        }
    }

    Connections {
        target: NetworkManager
        function onActiveChanged() {
            root._disconnectingSSID = ""
            if (NetworkManager.active !== null) {
                if (NetworkManager.active.ssid) {
                    delete root._failedSSIDs[NetworkManager.active.ssid]
                    root._failedSSIDsChanged()
                }
                // Falling back to the previous network must not close the retry prompt.
                if (NetworkManager.active.ssid === root._passwordForSSID) root._passwordForSSID = ""
            }
        }
        function onConnectionFailed(ssid, reason, message) {
            root._passwordForSSID = ""
        }
        function onPasswordRequired(ssid) {
            root._failedSSIDs[ssid] = true
            root._failedSSIDsChanged()
            // The menu and Control Center each hold a panel; only the open one asks.
            if (!root.visible || !root.opened) return
            _otherHeader._shown = true
            root._passwordForSSID = ssid
        }
        function onBusyChanged() {
            if (!NetworkManager.busy) {
                root._connectingSSID = ""
                root._disconnectingSSID = ""
            }
        }
    }

    implicitHeight: _layout.implicitHeight

    ColumnLayout {
        id: _layout
        anchors.left:  parent.left
        anchors.right: parent.right
        anchors.top:   parent.top
        spacing: 0

        Item {
            Layout.fillWidth: true
            Layout.topMargin: 4
            height: 36

            CFText {
                text:           I18n.tr("Wi-Fi")
                font.weight:    Font.DemiBold
                font.pixelSize: 13
                anchors.left:           parent.left
                anchors.leftMargin:     12
                anchors.verticalCenter: parent.verticalCenter
            }

            WifiSwitch {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        Rectangle {
            Layout.fillWidth:            true
            Layout.leftMargin:           12
            Layout.rightMargin:          12
            height: 1
            color: root.divider
        }

        ScrollView {
            id: _scrollArea
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(_col.implicitHeight, root.maxScrollHeight)
            clip: true
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

            ScrollBar.vertical: ScrollBar {
                id: _vbar
                parent: _scrollArea
                x: _scrollArea.width - width
                width: 4
                policy: ScrollBar.AsNeeded

                contentItem: Rectangle {
                    implicitWidth: 4
                    radius: 2
                    color: Theme.scrollbar
                    opacity: _vbar.pressed ? 0.9 : (_vbar.hovered ? 0.7 : 0.0)
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.effects(0.75) } }
                }
                background: Item {}
            }

            Column {
                id: _col
                width:   _scrollArea.width
                spacing: 0

                Item { width: parent.width; height: 6 }

                CFText {
                    width: parent.width
                    height: 24
                    visible: NetworkManager.networks.length === 0
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    font.pixelSize: 12
                    text: NetworkManager.emptyMessage
                }

                AbstractButton {
                    width: parent.width
                    height: 24
                    visible: NetworkManager.simulating
                    onClicked: NetworkManager.selectPreview("")
                    contentItem: CFText {
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        font.pixelSize: 12
                        text: I18n.tr("End simulation")
                    }
                }

                CFText {
                    text:          I18n.tr("Connecté")
                    font.pixelSize: 11
                    font.weight:    Font.DemiBold
                    gray:           true
                    property bool shown: NetworkManager.active !== null
                    visible:        shown
                    opacity:        shown ? 1 : 0
                    clip:           true
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                    leftPadding:    12
                    bottomPadding:  3
                }

                NetRow {
                    width:    parent.width
                    net:      NetworkManager.active
                    isActive: true
                    shown:    NetworkManager.active !== null
                }

                Item {
                    width: parent.width
                    height: NetworkManager.networksKnown.length > 0 ? 6 : 0
                }

                CFText {
                    text:           I18n.tr("Réseaux connus")
                    font.pixelSize: 11
                    font.weight:    Font.DemiBold
                    gray:           true
                    property bool shown: NetworkManager.networksKnown.filter(function(n) { return !!n && !n.active }).length > 0
                    visible:        shown
                    opacity:        shown ? 1 : 0
                    clip:           true
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                    leftPadding:    12
                    bottomPadding:  3
                }

                Repeater {
                    model: ScriptModel { values: NetworkManager.networksKnown.filter(function(n) { return !!n && !n.active }) }
                    delegate: NetRow {
                        required property var modelData
                        width:    parent.width
                        net:      modelData
                        isActive: false
                    }
                }

                Item { width: parent.width; height: 6 }

                Rectangle {
                    width:   parent.width - 24
                    height:  1
                    color: root.divider
                    anchors.horizontalCenter: parent.horizontalCenter
                    opacity: _otherNets.count > 0 ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                }

                Item {
                    id:      _otherHeader
                    width:   parent.width
                    property bool _shown: false
                    height:  _otherNets.count > 0 ? 28 : 0
                    opacity: _otherNets.count > 0 ? 1 : 0
                    clip:    true
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }

                    CFText {
                        text:           I18n.tr("Autres réseaux")
                        font.pixelSize: 11
                        font.weight:    Font.DemiBold
                        gray:           true
                        anchors.left:           parent.left
                        anchors.leftMargin:     12
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    CFVI {
                        anchors.right:          parent.right
                        anchors.rightMargin:    12
                        anchors.verticalCenter: parent.verticalCenter
                        icon:     "chevron-right.svg"
                        size:     11
                        rotation: _otherHeader._shown ? 90 : 0
                        Behavior on rotation { NumberAnimation { duration: ShellMotion.effects() } }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: padActivate()
function padActivate() { _otherHeader._shown = !_otherHeader._shown }

                    }
                    KeyTarget { visible: _otherNets.count > 0; name: I18n.tr("Autres réseaux"); toggles: true; on: _otherHeader._shown; radius: 6; onActivated: _otherHeader._shown = !_otherHeader._shown }
                }

                Column {
                    width:   parent.width
                    height:  _otherHeader._shown ? implicitHeight : 0
                    enabled: _otherHeader._shown // the keys pass over what cannot be seen
                    opacity: _otherHeader._shown ? 1 : 0
                    clip:    true
                    spacing: 0
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }

                    Repeater {
                        id: _otherNets
                        // Diffed, so a scan keeps the rows and a half-typed password.
                        model: ScriptModel {
                            values: NetworkManager.networks.filter(function(n) {
                                return !!n && !n.active && NetworkManager.networksKnown.indexOf(n) === -1
                            })
                        }
                        delegate: NetRow {
                            required property var modelData
                            width:    parent.width
                            net:      modelData
                            isActive: false
                        }
                    }
                }

                Item { width: parent.width; height: 6 }
            }
        }

        Rectangle {
            Layout.fillWidth:   true
            Layout.leftMargin:  12
            Layout.rightMargin: 12
            height: 1
            color: root.divider
        }

        Item {
            Layout.fillWidth: true
            height: 30

            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: 6
                anchors.rightMargin: 6
                radius: 6
                color: _settingsArea.containsMouse ? Theme.fillHover : "transparent"
            }

            CFText {
                text:           I18n.tr("Paramètres Wi-Fi…")
                font.pixelSize: 12
                anchors.left:           parent.left
                anchors.leftMargin:     12
                anchors.verticalCenter: parent.verticalCenter
            }

            MouseArea {
                id: _settingsArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape:  Qt.PointingHandCursor
                onClicked: padActivate()
function padActivate() {
                    SettingsLauncher.open("WifiPage")
                    root.closeRequested()
                }
            }
            KeyTarget { name: I18n.tr("Paramètres Wi-Fi…"); radius: 6; onActivated: _settingsArea.padActivate() }
        }
    }

    component NetRow: Item {
        id:           _nr
        property var  net:      null
        property bool isActive: false
        property bool _hovered: false
        property bool shown:    true
        property bool _born:    !root._settled
        Component.onCompleted: _born = true

        readonly property string signalIcon: {
            var s = _nr.net ? (_nr.net.strength || 0) : 0
            if (s >= 80) return "wifi/nm-signal-100-symbolic.svg"
            if (s >= 55) return "wifi/nm-signal-66-symbolic.svg"
            if (s >= 25) return "wifi/nm-signal-33-symbolic.svg"
            return "wifi/nm-signal-0-symbolic.svg"
        }

        readonly property bool _showPassword: !isActive
                                              && net !== null
                                              && net.isSecure
                                              && root._passwordForSSID === net.ssid

        readonly property string _failMsg: _nr.net ? NetworkManager.failureMessage(_nr.net.ssid) : ""
        readonly property bool _showFailure: !isActive && !_showPassword && _failMsg !== ""

        readonly property bool _showError: _nr.net
                                           && root._failedSSIDs[_nr.net.ssid] === true
                                           && _nr._showPassword

        height: !(shown && _born) ? 0 : _showPassword ? rowHeight + (_showError ? 68 : 48)
                                : _showFailure ? rowHeight + _failText.implicitHeight + 8 : rowHeight
        opacity: (shown && _born) ? 1 : 0
        visible: height > 0.5
        clip:    true
        Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
        Rectangle {
            anchors.fill:    parent
            anchors.leftMargin: 6
            anchors.rightMargin: 6
            anchors.topMargin: 1
            anchors.bottomMargin: 1
            radius:          6
            color:           _nr._hovered && !_nr._showPassword ? Theme.fillHover : "transparent"
        }

        RowLayout {
            id:                  _row
            anchors.left:        parent.left
            anchors.right:       parent.right
            anchors.top:         parent.top
            anchors.leftMargin:  12
            anchors.rightMargin: 12
            height:              rowHeight
            spacing:             8

            Rectangle {
                width:  22
                height: 22
                radius: 11
                color:  _nr.isActive ? (Theme.isLight ? "#007AFF" : "#0A84FF") : (Theme.isLight ? "#18000000" : "#25ffffff")
                ConnectionIcon {
                    anchors.centerIn: parent
                    icon:  _nr.signalIcon
                    size:  root.iconSize
                    color: _nr.isActive ? "#FFFFFF" : (Theme.isLight ? "#202125" : "#fff")
                }
            }

            CFText {
                text:             _nr.net ? _nr.net.ssid : ""
                font.pixelSize:   12
                Layout.fillWidth: true
                elide:            Text.ElideRight
            }

            CFText {
                text:           I18n.tr("Disconnecting…")
                font.pixelSize: 11
                gray:           true
                visible:        _nr.isActive && _nr.net && root._disconnectingSSID === _nr.net.ssid
            }

            CFText {
                text:           I18n.tr("Connexion…")
                font.pixelSize: 11
                gray:           true
                visible:        !_nr.isActive && _nr.net && root._connectingSSID === _nr.net.ssid
            }

            CFVI {
                icon:    "lock.svg"
                size:    11
                visible: _nr.net && _nr.net.isSecure
                gray:    true
            }
        }

        CFText {
            id:                  _failText
            visible:             _nr._showFailure
            anchors.top:         _row.bottom
            anchors.left:        parent.left
            anchors.right:       parent.right
            anchors.leftMargin:  64
            anchors.rightMargin: 20
            text:                _nr._failMsg
            color:               Theme.isLight ? "#D70015" : "#FF6B6B"
            font.pixelSize:      11
            wrapMode:            Text.WordWrap
        }

        Item {
            id:                  _pwArea
            anchors.top:         _row.bottom
            anchors.left:        parent.left
            anchors.right:       parent.right
            anchors.leftMargin:  20
            anchors.rightMargin: 20
            height:              _nr._showError ? 64 : 44
            visible:             _nr._showPassword
            opacity:             _nr._showPassword ? 1.0 : 0.0
            Behavior on opacity { NumberAnimation { duration: ShellMotion.effects(0.8) } }

            CFText {
                id: _errorText
                visible:        _nr._showError
                text:           I18n.tr("Mot de passe incorrect, réessayez")
                color:          Theme.isLight ? "#D70015" : "#FF6B6B"
                font.pixelSize: 11
                anchors.top:        parent.top
                anchors.left:       parent.left
                anchors.right:      parent.right
                elide:              Text.ElideRight
                bottomPadding:      6
            }

            TextField {
                id: _pwField
                anchors.top:             _nr._showError ? _errorText.bottom : parent.top
                anchors.left:            parent.left
                anchors.right:           _joinBtn.left
                anchors.rightMargin:     8
                height:                  32
                echoMode:                TextInput.Password
                placeholderText:         I18n.tr("Mot de passe")
                color: Theme.ink(parent, false)
                font.pixelSize:          13
                font.family:             "SF Pro Text"
                // Same glyph policy as CFText: native only at whole-pixel ratios.
                readonly property real glyphPixelRatio: Window.window?.devicePixelRatio ?? Screen.devicePixelRatio
                renderType:              Math.abs(glyphPixelRatio - Math.round(glyphPixelRatio)) < 0.01 ? Text.NativeRendering : Text.QtRendering
                selectionColor:          Theme.accent
                selectedTextColor:       Theme.onAccent
                placeholderTextColor:    Theme.textTertiary
                background: Rectangle {
                    radius:       8
                    color:        Theme.fillControl
                    border.color: _nr._showError ? Qt.rgba(1, 0.42, 0.42, 0.5) : Theme.controlRim
                    border.width: 1
                }
                onAccepted: {
                    if (_nr.net) {
                        const password = text  // Hiding the prompt clears the field.
                        root._connectingSSID  = _nr.net.ssid
                        root._passwordForSSID = ""
                        NetworkManager.connectToNetwork(_nr.net.ssid, password)
                        text = ""
                    }
                }
                onVisibleChanged: {
                    text = ""
                    if (visible) forceActiveFocus()
                }
                Component.onCompleted: if (visible) forceActiveFocus()
                // First Esc cancels the prompt, the next one closes the panel.
                Keys.onEscapePressed: event => {
                    if (!_nr._showPassword) { event.accepted = false; return }
                    text = ""
                    root._passwordForSSID = ""
                }
            }

            Rectangle {
                id:              _joinBtn
                anchors.top:     _pwField.top
                anchors.right:   parent.right
                width:  Math.max(72, _joinLabel.implicitWidth + 22)
                height: 32
                radius: 8
                color:  Qt.rgba(0.11, 0.47, 1, 0.85)

                CFText {
                    id:             _joinLabel
                    anchors.centerIn: parent
                    text:           I18n.tr("Connecter")
                    font.pixelSize: 13
                    font.weight:    Font.DemiBold
                    color:          "#FFFFFF"
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape:  Qt.PointingHandCursor
                    onClicked: padActivate()
function padActivate() {
                        if (_nr.net) {
                            const password = _pwField.text  // Hiding the prompt clears the field.
                            root._connectingSSID  = _nr.net.ssid
                            root._passwordForSSID = ""
                            NetworkManager.connectToNetwork(_nr.net.ssid, password)
                            _pwField.text = ""
                        }
                    }
                }
            }
        }

        KeyTarget {
            anchors.fill: undefined
            width: parent.width; height: rowHeight
            visible: _nr.shown && !!_nr.net
            name: _nr.net ? _nr.net.ssid : ""
            details: _nr.isActive ? I18n.tr("Connected") : ""
            radius: 6
            onActiveFocusChanged: if (activeFocus) root.reveal(_nr)
            // On the network in use the keys ask first.
            onActivated: _nr.isActive ? _nrArea.padContext() : _nrArea.padActivate()
            onMenuRequested: _nrArea.padContext()
        }

        MouseArea {
            id: _nrArea
            anchors.left:  parent.left
            anchors.right: parent.right
            anchors.top:   parent.top
            height:        rowHeight
            hoverEnabled:  true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onEntered:     _nr._hovered = true
            onExited:      _nr._hovered = false
            onClicked: function(mouse) {
                if (mouse.button === Qt.RightButton) {
                    if (!_nr.net) return
                    var pos = _nr.mapToItem(root, mouse.x, mouse.y)
                    root.openContextMenu(_nr.net, pos.x, pos.y)
                    return
                }
                padActivate()
            }
            function padContext() {
                if(!_nr.net)return
                const p=mapToItem(root,width/2,height/2)
                root.openContextMenu(_nr.net,p.x,p.y)
            }
            function padActivate() {
                if (_nr.isActive) {
                    if (_nr.net) root._disconnectingSSID = _nr.net.ssid
                    NetworkManager.disconnectFromNetwork()
                    return
                }
                var isKnown  = NetworkManager.networksKnown.indexOf(_nr.net) !== -1
                var isFailed = _nr.net && root._failedSSIDs[_nr.net.ssid] === true
                if (_nr.net && (_nr.net.isSecure && !isKnown || isFailed)) {
                    root._passwordForSSID = (root._passwordForSSID === _nr.net.ssid)
                                             ? "" : _nr.net.ssid
                } else if (_nr.net) {
                    root._connectingSSID = _nr.net.ssid
                    NetworkManager.connectToNetwork(_nr.net.ssid, "")
                }
            }
        }
    }

    ConnectionMenu {
        parent: root
        visible: !!root._ctxNet
        pointerX: root._ctxX
        pointerY: root._ctxY
        command: root._ctxNet?.active ? I18n.tr("Déconnecter") : I18n.tr("Connecter")
        removable: !!root._ctxNet && NetworkManager.networksKnown.includes(root._ctxNet)
        removal: I18n.tr("Oublier ce réseau")
        onDismissed: root.leaveMenu()
        onExecute: {
            if (!root._ctxNet) return
            if (root._ctxNet.active) {
                root._disconnectingSSID = root._ctxNet.ssid
                NetworkManager.disconnectFromNetwork()
            } else {
                root._connectingSSID = root._ctxNet.ssid
                NetworkManager.connectToNetwork(root._ctxNet.ssid, "")
            }
        }
        onForget: if (root._ctxNet) NetworkManager.forgetNetwork(root._ctxNet.ssid)
    }

}
