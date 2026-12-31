pragma ComponentBehavior: Bound

import qs.settingsapp
import qs.services as RenderPolicy
import QtQuick
import Quickshell
import QtQuick.Layouts
import QtQuick.Controls
import qs.services
import qs.components
import qs.ui.settings.widgets

ContentPage {
    id: root
    signal navigate(string page)

    readonly property int rowHeight: 44
    readonly property int iconSize:  20

    property string _passwordForSSID:   ""
    property string _connectingSSID:    ""
    property string _disconnectingSSID: ""
    property var    _failedSSIDs:       ({})

    readonly property var _knownNetworks: NetworkManager.networksKnown.filter(function(n) { return !n.active })
    readonly property var _otherNetworks: NetworkManager.networks.filter(function(n) {
        return !n.active && NetworkManager.networksKnown.indexOf(n) === -1
    })

    readonly property bool watching: visible && !!QsWindow.window && QsWindow.window.visible

    Timer {
        interval: 4000
        running:  root.watching
        repeat:   true
        onTriggered: {
            var interacting = root._passwordForSSID !== "" || root._ctxNet !== null || root._detailsOpen
            if (!NetworkManager.busy && !interacting) NetworkManager.refresh()
        }
    }

    Connections {
        target: NetworkManager
        function onActiveChanged() {
            if (NetworkManager.active !== null) {
                root._disconnectingSSID = ""
                if (NetworkManager.active.ssid) {
                    delete root._failedSSIDs[NetworkManager.active.ssid]
                    root._failedSSIDsChanged()
                }
                // Falling back to the network from before must not close the field for the password.
                if (NetworkManager.active.ssid === root._passwordForSSID) root._passwordForSSID = ""
            }
        }
        function onAttemptEnded(ssid, message) {
            if (!root._manualJoinOpen || !root._manualWaiting) return
            root._manualWaiting = false
            root._manualFailure = message
            if (message === "") root.closeManualJoin()
        }
        function onConnectionFailed(ssid, reason, message) {
            root._passwordForSSID = ""
        }
        function onPasswordRequired(ssid) {
            root._failedSSIDs[ssid] = true
            root._failedSSIDsChanged()
            // The sheet says it: a field in the row behind it would take the keyboard.
            if (!root._manualJoinOpen || !root._manualWaiting) root._passwordForSSID = ssid
        }
        function onBusyChanged() {
            if (!NetworkManager.busy) root._connectingSSID = ""
        }
    }

    ContentSection {
        title: I18n.tr("")

        SettingsFormRow {
            Layout.fillWidth: true
            spacing: 12
            ColumnLayout {
                Layout.fillWidth: true
                CFText { Layout.fillWidth: true; text: "Wi-Fi" } // else the column is as wide as it, and the switch beside it
                CFText {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    gray: true
                    font.pixelSize: 12
                    visible: text !== ""
                    text: NetworkManager.simulating ? (I18n.lang === "pt_BR" ? "Simulação" : "Simulation")
                        : !NetworkManager.wifiAvailable ? I18n.tr("No Wi-Fi adapter available")
                        : !NetworkManager.networks.length ? NetworkManager.emptyMessage
                        : ""
                }
            }
            WifiSwitch { enabled: NetworkManager.wifiAvailable; implicitWidth: 46; implicitHeight: 26 }
        }

        SettingsFormRow {
            id: _activeRow
            Layout.fillWidth: true
            Layout.topMargin: 6
            spacing: 10
            visible: NetworkManager.wifiEnabled

            MouseArea {
                parent:activeNetworkIcon
                x:-parent.x;y:-parent.y
                width:Math.max(0,_activeRow.width-(_detailsBtn.visible ? _detailsBtn.width+10:0))
                height:_activeRow.height
                z: 10
                hoverEnabled: true
                enabled: NetworkManager.active !== null
                cursorShape: NetworkManager.active !== null ? Qt.PointingHandCursor : Qt.ArrowCursor
                function press() {
                    if (NetworkManager.active) {
                        root._disconnectingSSID = NetworkManager.active.ssid
                        NetworkManager.disconnectFromNetwork()
                    }
                }
                onClicked: press()
                KeyTarget {
                    name: NetworkManager.active ? NetworkManager.active.ssid : ""
                    details: I18n.tr("Déconnecter")
                    radius: 10
                    enabled: NetworkManager.active !== null // the area's own does not count for it
                    onActivated: parent.press()
                }
            }

            Rectangle {
                id:activeNetworkIcon
                Layout.preferredWidth: 30
                Layout.preferredHeight: 30
                radius: 15
                color: NetworkManager.active ? "#fff" : (Theme.isLight ? "#18000000" : "#25ffffff")

                ConnectionIcon {
                    anchors.centerIn: parent
                    icon: NetworkManager.active ? root._signalIcon(NetworkManager.active) : "wifi/nm-signal-100-symbolic.png"
                    opacity: NetworkManager.active ? 1 : .28
                    size: root.iconSize
                    color: NetworkManager.active ? ConnectionIconContrast.activeInk : (Theme.isLight ? "#202125" : "#fff")
                }
            }

            Column {
                Layout.fillWidth: true
                spacing: 1

                CFText {font.family:'SF Pro Text';
                    text: NetworkManager.active ? NetworkManager.active.ssid
                          : (NetworkManager.wifiEnabled ? I18n.tr("Non connecté") : I18n.tr("Wi-Fi désactivé"))
                    font.pixelSize: 14
                    color: Theme.textPrimary
                }

                CFText {font.family:'SF Pro Text';
                    text: NetworkManager.active ? I18n.tr("Connecté") : ""
                    font.pixelSize: 12
                    color: (Theme.isLight ? "#1f7a35" : "#4CD964")
                    visible: NetworkManager.active !== null
                }
            }

            CFVI {
                icon: "lock.svg"
                size: 13
                color: Theme.textSecondary
                visible: NetworkManager.active && NetworkManager.active.isSecure
            }

            TahoeButton {
                id: _detailsBtn
                settingsAction: true
                visible: NetworkManager.active !== null
                text: I18n.tr("Détails…")
                onClicked: if (NetworkManager.active) root.openDetails(NetworkManager.active.ssid)
            }
        }
    }

    ContentSection {
        SettingsRow {
            objectName: "wifi-mobile-hotspot"
            Layout.fillWidth: true
            label: I18n.tr("Mobile Hotspot")
            kind: "navigate"
            value: I18n.tr(Hotspot.active ? "On" : "Off")
            onActivated: root.navigate("hotspot")
        }
    }

    ContentSection {
        title: I18n.tr("Réseau connu")
        visible: NetworkManager.wifiEnabled && root._knownNetworks.length > 0

        Repeater {
            // Keeps the rows of networks that stay, and with them a password half typed.
            model: ScriptModel { values: root._knownNetworks }
            delegate: NetRow {
                required property var modelData
                Layout.fillWidth: true
                net: modelData
                isActive: false
            }
        }
    }

    ContentSection {
        title: I18n.tr("Autres réseaux")
        visible: NetworkManager.wifiEnabled // also with none in reach: a hidden one can be typed

        Repeater {
            id: _otherNets
            model: ScriptModel { values: root._otherNetworks }
            delegate: NetRow {
                required property var modelData
                Layout.fillWidth: true
                net: modelData
                isActive: false
            }
        }

        SettingsFormRow {
            Layout.fillWidth: true
            Layout.topMargin: 4

            Item { Layout.fillWidth: true }

            TahoeButton {
                settingsAction: true
                Layout.preferredWidth: 76
                text: I18n.tr("Autre…")
                onClicked: root.openManualJoin()
            }
        }
    }

    ContentSection {
        title: I18n.tr("")

        SettingsRow {
            objectName: "wifi-join-networks"
            label: I18n.tr("Ask to Join Networks")
            description: I18n.tr("Notify me when no known network is available.")
            kind: "choice"
            choices: [I18n.tr("Off"), I18n.tr("Notify")]
            selection: ShellConfig.options.wifiJoin.notify ? 1 : 0
            onPicked: index => ShellConfig.options.wifiJoin.notify = index === 1
        }
        SettingsRow {
            objectName: "wifi-join-personal"
            label: I18n.tr("Join Personal Hotspots")
            description: I18n.tr("Use a saved personal hotspot when no other known network is available.")
            kind: "choice"
            choices: [I18n.tr("Never"), I18n.tr("Ask"), I18n.tr("Automatic")]
            selection: Math.max(0, ["never", "ask", "auto"].indexOf(ShellConfig.options.wifiJoin.personal))
            onPicked: index => ShellConfig.options.wifiJoin.personal = ["never", "ask", "auto"][index]
        }
    }

    component PersonalProfile: ConfigSwitch {
        id: personalRow
        required property var profile
        readonly property string profileName: profile.name === profile.ssid ? profile.name : profile.ssid + " (" + profile.name + ")"
        text: profileName
        description: I18n.tr("Personal Hotspot")
        checked: profile.personal
        enabled: !NetworkManager.marking && !NetworkManager.simulating
        onToggled: value => NetworkManager.markPersonal(profile.uuid, value)
        Connections {
            target: NetworkManager
            function onMarkingChanged() {
                if (!NetworkManager.marking) personalRow.checked = Qt.binding(() => personalRow.profile.personal)
            }
        }
    }
    ContentSection {
        title: I18n.tr("Saved Networks")
        visible: !NetworkManager.simulating && NetworkManager.savedWifi.length > 0
        Repeater {
            model: NetworkManager.savedWifi
            delegate: PersonalProfile {
                required property var modelData
                profile: modelData
            }
        }
    }
    Connections {
        target: NetworkManager
        function onProfileErrorChanged() {
            if (NetworkManager.profileError) SettingsState.error = I18n.tr("Could not update the saved network.")
        }
    }
    Component.onCompleted: NetworkManager.refreshKnownNetworks()
    function _signalIcon(net) {
        var s = net ? (net.strength || 0) : 0
        if (s >= 80) return "wifi/nm-signal-100-symbolic.svg"
        if (s >= 55) return "wifi/nm-signal-66-symbolic.svg"
        if (s >= 25) return "wifi/nm-signal-33-symbolic.svg"
        return "wifi/nm-signal-0-symbolic.svg"
    }

    property var  _ctxNet: null
    property real _ctxX: 0
    property real _ctxY: 0

    function openContextMenu(net, x, y) {
        root._ctxNet = net
        root._ctxX = x
        root._ctxY = y
    }

    function closeContextMenu() {
        root._ctxNet = null
    }

    property bool _detailsOpen: false

    function openDetails(ssid) {
        root._detailsOpen = true
        NetworkManager.fetchConnectionDetails(ssid)
    }

    function closeDetails() {
        root._detailsOpen = false
        NetworkManager.clearConnectionDetails()
    }

    property bool   _manualJoinOpen: false
    property string _manualSSID:     ""
    property string _manualPassword: ""
    property bool   _manualSecure:   true
    property bool   _manualError:    false
    property bool   _manualWaiting:  false
    property string _manualFailure:  ""
    on_ManualSSIDChanged: _manualFailure = ""
    on_ManualPasswordChanged: _manualFailure = ""

    function openManualJoin() {
        root._manualSSID     = ""
        root._manualPassword = ""
        root._manualSecure   = true
        root._manualError    = false
        root._manualWaiting  = false
        root._manualFailure  = ""
        root._manualJoinOpen = true
    }

    function closeManualJoin() {
        root._manualJoinOpen = false
    }

    function submitManualJoin() {
        if (NetworkManager.busy) return
        if (root._manualSSID.trim().length === 0) {
            root._manualError = true
            return
        }
        root._connectingSSID = root._manualSSID
        root._manualFailure = ""
        root._manualWaiting = true // the sheet has the answer: a hidden network has no row to show it in
        NetworkManager.connectToNetwork(root._manualSSID, root._manualSecure ? root._manualPassword : "")
        if (NetworkManager.simulating) root.closeManualJoin()
    }

    component NetRow: Item {
        id: _nr
        property var  net:      null
        property bool isActive: false
        property bool _hovered: false

        readonly property string signalIcon: root._signalIcon(_nr.net)

        readonly property bool _showPassword: !isActive
                                              && net !== null
                                              && net.isSecure
                                              && root._passwordForSSID === net.ssid

        readonly property string _failMsg: _nr.net ? NetworkManager.failureMessage(_nr.net.ssid) : ""
        readonly property bool _showFailure: !isActive && !_showPassword && _failMsg !== ""

        readonly property bool _showError: _nr.net
                                           && root._failedSSIDs[_nr.net.ssid] === true
                                           && _nr._showPassword

        Layout.preferredHeight: _showPassword ? root.rowHeight + _pwArea.height
                                              : _showFailure ? root.rowHeight + _failText.implicitHeight + 10 : root.rowHeight

        Rectangle {
            anchors.fill:    parent
            anchors.margins: 4
            radius:          10
            color:           _nr._hovered && !_nr._showPassword ? "#15ffffff" : "transparent"
        }

        Item {
            anchors.fill: _row
            KeyTarget {
                name: _nr.net ? _nr.net.ssid : ""
                details: _nr._failMsg
                radius: 10
                onActivated: _nr.press()
                onMenuRequested: _nr.openMenu(44, _row.height)
            }
        }

        RowLayout {
            id: _row
            anchors.left:  parent.left
            anchors.right: parent.right
            anchors.top:   parent.top
            height: root.rowHeight
            spacing: 14

            Rectangle {
                Layout.preferredWidth: 30
                Layout.preferredHeight: 30
                radius: 15
                color: _nr.isActive ? "#fff" : (Theme.isLight ? "#18000000" : "#25ffffff")

                ConnectionIcon {
                    anchors.centerIn: parent
                    icon: _nr.signalIcon
                    size: root.iconSize
                    color: _nr.isActive ? ConnectionIconContrast.activeInk : (Theme.isLight ? "#202125" : "#fff")
                }
            }

            CFText {font.family:'SF Pro Text';
                text: _nr.net ? _nr.net.ssid : ""
                font.pixelSize: 14
                Layout.fillWidth: true
                elide: Text.ElideRight
            }

            CFText {font.family:'SF Pro Text';
                text: I18n.tr("Déconnexion…")
                font.pixelSize: 12
                gray: true
                visible: _nr.isActive && _nr.net && root._disconnectingSSID === _nr.net.ssid
            }

            CFText {font.family:'SF Pro Text';
                text: I18n.tr("Connexion…")
                font.pixelSize: 12
                gray: true
                visible: !_nr.isActive && _nr.net && root._connectingSSID === _nr.net.ssid
            }

            CFVI {
                icon: "lock.svg"
                size: 13
                color: Theme.textSecondary
                visible: _nr.net && _nr.net.isSecure
            }
        }

        CFText {font.family:'SF Pro Text';
            id: _failText
            visible: _nr._showFailure
            anchors.top: _row.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 44
            anchors.rightMargin: 12
            text: _nr._failMsg
            color: Theme.isLight ? "#AE2820" : "#FF6B6B"
            font.pixelSize: 11
            wrapMode: Text.WordWrap
        }

        Item {
            id: _pwArea
            anchors.top:   _row.bottom
            anchors.left:  parent.left
            anchors.right: parent.right
            height: (_nr._showError ? _errorText.implicitHeight + _errorText.bottomPadding : 0) + _pwField.height + 8
            visible: _nr._showPassword
            opacity: _nr._showPassword ? 1.0 : 0.0
            Behavior on opacity { NumberAnimation { duration:RenderPolicy.ShellMotion.duration(160) } }

            CFText {font.family:'SF Pro Text';
                id: _errorText
                visible: _nr._showError
                text: NetworkManager.failureMessage(_nr.net ? _nr.net.ssid : "") || I18n.tr("Mot de passe incorrect, réessayez")
                color: Theme.isLight ? "#AE2820" : "#FF6B6B"
                font.pixelSize: 11
                anchors.top:  parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                wrapMode: Text.WordWrap
                bottomPadding: 6
            }

            TahoeField {
                id: _pwField
                anchors.top: _nr._showError ? _errorText.bottom : parent.top
                anchors.left: parent.left
                anchors.right: _joinBtn.left
                anchors.rightMargin: 8
                height: 32
                echoMode: TextInput.Password
                placeholderText: I18n.tr("Mot de passe")
                color: Theme.textPrimary
                font.pixelSize: 13
                renderType: Text.NativeRendering
                selectionColor: "#50ffffff"
                selectedTextColor: "#ffffff"
                placeholderTextColor: "#60ffffff"
                background: Rectangle {
                    radius: 8
                    color: Qt.rgba(1, 1, 1, 0.12)
                    border.color: _nr._showError ? Qt.rgba(1, 0.42, 0.42, 0.5) : Qt.rgba(1, 1, 1, 0.18)
                    border.width: 1
                }
                onAccepted: if (text !== "") join() // not the Return still held down from the row
                function join() {
                    if (!_nr.net) return
                    root._connectingSSID  = _nr.net.ssid
                    root._passwordForSSID = ""
                    NetworkManager.connectToNetwork(_nr.net.ssid, text)
                    text = ""
                }
                onVisibleChanged: {
                    if (visible) forceActiveFocus()
                }
            }

            Rectangle {
                id: _joinBtn
                anchors.top: _pwField.top
                anchors.right: parent.right
                width: 72
                height: 32
                radius: 8
                color: _joinBtnMouse.containsMouse ? Qt.rgba(0.15, 0.51, 1, 0.9) : Qt.rgba(0.11, 0.47, 1, 0.85)
                Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(100) } }

                CFText {font.family:'SF Pro Text';
                    anchors.centerIn: parent
                    text: I18n.tr("Joindre")
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    color: Theme.textPrimary
                }

                MouseArea {
                    id: _joinBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: _pwField.join()
                }
                KeyTarget { name: I18n.tr("Joindre"); details: _nr.net ? _nr.net.ssid : ""; radius: 8; onActivated: _pwField.join() }
            }
        }

        MouseArea {
            anchors.left:   parent.left
            anchors.right:  parent.right
            anchors.top:    parent.top
            anchors.bottom: _row.bottom
            z: 10
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onEntered: _nr._hovered = true
            onExited:  _nr._hovered = false
            onClicked: function(mouse) {
                if (mouse.button === Qt.RightButton) {
                    if (!_nr.net) return
                    _nr.openMenu(mouse.x, mouse.y)
                    return
                }
                _nr.press()
            }
        }

        function openMenu(x, y) {
            if (!_nr.net) return
            var pos = _nr.mapToItem(root, x, y)
            root.openContextMenu(_nr.net, pos.x, pos.y)
        }
        function press() {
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

    ConnectionMenu {
        parent: root
        visible: !!root._ctxNet
        pointerX: root._ctxX
        pointerY: root._ctxY
        command: root._ctxNet?.active ? I18n.tr("Déconnecter") : I18n.tr("Connecter")
        removable: !!root._ctxNet && NetworkManager.networksKnown.includes(root._ctxNet)
        removal: I18n.tr("Oublier ce réseau")
        onDismissed: root.closeContextMenu()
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

    Loader {
        parent: root
        anchors.fill: parent
        active: root._detailsOpen
        z: 9999

        sourceComponent: Rectangle {
            anchors.fill: parent
            color: "transparent"

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onClicked: root.closeDetails()
                onWheel: function(wheel) { wheel.accepted = true }
            }

            Rectangle {
                id: _detailsCard
            width: Math.min(560, root.width - 32)
            height: _detailsCol.implicitHeight + 32
            anchors.centerIn: parent
            radius: 14
            color: Theme.popup("#e6202020")
            border.color: "#20ffffff"
            border.width: 1

            MouseArea {
                anchors.fill: parent
                onClicked: {}
            }

            ColumnLayout {
                id: _detailsCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 20
                spacing: 14

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
                        radius: 14
                        color: Theme.textPrimary

                        ConnectionIcon {
                            anchors.centerIn: parent
                            icon: root._signalIcon(NetworkManager.active && NetworkManager.active.ssid === NetworkManager.detailsSSID ? NetworkManager.active : null)
                            size: 16
                            color: ConnectionIconContrast.activeInk
                        }
                    }

                    Column {
                        Layout.fillWidth: true
                        spacing: 1

                        CFText {font.family:'SF Pro Text';
                            text: NetworkManager.detailsSSID
                            font.pixelSize: 15
                            font.weight: Font.Bold
                            color: Theme.textPrimary
                            elide: Text.ElideRight
                        }

                        CFText {font.family:'SF Pro Text';
                            text: NetworkManager.active && NetworkManager.active.ssid === NetworkManager.detailsSSID ? I18n.tr("Connecté") : I18n.tr("Non connecté")
                            font.pixelSize: 12
                            color: NetworkManager.active && NetworkManager.active.ssid === NetworkManager.detailsSSID ? (Theme.isLight ? "#1f7a35" : "#4CD964") : Theme.textSecondary
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 22
                        radius: 11
                        color: _closeBtnMouse.containsMouse ? (Theme.isLight ? '#10000000':'#18ffffff') : "transparent"
                        Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(100) } }

                        CFVI {
                            anchors.centerIn: parent
                            icon: "x.svg"
                            size: 12
                            gray: true
                        }

                        MouseArea {
                            id: _closeBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.closeDetails()
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: (Theme.isLight ? '#10000000':'#18ffffff')
                }

                CFText {font.family:'SF Pro Text';
                    text: I18n.tr("Analyse en cours…")
                    font.pixelSize: 12
                    gray: true
                    visible: NetworkManager.detailsLoading
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    visible: !NetworkManager.detailsLoading

                    Repeater {
                        model: NetworkManager.savedWifi.filter(p => p.ssid === NetworkManager.detailsSSID && p.active)
                        delegate: PersonalProfile {
                            required property var modelData
                            profile: modelData
                            text: I18n.tr("Personal Hotspot")
                            description: ""
                        }
                    }
                    component DetailRow: RowLayout {
                        property string label: I18n.tr("")
                        property string value: ""
                        Layout.fillWidth: true
                        visible: value.length > 0

                        CFText {font.family:'SF Pro Text';
                            text: label
                            font.pixelSize: 12
                            gray: true
                            Layout.preferredWidth: 150
                        }

                        CFText {font.family:'SF Pro Text';
                            text: value
                            font.pixelSize: 12
                            color: Theme.textPrimary
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                        }
                    }

                    component DetailDropdown: RowLayout {
                        id: _ddRoot
                        property string label: I18n.tr("")
                        property string value: ""
                        Layout.fillWidth: true

                        CFText {font.family:'SF Pro Text';
                            text: _ddRoot.label
                            font.pixelSize: 12
                            gray: true
                            Layout.preferredWidth: 150
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 24
                            radius: 6
                            color: "#14ffffff"
                            border.color: (Theme.isLight ? '#10000000':'#18ffffff')
                            border.width: 1

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 6
                                spacing: 4

                                CFText {font.family:'SF Pro Text';
                                    text: _ddRoot.value
                                    font.pixelSize: 12
                                    color: Theme.textPrimary
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                }

                                CFVI {
                                    icon: "notch/chevron-down.svg"
                                    size: 9
                                    gray: true
                                }
                            }
                        }
                    }

                    CFText {font.family:'SF Pro Text';
                        text: I18n.tr("Configuration IPv4")
                        font.pixelSize: 11
                        font.weight: Font.Bold
                        gray: true
                        Layout.topMargin: 4
                    }

                    DetailDropdown { label: I18n.tr("Configurer IPv4"); value: NetworkManager.detailsIPv4Method.length > 0 ? NetworkManager.detailsIPv4Method : I18n.tr("Using DHCP") }
                    DetailRow { label: I18n.tr("Adresse IP");              value: NetworkManager.detailsIPv4 }
                    DetailRow { label: I18n.tr("Masque de sous-réseau");   value: NetworkManager.detailsSubnet }
                    DetailRow { label: I18n.tr("Routeur");                 value: NetworkManager.detailsRouter }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.topMargin: 4
                            Layout.preferredHeight: 28
                            radius: 7
                            color: _renewBtnMouse.containsMouse ? "#22ffffff" : (Theme.isLight ? '#10000000':'#18ffffff')
                            border.color: "#14ffffff"
                            border.width: 1
                            Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(100) } }

                            CFText {font.family:'SF Pro Text';
                                anchors.centerIn: parent
                                text: I18n.tr("Renouveler le bail DHCP")
                                font.pixelSize: 12
                                color: Theme.textPrimary
                            }

                            MouseArea {
                                id: _renewBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: NetworkManager.renewDhcpLease(NetworkManager.detailsSSID)
                            }
                        }
                    }

                    DetailRow { label: I18n.tr("ID client DHCP (si requis)"); value: "" }

                    CFText {font.family:'SF Pro Text';
                        text: I18n.tr("Configuration IPv6")
                        font.pixelSize: 11
                        font.weight: Font.Bold
                        gray: true
                        Layout.topMargin: 8
                    }

                    DetailDropdown { label: I18n.tr("Configurer IPv6"); value: NetworkManager.detailsIPv6Method.length > 0 ? NetworkManager.detailsIPv6Method : "Automatiquement" }
                    DetailRow { label: I18n.tr("Adresse IPv6"); value: NetworkManager.detailsIPv6 }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    height: 1
                    color: (Theme.isLight ? '#10000000':'#18ffffff')
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        Layout.preferredWidth: _forgetLabel.implicitWidth + 24
                        Layout.preferredHeight: 28
                        radius: 7
                        color: _forgetBtnMouse.containsMouse ? "#14FF6B6B" : "transparent"
                        border.color: "#20ffffff"
                        border.width: 1
                        Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(100) } }

                        CFText {font.family:'SF Pro Text';
                            id: _forgetLabel
                            anchors.centerIn: parent
                            text: I18n.tr("Oublier ce réseau…")
                            font.pixelSize: 12
                            color: Theme.isLight ? "#AE2820" : "#FF6B6B"
                        }

                        MouseArea {
                            id: _forgetBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                NetworkManager.forgetNetwork(NetworkManager.detailsSSID)
                                root.closeDetails()
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        Layout.preferredWidth: 70
                        Layout.preferredHeight: 28
                        radius: 7
                        color: _cancelBtnMouse.containsMouse ? "#22ffffff" : (Theme.isLight ? '#10000000':'#18ffffff')
                        border.color: "#14ffffff"
                        border.width: 1
                        Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(100) } }

                        CFText {font.family:'SF Pro Text';
                            anchors.centerIn: parent
                            text: I18n.tr("Annuler")
                            font.pixelSize: 12
                            color: Theme.textPrimary
                        }

                        MouseArea {
                            id: _cancelBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.closeDetails()
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 60
                        Layout.preferredHeight: 28
                        radius: 7
                        color: _okBtnMouse.containsMouse ? Qt.lighter(Theme.accent, 1.15) : Theme.accent
                        Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(100) } }

                        CFText {font.family:'SF Pro Text';
                            anchors.centerIn: parent
                            text: I18n.tr("OK")
                            font.pixelSize: 12
                            color: Theme.textPrimary
                        }

                        MouseArea {
                            id: _okBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.closeDetails()
                        }
                    }
                }
            }
        }
        }
    }

    Loader {
        parent: root
        anchors.fill: parent
        active: root._manualJoinOpen
        z: 9999

        sourceComponent: Rectangle {
            anchors.fill: parent
            color: "transparent"
            Component.onCompleted: _ssidField.forceActiveFocus()
            Keys.onEscapePressed: root.closeManualJoin()
            // Before the window's shortcut, which clears a search.
            Keys.onShortcutOverride: event => event.accepted = event.key === Qt.Key_Escape

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onClicked: root.closeManualJoin()
                onWheel: function(wheel) { wheel.accepted = true }
            }

            Rectangle {
                id: _manualCard
                width: Math.min(380, root.width - 32)
                height: _manualCol.implicitHeight + 32
                anchors.centerIn: parent
                radius: 14
                color: Theme.popup("#e6202020")
                border.color: "#20ffffff"
                border.width: 1

                MouseArea {
                    anchors.fill: parent
                    onClicked: {}
                }

                ColumnLayout {
                    id: _manualCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 20
                    spacing: 14

                    CFText {font.family:'SF Pro Text';
                        text: I18n.tr("Autre réseau")
                        font.pixelSize: 15
                        font.weight: Font.Bold
                        color: Theme.textPrimary
                    }

                    CFText {font.family:'SF Pro Text';
                        text: I18n.tr("Saisissez le nom d'un réseau Wi-Fi non diffusé.")
                        font.pixelSize: 12
                        gray: true
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                    }

                    Column {
                        Layout.fillWidth: true
                        spacing: 4

                        CFText {font.family:'SF Pro Text';
                            text: I18n.tr("Nom du réseau")
                            font.pixelSize: 11
                            gray: true
                        }

                        TahoeField {
                            id: _ssidField
                            width: parent.width
                            height: 32
                            text: root._manualSSID
                            onTextChanged: {
                                root._manualSSID = text
                                if (text.trim().length > 0) root._manualError = false
                            }
                            placeholderText: I18n.tr("Nom du réseau")
                            onAccepted: if (root._manualSecure && text.trim() !== "") _manualPwField.forceActiveFocus(); else root.submitManualJoin()
                            color: Theme.textPrimary
                            font.pixelSize: 13
                            renderType: Text.NativeRendering
                            selectionColor: "#50ffffff"
                            selectedTextColor: "#ffffff"
                            placeholderTextColor: "#60ffffff"
                            background: Rectangle {
                                radius: 8
                                color: Qt.rgba(1, 1, 1, 0.12)
                                border.color: root._manualError ? Qt.rgba(1, 0.42, 0.42, 0.5) : Qt.rgba(1, 1, 1, 0.18)
                                border.width: 1
                            }
                        }

                        CFText {font.family:'SF Pro Text';
                            text: I18n.tr("Un nom de réseau est requis")
                            font.pixelSize: 11
                            color: Theme.isLight ? "#AE2820" : "#FF6B6B"
                            visible: root._manualError
                        }
                    }

                    ConfigSwitch {
                        text: I18n.tr("Réseau sécurisé")
                        checked: root._manualSecure
                        onToggled: function(v) { root._manualSecure = v }
                    }

                    Column {
                        Layout.fillWidth: true
                        spacing: 4
                        visible: root._manualSecure

                        CFText {font.family:'SF Pro Text';
                            text: I18n.tr("Mot de passe")
                            font.pixelSize: 11
                            gray: true
                        }

                        TahoeField {
                            id: _manualPwField
                            width: parent.width
                            height: 32
                            text: root._manualPassword
                            onTextChanged: root._manualPassword = text
                            echoMode: TextInput.Password
                            placeholderText: I18n.tr("Mot de passe")
                            color: Theme.textPrimary
                            font.pixelSize: 13
                            renderType: Text.NativeRendering
                            selectionColor: "#50ffffff"
                            selectedTextColor: "#ffffff"
                            placeholderTextColor: "#60ffffff"
                            background: Rectangle {
                                radius: 8
                                color: Qt.rgba(1, 1, 1, 0.12)
                                border.color: Qt.rgba(1, 1, 1, 0.18)
                                border.width: 1
                            }
                            onAccepted: root.submitManualJoin()
                        }
                    }

                    CFText {font.family:'SF Pro Text';
                        Layout.fillWidth: true
                        visible: text !== ""
                        wrapMode: Text.WordWrap
                        text: root._manualWaiting ? I18n.tr("Connexion…") : root._manualFailure
                        font.pixelSize: 12
                        gray: root._manualWaiting
                        color: root._manualWaiting ? Theme.textSecondary : Theme.isLight ? "#AE2820" : "#FF6B6B"
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.topMargin: 4
                        spacing: 8

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            Layout.preferredWidth: 70
                            Layout.preferredHeight: 28
                            radius: 7
                            color: _manualCancelMouse.containsMouse ? "#22ffffff" : (Theme.isLight ? '#10000000':'#18ffffff')
                            border.color: "#14ffffff"
                            border.width: 1
                            Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(100) } }

                            CFText {font.family:'SF Pro Text';
                                anchors.centerIn: parent
                                text: I18n.tr("Annuler")
                                font.pixelSize: 12
                                color: Theme.textPrimary
                            }

                            MouseArea {
                                id: _manualCancelMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.closeManualJoin()
                            }
                        }

                        Rectangle {
                            Layout.preferredWidth: 70
                            Layout.preferredHeight: 28
                            radius: 7
                            opacity: NetworkManager.busy ? 0.5 : 1
                            color: _manualJoinMouse.containsMouse ? Qt.lighter(Theme.accent, 1.15) : Theme.accent
                            Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(100) } }

                            CFText {font.family:'SF Pro Text';
                                anchors.centerIn: parent
                                text: I18n.tr("Joindre")
                                font.pixelSize: 12
                                color: Theme.textPrimary
                            }

                            MouseArea {
                                id: _manualJoinMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.submitManualJoin()
                            }
                        }
                    }
                }
            }
        }
    }
}
