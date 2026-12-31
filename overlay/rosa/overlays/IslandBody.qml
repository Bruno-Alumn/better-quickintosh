import "IslandKinds.js" as IslandKinds
import qs as PadUI
import qs.services as PadServices
import Quickshell
import Quickshell.Widgets
import QtQuick
import "../../island-shelf"
import QtQuick.Effects
import "../design"
import "cards"
import "../reusables"
import qs.rosa.services

Item {
    id: body
    property var activityContext:null
    ActivityData{id:eventData;kind:body.kind;label:body.kind==='notif' ? body.notifSummary:body.kind==='clip' ? body.clipText:body.headline;context:body.activityContext || ({title:body.cmd.line || '',result:body.cmd.ok===false ? 'bad':'ok'});fraction:body.fraction;demo:body.demo;notification:({title:body.notifSummary,appName:body.notifApp,body:body.notifBody,image:body.notifImage,icon:body.notifIcon,count:body.notifCount,messages:body.notifMsgs,canReply:!!body.notifLive && body.notifLive.hasInlineReply})}


    property string kind: ""
    property color tint: Colors.accent
    property bool wide: false
    property bool big: false
    property string notifSummary: ""
    property string notifBody: ""
    property string notifApp: ""
    property string notifImage: ""
    property string notifIcon: ""
    property int notifCount: 1
    property var notifMsgs: []
    readonly property real want: card.item && card.item.wantH !== undefined ? card.item.wantH : 0
    property var notifLive: null
    property string clipText: ""
    property var demo: ({})
    property var cmd: ({})
    property string shotPath: ""
    property bool shotPresented:false
    onKindChanged:if(IslandKinds.passing.includes(body.kind))body.shotPresented=true

    signal dismissed()
    signal notifReply(bool on)
    signal notifDone()

    readonly property string headline: {
        switch (body.kind) {
        case "alarm":  return I18n.t("isle.alarm");
        case "remind": return Reminders.ringing ? Reminders.ringing.title : "";
        case "record": return Recorder.clock;
        case "osd":    return Feedback.label !== "" ? Feedback.label
                                                    : Feedback.percent(Feedback.value);
        case "notif":  return body.notifSummary;
        case "timer":  return Timers.soonest ? Timers.clock(Timers.left(Timers.soonest))
                                             : "";
        case "media":  return Media.title !== "" ? Media.title : Media.label;
        case "clock":  return IslandConfig.on("clock") ? PadServices.ShellConfig.clockText(clockTick.date) : "";
        case "bt":     return Bt.connectedCount > 0 ? Bt.label(Bt.primary)
                                                    : I18n.t("isle.bt.gone");
        case "peri":   return Peripherals.model !== "" ? Peripherals.model
                                                       : I18n.t("isle.src.peri");
        case "power":  return Power.percent + "%";
        case "net":    return Network.wired ? (Network.wiredName !== "" ? Network.wiredName
                                                                        : I18n.t("isle.net.cable"))
                              : Network.connected ? Network.ssid
                                                  : I18n.t("isle.net.gone");
        case "vpn":    return Vpn.up ? Vpn.iface : I18n.t("isle.vpn.off");
        case "print":  return I18n.t("isle.src.print");
        }
        return "";
    }

    readonly property real fraction: {
        switch (body.kind) {
        case "osd":    return Feedback.showBar ? Feedback.value : -1;
        case "timer":  return Timers.soonest ? Timers.progress(Timers.soonest) : -1;
        case "media":  return Media.hasPosition ? Media.progress : -1;
        case "power":  return Power.fraction;
        case "peri":   return Peripherals.percent / 100;
        }
        return -1;
    }

    SystemClock { id: clockTick; precision: SystemClock.Minutes }

    readonly property Item heroItem:
        card.item && card.status === Loader.Ready && card.item.hero ? card.item.hero : null
    readonly property bool cardReady: card.status === Loader.Ready && card.item !== null
    readonly property real heroRadius:
        card.item && card.item.heroRadius !== undefined ? card.item.heroRadius : -1

    property bool alive: false

    onWideChanged: {
        if (body.wide) {
            if(!IslandKinds.passing.includes(body.kind))body.shotPresented=false;
            unmount.stop();
            body.alive = true;
        } else {
            unmount.restart();
        }
    }

    Timer {
        id: unmount
        interval: 360
        onTriggered: body.alive = false
    }

    Loader {
        id: card

        anchors.fill: parent
        active: body.alive || body.kind === "osd"
        asynchronous: body.kind !== "osd"

        opacity: body.wide ? 1 : 0
        scale: body.wide ? 1 : 0.94
        visible: opacity > 0.01 && !(body.shotPresented && !body.wide)

        readonly property real haze: (1 - card.opacity) * 0.5

        layer.enabled: body.kind !== "osd" && card.haze > 0.004
        layer.smooth: true
        layer.effect: MultiEffect {
            blurEnabled: true
            blurMax: 24
            blur: card.haze
        }

        transform: Translate {
            y: body.wide ? 0 : 7
            Behavior on y {
                SequentialAnimation {
                    PauseAnimation {
                        duration: body.wide && body.kind !== "osd" ? Motion.isleRevealDelay : 0
                    }
                    NumberAnimation {
                        duration: body.kind === "osd" ? Motion.instant : body.wide ? Motion.isleRevealMs : Motion.isleHideMs
                        easing.type: Easing.Bezier
                        easing.bezierCurve: Motion.isleContent
                    }
                }
            }
        }

        Behavior on opacity {
            SequentialAnimation {
                PauseAnimation {
                    duration: body.wide && body.kind !== "osd" ? Motion.isleRevealDelay : 0
                }
                NumberAnimation {
                    duration: body.kind === "osd" ? Motion.instant : body.wide ? Motion.isleRevealMs : Motion.isleHideMs
                    easing.type: Easing.Bezier
                    easing.bezierCurve: Motion.isleContent
                }
            }
        }
        Behavior on scale {
            SequentialAnimation {
                PauseAnimation {
                    duration: body.wide && body.kind !== "osd" ? Motion.isleRevealDelay : 0
                }
                NumberAnimation {
                    duration: body.kind === "osd" ? Motion.instant : body.wide ? Motion.isleRevealMs : Motion.isleHideMs
                    easing.type: Easing.Bezier
                    easing.bezierCurve: Motion.isleContent
                }
            }
        }

        sourceComponent: {
            if(body.kind==="peri" && body.activityContext?.controller) return gamepadCard
            if(eventData.supported)return newEventCard;
            switch (body.kind) {
            case "media":  return mediaCard;
            case "voice":  return voiceCard;
            case "shot":   return shotCard;
            }
            return null;
        }
    }

    Component {
        id: gamepadCard
        PadUI.ControllerActivity { activity:body.activityContext; onDismissed:body.dismissed() }
    }
    Component{id:newEventCard;ActivitySurface{activity:eventData.value;presentation:'expanded';property real wantH:implicitHeight;onAction:(name,value)=>{if(name==='reply' && body.notifLive){body.notifLive.sendInlineReply(value);body.notifReply(false);body.notifDone()}else if(name==='editing')body.notifReply(value==='true');else if(name==='dismiss' && body.kind==='notif'){body.notifReply(false);body.notifDone()}else eventData.action(name)};onActivate:{if(body.kind==='tray')eventData.action('open');if(body.kind==='notif' && body.notifLive){for(const action of body.notifLive.actions || [])if(action.identifier==='default'){action.invoke();body.notifDone();break}}}}}
    Component { id:voiceCard; VoiceView { expanded:true } }
    Component { id: mediaCard;  MediaCard  { tint: body.tint; demo: body.demo; big: body.big } }
    Component {
        id: shotCard
        ShotCard {
            tint: body.tint
            path: body.shotPath
            onDismissed: body.dismissed()
        }
    }
}
