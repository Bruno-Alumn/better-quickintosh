import qs.startup as Startup
import qs.services as RenderPolicy
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.components
import qs.services

Scope {
    id: root

    property real brtValue:       BrightnessController.value
    // What the island flashes while it stands in for this HUD (see shell.qml): the brightness,
    // or -1 (flash nothing) after a change marked automatic, which is ambient light or a poll.
    property real islandBrtValue: -1
    property bool _brtChangedNow: false
    property real kbdBrtValue:    0.0
    property bool blocked:        false
    Presence { id: osdPresence; wanted: root._visible; exitDuration: Math.min(110, ShellMotion.fade()) }
    Timer { interval: 600; running: true; onTriggered: _panelLoader.active = true }
    property bool batteryShowing: false

    property bool _ready:    false
    property bool _brtReady: false
    property bool _kbdReady: false

    property string _kbdPath:     ""
    property string _kbdMaxPath:  ""
    property bool   _kbdFound:    false
    property real   _lastKbdValue: -1.0

    property bool   _visible:      false
    property string _currentType:  ""
    property real   _currentValue: 0.0
    property string _currentLabel: ""
    property color  _currentFill:  "#ffffff"
    property string _currentIconL: ""
    property string _currentIconH: ""
    property int    _currentSteps: 10

    readonly property real liveValue: {
        if (_currentType === "volume") {
            var sink = Pipewire.defaultAudioSink
            if (!sink || !sink.audio) return 0
            return sink.audio.muted ? 0 : sink.audio.volume
        }
        if (_currentType === "mic") {
            var src = Pipewire.defaultAudioSource
            if (!src || !src.audio) return 0
            return src.audio.muted ? 0 : Math.max(0.01, src.audio.volume)
        }
        if (_currentType === "brightness") return brtValue
        if (_currentType === "kbdbrt") return kbdBrtValue
        return _currentValue
    }
    readonly property int livePercent: Math.round(Math.max(0, liveValue) * 100)
    readonly property bool isMuted: (_currentType === "volume"
        && Pipewire.defaultAudioSink
        && Pipewire.defaultAudioSink.audio
        && Pipewire.defaultAudioSink.audio.muted)
        || (_currentType === "mic"
        && Pipewire.defaultAudioSource
        && Pipewire.defaultAudioSource.audio
        && Pipewire.defaultAudioSource.audio.muted)

    Timer {
        id: _bootGuard
        interval: 900
        repeat:   false
        running:  true
        onTriggered: {
            root._ready = true
            root._brtReady = true
        }
    }

    PwObjectTracker {
        objects: {
            var arr = []
            if (Pipewire.defaultAudioSink) arr.push(Pipewire.defaultAudioSink)
            if (Pipewire.defaultAudioSource) arr.push(Pipewire.defaultAudioSource)
            return arr
        }
    }

    Connections {
        target: Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.audio : null
        function onVolumeChanged() {
            if (!root._ready || root.blocked || root.batteryShowing || AudioFeedback.suppressed) return
            var sink = Pipewire.defaultAudioSink
            if (sink && sink.audio && sink.audio.muted && sink.audio.volume > 0) {
                sink.audio.muted = false
            }
            root._showVolume()
        }
        function onMutedChanged() {
            if (!root._ready || root.blocked || root.batteryShowing || AudioFeedback.suppressed) return
            root._showVolume()
        }
    }

    Connections {
        target: Pipewire.defaultAudioSource ? Pipewire.defaultAudioSource.audio : null
        function onMutedChanged() {
            if (!root._ready || root.blocked || root.batteryShowing) return
            root._showMic()
        }
    }

    onBlockedChanged: if (blocked) { root._visible = false; _hideTimer.stop() }
    Connections {
        target: AudioFeedback
        function onSuppressedChanged() {
            if (AudioFeedback.suppressed && root._currentType === "volume") {
                root._visible = false
                _hideTimer.stop()
            }
        }
    }

    function _showVolume() {
        if (AudioFeedback.suppressed) return
        var sink  = Pipewire.defaultAudioSink
        var desc  = sink && sink.properties ? sink.properties["node.description"] || "" : ""
        var muted = sink && sink.audio ? sink.audio.muted : false
        var vol   = sink && sink.audio ? sink.audio.volume : 0
        _currentType  = "volume"
        _currentValue = muted ? 0.0 : vol
        _currentLabel = desc || (sink ? sink.name : "") || I18n.tr("Volume")
        _currentFill  = Theme.isLight ? "#1c1c1e" : "#ffffff"
        _currentIconL = "volume/audio-volume-1.svg"
        _currentIconH = "volume/audio-volume-3.svg"
        _currentSteps = 20
        _trigger()
    }

    function _showMic() {
        var src   = Pipewire.defaultAudioSource
        var desc  = src && src.properties ? src.properties["node.description"] || "" : ""
        var muted = src && src.audio ? src.audio.muted : false
        var vol   = src && src.audio ? src.audio.volume : 1.0
        _currentType  = "mic"
        _currentValue = muted ? 0.0 : vol
        _currentLabel = desc || I18n.tr("Microphone")
        _currentFill  = muted ? "#FF453A" : (Theme.isLight ? "#1c1c1e" : "#ffffff")
        _currentIconL = "notch/mic-off.svg"
        _currentIconH = "notch/mic.svg"
        _currentSteps = 16
        _trigger()
    }

    onBrtValueChanged: {
        root._brtChangedNow = true
        Qt.callLater(function() { root._brtChangedNow = false })
        root.islandBrtValue = BrightnessController.lastChangeAutomatic ? -1 : root.brtValue
        root._showBrightness()
    }
    // A key press at either end of the range changes nothing, but macOS still shows the HUD.
    Connections {
        target: BrightnessController
        function onKeyPressed() {
            // Nothing changed, so the island has not been told: offer it the value again.
            if (!root._brtChangedNow) { root.islandBrtValue = -1; root.islandBrtValue = root.brtValue }
            root._showBrightness()
        }
    }

    function _showBrightness() {
        if (!root._brtReady || root.blocked || root.batteryShowing || BrightnessController.lastChangeAutomatic) return
        _currentType  = "brightness"
        _currentValue = root.brtValue
        _currentLabel = I18n.tr("Luminosité")
        _currentFill  = Theme.isLight ? "#1c1c1e" : "#ffffff"
        _currentIconL = "sun-small.svg"
        _currentIconH = "sun-huge.svg"
        _currentSteps = 24
        _trigger()
    }

    onKbdBrtValueChanged: {
        if (!root._kbdReady || root.blocked || root.batteryShowing) return
        _currentType  = "kbdbrt"
        _currentValue = root.kbdBrtValue
        _currentLabel = I18n.tr("Luminosité clavier")
        _currentFill  = Theme.isLight ? "#1c1c1e" : "#ffffff"
        _currentIconL = "brightness/display-brightness-off-symbolic.svg"
        _currentIconH = "brightness/display-brightness-symbolic.svg"
        _currentSteps = 3
        _trigger()
    }

    function _trigger() {
        _hideTimer.restart()
        _panelLoader.active = true
        _visible = true
    }

    Process {
        id: _kbdInitProc
        command: ["sh", "-c", "name=$(ls /sys/class/leds/ | grep -i kbd | head -1); [ -n \"$name\" ] && echo \"$name\" && [ -e \"/sys/class/leds/$name/brightness_hw_changed\" ] && echo key"]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n")
                if (lines[0] === "") return
                const folder = "/sys/class/leds/" + lines[0]
                root._kbdNotifies = lines[1] === "key"
                root._kbdMaxPath  = folder + "/max_brightness"
                root._kbdPath     = folder + "/brightness"
                root._kbdFound    = true
            }
        }
    }

    property bool _kbdNotifies: false
    property real _kbdMax: 0
    function _readKbd() {
        const v = parseFloat(_kbdValue.text()) / root._kbdMax
        if (!(root._kbdMax > 0) || isNaN(v)) return
        if (root._lastKbdValue < 0) {
            root._lastKbdValue = v
            root.kbdBrtValue = v
        } else if (Math.abs(v - root._lastKbdValue) > 0.01) {
            root._kbdReady = true
            root._lastKbdValue = v
            root.kbdBrtValue = v
        }
    }

    FileView {
        path: root._kbdMaxPath
        printErrors: false
        onLoaded: { root._kbdMax = parseFloat(text()) || 0; root._readKbd() }
    }

    FileView {
        id: _kbdValue
        path: root._kbdPath
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root._readKbd()
    }

    // Reading this file fails until the key is first used; only its changes matter.
    // A light without it gets no HUD: that would take polling.
    FileView {
        path: root._kbdNotifies ? root._kbdPath.replace(/brightness$/, "brightness_hw_changed") : ""
        preload: false
        printErrors: false
        watchChanges: true
        onFileChanged: _kbdValue.reload()
    }

    Component.onCompleted: {
        _kbdInitProc.running = true
        BrightnessController.refresh()
    }

    Timer {
        id: _hideTimer
        interval: 2200
        repeat:   false
        onTriggered: root._visible = false
    }

    Loader {
        id: _panelLoader
        active: false
        asynchronous: !root._visible
        sourceComponent: Component {
            PanelWindow {
                id: osdWin
    Binding on visible { when: Startup.Gate.pending; value: false }

                visible:osdPresence.present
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

                WlrLayershell.namespace:     "quickshell:osd"
                WlrLayershell.layer:         WlrLayer.Top
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                color:         "transparent"
                exclusiveZone: -1
                mask:          Region {}
                BackgroundEffect.blurRegion: Region { item: pill }

                anchors {
                    top:   true
                    right: true
                }

                implicitWidth:  360
                implicitHeight: 112

                Item {
                    id: pill
                    width:  336
                    height: 68
                    anchors.top:         parent.top
                    anchors.right:       parent.right
                    anchors.topMargin:   40
                    anchors.rightMargin: 14

                    opacity: root._visible ? 1.0 : 0.0
                    scale:   root._visible ? 1.0 : 0.96

                    Behavior on opacity {
                        NumberAnimation {
                            duration: 85
                            easing.type: Easing.OutCubic
                        }
                    }
                    Behavior on scale {
                        NumberAnimation {
                            duration: 95
                            easing.type: Easing.OutCubic
                        }
                    }

                    transformOrigin: Item.TopRight

                    // Clean translucent Apple Liquid Glass pill; live window refraction + blur
                    // is rendered directly on the GPU by Hyprland's native hyprglass plugin.
                    Rectangle {
                        id: glassSurface
                        anchors.fill: parent
                        radius: 22
                        color: Theme.isLight
                            ? Qt.rgba(0.96, 0.96, 0.98, 0.34)
                            : Qt.rgba(0.08, 0.09, 0.11, 0.38)
                        border.width: 1
                        border.color: Theme.isLight
                            ? Qt.rgba(0.0, 0.0, 0.0, 0.14)
                            : Qt.rgba(1.0, 1.0, 1.0, 0.24)
                        antialiasing: true

                        // Subtle top inner specular sheen
                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 1
                            radius: 21
                            color: "transparent"
                            border.width: 1
                            border.color: Theme.isLight
                                ? Qt.rgba(1.0, 1.0, 1.0, 0.45)
                                : Qt.rgba(1.0, 1.0, 1.0, 0.08)
                            antialiasing: true
                        }
                    }

                    Item {
                        id: contentArea
                        anchors {
                            fill:         parent
                            leftMargin:   15
                            rightMargin:  15
                            topMargin:    10
                            bottomMargin: 9
                        }

                        readonly property color fgPrimary: Theme.isLight ? Qt.rgba(0.08, 0.09, 0.11, 0.94) : Qt.rgba(1.0, 1.0, 1.0, 0.95)
                        readonly property color fgMuted:   Theme.isLight ? Qt.rgba(0.10, 0.11, 0.14, 0.68) : Qt.rgba(1.0, 1.0, 1.0, 0.72)
                        readonly property color trackBg:   Theme.isLight ? Qt.rgba(0.0, 0.0, 0.0, 0.14)    : Qt.rgba(1.0, 1.0, 1.0, 0.20)
                        readonly property color fillCol:   Theme.isLight ? Qt.rgba(0.10, 0.11, 0.14, 0.92) : "#ffffff"

                        CFText {
                            id: _label
                            anchors.top:   parent.top
                            anchors.left:  parent.left
                            anchors.right: _pctText.left
                            anchors.rightMargin: 8
                            elide:          Text.ElideRight
                            text:           root._currentLabel
                            font.pixelSize: 13
                            font.weight:    Font.DemiBold
                            color:          contentArea.fgPrimary
                        }

                        CFText {
                            id: _pctText
                            anchors.top:   parent.top
                            anchors.right: parent.right
                            text: root.isMuted
                                ? I18n.tr("Muted")
                                : (root._currentType === "mic" ? I18n.tr("Active") : (root.livePercent + "%"))
                            font.pixelSize: 13
                            font.weight:    Font.Medium
                            color:          (root._currentType === "mic" && root.isMuted) ? "#FF453A" : contentArea.fgMuted
                        }

                        Item {
                            id: sliderRow
                            anchors.top:       _label.bottom
                            anchors.left:      parent.left
                            anchors.right:     parent.right
                            anchors.topMargin: 8
                            height: 16

                            CFVI {
                                id: iconLeft
                                anchors.left:           parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                icon:  root._currentIconL
                                size:  14
                                color: contentArea.fgMuted
                            }

                            CFVI {
                                id: iconRight
                                anchors.right:          parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                icon:  root._currentIconH
                                size:  17
                                color: contentArea.fgPrimary
                            }

                            Item {
                                id: trackArea
                                anchors.left:           iconLeft.right
                                anchors.right:          iconRight.left
                                anchors.leftMargin:     9
                                anchors.rightMargin:    9
                                anchors.verticalCenter: parent.verticalCenter
                                height: 6

                                Rectangle {
                                    anchors.fill: parent
                                    radius:       3
                                    color:        contentArea.trackBg
                                }

                                property real shown: Math.max(0.0, Math.min(1.0, root.liveValue))

                                Behavior on shown {
                                    NumberAnimation { duration: 75; easing.type: Easing.OutCubic }
                                }

                                Rectangle {
                                    anchors.left:   parent.left
                                    anchors.top:    parent.top
                                    anchors.bottom: parent.bottom
                                    radius:         3
                                    color:          (root._currentType === "mic" && root.isMuted) ? "#FF453A" : contentArea.fillCol
                                    width:          Math.max(parent.shown > 0.001 ? 6 : 0, parent.width * parent.shown)
                                }
                            }
                        }

                        Item {
                            id: notchesRow
                            anchors.top:         sliderRow.bottom
                            anchors.topMargin:   3
                            anchors.left:        sliderRow.left
                            anchors.leftMargin:  iconLeft.width + 9
                            anchors.right:       sliderRow.right
                            anchors.rightMargin: iconRight.width + 9
                            height:              6
                            visible:             root._currentType !== "kbdbrt"

                            function notchFrac(idx) {
                                var t = root._currentSteps > 0 ? (idx / root._currentSteps) : 0
                                if (root._currentType === "brightness") {
                                    var lo = 0.01
                                    var k  = 2.2
                                    return lo + (1.0 - lo) * ((Math.exp(k * t) - 1.0) / (Math.exp(k) - 1.0))
                                }
                                return t
                            }

                            Repeater {
                                model: root._currentSteps + 1
                                delegate: Rectangle {
                                    required property int index
                                    readonly property real frac: notchesRow.notchFrac(index)
                                    readonly property bool filled: root.liveValue >= (frac - 0.004) && (index > 0 || root.liveValue > 0.001)
                                    x:      Math.round(frac * (notchesRow.width - width))
                                    y:      1
                                    width:  1.5
                                    height: 4.5
                                    radius: 0.75
                                    color:  filled ? contentArea.fgPrimary : contentArea.trackBg

                                    Behavior on color {
                                        ColorAnimation { duration: 60 }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
