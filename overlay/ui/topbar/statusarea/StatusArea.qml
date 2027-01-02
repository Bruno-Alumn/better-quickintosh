import QtQuick.Window
import QtQuick
import "../../../island-shelf"
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.VectorImage
import QtQuick.Effects
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Services.UPower
import qs.components
import qs.services
import qs.ui.topbar.statusarea.systemtray
import qs.ui.topbar.statusarea.volume
import qs.ui.topbar.statusarea.battery
import qs.ui.topbar.statusarea.clock

RowLayout {
    id: root
    spacing: MenuBarMetrics.controlGap
    signal toggleCC()
    signal toggleSpotlight()
    signal toggleAI()
    signal toggleNotifCenter()
    signal toggleWifi(int xPos)
    signal toggleEthernet(int xPos)
    signal toggleBluetooth(int xPos)
    signal toggleBattery(int xPos)
    signal toggleVolume(int xPos)

    property var hostWindow: null
    property int notifUnreadCount: 0
    property real barWidth: 0
    readonly property string appleIconsDir: "file://" + Quickshell.env("HOME") + "/.local/share/quickintosh/apple-icons/"
    readonly property color rightTint: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null, "right")
    readonly property bool needsTintLayer: !(rightTint.r > 0.96 && rightTint.g > 0.96 && rightTint.b > 0.96)

    // The panels open on the focused monitor: only the bar there lights its button.
    property bool panelsHere: true
    readonly property string openPanels: ["volume", "battery", "bluetooth", "wifi", "ethernet", "cc"].filter(name => Panels[name + "Opened"])
        .concat(StatusMenuState.brightnessOpened ? ["brightness"] : []).join()
    onOpenPanelsChanged: {
        if (!openPanels) return
        const focused = Hyprland.focusedMonitor, here = root.hostWindow ? root.hostWindow.screen : null
        root.panelsHere = !focused || !here || Quickshell.screens.length < 2 || focused.name === here.name
    }

    // An item for hardware this machine does not have says nothing. Each shows until
    // its service has answered, and Bluetooth stays once an adapter was seen: a radio
    // switched off by rfkill can take its adapter away.
    readonly property bool hasBattery: !UPower.displayDevice.ready || UPower.displayDevice.isLaptopBattery
    readonly property bool hasWifi: NetworkManager.wifiAvailable || !!Wired.wifi
    readonly property var btAdapter: Bluetooth.defaultAdapter
    property bool hasBluetooth: false
    onBtAdapterChanged: if (root.btAdapter) root.hasBluetooth = true
    Component.onCompleted: if (root.btAdapter) root.hasBluetooth = true
    // Starts averaging now, not when the battery panel is first opened.
    readonly property bool _estimating: root.hasBattery && BatteryEstimate.settling

    // On a narrow or strongly scaled screen the menus on the left keep `menuReserve`.
    // What does not fit goes in this order, like macOS: tray icons, then plugins.
    property real menuReserve: 240
    readonly property real room: root.barWidth > 0 ? root.barWidth - root.menuReserve : Infinity
    readonly property bool extrasFit: otherControlsRow.implicitWidth + menuBarExtras.implicitWidth + 2 * root.spacing <= root.room
    readonly property bool trayFits: otherControlsRow.implicitWidth + menuBarExtras.implicitWidth + systemTray.implicitWidth + 2 * root.spacing <= root.room

    Item {
        id: systemTrayItem
        Layout.alignment: Qt.AlignVCenter
        implicitWidth:  systemTray.implicitWidth
        implicitHeight: systemTray.implicitHeight
        visible: ShellConfig.options.topbar.showSystemTray && systemTray.implicitWidth > 0 && root.trayFits

        SystemTray {
            id: systemTray
            anchors.fill: parent
            hostWindow: root.hostWindow
            maxWidth: Math.max(60, root.barWidth / 2 - otherControlsRowItem.implicitWidth - menuBarExtras.implicitWidth - 2 * root.spacing)
        }
    }

    MenuBarExtras {
        id: menuBarExtras
        Layout.alignment: Qt.AlignVCenter
        hostWindow: root.hostWindow
        visible: plugins.length > 0 && root.extrasFit
    }

    Item {
        id: otherControlsRowItem
        Layout.alignment: Qt.AlignVCenter
        implicitWidth:  otherControlsRow.implicitWidth
        implicitHeight: otherControlsRow.implicitHeight

        RowLayout {
        id: otherControlsRow
        anchors.fill: parent
        spacing: MenuBarMetrics.controlGap

        BTDeviceTray {
            Layout.alignment: Qt.AlignVCenter
            visible: implicitWidth > 0
        }

        ScreenSharingIndicator {
            Layout.alignment: Qt.AlignVCenter
            hostWindow: root.hostWindow
        }
        Item {
            objectName: "menubar-target-brightness"
            HoverHandler {
                onHoveredChanged: if (hovered && StatusMenuState.switching && !StatusMenuState.brightnessOpened) {
                    parent.toggle()
                }
            }
            visible: ShellConfig.options.topbar.brightnessVisible
            onVisibleChanged: if (!visible) StatusMenuState.brightnessOpened=false
            implicitWidth: 17 + 2 * MenuBarMetrics.controlPadding
            implicitHeight: MenuBarMetrics.controlHeight
            Layout.alignment: Qt.AlignVCenter
            Accessible.role: Accessible.Button
            Accessible.name: I18n.tr("Display")
            function toggle(){StatusMenuState.openBrightness(mapToItem(null,width/2,0).x)}
            Accessible.onPressAction: toggle()
            GalleryPngIcon {
                anchors.centerIn: parent; iconName: "desktop_mac"; size: 17
                foreground: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen:null,"right")
            }
            MouseArea {anchors.fill:parent;onClicked:parent.toggle()}
            BarMenuHighlight {
                active: root.panelsHere && StatusMenuState.brightnessOpened
                height: 21
                color: Theme.isLight ? "#31000000" : "#42ffffff"
            }
        }

        ShelfStatsReadout { Layout.alignment:Qt.AlignVCenter }

        Item {
            objectName:"menubar-target-volumeOpened"
            HoverHandler {
                onHoveredChanged: if (hovered && StatusMenuState.switching && !Panels.volumeOpened) {
                    root.toggleVolume(parent.mapToItem(null,parent.width/2,0).x)
                }
            }
            implicitWidth:volumeIcon.implicitWidth+2*MenuBarMetrics.controlPadding
            implicitHeight:MenuBarMetrics.controlHeight
            Layout.alignment:Qt.AlignVCenter
            visible:(ShellConfig.options.topbar.volumeVisible && (!ShellConfig.options.topbar.soundActiveOnly || AudioActivity.busy))
            MouseArea{anchors.fill:parent;onClicked:root.toggleVolume(parent.mapToItem(null,parent.width/2,0).x)}
            BarMenuHighlight{active:root.panelsHere && Panels.volumeOpened}
        Volume {
            id: volumeIcon
            z:1;anchors.centerIn:parent
            onToggleVolume: (x) => root.toggleVolume(x)
        }
        }

        Item {
            objectName:"menubar-target-batteryOpened"
            HoverHandler {
                onHoveredChanged: if (hovered && StatusMenuState.switching && !Panels.batteryOpened) {
                    root.toggleBattery(parent.mapToItem(null,parent.width/2,0).x)
                }
            }
            implicitWidth:batteryIcon.implicitWidth+2*MenuBarMetrics.controlPadding
            implicitHeight:MenuBarMetrics.controlHeight
            Layout.alignment:Qt.AlignVCenter
            visible:ShellConfig.options.topbar.batteryVisible && root.hasBattery && (ShellConfig.options.topbar.batteryTextVisible || ShellConfig.options.topbar.batteryIconVisible)
            MouseArea{anchors.fill:parent;onClicked:root.toggleBattery(parent.mapToItem(null,parent.width/2,0).x)}
            BarMenuHighlight{active:root.panelsHere && Panels.batteryOpened}
        Battery {
            id: batteryIcon
            z:1;anchors.centerIn:parent
            onToggleBattery: (x) => root.toggleBattery(x)
        }
        }

        Item {
            objectName:"menubar-target-bluetoothOpened"
            HoverHandler {
                onHoveredChanged: if (hovered && StatusMenuState.switching && !Panels.bluetoothOpened) {
                    root.toggleBluetooth(parent.mapToItem(null,parent.width/2,0).x)
                }
            }
            implicitWidth:btIcon.implicitWidth+2*MenuBarMetrics.controlPadding
            implicitHeight:MenuBarMetrics.controlHeight
            Layout.alignment:Qt.AlignVCenter
            visible:ShellConfig.options.topbar.showBluetooth && root.hasBluetooth && (!ShellConfig.options.topbar.bluetoothActiveOnly || BluetoothState.devices.some(device => device.connected))
            MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:root.toggleBluetooth(parent.mapToItem(null,parent.width/2,0).x)}
            BarMenuHighlight{active:root.panelsHere && Panels.bluetoothOpened}

            Item {
                id: btIcon
                z: 1
                anchors.centerIn: parent
                implicitWidth: 11
                implicitHeight: 15
                readonly property var adapter: Bluetooth.defaultAdapter
                readonly property bool bluetoothOn: adapter ? adapter.enabled : false
                readonly property color iconTint: root.rightTint
                opacity: bluetoothOn ? 1.0 : 0.4

                Canvas {
                    id: btCanvas
                    readonly property real dpr: Math.max(1, Screen.devicePixelRatio || 1)
                    width: Math.ceil(parent.implicitWidth * dpr)
                    height: Math.ceil(parent.implicitHeight * dpr)
                    scale: 1 / dpr
                    transformOrigin: Item.TopLeft
                    antialiasing: true
                    smooth: true

                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        ctx.scale(dpr, dpr)
                        ctx.clearRect(0, 0, parent.implicitWidth, parent.implicitHeight)

                        const c = btIcon.iconTint
                        ctx.strokeStyle = "rgba(" + Math.round(c.r * 255) + "," + Math.round(c.g * 255) + "," + Math.round(c.b * 255) + ",1.0)"
                        ctx.lineWidth = 1.3
                        ctx.lineCap = "round"
                        ctx.lineJoin = "round"

                        // Classic sleek Apple menu bar Bluetooth rune centered in 11x15
                        const cx = 5.5
                        const topY = 1.6
                        const botY = 13.4
                        const midY = 7.5
                        const rx = 9.0
                        const lx = 2.0
                        const upperY = 4.55
                        const lowerY = 10.45

                        ctx.beginPath()
                        // Upper-left to lower-right crossing + lower loop + vertical spine + upper loop + lower-left tail
                        ctx.moveTo(lx, upperY)
                        ctx.lineTo(rx, lowerY)
                        ctx.lineTo(cx, botY)
                        ctx.lineTo(cx, topY)
                        ctx.lineTo(rx, upperY)
                        ctx.lineTo(lx, lowerY)
                        ctx.stroke()
                    }

                    Component.onCompleted: requestPaint()
                }

                onIconTintChanged: btCanvas.requestPaint()
                onBluetoothOnChanged: btCanvas.requestPaint()
            }
        }

        Item {
            objectName:"menubar-target-wifiOpened"
            HoverHandler {
                onHoveredChanged: if (hovered && StatusMenuState.switching && !Panels.wifiOpened) {
                    root.toggleWifi(parent.mapToItem(null,parent.width/2,0).x)
                }
            }
            implicitWidth:wifiIcon.implicitWidth+2*MenuBarMetrics.controlPadding
            implicitHeight:MenuBarMetrics.controlHeight
            Layout.alignment:Qt.AlignVCenter
            visible:(ShellConfig.options.topbar.showWifi && root.hasWifi && (!ShellConfig.options.topbar.wifiActiveOnly || wifiIcon.online)) || NetworkManager.simulating
            MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:root.toggleWifi(parent.mapToItem(null,parent.width/2,0).x)}
            BarMenuHighlight{active:root.panelsHere && Panels.wifiOpened}

            Item {
                id: wifiIcon
                z: 1
                anchors.centerIn: parent
                implicitWidth: 17
                implicitHeight: 16

                readonly property bool warning: NetworkManager.wifiEnabled && !NetworkManager.simulating && Wired.wifiError
                readonly property bool online: !!NetworkManager.active && (NetworkManager.simulating || !Wired.wifi || Wired.wifi.connected)
                readonly property bool wifiOff: !NetworkManager.wifiEnabled && !NetworkManager.simulating

                Image {
                    anchors.centerIn: parent
                    width: 16.5
                    height: 12.2
                    source: Qt.url(root.appleIconsDir + (wifiIcon.wifiOff ? "wifi-off.png" : "wifi-on.png"))
                    sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio * 2), Math.ceil(height * Screen.devicePixelRatio * 2))
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    mipmap: true
                    opacity: wifiIcon.wifiOff ? 0.55 : ((wifiIcon.online || wifiIcon.warning) ? 1.0 : 0.4)
                    layer.enabled: root.needsTintLayer
                    layer.smooth: true
                    layer.textureSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio * 2), Math.ceil(height * Screen.devicePixelRatio * 2))
                    layer.effect: ShaderEffect {
                        property var source
                        property color tint: root.rightTint
                        fragmentShader: Quickshell.shellDir + "/components/bar-tint.frag.qsb"
                    }
                }

                ConnectionIcon {
                    visible: wifiIcon.warning
                    anchors.centerIn: parent
                    anchors.horizontalCenterOffset: 5
                    anchors.verticalCenterOffset: 4
                    icon: "link-error.png"
                    size: 8
                    color: root.rightTint
                }
            }
        }

        Item {
            id: ethernetButton
            objectName: "menubar-target-ethernetOpened"
            HoverHandler {
                onHoveredChanged: if (hovered && StatusMenuState.switching && !Panels.ethernetOpened) {
                    root.toggleEthernet(parent.mapToItem(null,parent.width/2,0).x)
                }
            }
            implicitWidth: 16 + 2 * MenuBarMetrics.controlPadding
            implicitHeight: MenuBarMetrics.controlHeight
            Layout.alignment: Qt.AlignVCenter
            visible: (ShellConfig.options.topbar.showEthernet && (!ShellConfig.options.topbar.ethernetActiveOnly || !!Wired.first?.connected)) && !!Wired.first
            Accessible.role: Accessible.Button
            Accessible.name: "Ethernet · " + Wired.status(Wired.first)
            BarMenuHighlight { active: root.panelsHere && Panels.ethernetOpened }
            ConnectionIcon {
                anchors.centerIn: parent
                icon: "ethernet.png"
                size: 14
                color: root.rightTint
                opacity: Wired.first?.connected || Wired.cableError ? 1 : 0.4
                anchors.horizontalCenterOffset: Wired.cableError ? -2 : 0
            }
            ConnectionIcon {
                visible: Wired.cableError
                anchors.centerIn: parent
                anchors.horizontalCenterOffset: 5
                anchors.verticalCenterOffset: 4
                icon: "link-error.png"
                size: 8
                color: root.rightTint
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleEthernet(parent.mapToItem(null,parent.width/2,0).x)
            }
        }

        Item {
            id: spotlightBtn
            width: 14 + 2 * MenuBarMetrics.controlPadding
            height: MenuBarMetrics.controlHeight
            Layout.alignment: Qt.AlignVCenter
            visible: ShellConfig.options.topbar.showSpotlight

            property bool hovered: false

            Image {
                anchors.centerIn: parent
                width: 13.5
                height: 13.5
                source: Qt.url(root.appleIconsDir + "search.png")
                sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio * 2), Math.ceil(height * Screen.devicePixelRatio * 2))
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
                layer.enabled: root.needsTintLayer
                layer.smooth: true
                layer.textureSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio * 2), Math.ceil(height * Screen.devicePixelRatio * 2))
                layer.effect: ShaderEffect {
                    property var source
                    property color tint: root.rightTint
                    fragmentShader: Quickshell.shellDir + "/components/bar-tint.frag.qsb"
                }
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: spotlightBtn.hovered = true
                onExited:  spotlightBtn.hovered = false
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: event => {
                    if (event.button === Qt.RightButton && ShellConfig.options.spotlight.searchOrAsk) {
                        LauncherState.pendingAction = "ask"
                        LauncherState.requested()
                    } else root.toggleSpotlight()
                }
            }
        }

        MouseArea {
            id:controlCenterButton
            objectName:"menubar-target-ccOpened"
            readonly property int extra:MediaCaptureState.locationShown ? 12 : 0
            Image {
                anchors.right:parent.right; anchors.rightMargin:MenuBarMetrics.controlPadding
                anchors.verticalCenter:parent.verticalCenter
                visible:MediaCaptureState.locationShown
                source:Quickshell.shellDir+"/assets/icons/location-active.png";sourceSize:Qt.size(64,64)
                width:9;height:9;mipmap:true
                Accessible.name:I18n.tr("Location")
                layer.enabled:true
                layer.effect:MultiEffect{colorization:1;colorizationColor:root.rightTint}
            }
            width:extra+14 + 2 * MenuBarMetrics.controlPadding
            height:MenuBarMetrics.controlHeight
            BarMenuHighlight{active:root.panelsHere && Panels.ccOpened}
            Layout.alignment: Qt.AlignVCenter
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            visible: ShellConfig.options.topbar.showControlCenter
            onClicked: root.toggleCC()

            Image {
                anchors.centerIn: parent
                anchors.horizontalCenterOffset: -controlCenterButton.extra / 2
                width: 13.5
                height: 13.5
                source: Qt.url(root.appleIconsDir + "controlcenter.png")
                sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio * 2), Math.ceil(height * Screen.devicePixelRatio * 2))
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
                layer.enabled: root.needsTintLayer
                layer.smooth: true
                layer.textureSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio * 2), Math.ceil(height * Screen.devicePixelRatio * 2))
                layer.effect: ShaderEffect {
                    property var source
                    property color tint: root.rightTint
                    fragmentShader: Quickshell.shellDir + "/components/bar-tint.frag.qsb"
                }
            }
        }

        Item {
            id: aiBtn
            width:16 + 2 * MenuBarMetrics.controlPadding
            height:MenuBarMetrics.controlHeight
            Layout.alignment: Qt.AlignVCenter
            visible: ShellConfig.options.topbar.showAI

            property bool hovered: false

            Image {
                anchors.centerIn:parent;width:16;height:16
                source: Qt.resolvedUrl(Quickshell.shellDir + "/assets/icons/settings-png/assistant-menubar.png")
                sourceSize: Qt.size(128,128); fillMode:Image.PreserveAspectFit; smooth: true; mipmap: true
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: aiBtn.hovered = true
                onExited:  aiBtn.hovered = false
                onClicked: root.toggleAI()
            }
        }

        Row {
            objectName:"menubar-weather"
            visible:ShellConfig.options.topbar.weatherVisible
            spacing:4
            Layout.alignment:Qt.AlignVCenter
            Image { source:Quickshell.shellDir+"/assets/icons/settings-png/weather.png";width:18;height:18;mipmap:true }
            Text {
                text:WeatherState.available ? Math.round(WeatherState.tempC)+"°" : "—"
                color:TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen:null,"right")
                font.pixelSize:13;anchors.verticalCenter:parent.verticalCenter
            }
            HoverHandler{id:weatherHover}
            ToolTip.visible:weatherHover.hovered
            ToolTip.text: WeatherState.available ? WeatherState.city+" · "+WeatherState.description:I18n.tr("Weather")
        }
        Item {
            id: _clockWrap
            Layout.leftMargin: aiBtn.visible && !ShellConfig.options.topbar.weatherVisible ? 4 : 0
            Layout.alignment: Qt.AlignVCenter
            visible: ShellConfig.options.topbar.clockVisible
            implicitWidth: _clock.implicitWidth
            implicitHeight: 24

            Clock {
                id: _clock
                anchors.verticalCenter:parent.verticalCenter
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape:  Qt.PointingHandCursor
                onClicked:    root.toggleNotifCenter()
                onEntered: _clock.opacity=0.7
                onExited: _clock.opacity=1
            }
        }
        }
    }
}
