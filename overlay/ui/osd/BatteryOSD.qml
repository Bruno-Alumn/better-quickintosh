import qs.startup as Startup
import qs.services as RenderPolicy
import qs.rosa.services as Rosa
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.UPower
import qs.components
import qs.services

Scope {
    id: root

    property bool   _visible:     false
    property bool   _ready:       false
    property bool   _initialized: false
    property bool   _lastOnAC:    false
    property string _deviceName:  I18n.tr("Battery")
    property real   _percentage:  0.0
    property bool   _isCharging:  false

    readonly property bool isShowing: _visible

    property var _notifiedLevels: ({})

    Timer {
        id: _bootGuard
        interval: 15000
        repeat:   false
        running:  true
        onTriggered: {
            root._seedInitialState()
            root._ready = true
        }
    }

    IpcHandler {
        target: "batteryOSD"
        function testShow(): void {
            _testProc.running = true
        }
    }

    Process {
        id: _testProc
        command: ["sh", "-c", "upower -i $(upower -e | grep BAT | head -1) | grep percentage | awk '{print $2}' | tr -d '%'"]
        stdout: StdioCollector {
            onStreamFinished: {
                var dev = root._laptopBattery
                root._deviceName  = dev ? (dev.model || I18n.tr("Batterie")) : I18n.tr("Batterie")
                root._percentage  = parseFloat(text.trim()) || (dev ? dev.percentage * 100 : 50)
                root._trigger()
            }
        }
    }

    function _isOnAC(dev) {
        if (!dev) return false
        return !UPower.onBattery
            || dev.state === UPowerDeviceState.Charging
            || dev.state === UPowerDeviceState.FullyCharged
            || dev.state === UPowerDeviceState.PendingCharge
    }

    function _seedInitialState() {
        var dev = root._laptopBattery
        if (!dev) return
        root._lastOnAC = root._isOnAC(dev)
        root._initialized = true
        // Pre-mark current low-battery threshold if booted already low so startup stays quiet.
        var pct100 = dev.percentage * 100
        var thresholds = [20, 15, 10, 5]
        for (var i = 0; i < thresholds.length; i++) {
            if (pct100 <= thresholds[i] + 0.5) {
                root._notifiedLevels["laptop"] = thresholds[i]
            }
        }
    }

    function _shouldNotify(key, pct, notifiedMap, isCharging) {
        // Match macOS: never pop a battery banner when charging / at 80% / at 100%.
        // Only warn when discharging through real low-battery thresholds.
        // The lowest threshold reached counts, not an exact match: the charge can
        // jump past one or more of them while the laptop sleeps.
        var pct100     = pct * 100
        var thresholds = [20, 15, 10, 5]
        var crossed    = -1
        for (var i = 0; i < thresholds.length; i++) {
            if (pct100 <= thresholds[i] + 0.5) crossed = thresholds[i]
        }
        if (crossed < 0) {
            // Re-arm a little above 20% so a reading that wavers there warns once.
            if (pct100 > 23) delete notifiedMap[key]
            return false
        }
        if (isCharging) {
            notifiedMap[key] = crossed
            return false
        }
        if (notifiedMap[key] !== undefined && notifiedMap[key] <= crossed) return false
        notifiedMap[key] = crossed
        return true
    }

    function _trigger() {
        if (ShellConfig.options.topbar.islandProvider === "rosa" && ShellConfig.options.topbar.notchVisible && Rosa.IslandConfig.s("enabled") && Rosa.IslandConfig.on("power")) return

        _unloadTimer.stop()
        _panelLoader.active = true
        _visible = true
        _hideTimer.restart()
    }

    function dismiss() {
        _hideTimer.stop()
        _visible = false
        _unloadTimer.restart()
    }

    Timer {
        id: _hideTimer
        interval: 3500
        repeat:   false
        onTriggered: root.dismiss()
    }

    property var _laptopBattery: null

    function _findLaptopBattery() {
        var devs = UPower.devices.values
        for (var i = 0; i < devs.length; i++) {
            if (devs[i].isLaptopBattery) {
                root._laptopBattery = devs[i]
                return
            }
        }
    }

    function _checkBattery() {
        var dev = root._laptopBattery
        if (!dev || !root._ready || !root._initialized) return
        var pct        = dev.percentage
        var isCharging = root._isOnAC(dev)
        if (!root._shouldNotify("laptop", pct, root._notifiedLevels, isCharging)) return
        root._deviceName  = I18n.tr("Battery")
        root._percentage  = pct * 100
        root._isCharging  = isCharging
        root._trigger()
    }

    Connections {
        target: root
        function on_LaptopBatteryChanged() {
            if (!root._laptopBattery) return
            _battConn.target = root._laptopBattery
            root._seedInitialState()
        }
    }

    Connections {
        id: _battConn
        target: null
        function onPercentageChanged() {
            root._checkBattery()
        }
        function onStateChanged() {
            var dev = root._laptopBattery
            if (!dev) return
            var nowOnAC = root._isOnAC(dev)
            if (!root._initialized) {
                root._seedInitialState()
                return
            }
            var wasOnAC = root._lastOnAC
            root._lastOnAC = nowOnAC
            if (!root._ready) return
            // Only show charging OSD on a real battery -> AC plug-in transition
            // (never on boot, and never on Charging <-> PendingCharge <-> FullyCharged bounces).
            if (!wasOnAC && nowOnAC) {
                root._deviceName  = I18n.tr("Battery")
                root._percentage  = dev.percentage * 100
                root._isCharging  = true
                root._trigger()
            }
        }
    }

    Timer {
        interval: 60000
        running:  root._ready
        repeat:   true
        onTriggered: root._checkBattery()
    }

    Component.onCompleted: _findRetryTimer.start()

    Timer {
        id: _findRetryTimer
        property int tries: 0
        interval: 200
        repeat:   true
        running:  false
        onTriggered: {
            root._findLaptopBattery()
            if (root._laptopBattery !== null) _findRetryTimer.stop()
            else if (++tries === 50) interval = 30000 // no battery: stop searching 5 times a second
        }
    }

    Timer {
        id: _unloadTimer
        interval: 180
        repeat:   false
        onTriggered: _panelLoader.active = false
    }

    Loader {
        id: _panelLoader
        active: false
        sourceComponent: Component {
            PanelWindow {
                id: osdWin
    Binding on visible { when: Startup.Gate.pending; value: false }

                screen: {
                    var focused = Hyprland.focusedMonitor
                    if (focused) {
                        var s = Quickshell.screens.find(function(sc) {
                            return sc.name === focused.name
                        })
                        if (s) return s
                    }
                    return Quickshell.screens[0]
                }

                WlrLayershell.namespace:     "quickshell:batteryosd"
                WlrLayershell.layer:         WlrLayer.Top
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                color:         "transparent"
                exclusiveZone: -1
                mask:          Region { item: pill }
                BackgroundEffect.blurRegion: Region { item: pill; radius: 27 }
                ClickBox {
                    layer: "quickshell:batteryosd"
                    display: osdWin.screen?.name || ""
                    boxes: osdWin.visible && root._visible ? [Qt.rect(pill.x, pill.y, pill.width, pill.height)] : []
                }

                anchors {
                    top:   true
                    right: true
                }

                implicitWidth:  324
                implicitHeight: 108

                Item {
                    id: pill
                    width:  300
                    height: 54
                    anchors.top:         parent.top
                    anchors.right:       parent.right
                    anchors.topMargin:   40
                    anchors.rightMargin: 14

                    opacity: root._visible ? 1.0 : 0.0
                    scale:   root._visible ? 1.0 : 0.96

                    Behavior on opacity {
                        NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                    }
                    Behavior on scale {
                        NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                    }

                    transformOrigin: Item.TopRight

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape:  Qt.PointingHandCursor
                        onEntered:    _hideTimer.stop()
                        onExited:     if (root._visible) _hideTimer.restart()
                        onClicked:    root.dismiss()
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: 27
                        color: Theme.isLight
                            ? Qt.rgba(0.96, 0.96, 0.98, 0.34)
                            : Qt.rgba(0.08, 0.09, 0.11, 0.38)
                        border.width: 1
                        border.color: Theme.isLight
                            ? Qt.rgba(0.0, 0.0, 0.0, 0.14)
                            : Qt.rgba(1.0, 1.0, 1.0, 0.24)
                        antialiasing: true
                    }

                    RowLayout {
                        anchors {
                            fill:         parent
                            leftMargin:   14
                            rightMargin:  14
                        }
                        spacing: 10

                        CFVI {
                            icon: {
                                var p = Math.round(root._percentage / 10) * 10
                                p = Math.max(0, Math.min(100, p))
                                var pad = p < 10 ? "00" + p : (p < 100 ? "0" + p : "100")
                                return "battery/battery-" + pad + (root._isCharging ? "-charging" : "") + ".svg"
                            }
                            size:             20
                            color:            Theme.isLight ? Qt.rgba(0.1, 0.1, 0.12, 0.85) : "#ccffffff"
                            Layout.alignment: Qt.AlignVCenter
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing:          2

                            CFText {
                                text:                root._deviceName
                                font.pixelSize:      13
                                font.weight:         Font.DemiBold
                                color:               Theme.isLight ? Qt.rgba(0.08, 0.09, 0.11, 0.94) : "#f5ffffff"
                                elide:               Text.ElideRight
                                Layout.fillWidth:    true
                                horizontalAlignment: Text.AlignHCenter
                            }

                            CFText {
                                text:                I18n.tr("Batterie système")
                                font.pixelSize:      11
                                color:               Theme.isLight ? Qt.rgba(0.1, 0.1, 0.12, 0.62) : Qt.rgba(1, 1, 1, 0.62)
                                Layout.fillWidth:    true
                                horizontalAlignment: Text.AlignHCenter
                            }
                        }

                        Item {
                            id:               ringItem
                            width:            42
                            height:           42
                            Layout.alignment: Qt.AlignVCenter

                            readonly property color ringColor: {
                                if (root._isCharging)          return "#30D158"
                                if (root._percentage <= 10)    return "#FF453A"
                                if (root._percentage <= 20)    return "#FF9F0A"
                                return Theme.isLight ? "#1c1c1e" : "#ffffff"
                            }

                            onRingColorChanged:    ringCanvas.requestPaint()
                            Component.onCompleted: ringCanvas.requestPaint()

                            Connections {
                                target: root
                                function on_PercentageChanged() { ringCanvas.requestPaint() }
                                function on_IsChargingChanged() { ringCanvas.requestPaint() }
                            }

                            Canvas {
                                id:           ringCanvas
                                anchors.fill: parent
                                onPaint: {
                                    var ctx = getContext("2d")
                                    ctx.clearRect(0, 0, width, height)
                                    var cx  = width / 2
                                    var cy  = height / 2
                                    var r   = width / 2 - 3.5
                                    var lw  = 4
                                    var pct = Math.max(0, Math.min(1, root._percentage / 100.0))

                                    ctx.beginPath()
                                    ctx.arc(cx, cy, r, 0, Math.PI * 2)
                                    ctx.strokeStyle = Theme.isLight ? Qt.rgba(0, 0, 0, 0.15) : Qt.rgba(1, 1, 1, 0.18)
                                    ctx.lineWidth   = lw
                                    ctx.stroke()

                                    if (pct > 0) {
                                        ctx.beginPath()
                                        ctx.arc(cx, cy, r, -Math.PI / 2,
                                                -Math.PI / 2 + Math.PI * 2 * pct)
                                        ctx.strokeStyle = ringItem.ringColor
                                        ctx.lineWidth   = lw
                                        ctx.lineCap     = "round"
                                        ctx.stroke()
                                    }
                                }
                            }

                            CFText {
                                anchors.centerIn: parent
                                text:             Math.round(root._percentage).toString()
                                font.pixelSize:   12
                                font.weight:      Font.Bold
                                color:            Theme.isLight ? Qt.rgba(0.08, 0.09, 0.11, 0.94) : "#f5ffffff"
                            }
                        }
                    }
                }
            }
        }
    }
}
