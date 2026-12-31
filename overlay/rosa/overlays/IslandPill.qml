import qs as PadUI
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick
import "../../island-shelf"
import QtQuick.Effects
import "../design"
import "../reusables"
import qs.rosa.services
import qs.services as Native

Item {
    id: pill
    ActivityData{id:eventData;kind:pill.flashing ? pill.flashKind:pill.kind;label:pill.flashText;fraction:pill.flashFraction;demo:pill.activityDemo;context:pill.activityContext;notification:pill.activityNotification}
    property var activityDemo:({})
    property var activityContext:({})
    property var activityNotification:({})
    readonly property bool newEvent:eventData.supported
    readonly property bool controllerNotice:newEvent && !!activityContext?.controller
    readonly property real controllerScale:Native.SettingsPreferences.accessibility.textScale
    property real controllerMaxWidth:600
    Loader {
        anchors.fill:parent
        active:pill.controllerNotice
        sourceComponent:PadUI.ControllerBanner {
            objectName:"controller-compact"
            activity:pill.activityContext
        }
    }
    readonly property color eventTint:eventData.value.color || "white"
    ActivitySurface{id:eventSurface;objectName:'activity-compact';interactive:false;anchors.centerIn:parent;activity:eventData.value;width:pill.width;height:pill.height;visible:pill.newEvent && !pill.controllerNotice;onAction:(name,value)=>eventData.action(name)}

    property color tint: Colors.accent
    property string kind: ""
    property string flashKind: ""
    property string flashGlyph: ""
    property string flashText: ""
    property real flashFraction: -1
    property string clipImage: ""
    property bool miniMedia: false
    property color mediaTint: Colors.accent
    property int stacked: 0
    property real maxWidth: 0

    readonly property Item markItem: mark
    readonly property Item artItem: miniArt
    property real markVeil: 1
    property real artVeil: 1

    readonly property bool flashing: pill.flashKind !== ""
    readonly property bool deskFlash: pill.flashKind === "desk"
    readonly property bool osdFlash: pill.flashKind === "osd"
    readonly property bool notifFlash: pill.flashKind === "notif"
    readonly property bool thumbFlash:
        (pill.flashKind === "clip" || pill.flashKind === "shot") && pill.clipImage !== ""

    readonly property bool compactMedia: pill.miniMedia && !pill.flashing && pill.kind !== "voice"
    readonly property int inner: Math.max(12, pill.height - 8)

    implicitHeight: height

    SystemClock { id: tick; precision: SystemClock.Minutes }

    readonly property int crabIdleSec: 90
    property bool userIdle: false
    readonly property bool crabOn: (IslandBus.crabDemo || (IslandConfig.s("interactionPreset")!=="droppy" && pill.userIdle && (pill.kind==="" || pill.kind==="clock"))) && pill.visible && !pill.flashing
                                   && !Stage.gaming && !Idle.screenOff && !IslandBus.locked
    readonly property bool hideClock: !IslandConfig.on("clock") || pill.kind === "voice" || pill.flashing || pill.crabOn || pill.persistentIndicator

    IdleMonitor {
        enabled: !IslandBus.locked
        timeout: pill.crabIdleSec
        respectInhibitors: true
        onIsIdleChanged: pill.userIdle = isIdle
    }

    TextMetrics {
        id: clockEm
        font.family: "SF Pro Text"
        font.features: { "tnum": 1 }
        font.pixelSize: 13
        font.weight: Font.DemiBold
        text: "00:00"
    }

    TextMetrics {
        id: textEm
        font.family: "SF Pro Text"
        font.features: { "tnum": 1 }
        font.pixelSize: 13
        font.weight: Font.DemiBold
        text: pill.flashText
    }

    TextMetrics {
        id: pctEm
        font.family: "SF Pro Text"
        font.features: { "tnum": 1 }
        font.pixelSize: 12
        font.weight: Font.DemiBold
        text: "100%"
    }

    readonly property bool keysFlash: pill.flashKind === "keys"

    TextMetrics {
        id: langEm
        font.family: "SF Pro Text"
        font.features: { "tnum": 1 }
        font.pixelSize: 12
        font.weight: Font.Bold
        font.letterSpacing: 1.2
        text: "WW"
    }

    readonly property var keyCodes: Keyboard.codes.length > 0 ? Keyboard.codes
                                                              : [pill.flashText]
    readonly property int keyGap: 14
    readonly property real keysW:
        pill.keyCodes.length * langEm.width + (pill.keyCodes.length - 1) * pill.keyGap + 4

    readonly property int meterW: Feedback.channel === "source" ? 58 : 0
    readonly property bool hasMeter: pill.osdFlash && pill.flashFraction >= 0

    readonly property real capText: 300
    readonly property real textW: Math.min(textEm.width + 2, pill.capText)

    readonly property var deskList:
        Hyprland.workspaces ? Hyprland.workspaces.values : []
    readonly property int deskCount: pill.deskList.length
    readonly property int dotW: 6
    readonly property int dotGap: 12
    readonly property real desksW: pill.deskCount > 0
        ? pill.deskCount * pill.dotW + (pill.deskCount - 1) * pill.dotGap
        : 0

    readonly property real markW: pill.inner

    readonly property int split: 22
    readonly property real pctW: pctEm.width * 1.06

    readonly property bool pctOnly:
        pill.osdFlash && pill.flashFraction >= 0
        && pill.flashText === Feedback.percent(pill.flashFraction)

    readonly property bool hasStack: pill.flashing && pill.stacked > 0
    readonly property real stackW:
        pill.hasStack ? Math.round(pill.inner * 0.86) : 0

    readonly property real eventW: {
        if (!pill.flashing)
            return 0;
        let w;
        if (pill.deskFlash) {
            w = pill.desksW + 20;
        } else {
            w = pill.keysFlash ? 0 : pill.markW + pill.split;
            if (pill.keysFlash)
                w += pill.keysW;
            else if (!pill.pctOnly)
                w += pill.textW;
            if (pill.hasMeter)
                w += (pill.pctOnly ? 0 : 10) + pill.meterW + 10 + pill.pctW;
        }
        if (pill.hasStack)
            w += 8 + pill.stackW;
        return w;
    }

    readonly property int sideRoom:
        pill.miniMedia ? Math.round(pill.inner + 8) : 0

    readonly property bool persistentIndicator:!pill.flashing && !pill.miniMedia && pill.kind!=="voice" && ["timer","alarm","record","print","task","download","launch","media","shot","clip","fail","done"].includes(pill.kind)
    readonly property string persistentLabel: {
        if(pill.kind==="record" && Native.CaptureState.recording)return Native.CaptureState.recordTime;
        if(pill.kind!=="timer" || !Timers.soonest)return "";
        const seconds=Math.max(0,Math.ceil(Timers.left(Timers.soonest)));
        return Math.floor(seconds/60)+":"+String(seconds%60).padStart(2,"0");
    }
    TextMetrics{id:persistentEm;font.family:"SF Pro Text";font.pixelSize:13;font.weight:Font.DemiBold;text:pill.persistentLabel}
    readonly property real coreW:Math.max(pill.hideClock && !IslandConfig.s("reserveClockSpace") ? 0:clockEm.width,pill.eventW,pill.persistentIndicator ? pill.inner+(pill.persistentLabel ? 9+persistentEm.width:0):0)

    implicitWidth: pill.controllerNotice ? Math.min(pill.controllerMaxWidth,Math.round(
        Math.max(450,Math.min(585,341+(pill.activityContext.title || "").length*9.3))*pill.controllerScale)) :
        pill.newEvent ? eventSurface.preferredCompactWidth:pill.kind === "voice" ? voice.implicitWidth + 12 : pill.coreW + pill.sideRoom * 2 + (pill.compactMedia ? 14 : 24)
    VoiceView { id:voice; anchors.centerIn:parent; visible:pill.kind === "voice"; keepWave:pill.kind === "voice" && !!pill.Window.window?.visible; width:Math.max(24,pill.width-Math.max(0,pill.height-20)); height:Math.min(implicitHeight,pill.height) }

    readonly property real textRoom: {
        if (pill.maxWidth <= 0)
            return pill.textW;
        let room = pill.maxWidth - 24 - pill.sideRoom * 2 - pill.markW - pill.split;
        if (pill.hasMeter && !pill.pctOnly)
            room -= 10 + pill.meterW + 10 + pill.pctW;
        if (pill.hasStack)
            room -= 8 + pill.stackW;
        return Math.max(16, Math.min(pill.textW, room));
    }

    Row {
        anchors.centerIn:parent;spacing:9
        visible:!pill.newEvent && pill.persistentIndicator
        ShelfIcon{anchors.verticalCenter:parent.verticalCenter;size:Math.min(16,pill.inner);color:pill.tint;icon:"notch/"+({timer:"clock",alarm:"bell",record:"video",print:"file-text",task:"check-circle",download:"download",launch:"external-link",media:"music",shot:"camera",clip:"clipboard",fail:"x",done:"check"}[pill.kind] || "bell")+".svg"}
        Text{visible:!!pill.persistentLabel;text:pill.persistentLabel;color:pill.tint;font.family:"SF Pro Text";font.pixelSize:13;font.weight:Font.DemiBold;font.features:({tnum:1})}
    }
    SequentialAnimation {
        id: pop
        NumberAnimation {
            target: mark; property: "scale"
            to: 1.2; duration: 110
            easing.type: Easing.OutBack; easing.overshoot: 2.4
        }
        NumberAnimation {
            target: mark; property: "scale"
            to: 1.0; duration: 240
            easing.type: Easing.OutCubic
        }
    }

    onFlashTextChanged: if (pill.flashing && !pill.osdFlash) pop.restart()
    onFlashKindChanged: {
        if (pill.notifFlash)
            sweep.restart();
    }

    Item {
        visible:!pill.newEvent
        anchors.fill: parent

        Item {
            id: fill

            readonly property real frac:
                Math.max(0, Math.min(1, pill.flashFraction))
            readonly property bool on: pill.osdFlash && pill.flashFraction >= 0

            x: -(pill.maxWidth - pill.width) / 2
            width: pill.maxWidth
            height: pill.height
            anchors.verticalCenter: parent.verticalCenter

            opacity: fill.on ? 1 : 0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

            MorphSpring {
                id: front
                springBack: true
                response: 0.72
                damping: 0.9
                epsilon: 0.2
                target: fill.frac * fill.width
            }

            property real slosh: 0
            FrameAnimation {
                running: fill.visible
                onTriggered: {
                    const want = Math.min(4.5, Math.abs(front.velocity) / 110);
                    const k = want > fill.slosh ? 1 - Math.exp(-frameTime * 5) : 1 - Math.exp(-frameTime * 1.6);
                    fill.slosh += (want - fill.slosh) * k;
                }
            }

            property real phase: 0
            NumberAnimation on phase {
                running: fill.visible
                loops: Animation.Infinite
                paused: running && Stage.gaming
                from: 0; to: Math.PI * 2
                duration: 2800
            }

            readonly property real amp: 0.9 + fill.slosh
            Water {
                anchors.fill: parent
                axis: 1
                level: Math.max(0, front.value)
                phase1: fill.phase
                amp1: fill.amp
                waves1: 0.85
                nearColor: pill.tint
                nearAlpha: 0.42
                farColor: pill.tint
                farAlpha: 0.16
                crestColor: Qt.lighter(pill.tint, 1.35)
                crestAlpha: 0.9
                crestWidth: 1.6
            }
        }

        Rectangle {
            id: sweep

            readonly property real span: Math.max(60, pill.maxWidth * 0.55)

            width: sweep.span
            height: pill.height
            anchors.verticalCenter: parent.verticalCenter
            opacity: 0
            visible: opacity > 0.01

            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 0.5; color: Colors.alpha(pill.tint, 0.3) }
                GradientStop { position: 1.0; color: "transparent" }
            }

            function restart() { run.restart(); }

            SequentialAnimation {
                id: run
                ParallelAnimation {
                    NumberAnimation {
                        target: sweep; property: "x"
                        from: -(pill.maxWidth - pill.width) / 2 - sweep.span
                        to: (pill.maxWidth + pill.width) / 2
                        duration: 620
                        easing.type: Easing.Bezier
                        easing.bezierCurve: Motion.isleContent
                    }
                    SequentialAnimation {
                        NumberAnimation {
                            target: sweep; property: "opacity"
                            to: 1; duration: 160
                        }
                        PauseAnimation { duration: 180 }
                        NumberAnimation {
                            target: sweep; property: "opacity"
                            to: 0; duration: 280
                        }
                    }
                }
            }
        }

        Item {
            id: middle
            visible:pill.kind !== "voice"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            width: pill.coreW
            height: pill.height

            Behavior on width {
                NumberAnimation {
                    duration: Motion.isleContentMs
                    easing.type: Easing.Bezier
                    easing.bezierCurve: Motion.isleContent
                }
            }

            RollText {
                id: clockText
                anchors.horizontalCenter: parent.horizontalCenter
                y: pill.flashing ? -height : pill.crabOn ? parent.height : Math.round((parent.height - height) / 2)
                text: Native.ShellConfig.clockText(tick.date)
                color: Colors.fg
                family: Fonts.mono
                pixelSize: 13
                weight: Font.DemiBold
                opacity: pill.hideClock ? 0 : 1
                scale: pill.hideClock ? 0.86 : 1

                layer.enabled: IslandConfig.s("blurSwap") && opacity < 0.99 && opacity > 0.01
                layer.smooth: true
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blurMax: 16
                    blur: Math.min(1, (1 - clockText.opacity) * 1.4)
                }

                Behavior on y {
                    SequentialAnimation {
                        PauseAnimation {
                            duration: pill.hideClock ? 0 : Motion.isleRevealDelay
                        }
                        NumberAnimation {
                            duration: pill.hideClock ? Motion.isleHideMs
                                                    : Motion.isleRevealMs
                            easing.type: Easing.Bezier
                            easing.bezierCurve: Motion.isleContent
                        }
                    }
                }
                Behavior on opacity {
                    SequentialAnimation {
                        PauseAnimation {
                            duration: pill.hideClock ? 0 : Motion.isleRevealDelay
                        }
                        NumberAnimation {
                            duration: pill.hideClock ? Motion.isleHideMs
                                                    : Motion.isleRevealMs
                        }
                    }
                }
                Behavior on scale {
                    SequentialAnimation {
                        PauseAnimation {
                            duration: pill.hideClock ? 0 : Motion.isleRevealDelay
                        }
                        NumberAnimation {
                            duration: pill.hideClock ? Motion.isleHideMs
                                                    : Motion.isleRevealMs
                            easing.type: Easing.Bezier
                            easing.bezierCurve: Motion.isleContent
                        }
                    }
                }
            }

            IslandCrab {
                id: crab
                anchors.horizontalCenter: parent.horizontalCenter
                p: Math.max(2, Math.floor(pill.inner / 9))
                y: Math.round((parent.height - height) / 2) + (pill.crabOn ? 0 : -6)
                body: Colors.accent
                eye: Colors.bg
                opacity: pill.crabOn ? 1 : 0
                visible: opacity > 0.01
                running: pill.crabOn && opacity > 0.99
                dancing: pill.miniMedia

                Behavior on opacity {
                    SequentialAnimation {
                        PauseAnimation { duration: pill.crabOn ? Motion.isleRevealDelay + 120 : 0 }
                        NumberAnimation { duration: pill.crabOn ? 420 : 140; easing.type: Easing.OutCubic }
                    }
                }
                Behavior on y {
                    SequentialAnimation {
                        PauseAnimation { duration: pill.crabOn ? Motion.isleRevealDelay + 120 : 0 }
                        NumberAnimation { duration: pill.crabOn ? 420 : 140; easing.type: Easing.OutBack }
                    }
                }
            }

            Item {
                id: eventRow
                anchors.horizontalCenter: parent.horizontalCenter
                width: pill.maxWidth > 0
                    ? Math.min(pill.eventW,
                               Math.max(0, pill.maxWidth - 24 - pill.sideRoom * 2))
                    : pill.eventW
                height: pill.inner
                y: pill.flashing ? Math.round((parent.height - height) / 2)
                                 : parent.height
                opacity: pill.flashing ? 1 : 0
                scale: pill.flashing ? 1 : 0.86

                layer.enabled: IslandConfig.s("blurSwap") && opacity < 0.99
                layer.smooth: true
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blurMax: 16
                    blur: Math.min(1, (1 - eventRow.opacity) * 1.4)
                }

                Behavior on y {
                    SequentialAnimation {
                        PauseAnimation {
                            duration: pill.flashing ? Motion.isleRevealDelay : 0
                        }
                        NumberAnimation {
                            duration: pill.flashing ? Motion.isleRevealMs
                                                    : Motion.isleHideMs
                            easing.type: Easing.Bezier
                            easing.bezierCurve: Motion.isleContent
                        }
                    }
                }
                Behavior on opacity {
                    SequentialAnimation {
                        PauseAnimation {
                            duration: pill.flashing ? Motion.isleRevealDelay : 0
                        }
                        NumberAnimation {
                            duration: pill.flashing ? Motion.isleRevealMs
                                                    : Motion.isleHideMs
                        }
                    }
                }
                Behavior on scale {
                    SequentialAnimation {
                        PauseAnimation {
                            duration: pill.flashing ? Motion.isleRevealDelay : 0
                        }
                        NumberAnimation {
                            duration: pill.flashing ? Motion.isleRevealMs
                                                    : Motion.isleHideMs
                            easing.type: Easing.Bezier
                            easing.bezierCurve: Motion.isleContent
                        }
                    }
                }

                Item {
                    id: mark
                    opacity: pill.markVeil
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !pill.deskFlash && !pill.keysFlash
                    width: visible ? pill.markW : 0
                    height: pill.inner

                    ClippingRectangle {
                        anchors.fill: parent
                        visible: pill.thumbFlash
                        radius: Math.round(height * 0.3)
                        color: Colors.alpha(pill.tint, 0.22)

                        Image {
                            anchors.fill: parent
                            source: pill.thumbFlash ? pill.clipImage : ""
                            sourceSize.width: 64
                            sourceSize.height: 64
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: false
                        }
                    }

                    ShelfIcon {
                        anchors.centerIn: parent
                        visible: !pill.thumbFlash
                        icon: "notch/"+({timer:"clock",alarm:"bell",record:"video",bt:"bluetooth",btoff:"bluetooth",peri:"battery",power:"battery-charging",low:"battery",net:"wifi",vpn:"shield",print:"file-text",clip:"clipboard",keys:"command",desk:"monitor",route:"headphones",focus:"moon",cmd:"terminal",cmdfail:"alert-triangle",task:"check-circle",taskfail:"alert-triangle",shot:"camera",fail:"x",done:"check",gta:"target",rain:"cloud-rain",snow:"cloud-snow",call:"phone",launch:"external-link",download:"download",remind:"bell",sys:"cpu",weather:"cloud"}[pill.flashKind] || "bell")+".svg"
                        color:pill.tint
                        size:Math.min(16,pill.inner)
                    }
                }

                Row {
                    id: tailRow
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8
                    visible: !pill.deskFlash

                Marquee {
                    id: label
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !pill.deskFlash && !pill.pctOnly
                             && pill.flashKind !== "keys" && text !== ""
                    width: visible ? pill.textRoom : 0
                    height: pill.inner
                    text: pill.flashText
                    color: Colors.fg
                    align: Text.AlignRight
                    family: Fonts.display
                    pixelSize: 13
                    weight: Font.DemiBold
                    speed: 38
                    hold: 900
                    fade: 14
                    gap: 34
                    running: pill.flashing

                    Behavior on width {
                        NumberAnimation {
                            duration: Motion.isleContentMs
                            easing.type: Easing.Bezier
                            easing.bezierCurve: Motion.isleContent
                        }
                    }
                }

                Item {
                    id: stack

                    anchors.verticalCenter: parent.verticalCenter
                    visible: pill.hasStack
                    width: visible ? pill.stackW : 0
                    height: pill.stackW
                    opacity: pill.hasStack ? 1 : 0
                    scale: pill.hasStack ? 1 : 0.6

                    Behavior on opacity {
                        NumberAnimation { duration: Motion.isleRevealMs }
                    }
                    Behavior on scale {
                        NumberAnimation {
                            duration: Motion.isleRevealMs
                            easing.type: Easing.OutBack
                            easing.overshoot: 1.8
                        }
                    }

                    Rectangle {
                        id: stackDisc
                        anchors.fill: parent
                        radius: height / 2
                        antialiasing: true
                        color: Colors.alpha(Colors.fgDim, 0.20)

                        Text {
                            anchors.centerIn: parent
                            text: I18n.tr("+") + pill.stacked
                            color: Colors.fgDim
                            font.family: "SF Pro Text"
                            font.features: { "tnum": 1 }
                            font.pixelSize: Math.max(8, Math.round(parent.height * 0.5))
                            font.weight: Font.Bold
                        }
                    }

                    SequentialAnimation {
                        id: stackPop
                        NumberAnimation {
                            target: stackDisc; property: "scale"
                            to: 1.28; duration: 120
                            easing.type: Easing.OutBack; easing.overshoot: 2.6
                        }
                        NumberAnimation {
                            target: stackDisc; property: "scale"
                            to: 1.0; duration: 260
                            easing.type: Easing.OutCubic
                        }
                    }

                    Connections {
                        target: pill
                        function onStackedChanged() {
                            if (pill.stacked > 0)
                                stackPop.restart();
                        }
                    }
                }
                }
            }
        }

        Item {
            id: miniArt
            anchors.left: parent.left
            anchors.leftMargin: pill.compactMedia ? 6 : 6
            anchors.verticalCenter: parent.verticalCenter
            width: pill.inner
            height: width
            opacity: pill.miniMedia ? 1 : 0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration:Motion.isleHideMs } }
            ShelfRoundedSurface {
                id: record;objectName:"compact-record-mask";antialiasing:true
                anchors.fill:parent
                opacity:pill.artVeil
                radius:width/2
                color:Colors.alpha(pill.mediaTint,0.28)

                Image {
                    id:miniCoverArt;objectName:"compact-media-art"
                RotationAnimator on rotation {
                    from:0;to:360;duration:14000;loops:Animation.Infinite
                    running:miniArt.visible && pill.miniMedia && !Native.SettingsPreferences.accessibility.reduceMotion
                    paused:running && (!Media.playing || Stage.gaming)
                }
                    anchors.fill:parent
                    visible:Media.art!==""
                    source:Media.art
                    fillMode:Image.PreserveAspectCrop
                    asynchronous:true;cache:true;smooth:true;mipmap:true
                    sourceSize:Qt.size(Math.max(96,Math.ceil(width*Screen.devicePixelRatio*4)),Math.max(96,Math.ceil(height*Screen.devicePixelRatio*4)))
                }
                ShelfIcon {
                    objectName:"compact-media-fallback"
                    anchors.centerIn:parent;visible:miniCoverArt.status!==Image.Ready
                    icon:"notch/music.svg";color:pill.mediaTint
                    size:Math.max(8,parent.width*.6)
                }
                Rectangle {
                    anchors.centerIn:parent;width:3;height:width;radius:width/2
                    color:"#c0000000";border.width:.5;border.color:"#70ffffff"
                }
            }
        }

        IslandBars {
            id: miniBars

            anchors.right: parent.right
            anchors.rightMargin: pill.compactMedia ? 6 : 8
            anchors.verticalCenter: parent.verticalCenter
            width: pill.inner
            height: Math.round(pill.inner * 0.8)
            tint: pill.mediaTint
            live: pill.miniMedia
            opacity: pill.miniMedia ? 1 : 0
            scale: pill.miniMedia ? 1 : 0.5
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation {
                    duration: pill.miniMedia ? Motion.isleRevealMs + 80 : Motion.isleHideMs
                    easing.type: Easing.Bezier
                    easing.bezierCurve: Motion.isleContent
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: pill.miniMedia ? Motion.isleRevealMs + 80 : Motion.isleHideMs
                    easing.type: Easing.OutBack
                    easing.overshoot: 1.6
                }
            }
        }
    }
}
