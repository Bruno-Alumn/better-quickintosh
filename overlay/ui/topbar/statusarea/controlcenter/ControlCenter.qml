import qs.services as RenderPolicy
import QtQuick
import QtQuick.Layouts
import QtQuick.VectorImage
import QtQuick.Effects
import Quickshell
import QtQuick.Controls
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire
import Quickshell.Hyprland
import qs.ui.topbar.statusarea.controlcenter.panels
import qs.ui.topbar.statusarea.notifcenter
import qs.services
import qs.components
import qs.components.glass
import qs.ui.widgets

Scope {
    id: root

    property bool opened: false
    signal closing()
    property bool wifiOpened: false
    property bool btOpened:   false
    property bool timerOpened: false
    property bool alarmOpened: false
    property bool stopwatchOpened: false
    property real themePanelHeight: 180
    property bool themeOpened: false
    property bool themeClosing: false
    property bool subOpened:  wifiOpened || btOpened || timerOpened || alarmOpened || stopwatchOpened || themeOpened
    property bool playerExpanded: false

    property bool wifiGrowReady:   false
    property bool wifiContentReady: false
    property bool btGrowReady:     false
    property bool btContentReady: false
    property bool playerGrowReady: false
    property bool playerContentReady: false
    property bool timerGrowReady:  false
    property bool timerContentReady: false
    property bool alarmGrowReady:  false
    property bool alarmContentReady: false
    property bool stopwatchGrowReady: false
    property bool stopwatchContentReady: false
    property bool wifiClosing:   false
    property bool btClosing:     false
    property bool playerClosing: false
    property bool timerClosing:  false
    property bool alarmClosing:  false
    property bool stopwatchClosing: false

    Timer { id: _wifiContentTimer; interval: Math.min(60, ShellMotion.spatial(0.45)); onTriggered: root.wifiContentReady = true }
    Timer { id: _wifiCloseTimer; interval: ShellMotion.spatial();  onTriggered: root.wifiClosing = false }
    Timer { id: _themeCloseTimer;   interval: ShellMotion.spatial();  onTriggered: root.themeClosing = false }
    Timer { id: _btContentTimer; interval: Math.min(60, ShellMotion.spatial(0.45)); onTriggered: root.btContentReady = true }
    Timer { id: _btCloseTimer;   interval: ShellMotion.spatial();  onTriggered: root.btClosing = false }
    Timer { id: _playerContentTimer; interval: Math.min(60, ShellMotion.spatial(0.45)); onTriggered: root.playerContentReady = true }
    Timer { id: _playerCloseTimer; interval: ShellMotion.spatial();  onTriggered: root.playerClosing = false }
    Timer { id: _timerContentTimer; interval: Math.min(60, ShellMotion.spatial(0.45)); onTriggered: root.timerContentReady = true }
    Timer { id: _timerCloseTimer;  interval: ShellMotion.spatial();  onTriggered: root.timerClosing = false }
    Timer { id: _alarmContentTimer; interval: Math.min(60, ShellMotion.spatial(0.45)); onTriggered: root.alarmContentReady = true }
    Timer { id: _alarmCloseTimer;  interval: ShellMotion.spatial();  onTriggered: root.alarmClosing = false }
    Timer { id: _stopwatchContentTimer; interval: Math.min(60, ShellMotion.spatial(0.45)); onTriggered: root.stopwatchContentReady = true }
    Timer { id: _stopwatchCloseTimer; interval: ShellMotion.spatial();  onTriggered: root.stopwatchClosing = false }

    onWifiOpenedChanged: {
        if (wifiOpened) {
            _wifiCloseTimer.stop()
            wifiClosing = false
            wifiGrowReady = true
            _wifiContentTimer.restart()
        } else {
            _wifiContentTimer.stop()
            wifiContentReady = false
            wifiGrowReady = false
            wifiClosing = true
            _wifiCloseTimer.restart()
        }
    }
    onThemeOpenedChanged: {
        if (themeOpened) {
            _themeCloseTimer.stop()
            themeClosing = false
        } else {
            themeClosing = true
            _themeCloseTimer.restart()
        }
    }
    onBtOpenedChanged: {
        if (btOpened) {
            _btCloseTimer.stop()
            btClosing = false
            btGrowReady = true
            _btContentTimer.restart()
        } else {
            _btContentTimer.stop()
            btContentReady = false
            btGrowReady = false
            btClosing = true
            _btCloseTimer.restart()
        }
    }
    onPlayerExpandedChanged: {
        if (playerExpanded) {
            _playerCloseTimer.stop()
            playerClosing = false
            playerGrowReady = true
            _playerContentTimer.restart()
        } else {
            _playerContentTimer.stop()
            playerContentReady = false
            playerGrowReady = false
            playerClosing = true
            _playerCloseTimer.restart()
        }
    }
    onTimerOpenedChanged: {
        if (timerOpened) {
            _timerCloseTimer.stop()
            timerClosing = false
            timerGrowReady = true
            _timerContentTimer.restart()
        } else {
            _timerContentTimer.stop()
            timerContentReady = false
            timerGrowReady = false
            timerClosing = true
            _timerCloseTimer.restart()
        }
    }
    onAlarmOpenedChanged: {
        if (alarmOpened) {
            _alarmCloseTimer.stop()
            alarmClosing = false
            alarmGrowReady = true
            _alarmContentTimer.restart()
        } else {
            _alarmContentTimer.stop()
            alarmContentReady = false
            alarmGrowReady = false
            alarmClosing = true
            _alarmCloseTimer.restart()
        }
    }
    onStopwatchOpenedChanged: {
        if (stopwatchOpened) {
            _stopwatchCloseTimer.stop()
            stopwatchClosing = false
            stopwatchGrowReady = true
            _stopwatchContentTimer.restart()
        } else {
            _stopwatchContentTimer.stop()
            stopwatchContentReady = false
            stopwatchGrowReady = false
            stopwatchClosing = true
            _stopwatchCloseTimer.restart()
        }
    }

    readonly property int box:        ControlCatalog.box
    readonly property int boxMargin:  ControlCatalog.boxMargin
    readonly property int gridW:      ControlCatalog.gridW
    readonly property int gridH:      8
    readonly property int animationDur:root.opened ? ShellMotion.enter(.56):ShellMotion.exit(.55)

    readonly property int gridImplicitWidth:  ((box*gridW)+(boxMargin*gridW)+boxMargin)
    readonly property int gridImplicitHeight: ((box*gridH)+(boxMargin*gridH)+boxMargin)

    readonly property var _packedLayout: ControlCatalog.packedLayout

    property var _slotMemo: ({})

    function packedX(id) {
        var p = root._packedLayout[id]
        if (p) {
            root._slotMemo[id + "x"] = p.xPos
            return p.xPos
        }
        return root._slotMemo[id + "x"] !== undefined ? root._slotMemo[id + "x"] : 0
    }
    function packedY(id) {
        var p = root._packedLayout[id]
        if (p) {
            root._slotMemo[id + "y"] = p.yPos
            return p.yPos
        }
        return root._slotMemo[id + "y"] !== undefined ? root._slotMemo[id + "y"] : 0
    }

    readonly property int _lastVisibleRow: ControlCatalog.shownRows - 1

    readonly property int _visibleGridHeight: (themeOpened || themeClosing) ? Math.ceil(root.themePanelHeight) : (box*(_lastVisibleRow+1)) + (boxMargin*(_lastVisibleRow+1)) + boxMargin

    readonly property color glassColor: "transparent"
    readonly property color textColor:  Theme.isLight ? Qt.rgba(0.08, 0.09, 0.11, 0.92) : "#ffffff"
    readonly property color ccPrimaryInk:   Theme.isLight ? Qt.rgba(0.08, 0.09, 0.11, 0.92) : "#FFFFFF"
    readonly property color ccSecondaryInk: Theme.isLight ? Qt.rgba(0.10, 0.11, 0.14, 0.65) : Qt.rgba(1, 1, 1, 0.70)
    readonly property color ccSubtleFill:   Theme.isLight ? Qt.rgba(0, 0, 0, 0.08) : Qt.rgba(1, 1, 1, 0.18)
    readonly property color ccPillFill:     Theme.isLight ? Qt.rgba(0, 0, 0, 0.08) : "#18ffffff"
    readonly property color ccPillHover:    Theme.isLight ? Qt.rgba(0, 0, 0, 0.14) : "#28ffffff"
    readonly property color glassRimColor: "transparent"
    readonly property real  glassRimStrength: 1.0

    ControlActions {
        id: ccActions
        overlayActive: root._ccLoaderActive
        onCloseRequested: root.closing()
    }

    property string _currentWs: ""
    Process {
        id: _wsGet
        command: ["hyprctl", "activeworkspace", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    var ws = JSON.parse(text.trim())
                    if (root._currentWs === "") {
                        root._currentWs = ws.name
                    } else if (ws.name !== root._currentWs) {
                        root._currentWs = ws.name
                        root.wifiOpened = false
                        root.btOpened   = false
                        root.themeOpened = false
                        root.playerExpanded = false
                        root.closing()
                    }
                } catch(e) {}
            }
        }
    }

    Timer {
        interval: 300
        running: root.opened
        repeat: true
        triggeredOnStart: true
        onTriggered: _wsGet.running = true
    }

    property bool   wifiOn:   false
    property string wifiSSID: ""
    property var    activeNet: null
    property var    knownNets: []
    property var    otherNets: []

    Process {
        id: _nmRadioGet
        command: ["nmcli", "radio", "wifi"]
        stdout: StdioCollector {
            onStreamFinished: root.wifiOn = text.trim() === "enabled"
        }
    }

    Process {
        id: _nmAll
        command: ["sh", "-c", "nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY,NAME device wifi list 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                var active = null
                var known = []
                var other = []
                var seen = []
                var lines = text.trim().split("\n")
                for (var i = 0; i < lines.length; i++) {
                    var p = lines[i].split(":")
                    var inuse = p[0] || ""
                    var ssid = p[1] || ""
                    var secured = p[3] ? p[3].trim() !== "--" : false
                    var name = p[4] || ""
                    if (!ssid || seen.indexOf(ssid) !== -1) continue
                        seen.push(ssid)
                        var net = { ssid: ssid, secured: secured, profile: name }
                        if (inuse === "*") active = net
                            else if (name !== "" && name !== "--") known.push(net)
                                else other.push(net)
                }
                root.activeNet = active
                root.knownNets = known
                root.otherNets = other
                if (active) root.wifiSSID = active.ssid
                    else root.wifiSSID = ""
            }
        }
    }

    Process { id: _nmOn;  command: ["nmcli", "radio", "wifi", "on"]  }
    Process { id: _nmOff; command: ["nmcli", "radio", "wifi", "off"] }

    Timer {
        interval: 5000
        running: root.opened
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            _nmRadioGet.running = true
            _nmAll.running = true
        }
    }

    readonly property string musicTitle: MprisState.trackTitle || "Not Playing"
    readonly property string musicArtist: MprisState.trackArtist
    readonly property bool musicPlaying: MprisState.isPlaying
    readonly property string musicArt: !MprisState.hasPlayer ? '' : MprisState.applicationArtUrl || IconResolver.forApp(MprisState.playerApplication) || IconResolver.byName(MprisState.activePlayer.desktopEntry || MprisState.activePlayer.identity.toLowerCase())
    property real   musicPosition: 0
    property real   musicLength:   0

    function formatTime(s) {
        var t = Math.max(0, Math.floor(s))
        var m = Math.floor(t/60)
        var sec = t%60
        return m + ":" + (sec < 10 ? "0" : "") + sec
    }









    Process {
        id: _pPosition
        command: ["sh", "-c", "playerctl position 2>/dev/null || echo 0"]
        stdout: StdioCollector { onStreamFinished: root.musicPosition = parseFloat(text.trim()) || 0 }
    }
    Process {
        id: _pLength
        command: ["sh", "-c", "playerctl metadata mpris:length 2>/dev/null || echo 0"]
        stdout: StdioCollector { onStreamFinished: root.musicLength = (parseFloat(text.trim()) || 0) / 1000000 }
    }
    Process { id: _pSeek; command: [] }



    Timer {
        interval: 1000
        running: root.playerExpanded
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            _pPosition.running = true
            _pLength.running   = true
        }
    }

    PwObjectTracker { objects: [Pipewire.defaultAudioSink] }

    property real brtValue:BrightnessController.value
    Timer{id:_brtT;interval:120;onTriggered:BrightnessController.set(root.brtValue)}
    readonly property bool focusOn: NotifService.dndEnabled

    function openCalculator() {
        root.closing()
        Quickshell.execDetached(['quickintosh-calculator'])
    }


    property bool _ccAnimating:false
    function finishControlCenterClose(){if(!root.opened){ControlCatalog.galleryOpen=false;root._ccLoaderActive=false}}
    property bool _ccLoaderActive: false
    property bool _ccWarmed: false
    Timer { interval: 1400; running: true; onTriggered: root._ccWarmed = true }
    onOpenedChanged: {
        if (opened) {
            BrightnessController.refresh()
            _ccCloseTimer.stop()
            ccActions.pendingCapture = ''
            _ccLoaderActive = true
        } else {
            _ccCloseTimer.restart()
        }
    }
    Timer {
        id: _ccCloseTimer
        interval: root.animationDur
        onTriggered: if(!root.opened && !root._ccAnimating)root.finishControlCenterClose()
    }

    Loader {
        id:controlPanelLoader
        active: root._ccLoaderActive || root._ccWarmed
        asynchronous: !root.opened
        sourceComponent: Component {
            PanelWindow {
                id: ccWindow
                visible: root._ccLoaderActive

                screen: {
                    var focused = Hyprland.focusedMonitor
                    if (focused) {
                        var s = Quickshell.screens.find(function(sc) { return sc.name === focused.name })
                        if (s) return s
                    }
                    return Quickshell.screens[0]
                }

                WlrLayershell.namespace:     "quickshell:cc"
                WlrLayershell.keyboardFocus: root.opened && (root.subOpened || root.playerExpanded) ? WlrKeyboardFocus.Exclusive : root.opened ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
                WlrLayershell.layer:         WlrLayer.Overlay
                color:         "transparent"
                exclusiveZone: -1

                anchors {
                    top:    true
                    right:  true
                    bottom: true
                    left:   true
                }

                mask: !root.opened ? emptyMask : ControlCatalog.galleryOpen ? editMask : menubarPassMask
                Region{id:menubarPassMask;x:0;y:32;width:ccWindow.width;height:Math.max(0,ccWindow.height-32)}
                Region { id: emptyMask }

                Region{id:closedInputMask;width:0;height:0}
                Region {
                    id: editMask
                    item: ccContent
                    Region { item: editPill }
                }

                GlassBackdrop { id: ccBackdrop; element: "cc";gateEnabled:false;preload:true;preloadReady:controlPanelLoader.status===Loader.Ready;hostWindow:ccWindow;warmItem:ccContent;preparationRegion:Qt.rect(Math.max(0,screenSize.width-ccContent.width-10),0,ccContent.width+10,ccContent.height+100);presentationActive:root._ccLoaderActive }

                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        if (root.wifiOpened || root.btOpened || root.themeOpened || root.playerExpanded) {
                            root.wifiOpened = false
                            root.btOpened   = false
                            root.themeOpened = false
                            root.playerExpanded = false
                        } else if (!ControlCatalog.galleryOpen) {
                            root.closing()
                        }
                    }
                }

                Rectangle {
                    objectName: "control-phone-error"
                    anchors.top: ccContent.bottom
                    anchors.right: ccContent.right
                    anchors.topMargin: 52
                    width: ccContent.width
                    height: phoneErrorText.implicitHeight + 24
                    visible: ccActions.phoneError !== '' && root.opened
                    Accessible.role: Accessible.Button
                    Accessible.name: phoneErrorText.text
                    Accessible.description: I18n.tr('Dismiss')
                    Accessible.onPressAction: ccActions.dismissPhoneError()
                    radius: 12
                    color: Theme.isLight ? '#f5f5f7' : '#1d1d1f'
                    Text {
                        id: phoneErrorText
                        anchors.fill: parent
                        anchors.margins: 12
                        text: I18n.tr(ccActions.phoneError)
                        color: Theme.textPrimary
                        wrapMode: Text.WordWrap
                        font.pixelSize: 13
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: ccActions.dismissPhoneError() }
                }
                WidgetContextMenu {
                    id: ccMenu

                    property string target: ""

                    onChosen: function(action) {
                        if (action === "remove") ControlCatalog.remove(ccMenu.target)
                    }
                }

                Item {
                    id: ccContent
                    property var currentBack: null
                    Keys.onShortcutOverride: event => {
                        if (currentBack?.visible && event.key === Qt.Key_Escape) event.accepted = true
                    }
                    Keys.onEscapePressed: event => {
                        if (currentBack?.visible) {
                            event.accepted = true
                            if (!event.isAutoRepeat) currentBack.goBack()
                        }
                    }
                    component PanelBack: MouseArea {
                        id: back
                        required property string stateKey
                        property var panel: null
                        anchors.fill: parent
                        z: -1
                        visible: root.opened && root[stateKey] && !ControlCatalog.galleryOpen
                        acceptedButtons: Qt.RightButton

                        function goBack() {
                            if (panel && (panel._ctxNet || panel._ctxDevice)) {
                                panel.closeContextMenu()
                                return
                            }
                            if (panel && panel._passwordForSSID) {
                                const field = ccContent.Window.window.activeFocusItem
                                if (field instanceof TextInput && field.echoMode === TextInput.Password)
                                    field.clear()
                                panel._passwordForSSID = ""
                                return
                            }
                            root[stateKey] = false
                        }

                        // Left-only controls pass right clicks through. Leave those hits alone.
                        function interactive(item, x, y) {
                            for (const child of item.children) {
                                if (child === back || !child.visible || !child.enabled || child.opacity === 0)
                                    continue
                                const p = item.mapToItem(child, x, y)
                                if (!child.contains(p)) continue
                                if (child instanceof Control || child instanceof TextInput ||
                                    (child instanceof MouseArea && (child.width < width || child.height < height)) ||
                                    interactive(child, p.x, p.y)) return true
                            }
                            return false
                        }
                        onClicked: mouse => {
                            if (!interactive(parent, mouse.x, mouse.y)) goBack()
                        }
                        onVisibleChanged: if (visible) Qt.callLater(focusBack)
                        function focusBack() {
                            if (!visible) return
                            ccContent.currentBack = back
                            if (!panel?.needsKeyboard) forceActiveFocus(Qt.OtherFocusReason)
                        }
                        Keys.onShortcutOverride: event => {
                            if (event.key === Qt.Key_Escape) event.accepted = true
                        }
                        Keys.onEscapePressed: event => {
                            event.accepted = true
                            if (!event.isAutoRepeat) goBack()
                        }
                        Connections {
                            target: back.panel
                            function onNeedsKeyboardChanged() {
                                Qt.callLater(back.focusBack)
                            }
                        }
                    }

                    readonly property bool themed: true
                    width:  root.gridImplicitWidth
                    height: root._visibleGridHeight
                    Behavior on height {
                        NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                    }
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.topMargin: controlPrivacyBadge.visible ? MenuBarMetrics.tooltipTop+26+MenuBarMetrics.panelGap:MenuBarMetrics.panelTop
                    Behavior on anchors.topMargin{NumberAnimation{duration:root.animationDur;easing.type:Easing.OutCubic}}
                    anchors.rightMargin: 10
                    transformOrigin: Item.TopRight
                    scale: 0.975 + 0.025 * showProgress
                    transform:Translate{y:-8*(1-ccContent.showProgress)}
                    opacity: showProgress

                    ControlPrivacy{
                        id:controlPrivacyBadge
                        visible:MediaCaptureState.controlCenterActive && !(root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing || root.timerOpened || root.timerClosing || root.alarmOpened || root.alarmClosing || root.stopwatchOpened || root.stopwatchClosing);backdrop:ccBackdrop
                        anchors.horizontalCenter:parent.horizontalCenter;y:-(26+MenuBarMetrics.panelGap);width:Math.min(parent.width-16,implicitWidth);height:26
                    }
                    property real showProgress: 0
                    Behavior on showProgress {
                        NumberAnimation {
                            onRunningChanged:{root._ccAnimating=running;if(!running && !root.opened && ccContent.showProgress<=0.001)root.finishControlCenterClose()}
                            duration: root.animationDur
                            easing.type: Easing.OutCubic
                        }
                    }
                    Component.onCompleted: showProgress = root.opened ? 1 : 0
                    Connections {
                        target: root
                        function onOpenedChanged() {
                            ccContent.showProgress = root.opened ? 1 : 0
                        }
                    }

                    Repeater {
                        model: ControlCatalog.maxRows * ControlCatalog.gridW

                        delegate: Rectangle {
                            id: slotCell
                            required property int index
                            readonly property int cx: slotCell.index % ControlCatalog.gridW
                            readonly property int cy: Math.floor(slotCell.index / ControlCatalog.gridW)
                            readonly property bool shown: ControlCatalog.galleryOpen
                                                          && slotCell.cy < ControlCatalog.shownRows
                                                          && !ControlCatalog.occupied[ControlCatalog.key(slotCell.cx, slotCell.cy)]
                            x: ccContent.gridX(slotCell.cx)
                            y: ccContent.gridY(slotCell.cy)
                            width: root.box
                            height: root.box
                            radius: root.box / 2
                            color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.08) : "#26ffffff"
                            border.width: 1
                            border.color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.14) : "#18ffffff"
                            opacity: slotCell.shown ? 1 : 0
                            visible: opacity > 0
                            Behavior on opacity {
                                NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                            }
                        }
                    }

                    Rectangle {
                        id: dropPreview
                        readonly property var target: ControlCatalog.preview
                        property var shape: null
                        property int cellX: 0
                        property int cellY: 0
                        onTargetChanged: {
                            if (!dropPreview.target) return
                            dropPreview.shape = ControlCatalog.infoOf(dropPreview.target.type)
                            dropPreview.cellX = dropPreview.target.x
                            dropPreview.cellY = dropPreview.target.y
                        }
                        x: ccContent.gridX(dropPreview.cellX)
                        y: ccContent.gridY(dropPreview.cellY)
                        width: dropPreview.shape ? dropPreview.shape.w * root.box + (dropPreview.shape.w - 1) * root.boxMargin : root.box
                        height: dropPreview.shape ? dropPreview.shape.h * root.box + (dropPreview.shape.h - 1) * root.boxMargin : root.box
                        radius: 27
                        color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.14) : "#40ffffff"
                        border.width: 2
                        border.color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.28) : "#80ffffff"
                        opacity: dropPreview.target ? 1 : 0
                        visible: opacity > 0
                        Behavior on x {
                            enabled: dropPreview.opacity > 0.5
                            NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                        }
                        Behavior on y {
                            enabled: dropPreview.opacity > 0.5
                            NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                        }
                        Behavior on opacity {
                            NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                        }
                    }

                    DropArea {
                        anchors.fill: parent
                        keys: ["text/plain"]
                        function controlId(drag) {
                            return drag.hasText && drag.text.indexOf("cc:") === 0 ? drag.text.substring(3) : ""
                        }
                        function track(drag) {
                            var info = ControlCatalog.infoOf(controlId(drag))
                            if (!info) return
                            var left = drag.x - (info.w * root.box + (info.w - 1) * root.boxMargin) / 2
                            var top = drag.y - (info.h * root.box + (info.h - 1) * root.boxMargin) / 2
                            ControlCatalog.setPreview("", info.id, (left - root.boxMargin) / ControlCatalog.cell, (top - root.boxMargin) / ControlCatalog.cell)
                        }
                        onEntered: function(drag) {
                            drag.accepted = ControlCatalog.galleryOpen && controlId(drag) !== ""
                            if (drag.accepted) track(drag)
                        }
                        onPositionChanged: function(drag) { track(drag) }
                        onExited: ControlCatalog.clearPreview()
                        onDropped: function(drop) {
                            drop.accept(Qt.CopyAction)
                            ControlCatalog.commitPreview()
                        }
                    }

                    EditPillGlass {
                        id: editPill
                        y: ccContent.height + 8
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: _editControlsLabel.implicitWidth + 22
                        height: 24
                        radius: 12
                        backdrop: ccBackdrop
                        opacity: ControlCatalog.galleryOpen || !(!(root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing || root.timerOpened || root.timerClosing || root.alarmOpened || root.alarmClosing || root.stopwatchOpened || root.stopwatchClosing)) ? 0 : 1
                        enabled: !ControlCatalog.galleryOpen && !(root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing || root.timerOpened || root.timerClosing || root.alarmOpened || root.alarmClosing || root.stopwatchOpened || root.stopwatchClosing)
                        Behavior on opacity {
                            NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                        }

                        Text {
                            id: _editControlsLabel
                            anchors.centerIn: parent
                            text: I18n.tr("Edit Controls…")
                            color: root.ccPrimaryInk
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            font.family: "SF Pro Text"
                            renderType: Text.NativeRendering
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ControlCatalog.galleryOpen = true
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        enabled: !(root.wifiOpened || root.btOpened || root.playerExpanded)
                        propagateComposedEvents: false
                        onClicked: function(e) {
                            e.accepted = true
                        }
                    }

                    function gridX(x) {
                        return x*(root.box+root.boxMargin)+root.boxMargin
                    }
                    function gridY(y) {
                        return y*(root.box+root.boxMargin)+root.boxMargin
                    }

                    component BoxButton: BoxGlass {
                        id: boxbutton
                        radius: 27
                        backdrop: ccBackdrop
                        property bool enabled: false
                        property bool hideCause: false || root.themeOpened || root.themeClosing
                        property bool scaleCause: false
                        property bool forceTransparentRim: false
                        property bool isPressed: false
                        property bool growing: false
                        property bool hoverFx: true
                        property string widgetId: ""
                        readonly property bool hiddenByUser: boxbutton.widgetId !== "" && ControlCatalog.isLeaving(boxbutton.widgetId)
                        readonly property var info: ControlCatalog.infoOf(ControlCatalog.typeOfUid(boxbutton.widgetId))
                        property bool appeared: false
                        Component.onCompleted: boxbutton.appeared = true

                        opacity: (boxbutton.hideCause || boxbutton.hiddenByUser || !boxbutton.appeared) ? 0 : 1
                        visible: opacity > 0
                        scale: boxbutton.dragging ? 1.06 : (boxbutton.scaleCause ? 1.25 : (boxbutton.isPressed ? 0.97 : 1.0))
        z: boxbutton.dragging ? 100 : 0
        property bool dragging: false
        property real dragDX: 0
        property real dragDY: 0

                        transformOrigin: Item.Top

                        property int xPos: 0
                        property int yPos: 0
                        property bool overwriteX: false
                        property bool overwriteY: false
                        property int overwriteXPos: 0
                        property bool overwriteXFromRight: false
                        property int overwriteRightPos: 0
                        property int overwriteYPos: 0

                        anchors {
                            top: parent.top
                            left: parent.left
                            leftMargin: (boxbutton.overwriteXFromRight
                                            ? (boxbutton.overwriteRightPos - boxbutton.width)
                                            : (boxbutton.overwriteX ? boxbutton.overwriteXPos : ccContent.gridX(boxbutton.xPos))) + boxbutton.dragDX
                            topMargin: (boxbutton.overwriteY ? boxbutton.overwriteYPos : ccContent.gridY(boxbutton.yPos)) + boxbutton.dragDY
                        }

                        Behavior on anchors.leftMargin {
                            enabled: !boxbutton.overwriteXFromRight && !boxbutton.dragging
                            NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                        }
                        Behavior on anchors.topMargin {
                            enabled: !boxbutton.dragging
                            NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                        }
                        Behavior on opacity {
                            NumberAnimation { duration: ShellMotion.fade(0.8); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                        }
                        Behavior on scale {
                            NumberAnimation {
                                duration: (boxbutton.dragging || boxbutton.scaleCause) ? ShellMotion.spatial() : 200
                                easing.type: (boxbutton.dragging || boxbutton.scaleCause) ? Easing.BezierSpline : Easing.OutBack
                                easing.overshoot: 2.4
                                easing.bezierCurve: ShellMotion.spatialCurve
                            }
                        }
                        Behavior on width {
                            NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                        }
                        Behavior on height {
                            NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                        }
                        Behavior on radius {
                            NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                        }

                        readonly property bool editing: ControlCatalog.galleryOpen && boxbutton.widgetId !== ""

                        HoverHandler { id: tileHoverHandler }
                        Rectangle {
                            anchors.fill: parent
                            radius: boxbutton.radius
                            color: (boxbutton.hoverFx && !boxbutton.editing && tileHoverHandler.hovered)
                                ? (Theme.isLight ? Qt.rgba(0, 0, 0, 0.06) : Qt.rgba(1, 1, 1, 0.07))
                                : Qt.rgba(0, 0, 0, 0)
                            Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(320); easing.type: Easing.OutCubic } }
                        }

                        Rectangle {
                            id: removeBadge
                            x: -6
                            y: -6
                            z: 60
                            width: 22
                            height: 22
                            radius: 11
                            color: Theme.popup("#e0303034")
                            border.width: 1
                            border.color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.16) : "#50ffffff"
                            visible: boxbutton.editing
                            scale: removeArea.pressed ? 0.9 : 1

                            Rectangle {
                                anchors.centerIn: parent
                                width: 10
                                height: 2
                                radius: 1
                                color: Theme.ink(parent, false)
                            }

                            MouseArea {
                                id: removeArea
                                anchors.fill: parent
                                anchors.margins: -4
                                cursorShape: Qt.PointingHandCursor
                                onClicked: ControlCatalog.remove(boxbutton.widgetId)
                            }
                        }

                        MouseArea {
                            id: editOverlay
                            anchors.fill: parent
                            z: 50
                            visible: boxbutton.editing
                            enabled: boxbutton.editing
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onPressed: function(mouse) {
                                if (mouse.button !== Qt.RightButton) return
                                ccMenu.target = boxbutton.widgetId
                                var p = mapToItem(ccMenu, mouse.x, mouse.y)
                                ccMenu.openAt(p.x, p.y, [{ label: I18n.tr("Remove"), action: "remove", danger: true }])
                            }

                            DragHandler {
                                target: null
                                acceptedButtons: Qt.LeftButton
                                onActiveChanged: {
                                    if (active) {
                                        boxbutton.dragging = true
                                        return
                                    }
                                    boxbutton.dragging = false
                                    boxbutton.dragDX = 0
                                    boxbutton.dragDY = 0
                                    ControlCatalog.commitPreview()
                                }
                                onCentroidChanged: {
                                    if (!active) return
                                    boxbutton.dragDX = centroid.scenePosition.x - centroid.scenePressPosition.x
                                    boxbutton.dragDY = centroid.scenePosition.y - centroid.scenePressPosition.y
                                    var left = ccContent.gridX(boxbutton.xPos) + boxbutton.dragDX
                                    var top = ccContent.gridY(boxbutton.yPos) + boxbutton.dragDY
                                    var cx = left + boxbutton.width / 2
                                    var cy = top + boxbutton.height / 2
                                    var outside = cx < -ControlCatalog.cell / 2 || cx > ccContent.width + ControlCatalog.cell / 2
                                                  || cy < -ControlCatalog.cell / 2 || cy > ccContent.height + ControlCatalog.cell / 2
                                    if (outside) ControlCatalog.clearPreview()
                                    else ControlCatalog.setPreview(boxbutton.widgetId, boxbutton.info.id, (left - root.boxMargin) / ControlCatalog.cell, (top - root.boxMargin) / ControlCatalog.cell)
                                }
                            }
                        }

                        light: boxbutton.forceTransparentRim ? "transparent" : root.glassRimColor
                        rimStrength: boxbutton.forceTransparentRim ? 0 : root.glassRimStrength
                        color: boxbutton.forceTransparentRim ? "transparent" : root.glassColor
                    }

                    component CFFlatSlider: Item {
                        id: flatSlider
                        height: 16
                        property real value: 0
                        property real trackHeight: 4
                        property color fillColor: Theme.isLight ? "#007AFF" : "#fff"
                        property color trackColor: Theme.isLight ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(1, 1, 1, 0.25)
                        signal moved(real value)

                        property bool _active: _fsArea.pressed

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            height: flatSlider.trackHeight
                            radius: height/2
                            color: flatSlider.trackColor
                        }
                        Rectangle {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(flatSlider.trackHeight, flatSlider.value * parent.width)
                            height: flatSlider.trackHeight
                            radius: height/2
                            color: flatSlider.fillColor
                        }
                        Rectangle {
                            id: _fsThumb
                            width: 12
                            height: 12
                            radius: 6
                            color: Theme.ink(parent, false)
                            visible: flatSlider._active
                            anchors.verticalCenter: parent.verticalCenter
                            x: Math.min(Math.max(flatSlider.value * parent.width - width/2, 0), parent.width - width)
                        }
                        MouseArea {
                            id: _fsArea
                            anchors.fill: parent
                            anchors.topMargin: -8
                            anchors.bottomMargin: -8
                            onPressed: function(e) {
                                var v = Math.min(Math.max(e.x / width, 0), 1)
                                flatSlider.value = v
                                flatSlider.moved(v)
                            }
                            onPositionChanged: function(e) {
                                if (pressed) {
                                    var v = Math.min(Math.max(e.x / width, 0), 1)
                                    flatSlider.value = v
                                    flatSlider.moved(v)
                                }
                            }
                        }
                    }

                    Repeater{
                        model:ScriptModel{values:ControlCatalog.items.filter(item=>String(item.type || item.id || '').startsWith('extra_'));objectProp:'uid'}
                        delegate:BoxButton{
                            id:extra;required property var modelData
                            widgetId:modelData.uid
                            readonly property string kind:ControlCatalog.typeOfUid(widgetId)
                            xPos:root.packedX(widgetId);yPos:root.packedY(widgetId)
                            width:root.box;height:root.box;radius:27
                            enabled:ExtraControls.active(kind)
                            hideCause:root.subOpened
                            light: extra.enabled ? "transparent" : root.glassRimColor
                            rimStrength: extra.enabled ? 0 : root.glassRimStrength
                            color: extra.enabled ? (Theme.isLight ? "#007AFF" : "#0A84FF") : root.glassColor
                            CFVI{anchors.centerIn:parent;size:25;icon:ControlCatalog.infoOf(extra.kind)?.icon || '';color:extra.enabled ? '#FFFFFF' : root.ccPrimaryInk}
                            MouseArea{anchors.fill:parent;enabled:ExtraControls.available(extra.kind);onClicked:ExtraControls.run(extra.kind);onPressed:extra.isPressed=true;onReleased:extra.isPressed=false;onCanceled:extra.isPressed=false}
                        }
                    }
                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("wifiWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: wifiWidget
                                PanelBack { stateKey: "wifiOpened"; panel: _wPanel }
                                widgetId: wifiWidget.modelData.uid
                                xPos: root.packedX(wifiWidget.widgetId)
                                yPos: root.packedY(wifiWidget.widgetId)
                                width: root.wifiGrowReady ? root.gridImplicitWidth : root.box*2+root.boxMargin
                                height: root.wifiGrowReady ? _wPanel.implicitHeight : root.box
                                radius: root.wifiGrowReady ? 10 : 27
                                hoverFx: !root.wifiOpened
                                enabled: root.wifiOn
                                hideCause: root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing
                                overwriteX: root.wifiGrowReady
                                overwriteY: root.wifiGrowReady
                                overwriteXPos: 0
                                overwriteYPos: root.boxMargin

                                z: (root.wifiOpened || root.wifiClosing) ? 100 : 0
                                forceTransparentRim: root.wifiOpened

                                    CFClippingRect {
                                        anchors.fill: parent
                                        radius: 12
                                        visible: opacity > 0
                                        opacity: root.wifiContentReady ? 1 : 0
                                        Behavior on opacity {
                                            NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                                        }

                                        BoxGlass {
                                            backdrop: null
                                            anchors.fill: parent
                                            radius: 12
                                            color: root.glassColor
                                            light: root.glassRimColor
                                            rimStrength: 1.3

                                            MouseArea {
                                                anchors.fill: parent
                                                preventStealing: true
                                                propagateComposedEvents: false
                                                onPressed: function(e) { e.accepted = true }
                                                onClicked: function(e) { e.accepted = true }
                                            }

                                            CCWifiPanel {
                                                id: _wPanel
                                                width: root.gridImplicitWidth
                                                onCloseRequested: root.wifiOpened = false
                                                Connections {
                                                    target: root
                                                    function onWifiOpenedChanged() {
                                                        if (!root.wifiOpened) _wPanel.closeContextMenu()
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    Item {
                                        width: root.box*2+root.boxMargin
                                        height: root.box
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        visible: opacity > 0
                                        opacity: (!root.wifiOpened && !root.wifiClosing) ? 1 : 0
                                        Behavior on opacity {
                                            NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                                        }
                                        CFClippingRect {
                                            id: wifiCircle
                                            width: 30
                                            height: 30
                                            radius: 15
                                            anchors.left: parent.left
                                            anchors.leftMargin: 9
                                            anchors.verticalCenter: parent.verticalCenter
                                            color: root.wifiOn ? (Theme.isLight ? "#007AFF" : "#0A84FF") : root.ccSubtleFill
                                            CFVI {
                                                anchors.centerIn: parent
                                                width: 18
                                                height: 18
                                                icon: "wifi/nm-signal-100-symbolic.svg"
                                                color: root.wifiOn ? "#FFFFFF" : root.ccPrimaryInk
                                            }
                                        }
                                        Column {
                                            anchors.left: wifiCircle.right
                                            anchors.leftMargin: 7
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 0
                                            CFText {
                                                text: I18n.tr("Wi-Fi")
                                                font.family: "SF Pro Text"
                                                font.weight: Font.DemiBold
                                                font.pixelSize: 12
                                                color: root.ccPrimaryInk
                                            }
                                            CFText {
                                                text: root.wifiOn ? (root.wifiSSID || (NetworkManager.active ? NetworkManager.active.ssid : "") || I18n.tr("On")) : I18n.tr("Off")
                                                font.family: "SF Pro Text"
                                                font.weight: Font.Medium
                                                font.pixelSize: 10
                                                color: root.ccSecondaryInk
                                                width: root.box * 2 + root.boxMargin - 9 - 30 - 7 - 10
                                                elide: Text.ElideRight
                                            }
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        enabled: !root.wifiOpened
                                        pressAndHoldInterval: 300
                                        onClicked: {
                                            root.wifiOn = !root.wifiOn
                                            if (root.wifiOn) {
                                                _nmOn.running = true
                                            } else {
                                                _nmOff.running = true
                                            }
                                        }
                                        onPressAndHold: {
                                            root.wifiOpened = true
                                            root.btOpened = false
                                            root.playerExpanded = false
                                        }
                                        onPressed: wifiWidget.isPressed = true
                                        onReleased: wifiWidget.isPressed = false
                                        onCanceled: wifiWidget.isPressed = false
                                    }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("btWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: btWidget
                                PanelBack { stateKey: "btOpened"; panel: _btPanel }
                                widgetId: btWidget.modelData.uid
                                xPos: root.packedX(btWidget.widgetId)
                                yPos: root.packedY(btWidget.widgetId)
                                width: root.btGrowReady ? root.gridImplicitWidth : root.box
                                height: root.btGrowReady ? _btPanel.implicitHeight : root.box
                                radius: root.btGrowReady ? 10 : 27
                                hoverFx: !root.btOpened
                                property bool btOn: Bluetooth.defaultAdapter ? Bluetooth.defaultAdapter.enabled : false
                                enabled: btOn
                                hideCause: root.wifiOpened || root.wifiClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing
                                overwriteX: root.btGrowReady
                                overwriteY: root.btGrowReady
                                overwriteXPos: 0
                                overwriteYPos: root.boxMargin

                                z: (root.btOpened || root.btClosing) ? 100 : 0
                                forceTransparentRim: root.btOpened
                                light: btWidget.forceTransparentRim ? "transparent" : (btWidget.enabled ? "transparent" : root.glassRimColor)
                                rimStrength: btWidget.forceTransparentRim ? 0 : (btWidget.enabled ? 0 : root.glassRimStrength)
                                color: btWidget.forceTransparentRim ? "transparent" : (btWidget.enabled ? (Theme.isLight ? "#007AFF" : "#0A84FF") : root.glassColor)
                                Behavior on color { ColorAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                Behavior on light { ColorAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                Behavior on rimStrength { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }

                                    CFClippingRect {
                                        anchors.fill: parent
                                        radius: 12
                                        visible: opacity > 0
                                        opacity: root.btContentReady ? 1 : 0
                                        Behavior on opacity {
                                            NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                                        }

                                        BoxGlass {
                                            backdrop: null
                                            anchors.fill: parent
                                            radius: 12
                                            color: root.glassColor
                                            light: root.glassRimColor
                                            rimStrength: 1.3

                                            MouseArea {
                                                anchors.fill: parent
                                                preventStealing: true
                                                propagateComposedEvents: false
                                                onPressed: function(e) { e.accepted = true }
                                                onClicked: function(e) { e.accepted = true }
                                            }

                                            CCBluetoothPanel {
                                                id: _btPanel
                                                panelOpen: root.btOpened
                                                width: root.gridImplicitWidth
                                                onCloseRequested: root.btOpened = false
                                                Connections {
                                                    target: root
                                                    function onBtOpenedChanged() {
                                                        if (!root.btOpened) _btPanel.closeContextMenu()
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    Item {
                                        width: root.box
                                        height: root.box
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        visible: opacity > 0
                                        opacity: (!root.btOpened && !root.btClosing) ? 1 : 0
                                        Behavior on opacity {
                                            NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                                        }
                                    Rectangle {
                                        anchors.fill: parent
                                        radius: Math.min(27, width / 2)
                                        color: Theme.isLight ? "#007AFF" : "#0A84FF"
                                        opacity: btWidget.enabled ? 1 : 0
                                        Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                    }
                                    CFClippingRect {
                                        anchors.centerIn: parent
                                        width: 30; height: 30; radius: 15
                                        color: "transparent"
                                        Behavior on color { ColorAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                        CFVI {
                                            anchors.centerIn: parent
                                            width: 22; height: 22
                                            icon: "bluetooth/bluetooth.svg"
                                            color: btWidget.enabled ? "#FFFFFF" : root.ccPrimaryInk
                                            Behavior on color { ColorAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                        }
                                    }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        enabled: !root.btOpened
                                        pressAndHoldInterval: 300
                                        onClicked: {
                                            if (Bluetooth.defaultAdapter) {
                                                Bluetooth.defaultAdapter.enabled = !Bluetooth.defaultAdapter.enabled
                                            }
                                        }
                                        onPressAndHold: {
                                            root.btOpened = true
                                            root.wifiOpened = false
                                            root.playerExpanded = false
                                        }
                                        onPressed: btWidget.isPressed = true
                                        onReleased: btWidget.isPressed = false
                                        onCanceled: btWidget.isPressed = false
                                    }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("adWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: adWidget
                                widgetId: adWidget.modelData.uid
                                xPos: root.packedX(adWidget.widgetId)
                                yPos: root.packedY(adWidget.widgetId)
                                width: root.box
                                height: root.box
                                radius: 27
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing
                                enabled: true
                                GalleryPngIcon { foreground: root.ccPrimaryInk; anchors.centerIn: parent; size: 22; iconName: 'phone' }
                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: ccActions.openPhone()
                                    onPressed: adWidget.isPressed = true
                                    onReleased: adWidget.isPressed = false
                                    onCanceled: adWidget.isPressed = false
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("musicWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: musicWidget
                                PanelBack { stateKey: "playerExpanded" }
                                widgetId: musicWidget.modelData.uid
                                xPos: root.packedX(musicWidget.widgetId)
                                yPos: root.packedY(musicWidget.widgetId)
                                width: root.playerGrowReady ? root.gridImplicitWidth : root.box*2+root.boxMargin
                                height: root.playerGrowReady ? expCol.implicitHeight + 32 : root.box*2+root.boxMargin
                                radius: root.playerGrowReady ? 20 : 22
                                hoverFx: false
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.themeOpened || root.themeClosing
                                overwriteY: root.playerGrowReady
                                overwriteXFromRight: root.playerExpanded || root.playerClosing
                                overwriteRightPos: ccContent.gridX(root.packedX(musicWidget.widgetId)) + (root.box*2+root.boxMargin)
                                overwriteYPos: root.boxMargin
                                z: (root.playerExpanded || root.playerClosing) ? 100 : 0
                                forceTransparentRim: false

                                Item {
                                    width: root.box*2+root.boxMargin
                                    height: root.box*2+root.boxMargin
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    visible: opacity > 0
                                    opacity: (!root.playerExpanded && !root.playerClosing) ? 1 : 0
                                    Behavior on opacity {
                                        NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: {
                                            root.playerExpanded = true
                                            _pPosition.running = true
                                            _pLength.running   = true
                                        }
                                    }

                                    Image {
                                        id: artRect
                                        objectName: "control-media-application-icon"
                                        x:10; y:10; width:40; height:40
                                        source:root.musicArt
                                        sourceSize:Qt.size(Math.ceil(width*Screen.devicePixelRatio*2),Math.ceil(height*Screen.devicePixelRatio*2))
                                        fillMode:Image.PreserveAspectFit
                                        smooth:true; mipmap:true; asynchronous:true
                                        visible:root.musicArt.length>0
                                    }
                                    Rectangle {
                                        x: 10; y: 10; width: 34; height: 34; radius: 9
                                        visible: root.musicArt.length === 0
                                        color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.08) : Qt.rgba(1, 1, 1, 0.13)
                                    }
                                    Column {
                                        x: 10
                                        y: root.musicArt.length > 0 ? 52 : 56
                                        width: parent.width - 20
                                        spacing: 0
                                        CFText {
                                            width: parent.width
                                            text: root.musicTitle
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 12
                                            font.weight: Font.DemiBold
                                            color: root.ccPrimaryInk
                                            elide: Text.ElideRight
                                        }
                                        CFText {
                                            width: parent.width
                                            text: root.musicArtist
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 10
                                            font.weight: Font.Medium
                                            color: root.ccSecondaryInk
                                            elide: Text.ElideRight
                                        }
                                    }
                                    Row {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        y: parent.height - 30
                                        spacing: 2
                                        PlayerBtn {
                                            width: 26
                                            height: 24
                                            gw: 17
                                            gh: 15
                                            dark: !Theme.isLight
                                            kind: "prev"
                                            col: root.ccPrimaryInk
                                            onClicked: MprisState.previous()
                                        }
                                        PlayerBtn {
                                            width: 26
                                            height: 24
                                            gw: 17
                                            gh: 17
                                            dark: !Theme.isLight
                                            kind: root.musicPlaying ? "pause" : "play"
                                            col: root.ccPrimaryInk
                                            onClicked: MprisState.togglePlaying()
                                        }
                                        PlayerBtn {
                                            width: 26
                                            height: 24
                                            gw: 17
                                            gh: 15
                                            dark: !Theme.isLight
                                            kind: "next"
                                            col: root.ccPrimaryInk
                                            onClicked: MprisState.next()
                                        }
                                    }
                                }

                                Item {
                                    anchors.fill: parent
                                    visible: opacity > 0
                                    opacity: root.playerContentReady ? 1 : 0
                                    Behavior on opacity {
                                        NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        preventStealing: true
                                        propagateComposedEvents: false
                                        onPressed: function(e) { e.accepted = true }
                                        onClicked: function(e) {
                                            e.accepted = true
                                            root.playerExpanded = false
                                        }
                                    }

                                    Column {
                                        id: expCol
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.margins: 16
                                        spacing: 14

                                        CFClippingRect {
                                            id: expArt
                                            width: parent.width
                                            height: width
                                            radius: 20
                                            color: root.ccSubtleFill

                                            Image {
                                                anchors.fill: parent
                                                source: root.musicArt
                                                fillMode: Image.PreserveAspectCrop
                                                visible: root.musicArt !== ""
                                            }
                                            CFText {
                                                anchors.centerIn: parent
                                                text: I18n.tr("♪")
                                                font.pixelSize: 44
                                                gray: true
                                                visible: root.musicArt === ""
                                            }
                                        }

                                        Column {
                                            width: parent.width
                                            spacing: 2
                                            CFText {
                                                width: parent.width
                                                text: root.musicTitle
                                                font.pixelSize: 16
                                                font.weight: Font.Bold
                                                elide: Text.ElideRight
                                            }
                                            CFText {
                                                width: parent.width
                                                text: root.musicArtist
                                                font.pixelSize: 12
                                                gray: true
                                                elide: Text.ElideRight
                                            }
                                        }

                                        Column {
                                            width: parent.width
                                            spacing: 4

                                            CFFlatSlider {
                                                id: expSlider
                                                width: parent.width
                                                value: root.musicLength > 0 ? root.musicPosition / root.musicLength : 0
                                                onMoved: function(value) {
                                                    if (root.musicLength > 0) {
                                                        var secs = value * root.musicLength
                                                        root.musicPosition = secs
                                                        _pSeek.command = ["sh", "-c", "playerctl position " + secs.toFixed(1)]
                                                        _pSeek.running = true
                                                    }
                                                }
                                            }

                                            Item {
                                                width: parent.width
                                                height: 14
                                                CFText {
                                                    anchors.left: parent.left
                                                    text: root.formatTime(root.musicPosition)
                                                    font.pixelSize: 10
                                                    gray: true
                                                }
                                                CFText {
                                                    anchors.right: parent.right
                                                    text: root.formatTime(root.musicLength)
                                                    font.pixelSize: 10
                                                    gray: true
                                                }
                                            }
                                        }

                                        Item {
                                            width: parent.width
                                            height: 44

                                            Row {
                                                anchors.centerIn: parent
                                                spacing: 42
                                                CFVI {
                                                    color: root.ccPrimaryInk
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: 30
                                                    height: 26
                                                    icon: "music/backward.svg"
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        anchors.margins: -10
                                                        onClicked: {
                                                            MprisState.previous()
                                                        }
                                                    }
                                                }
                                                CFVI {
                                                    color: root.ccPrimaryInk
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: 40
                                                    height: 40
                                                    icon: root.musicPlaying ? "music/pause.svg" : "music/play.svg"
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        anchors.margins: -10
                                                        onClicked: {
                                                            MprisState.togglePlaying()
                                                        }
                                                    }
                                                }
                                                CFVI {
                                                    color: root.ccPrimaryInk
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: 30
                                                    height: 26
                                                    icon: "music/forward.svg"
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        anchors.margins: -10
                                                        onClicked: {
                                                            MprisState.next()
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        Item {
                                            width: parent.width
                                            height: 24

                                            SoundLevelIcon {
                                                anchors.left: parent.left
                                                anchors.verticalCenter: parent.verticalCenter
                                                tintColor: root.ccPrimaryInk
                                                quiet: true
                                                size: 12
                                            }
                                            CFFlatSlider {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.verticalCenter: parent.verticalCenter
                                                anchors.leftMargin: 22
                                                anchors.rightMargin: 22
                                                value: (Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio) ? Pipewire.defaultAudioSink.audio.volume : 0
                                                onMoved: function(value) {
                                                    if (Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio) {
                                                        Pipewire.defaultAudioSink.audio.volume = value
                                                    }
                                                }
                                            }
                                            SoundLevelIcon {
                                                anchors.right: parent.right
                                                anchors.verticalCenter: parent.verticalCenter
                                                tintColor: root.ccPrimaryInk
                                                quiet: false
                                                size: 16
                                            }
                                        }

                                        Item {
                                            width: parent.width
                                            height: outputPill.height

                                            Rectangle {
                                                id: outputPill
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                width: pillRow.implicitWidth + 28
                                                height: 30
                                                radius: 15
                                                color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.08) : Qt.rgba(1, 1, 1, 0.10)

                                                Row {
                                                    id: pillRow
                                                    anchors.centerIn: parent
                                                    spacing: 6
                                                    CFVI {
                                                        color: root.ccPrimaryInk
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        icon: "bluetooth/bluetooth.svg"
                                                        size: 12
                                                    }
                                                    CFText {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: (Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.description) ? Pipewire.defaultAudioSink.description : I18n.tr("Sortie audio")
                                                        font.pixelSize: 11
                                                        font.weight: Font.Bold
                                                        elide: Text.ElideRight
                                                    }
                                                }
                                                MouseArea {
                                                    anchors.fill: parent
                                                    onClicked: {
                                                        root.playerExpanded = false
                                                        root.btOpened = true
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("focusWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: focusWidget
                                widgetId: focusWidget.modelData.uid
                                xPos: root.packedX(focusWidget.widgetId)
                                yPos: root.packedY(focusWidget.widgetId)
                                width: root.box*2+root.boxMargin
                                height: root.box
                                radius: 27
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing
                                enabled: root.focusOn
                                light: focusWidget.enabled ? "transparent" : root.glassRimColor
                                rimStrength: focusWidget.enabled ? 0 : root.glassRimStrength
                                color: root.glassColor
                                CFClippingRect {
                                    id: focusCircle
                                    anchors.left: parent.left
                                    anchors.leftMargin: 9
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 30; height: 30; radius: 15
                                    color: root.focusOn ? "#5E5CE6" : root.ccSubtleFill
                                    CFVI {
                                        anchors.centerIn: parent
                                        icon: "notch/moon.svg"
                                        size: 18
                                        color: root.focusOn ? "#FFFFFF" : root.ccPrimaryInk
                                    }
                                }
                                Column {
                                    anchors.left: focusCircle.right
                                    anchors.leftMargin: 7
                                    anchors.right: parent.right
                                    anchors.rightMargin: 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 0
                                    CFText {
                                        width: parent.width
                                        text: root.focusOn ? I18n.tr("Do Not Disturb"):I18n.tr("Focus")
                                        wrapMode: Text.WordWrap
                                        font.family: "SF Pro Text"
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                        color: root.ccPrimaryInk
                                    }
                                    CFText {
                                        visible: root.focusOn
                                        text: I18n.tr("On")
                                        font.family: "SF Pro Text"
                                        font.pixelSize: 10
                                        color: root.ccSecondaryInk
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        NotifService.dndEnabled = !NotifService.dndEnabled
                                    }
                                    onPressed: focusWidget.isPressed = true
                                    onReleased: focusWidget.isPressed = false
                                    onCanceled: focusWidget.isPressed = false
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("stageWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: stageWidget
                                widgetId: stageWidget.modelData.uid
                                xPos: root.packedX(stageWidget.widgetId)
                                yPos: root.packedY(stageWidget.widgetId)
                                width: root.box
                                height: root.box
                                radius: 27
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing
                                GalleryPngIcon { foreground: root.ccPrimaryInk; anchors.centerIn: parent; size: 19; iconName: 'capture' }
                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: ccActions.requestCapture('region')
                                    onPressed: stageWidget.isPressed = true
                                    onReleased: stageWidget.isPressed = false
                                    onCanceled: stageWidget.isPressed = false
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("shareWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: shareWidget
                                widgetId: shareWidget.modelData.uid
                                xPos: root.packedX(shareWidget.widgetId)
                                yPos: root.packedY(shareWidget.widgetId)
                                width: root.box
                                height: root.box
                                radius: 27
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing
                                enabled: true
                                GalleryPngIcon { foreground: root.ccPrimaryInk; anchors.centerIn: parent; size: 20; iconName: 'monitor' }
                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: ccActions.requestCapture('fullscreen')
                                    onPressed: shareWidget.isPressed = true
                                    onReleased: shareWidget.isPressed = false
                                    onCanceled: shareWidget.isPressed = false
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("displayWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: displayWidget
                                widgetId: displayWidget.modelData.uid
                                xPos: root.packedX(displayWidget.widgetId)
                                yPos: root.packedY(displayWidget.widgetId)
                                width: root.box*4+root.boxMargin*3
                                height: root.box
                                radius: 18
                                hoverFx: false
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing

                                CFText { id: displayControlTitle; x:12; y:7; text:I18n.tr('Display'); font.pixelSize:12; font.weight:Font.DemiBold; color:root.ccPrimaryInk }
                                Row {
                                    id: ambientPills
                                    anchors.right: parent.right
                                    anchors.rightMargin: 10
                                    y: 6
                                    spacing: 5
                                    z: 2

                                    Rectangle {
                                        height: 17
                                        width: autoBrtLabel.implicitWidth + 10
                                        radius: 8.5
                                        color: AmbientDisplay.autoBrightness
                                               ? (Theme.isLight ? "#007AFF" : "#0A84FF")
                                               : (Theme.isLight ? "#14000000" : "#1cffffff")
                                        Behavior on color { ColorAnimation { duration: 150 } }
                                        CFText {
                                            id: autoBrtLabel
                                            anchors.centerIn: parent
                                            text: I18n.tr("Auto")
                                            font.pixelSize: 10
                                            font.weight: Font.Medium
                                            color: AmbientDisplay.autoBrightness ? "#FFFFFF" : root.ccSecondaryInk
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                            onClicked: mouse => {
                                                if (mouse.button === Qt.RightButton) AmbientDisplay.sampleNow()
                                                else AmbientDisplay.toggleAutoBrightness()
                                            }
                                        }
                                    }

                                    Rectangle {
                                        height: 17
                                        width: trueToneLabel.implicitWidth + 10
                                        radius: 8.5
                                        color: AmbientDisplay.trueTone
                                               ? (Theme.isLight ? "#007AFF" : "#0A84FF")
                                               : (Theme.isLight ? "#14000000" : "#1cffffff")
                                        Behavior on color { ColorAnimation { duration: 150 } }
                                        CFText {
                                            id: trueToneLabel
                                            anchors.centerIn: parent
                                            text: I18n.tr("True Tone")
                                            font.pixelSize: 10
                                            font.weight: Font.Medium
                                            color: AmbientDisplay.trueTone ? "#FFFFFF" : root.ccSecondaryInk
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                            onClicked: mouse => {
                                                if (mouse.button === Qt.RightButton) AmbientDisplay.sampleNow()
                                                else AmbientDisplay.toggleTrueTone()
                                            }
                                        }
                                    }
                                }
                                CFSlider {
                                    fillColor: Theme.isLight ? "#007AFF" : "#f5f5f7"
                                    autoHideHandle: false
                                    glassBackdrop: ccBackdrop
                                    anchors.fill: parent
                                    anchors.topMargin:22
                                    anchors.bottomMargin:4
                                    anchors.leftMargin: 32
                                    anchors.rightMargin: 32
                                    value: root.brtValue
                                    onMoved: {
                                        BrightnessController.set(value)
                                    }
                                }
                                CFVI {
                                    color: root.ccPrimaryInk
                                    anchors.left: parent.left
                                    anchors.leftMargin: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset:9
                                    icon: "sun-small.svg"
                                    size: 13
                                }
                                CFVI {
                                    color: root.ccPrimaryInk
                                    anchors.right: parent.right
                                    anchors.rightMargin: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset:9
                                    icon: "sun-huge.svg"
                                    size: 13
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("volumeWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: volumeWidget
                                widgetId: volumeWidget.modelData.uid
                                xPos: root.packedX(volumeWidget.widgetId)
                                yPos: root.packedY(volumeWidget.widgetId)
                                width: root.box*4+root.boxMargin*3
                                height: root.box
                                radius: 18
                                hoverFx: false
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing

                                CFText { id: soundControlTitle; x:12; y:7; text:I18n.tr('Sound'); font.pixelSize:12; font.weight:Font.DemiBold; color:root.ccPrimaryInk }
                                CFSlider {
                                    fillColor: Theme.isLight ? "#007AFF" : "#f5f5f7"
                                    autoHideHandle: false
                                    glassBackdrop: ccBackdrop
                                    anchors.fill: parent
                                    anchors.topMargin:22
                                    anchors.bottomMargin:4
                                    anchors.leftMargin: 32
                                    anchors.rightMargin: 32
                                    value: (Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio) ? Pipewire.defaultAudioSink.audio.volume : 0
                                    onMoved: {
                                        if (Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio) {
                                            Pipewire.defaultAudioSink.audio.volume = value
                                        }
                                    }
                                }
                                SoundLevelIcon {
                                    anchors.left: parent.left
                                    anchors.leftMargin: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset:9
                                    tintColor: root.ccPrimaryInk
                                    quiet:true
                                    size: 13
                                }
                                SoundLevelIcon {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset:9
                                    tintColor: root.ccPrimaryInk
                                    quiet:false
                                    size: 13
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("darkWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: themeWidget
                                widgetId: themeWidget.modelData.uid
                                xPos: root.packedX(themeWidget.widgetId)
                                yPos: root.packedY(themeWidget.widgetId)
                                width: root.box*2+root.boxMargin
                                height: root.box
                                hoverFx: !root.themeOpened
                                enabled: false
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing

                                Item {
                                    anchors.fill: parent

                                    CFClippingRect {
                                        id: themeCircle
                                        anchors.left: parent.left
                                        anchors.leftMargin: 9
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 30; height: 30; radius: 15
                                        color: root.ccSubtleFill
                                        GalleryPngIcon {
                                            anchors.centerIn: parent
                                            iconName: Theme.isLight ? 'sun' : 'moon'
                                            size: 18
                                            foreground: root.ccPrimaryInk
                                        }
                                    }

                                    Column {
                                        anchors.left: themeCircle.right
                                        anchors.leftMargin: 7
                                        anchors.right: parent.right
                                        anchors.rightMargin: 8
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 0
                                        CFText {
                                            width: parent.width
                                            elide: Text.ElideRight
                                            text: I18n.tr("Theme")
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 12
                                            font.weight: Font.DemiBold
                                            color: root.ccPrimaryInk
                                        }
                                        CFText {
                                            width: parent.width
                                            elide: Text.ElideRight
                                            text: Theme.isLight ? I18n.tr("Light") : I18n.tr("Dark")
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 10
                                            color: root.ccSecondaryInk
                                        }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    enabled: !root.themeOpened
                                    onClicked: {
                                        root.wifiOpened = false
                                        root.btOpened = false
                                        root.playerExpanded = false
                                        root.themeOpened = true
                                    }
                                    onPressed: themeWidget.isPressed = true
                                    onReleased: themeWidget.isPressed = false
                                    onCanceled: themeWidget.isPressed = false
                                }
                            }
                    }

                    ThemeFan {
                        id: themeFan
                                PanelBack { stateKey: "themeOpened" }
                        width: root.gridImplicitWidth
                        height: implicitHeight
                        z: 120
                        open: root.themeOpened
                        Component.onCompleted: root.themePanelHeight = implicitHeight
                        onImplicitHeightChanged: root.themePanelHeight = implicitHeight
                        onBackRequested: root.themeOpened = false
                        glassBackdrop: ccBackdrop
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("calcWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: calcWidget
                                widgetId: calcWidget.modelData.uid
                                xPos: root.packedX(calcWidget.widgetId)
                                yPos: root.packedY(calcWidget.widgetId)
                                width: root.box
                                height: root.box
                                radius: 27
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing
                                Item {
                                    anchors.centerIn: parent
                                    width: 18
                                    height: 22
                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 3.5
                                        color: "transparent"
                                        border.color: root.ccPrimaryInk
                                        border.width: 1.5
                                    }
                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.margins: 3
                                        height: 5
                                        radius: 1
                                        color: root.ccPrimaryInk
                                    }
                                    Grid {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: 3
                                        anchors.rightMargin: 3
                                        anchors.bottomMargin: 3
                                        columns: 3
                                        rowSpacing: 2
                                        columnSpacing: 2
                                        Repeater {
                                            model: 6
                                            Rectangle {
                                                width: 2.5
                                                height: 2.5
                                                radius: 1
                                                color: root.ccPrimaryInk
                                            }
                                        }
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        root.openCalculator()
                                    }
                                    onPressed: if (!root.subOpened) calcWidget.isPressed = true
                                    onReleased: calcWidget.isPressed = false
                                    onCanceled: calcWidget.isPressed = false
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("gameModeWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: gameModeWidget
                                widgetId: gameModeWidget.modelData.uid
                                xPos: root.packedX(gameModeWidget.widgetId)
                                yPos: root.packedY(gameModeWidget.widgetId)
                                width: root.box
                                height: root.box
                                radius: 27
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing
                                enabled: GameMode.enabled
                                light: gameModeWidget.enabled ? "transparent" : root.glassRimColor
                                rimStrength: gameModeWidget.enabled ? 0 : root.glassRimStrength
                                color: gameModeWidget.enabled ? (Theme.isLight ? "#007AFF" : "#0A84FF") : root.glassColor
                                GalleryPngIcon {anchors.centerIn:parent;size:22;iconName:'game';foreground:gameModeWidget.enabled ? '#FFFFFF' : root.ccPrimaryInk}
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        GameMode.toggle()
                                    }
                                    onPressed: if (!root.subOpened) gameModeWidget.isPressed = true
                                    onReleased: gameModeWidget.isPressed = false
                                    onCanceled: gameModeWidget.isPressed = false
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("keepAwakeWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: keepAwakeWidget
                                widgetId: keepAwakeWidget.modelData.uid
                                xPos: root.packedX(keepAwakeWidget.widgetId)
                                yPos: root.packedY(keepAwakeWidget.widgetId)
                                width: root.box
                                height: root.box
                                radius: 27
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing
                                enabled: KeepAwake.enabled
                                light: keepAwakeWidget.enabled ? "transparent" : root.glassRimColor
                                rimStrength: keepAwakeWidget.enabled ? 0 : root.glassRimStrength
                                color: keepAwakeWidget.enabled ? (Theme.isLight ? "#007AFF" : "#0A84FF") : root.glassColor
                                CFVI {
                                    anchors.centerIn: parent
                                    size: 20
                                    icon: "notch/coffee.svg"
                                    color: keepAwakeWidget.enabled ? "#FFFFFF" : root.ccPrimaryInk
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: KeepAwake.toggle()
                                    onPressed: if (!root.subOpened) keepAwakeWidget.isPressed = true
                                    onReleased: keepAwakeWidget.isPressed = false
                                    onCanceled: keepAwakeWidget.isPressed = false
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("nightShiftWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: nightShiftWidget
                                widgetId: nightShiftWidget.modelData.uid
                                xPos: root.packedX(nightShiftWidget.widgetId)
                                yPos: root.packedY(nightShiftWidget.widgetId)
                                width: root.box
                                height: root.box
                                radius: 27
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.themeOpened || root.themeClosing
                                enabled: NightShift.enabled
                                light: nightShiftWidget.enabled ? "transparent" : root.glassRimColor
                                rimStrength: nightShiftWidget.enabled ? 0 : root.glassRimStrength
                                color: nightShiftWidget.enabled ? (Theme.isLight ? "#007AFF" : "#0A84FF") : root.glassColor
                                opacity: NightShift.available ? 1 : 0.45
                                CFVI {
                                    anchors.centerIn: parent
                                    size: 20
                                    icon: "notch/sunset.svg"
                                    color: nightShiftWidget.enabled ? "#FFFFFF" : root.ccPrimaryInk
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: NightShift.toggle()
                                    onPressed: if (!root.subOpened) nightShiftWidget.isPressed = true
                                    onReleased: nightShiftWidget.isPressed = false
                                    onCanceled: nightShiftWidget.isPressed = false
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("timerWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: timerWidget
                                PanelBack { stateKey: "timerOpened" }
                                widgetId: timerWidget.modelData.uid
                                xPos: root.packedX(timerWidget.widgetId)
                                yPos: root.packedY(timerWidget.widgetId)
                                width: root.timerGrowReady ? (root.box*4+root.boxMargin*3) : root.box
                                height: root.timerGrowReady ? (root.box*2+root.boxMargin) : root.box
                                radius: root.timerGrowReady ? 22 : 27
                                z: root.timerOpened || root.timerClosing ? 5 : 0
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.alarmOpened || root.alarmClosing || root.stopwatchOpened || root.stopwatchClosing || root.themeOpened || root.themeClosing
                                enabled: TimerState.running || TimerState.firing

                                GalleryPngIcon {
                                    opacity: (!root.timerOpened && !root.timerClosing) ? 1 : 0
                                    visible: opacity > 0
                                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                    anchors.centerIn: parent
                                    size: 22
                                    iconName: 'timer'
                                    foreground: (TimerState.running || TimerState.firing) ? Theme.accent : root.ccPrimaryInk
                                }
                                Rectangle {
                                    opacity: (!root.timerOpened && !root.timerClosing && (TimerState.running || TimerState.firing)) ? 1 : 0
                                    visible: opacity > 0
                                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                    width: 8
                                    height: 8
                                    radius: 4
                                    color: TimerState.firing ? "#ff453a" : Theme.accent
                                    anchors.top: parent.top
                                    anchors.right: parent.right
                                    anchors.margins: 10
                                }

                                Item {
                                    anchors.fill: parent
                                    anchors.margins: 14
                                    opacity: root.timerContentReady ? 1 : 0
                                    visible: opacity > 0
                                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }

                                    ColumnLayout {
                                        anchors.fill: parent
                                        spacing: 10

                                        CFText {
                                            text: I18n.tr("Minuteur")
                                            font.pixelSize: 15
                                            font.weight: Font.Bold
                                            color: Theme.ink(parent, false)
                                        }

                                        CFText {
                                            visible: TimerState.firing
                                            text: I18n.tr("Terminé")
                                            font.pixelSize: 30
                                            font.weight: Font.Bold
                                            color: "#ff453a"
                                            Layout.alignment: Qt.AlignHCenter
                                        }

                                        CFText {
                                            visible: !TimerState.firing && (TimerState.running || TimerState.remainingAtPauseMs > 0)
                                            text: TimerState.formatRemaining(TimerState.remainingMs)
                                            font.pixelSize: 30
                                            font.weight: Font.Bold
                                            color: Theme.ink(parent, false)
                                            Layout.alignment: Qt.AlignHCenter
                                        }

                                        RowLayout {
                                            visible: !TimerState.firing && !TimerState.running && TimerState.remainingAtPauseMs <= 0
                                            Layout.alignment: Qt.AlignHCenter
                                            spacing: 6

                                            Repeater {
                                                model: [1, 5, 10, 15, 30]

                                                Rectangle {
                                                    id: _presetBtn
                                                    required property int modelData
                                                    width: 44
                                                    height: 32
                                                    radius: 8
                                                    color: _presetMouse.containsMouse ? root.ccPillHover : root.ccPillFill
                                                    CFText {
                                                        anchors.centerIn: parent
                                                        text: _presetBtn.modelData + "m"
                                                        font.pixelSize: 12
                                                        color: Theme.ink(parent, false)
                                                    }
                                                    MouseArea {
                                                        id: _presetMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: TimerState.start(_presetBtn.modelData * 60 * 1000)
                                                    }
                                                }
                                            }
                                        }

                                        RowLayout {
                                            visible: TimerState.firing || TimerState.running || TimerState.remainingAtPauseMs > 0
                                            Layout.alignment: Qt.AlignHCenter
                                            spacing: 8

                                            Rectangle {
                                                visible: !TimerState.firing
                                                width: 90
                                                height: 32
                                                radius: 8
                                                color: _pauseMouse.containsMouse ? root.ccPillHover : root.ccPillFill
                                                CFText {
                                                    anchors.centerIn: parent
                                                    text: TimerState.running ? I18n.tr("Pause") : I18n.tr("Reprendre")
                                                    font.pixelSize: 12
                                                    color: Theme.ink(parent, false)
                                                }
                                                MouseArea {
                                                    id: _pauseMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: TimerState.running ? TimerState.pause() : TimerState.resume()
                                                }
                                            }

                                            Rectangle {
                                                width: 90
                                                height: 32
                                                radius: 8
                                                color: _cancelMouse.containsMouse ? "#40ff453a" : "#20ff453a"
                                                CFText {
                                                    anchors.centerIn: parent
                                                    text: TimerState.firing ? I18n.tr("OK") : I18n.tr("Annuler")
                                                    font.pixelSize: 12
                                                    color: "#ff453a"
                                                }
                                                MouseArea {
                                                    id: _cancelMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: TimerState.firing ? TimerState.dismissFiring() : TimerState.cancel()
                                                }
                                            }
                                        }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    enabled: !root.timerOpened && !root.timerClosing
                                    onClicked: root.timerOpened = true
                                    onPressed: timerWidget.isPressed = true
                                    onReleased: timerWidget.isPressed = false
                                    onCanceled: timerWidget.isPressed = false
                                }

                                Rectangle {
                                    opacity: root.timerContentReady ? 1 : 0
                                    visible: opacity > 0
                                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                    width: 26
                                    height: 26
                                    radius: 13
                                    anchors.top: parent.top
                                    anchors.right: parent.right
                                    anchors.margins: 8
                                    color: _timerCloseMouse.containsMouse ? root.ccPillHover : root.ccPillFill
                                    CFVI {
                                        color: root.ccPrimaryInk
                                        anchors.centerIn: parent
                                        width: 11
                                        height: 11
                                        icon: "notch/x.svg"
                                    }
                                    MouseArea {
                                        id: _timerCloseMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.timerOpened = false
                                    }
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("alarmWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: alarmWidget
                                PanelBack { stateKey: "alarmOpened" }
                                widgetId: alarmWidget.modelData.uid
                                xPos: root.packedX(alarmWidget.widgetId)
                                yPos: root.packedY(alarmWidget.widgetId)
                                width: root.alarmGrowReady ? (root.box*4+root.boxMargin*3) : root.box
                                height: root.alarmGrowReady ? (root.box*2+root.boxMargin) : root.box
                                radius: root.alarmGrowReady ? 22 : 27
                                z: root.alarmOpened || root.alarmClosing ? 5 : 0
                                overwriteX: root.alarmGrowReady
                                overwriteXFromRight: root.alarmGrowReady
                                overwriteRightPos: root.gridImplicitWidth - root.boxMargin
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.timerOpened || root.timerClosing || root.stopwatchOpened || root.stopwatchClosing || root.themeOpened || root.themeClosing
                                enabled: AlarmState.alarms.filter(function(a) { return a.enabled }).length > 0

                                CFVI {
                                    opacity: (!root.alarmOpened && !root.alarmClosing) ? 1 : 0
                                    visible: opacity > 0
                                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                    anchors.centerIn: parent
                                    width: 22
                                    height: 22
                                    icon: "notch/bell.svg"
                                    color: alarmWidget.enabled ? Theme.accent : root.ccPrimaryInk
                                }

                                Item {
                                    anchors.fill: parent
                                    anchors.margins: 14
                                    opacity: root.alarmContentReady ? 1 : 0
                                    visible: opacity > 0
                                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }

                                    ColumnLayout {
                                        anchors.fill: parent
                                        spacing: 8

                                        RowLayout {
                                            Layout.fillWidth: true

                                            CFText {
                                                text: I18n.tr("Alarmes")
                                                font.pixelSize: 15
                                                font.weight: Font.Bold
                                                color: Theme.ink(parent, false)
                                                Layout.fillWidth: true
                                            }

                                            Rectangle {
                                                width: 26
                                                height: 26
                                                radius: 13
                                                color: _addAlarmMouse.containsMouse ? root.ccPillHover : root.ccPillFill
                                                CFVI {
                                                    color: root.ccPrimaryInk
                                                    anchors.centerIn: parent
                                                    width: 12
                                                    height: 12
                                                    icon: "notch/plus.svg"
                                                }
                                                MouseArea {
                                                    id: _addAlarmMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        var now = new Date()
                                                        now.setMinutes(now.getMinutes() + 5)
                                                        AlarmState.addAlarm(now.getHours(), now.getMinutes(), "", [])
                                                    }
                                                }
                                            }
                                        }

                                        ScrollView {
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            clip: true

                                            ColumnLayout {
                                                width: parent.width
                                                spacing: 4

                                                Repeater {
                                                    model: AlarmState.alarms

                                                    RowLayout {
                                                        id: _alarmRow
                                                        required property var modelData
                                                        Layout.fillWidth: true
                                                        spacing: 8

                                                        CFText {
                                                            text: (_alarmRow.modelData.hour < 10 ? "0" : "") + _alarmRow.modelData.hour + ":" + (_alarmRow.modelData.minute < 10 ? "0" : "") + _alarmRow.modelData.minute
                                                            font.pixelSize: 16
                                                            font.weight: Font.Bold
                                                            color: _alarmRow.modelData.enabled ? root.ccPrimaryInk : root.ccSecondaryInk
                                                            Layout.fillWidth: true
                                                        }

                                                        Rectangle {
                                                            width: 40
                                                            height: 22
                                                            radius: 11
                                                            color: _alarmRow.modelData.enabled ? "#34c759" : (Theme.isLight ? Qt.rgba(0, 0, 0, 0.16) : "#40ffffff")
                                                            Rectangle {
                                                                width: 18
                                                                height: 18
                                                                radius: 9
                                                                color: "#FFFFFF"
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                x: _alarmRow.modelData.enabled ? parent.width - width - 2 : 2
                                                                Behavior on x { NumberAnimation { duration:RenderPolicy.ShellMotion.duration(150) } }
                                                            }
                                                            MouseArea {
                                                                anchors.fill: parent
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: AlarmState.setAlarmEnabled(_alarmRow.modelData.id, !_alarmRow.modelData.enabled)
                                                            }
                                                        }

                                                        Rectangle {
                                                            width: 22
                                                            height: 22
                                                            radius: 11
                                                            color: _delAlarmMouse.containsMouse ? "#40ff453a" : "transparent"
                                                            CFVI {
                                                                color: root.ccPrimaryInk
                                                                anchors.centerIn: parent
                                                                width: 10
                                                                height: 10
                                                                icon: "notch/x.svg"
                                                            }
                                                            MouseArea {
                                                                id: _delAlarmMouse
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: AlarmState.removeAlarm(_alarmRow.modelData.id)
                                                            }
                                                        }
                                                    }
                                                }

                                                CFText {
                                                    visible: AlarmState.alarms.length === 0
                                                    text: I18n.tr("Aucune alarme")
                                                    font.pixelSize: 12
                                                    gray: true
                                                }
                                            }
                                        }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    enabled: !root.alarmOpened && !root.alarmClosing
                                    onClicked: root.alarmOpened = true
                                    onPressed: alarmWidget.isPressed = true
                                    onReleased: alarmWidget.isPressed = false
                                    onCanceled: alarmWidget.isPressed = false
                                }

                                Rectangle {
                                    opacity: root.alarmContentReady ? 1 : 0
                                    visible: opacity > 0
                                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                    width: 26
                                    height: 26
                                    radius: 13
                                    anchors.top: parent.top
                                    anchors.right: parent.right
                                    anchors.margins: 8
                                    color: _alarmCloseMouse.containsMouse ? root.ccPillHover : root.ccPillFill
                                    CFVI {
                                        color: root.ccPrimaryInk
                                        anchors.centerIn: parent
                                        width: 11
                                        height: 11
                                        icon: "notch/x.svg"
                                    }
                                    MouseArea {
                                        id: _alarmCloseMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.alarmOpened = false
                                    }
                                }
                            }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: ControlCatalog.instancesOfType("stopwatchWidget")
                            objectProp: "uid"
                        }
                        delegate: BoxButton {
                                required property var modelData
                                id: stopwatchWidget
                                PanelBack { stateKey: "stopwatchOpened" }
                                widgetId: stopwatchWidget.modelData.uid
                                xPos: root.packedX(stopwatchWidget.widgetId)
                                yPos: root.packedY(stopwatchWidget.widgetId)
                                width: root.stopwatchGrowReady ? (root.box*4+root.boxMargin*3) : root.box
                                height: root.stopwatchGrowReady ? (root.box*2+root.boxMargin) : root.box
                                radius: root.stopwatchGrowReady ? 22 : 27
                                z: root.stopwatchOpened || root.stopwatchClosing ? 5 : 0
                                overwriteX: root.stopwatchGrowReady
                                overwriteXFromRight: root.stopwatchGrowReady
                                overwriteRightPos: root.gridImplicitWidth - root.boxMargin
                                hideCause: root.wifiOpened || root.wifiClosing || root.btOpened || root.btClosing || root.playerExpanded || root.playerClosing || root.timerOpened || root.timerClosing || root.alarmOpened || root.alarmClosing || root.themeOpened || root.themeClosing
                                enabled: StopwatchState.running

                                CFVI {
                                    opacity: (!root.stopwatchOpened && !root.stopwatchClosing) ? 1 : 0
                                    visible: opacity > 0
                                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                    anchors.centerIn: parent
                                    width: 22
                                    height: 22
                                    icon: "notch/watch.svg"
                                    color: (StopwatchState.running || StopwatchState.accumulatedMs > 0) ? Theme.accent : root.ccPrimaryInk
                                }

                                Item {
                                    anchors.fill: parent
                                    anchors.margins: 14
                                    opacity: root.stopwatchContentReady ? 1 : 0
                                    visible: opacity > 0
                                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }

                                    ColumnLayout {
                                        anchors.fill: parent
                                        spacing: 10

                                        CFText {
                                            text: I18n.tr("Chronomètre")
                                            font.pixelSize: 15
                                            font.weight: Font.Bold
                                            color: Theme.ink(parent, false)
                                        }

                                        CFText {
                                            text: StopwatchState.formatElapsed(StopwatchState.elapsedMs)
                                            font.pixelSize: 30
                                            font.weight: Font.Bold
                                            color: Theme.ink(parent, false)
                                            Layout.alignment: Qt.AlignHCenter
                                        }

                                        RowLayout {
                                            Layout.alignment: Qt.AlignHCenter
                                            spacing: 8

                                            Rectangle {
                                                width: 90
                                                height: 32
                                                radius: 8
                                                color: _swToggleMouse.containsMouse ? root.ccPillHover : root.ccPillFill
                                                CFText {
                                                    anchors.centerIn: parent
                                                    text: StopwatchState.running ? I18n.tr("Arrêter") : I18n.tr("Démarrer")
                                                    font.pixelSize: 12
                                                    color: Theme.ink(parent, false)
                                                }
                                                MouseArea {
                                                    id: _swToggleMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: StopwatchState.toggle()
                                                }
                                            }

                                            Rectangle {
                                                width: 90
                                                height: 32
                                                radius: 8
                                                color: _swResetMouse.containsMouse ? "#40ff453a" : "#20ff453a"
                                                CFText {
                                                    anchors.centerIn: parent
                                                    width: Math.min(implicitWidth, parent.width - 16)
                                                    elide: Text.ElideRight
                                                    text: I18n.tr("Réinitialiser")
                                                    font.pixelSize: 12
                                                    color: "#ff453a"
                                                }
                                                MouseArea {
                                                    id: _swResetMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: StopwatchState.reset()
                                                }
                                            }
                                        }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    enabled: !root.stopwatchOpened && !root.stopwatchClosing
                                    onClicked: root.stopwatchOpened = true
                                    onPressed: stopwatchWidget.isPressed = true
                                    onReleased: stopwatchWidget.isPressed = false
                                    onCanceled: stopwatchWidget.isPressed = false
                                }

                                Rectangle {
                                    opacity: root.stopwatchContentReady ? 1 : 0
                                    visible: opacity > 0
                                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                                    width: 26
                                    height: 26
                                    radius: 13
                                    anchors.top: parent.top
                                    anchors.right: parent.right
                                    anchors.margins: 8
                                    color: _stopwatchCloseMouse.containsMouse ? root.ccPillHover : root.ccPillFill
                                    CFVI {
                                        color: root.ccPrimaryInk
                                        anchors.centerIn: parent
                                        width: 11
                                        height: 11
                                        icon: "notch/x.svg"
                                    }
                                    MouseArea {
                                        id: _stopwatchCloseMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.stopwatchOpened = false
                                    }
                                }
                            }
                    }
                }
            }
        }
    }
}

// Tahoe compact control details v1
