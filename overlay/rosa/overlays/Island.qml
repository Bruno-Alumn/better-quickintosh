import qs.services
import Quickshell
import Quickshell.Io
import QtQuick
import "../design"
import qs.rosa.services

Scope {
    id: root
    readonly property var shelfActivity:ShelfState.primaryActivity
    property int activityTrayCount:ShelfState.items.length
    Connections{target:ShelfState;function onItemsChanged(){const count=ShelfState.items.length;if(count>root.activityTrayCount && !VoiceCalls.active)root.flash("tray","",String(count),-1,true);root.activityTrayCount=count}}

    Connections {
        target: IslandConfig
        function onStyleChanged() {
            if (root.flashKind && !IslandConfig.on(root.flashKind)) root.dismiss();
            if (!IslandConfig.on("call") && root.callState !== "") calls.endCall();
        }
    }
    property string flashKind: ""
    property var controllerEvent:null
    property var bluetoothEvent:null
    Connections { target:root; function onFlashKindChanged() {
        if (root.flashKind!=="peri") root.controllerEvent=null
        if (root.flashKind!=="bt") root.bluetoothEvent=null }
    }

    property string flashGlyph: ""
    property string flashText: ""
    property real flashFraction: -1

    property int stacked: 0

    Timer {
        id: flashLife
        interval: root.flashKind === "notif" ? SettingsPreferences.notifications.duration : IslandConfig.s("dwellMs")
        onTriggered: {
            if (root.hoverHold || root.flashKind === "notif" && root.notifHold || demos.showing || notices.replyOn !== "") {
                flashLife.restart();
                return;
            }
            root.flashText="";root.flashGlyph="";root.flashFraction=-1;
            root.stacked = 0;
            // The volume or a Space came in between: back to the notification.
            if (root.flashKind !== "notif" && notices.notifStack.length > 0 && IslandConfig.on("notif")) {
                root.flashGlyph = "󰂚"; root.flashText = notices.notifSummary;
                root.flashKind = "notif";
                flashLife.restart();
            } else root.flashKind = "";
        }
    }

    function flash(kind, glyph, text, fraction, force, context) {
        if (!IslandConfig.s("enabled") || (!IslandConfig.on(kind)
            && (!force || IslandConfig.spec["src" + kind.charAt(0).toUpperCase() + kind.slice(1)] !== undefined)))
            return;
        // A volume key must not take the reply being written away.
        if (root.flashKind === "notif" && kind !== "notif" && notices.replyOn !== "") return;
        if (root.flashKind !== "" && root.flashKind !== kind)
            root.stacked = Math.min(9, root.stacked + 1);
        root.controllerEvent = kind==="peri" && context?.controller ? context : null
        root.bluetoothEvent = kind==="bt" && context?.bluetoothEvent ? context : null
        root.flashKind = kind;
        root.flashGlyph = glyph;
        root.flashText = text;
        root.flashFraction = fraction === undefined ? -1 : fraction;
        flashLife.restart();
        root.flashed(kind);
    }

    function prolong() {
        flashLife.restart();
    }

    property var holds: ({})
    readonly property bool hoverHold: Object.keys(root.holds).some(name => !name.startsWith("notif-"))
    readonly property bool notifHold: Object.keys(root.holds).some(name => name.startsWith("notif-"))

    function hold(screen, on) {
        const next = Object.assign({}, root.holds);
        if (on)
            next[screen] = true;
        else
            delete next[screen];
        root.holds = next;
    }

    readonly property string kind: {
        if (!IslandConfig.s("enabled"))
            return "";
        if (IslandConfig.on("alarm") && Timers.anyRinging)
            return "alarm";
        if (IslandConfig.on("remind") && Reminders.ringing !== null && root.remindLanded)
            return "remind";
        if (IslandConfig.on("call") && root.callState === "ring")
            return "call";
        if (VoiceCalls.active && root.voicePeek) return "voice";
        if (root.mediaBig)
            return "media";
        if (demos.demoKind !== "")
            return demos.demoKind;
        if (root.flashKind !== "")
            return root.flashKind;
        if (VoiceCalls.showIncoming) return "voice";
        if (VoiceCalls.incoming && !VoiceCalls.showIncoming) return Media.has && Media.playing && root.mediaReady ? "media":"clock";
        if (VoiceCalls.active && (!root.voiceSide || root.voicePeek)) return "voice";
        if (root.voiceSide && Media.has && Media.playing && root.mediaReady && IslandConfig.on("media") && IslandConfig.s("voiceLayout") !== "minimized") return "media";
        if (root.voiceSide && IslandConfig.on("clock") && IslandConfig.s("voiceClock")) return "clock";
        if (IslandConfig.on("call") && root.callState === "live")
            return "call";
        if (root.gtaOn)
            return "gta";
        if (IslandConfig.on("timer") && Timers.anyRunning
            && root.leftKind !== "timer")
            return "timer";
        if(root.shelfActivity)return root.shelfActivity.kind || "task";
        if (root.restingClock)
            return "clock";
        if (IslandConfig.on("media") && Media.has && Media.playing && root.mediaReady)
            return "media";
        return "";
    }

    readonly property bool restingClock:
        IslandConfig.s("enabled")

    readonly property string leftKind: {
        if (root.voiceSide) return "voice";
        if (!IslandConfig.s("enabled") || !IslandConfig.s("leftSlot"))
            return "";
        if (IslandConfig.on("download") && root.shelfActivity?.kind === "download")return "download";
        if (IslandConfig.on("download") && root.downloadPhase !== "")
            return "download";
        if (IslandConfig.on("print") && Printing.jobs.length > 0)
            return "print";
        if (IslandConfig.on("task") && (terminal.taskShown || terminal.taskResult !== ""))
            return "task";
        if (IslandConfig.on("timer") && Timers.anyRunning)
            return "timer";
        if (IslandConfig.on("remind") && Reminders.soon !== null && Reminders.ringing === null)
            return "remind";
        if (IslandConfig.on("sys") && root.sysHot)
            return "sys";
        return "";
    }

    readonly property bool sysWatch:
        IslandConfig.s("enabled") && IslandConfig.s("leftSlot") && IslandConfig.on("sys")
    property bool sysHeld: false
    function sysSync() {
        if (root.sysWatch === root.sysHeld)
            return;
        root.sysHeld = root.sysWatch;
        root.sysHeld ? Sys.acquire() : Sys.release();
        if (!root.sysHeld)
            root.sysHot = false;
    }
    onSysWatchChanged: root.sysSync()
    Component.onCompleted: root.sysSync()
    Component.onDestruction: if (root.sysHeld) Sys.release()

    readonly property real sysLoad: Math.max(0, Sys.cpu, Sys.gpu)
    readonly property real sysHeat: Math.max(0, Sys.temp, Sys.gputemp)
    readonly property bool sysOver: root.sysLoad > 0.85 || root.sysHeat > 0.85
    readonly property bool sysUnder: root.sysLoad < 0.7 && root.sysHeat < 0.75
    property bool sysHot: false

    Timer {
        running: root.sysWatch && !root.sysHot && root.sysOver
        interval: 8000
        onTriggered: root.sysHot = true
    }
    Timer {
        running: root.sysHot && root.sysUnder
        interval: 6000
        onTriggered: root.sysHot = false
    }

    property bool voicePeek: false
    property int voicePeekMs: 900
    readonly property bool voiceSide: VoiceCalls.active && (IslandConfig.s("voiceLayout") === "minimized"
        || (IslandConfig.s("voiceLayout") === "auto" && IslandConfig.s("voiceBackground") && Media.has && Media.playing && root.mediaReady))
    Timer { running:root.voicePeek && !root.hoverHold; interval:root.voicePeekMs; onTriggered:root.voicePeek=false }
    Connections {
        target:VoiceCalls
        function onCallKeyChanged() {
            root.voicePeek=false
            root.voicePeekMs=4000
        }
    }
    property bool mediaReady:false
    Timer{id:mediaArrival;interval:2000;onTriggered:root.mediaReady=Media.has && Media.playing}
    Connections{target:Media;function onPlayingChanged(){if(Media.has && Media.playing)mediaArrival.restart();else{mediaArrival.stop();root.mediaReady=false}}function onHasChanged(){if(!Media.has){mediaArrival.stop();root.mediaReady=false}else if(Media.playing)mediaArrival.restart()}}
    Timer{interval:0;running:true;onTriggered:if(Media.has && Media.playing)mediaArrival.restart()}
    property bool mediaBig: false

    function toggleMedia() {
        root.mediaBig = !root.mediaBig && Media.has;
    }

    Connections {
        target: Media
        function onHasChanged() { if (!Media.has) root.mediaBig = false; }
    }

    readonly property bool miniMedia:
        IslandConfig.s("enabled") && IslandConfig.on("media")
        && Media.has && Media.playing && root.mediaReady

    signal shook()
    signal sparked()
    signal snapped()
    signal flashed(string kind)
    signal poured(real level)
    signal incoming(var e)
    signal absorbed()
    signal deskMoved(int dir)
    signal chimed()

    function fail(glyph, text) {
        if (!IslandConfig.on("fail")) return;
        root.flash("fail", glyph, text, -1, true);
        root.shook();
    }

    function done(glyph, text) {
        if (!IslandConfig.on("done")) return;
        root.flash("done", glyph, text, -1, true);
        root.sparked();
    }

    Connections {
        target: IslandBus
        function onFailed(glyph, text) { root.fail(glyph, text); }
        function onFinished(glyph, text) { root.done(glyph, text); }
    }

    property bool remindLanded: false

    Connections {
        target: Reminders
        function onDue(r) {
            if (!IslandConfig.on("remind")) return;
            Sfx.isleRemind();
            if (IslandConfig.s("comet") && IslandConfig.s("enabled")) {
                root.incoming({ app: I18n.t("isle.remind"), summary: r.title,
                                icon: "appointment-soon", image: "" });
                remindLand.restart();
            } else {
                root.remindLanded = true;
            }
        }
        function onRingingChanged() {
            if (Reminders.ringing === null) {
                remindLand.stop();
                root.remindLanded = false;
            }
        }
    }

    Timer {
        id: remindLand
        interval: Motion.isleCometMs
        onTriggered: root.remindLanded = true
    }

    property string shotPath: ""
    property real shotAt: 0

    function shot(path) {
        if (!IslandConfig.s("enabled") || !IslandConfig.on("shot"))
            return false;
        if(root.shotPath === path && Date.now()-root.shotAt<5000)return true;
        root.shotPath = path;
        root.shotAt = Date.now();
        root.takeShot(path.split("/").pop(), false);
        return true;
    }

    signal shotFly(string path)

    function takeShot(name, force) {
        if (IslandConfig.s("suck")) {
            shotLand.name = name;
            shotLand.force = force;
            root.shotFly(root.shotPath);
            shotLand.restart();
            return;
        }
        root.flash("shot", "󰹑", name, -1, force);
        root.snapped();
    }

    Timer {
        id: shotLand
        property string name: ""
        property bool force: false
        interval: Motion.isleSuckMs - 40
        onTriggered: {
            root.flash("shot", "󰹑", shotLand.name, -1, shotLand.force);
            root.snapped();
            if (shotLand.force) {
                demos.hold("shot");
            }
        }
    }

    property int downloading: 0
    property string downloadPath: ""
    property string downloadPhase: ""

    Connections {
        target: Islandd
        enabled: IslandConfig.s("enabled")
        function onDownloadingChanged() {
            root.downloading = Islandd.downloading;
            if (root.downloading > 0) {
                dlDone.stop();
                root.downloadPhase = "busy";
            }
        }
        function onDownloadDone(path) {
            root.downloading = 0;
            root.downloadPhase = path !== "" ? "ok" : "";
            dlDone.restart();
            if (path === "")
                return;
            root.downloadPath = path;
            root.flash("download", root.fileGlyph(path), path.split("/").pop(), -1, true);
        }
    }

    Timer { id: dlDone; interval: 1600; onTriggered: root.downloadPhase = "" }

    function fileGlyph(path) {
        const ext = (path.split(".").pop() || "").toLowerCase();
        if (["png", "jpg", "jpeg", "webp", "gif", "svg", "avif"].indexOf(ext) >= 0) return "󰋩";
        if (["mp4", "mkv", "webm", "mov", "avi"].indexOf(ext) >= 0) return "󰈫";
        if (["mp3", "flac", "ogg", "wav", "m4a", "opus"].indexOf(ext) >= 0) return "󰈣";
        if (["zip", "tar", "gz", "xz", "zst", "7z", "rar"].indexOf(ext) >= 0) return "󰗄";
        if (ext === "pdf") return "󰈦";
        if (["doc", "docx", "odt", "txt", "md"].indexOf(ext) >= 0) return "󰈙";
        if (["deb", "rpm", "appimage", "exe", "iso"].indexOf(ext) >= 0) return "󰏗";
        return "󰈔";
    }

    function tone(kind) {
        switch (kind) {
        case "done": return "hi";
        case "fail": return "lo";
        case "cmd":  return terminal.cmd.ok ? "hi" : "lo";
        case "bt":   return root.btOn ? "hi" : "lo";
        case "power": return Power.plugged ? "hi" : "lo";
        case "peri": return "lo";
        case "vpn":  return Vpn.up ? "hi" : "lo";
        case "net":  return Network.online ? "hi" : "lo";
        case "alarm": return "lo";
        }
        return "mid";
    }

    property var skyInfo: ({ kind: "rain", mins: 0, chance: 0 })

    function sky(kind, at, chance, force) {
        const mins = Math.max(0, Math.round((at - Date.now()) / 60000));
        const when = mins < 20 ? I18n.t("isle.sky.now")
                   : mins < 90 ? I18n.t("isle.sky.in") + " " + (Math.round(mins / 10) * 10) + " " + I18n.t("isle.sky.min")
                   : I18n.t("isle.sky.in") + " ~" + Math.round(mins / 60) + " " + I18n.t("isle.sky.h");
        root.skyInfo = { kind: kind, mins: mins, chance: chance, when: when };
        root.flash("weather", kind === "snow" ? "󰖘" : "󰖗",
                   I18n.t(kind === "snow" ? "isle.sky.snow" : "isle.sky.rain") + " · " + when, -1,
                   force);
    }

    function dismiss() {
        flashLife.stop();
        root.flashText="";root.flashGlyph="";root.flashFraction=-1;
        root.flashKind = "";
        root.stacked = 0;
    }

    onFlashKindChanged: if (root.flashKind === "" && notices.notifStack.length > 0) notices.dropNotif()

    property string clipImage: ""
    property bool btOn: false

    readonly property bool charging: Power.plugged
    readonly property int batteryPct: Power.percent

    property alias notices: notices
    property alias calls: calls
    property alias terminal: terminal
    property alias demos: demos
    property alias callState: calls.callState
    property alias controllerEvents: sources.controllerEvents
    IslandNotices { id: notices; hub: root }
    IslandCall { id: calls; hub: root }
    IslandTerminal { id: terminal; hub: root }
    IslandDemo { id: demos; hub: root }
    IslandSources { id:sources; hub: root }

    property bool gtaOn: false
    property bool gtaHover: false
    property string gtaShort: ""

    IpcHandler {
        target: "island"

        function demo(kind: string): string { return demos.runDemo(kind); }
        function play(kind: string): void { demos.runDemo(kind); }
        function pin(on: bool): void { root.pinned = on; }
        function sys(on: bool): void { root.sysHot = on && root.sysWatch; }
        function media(): string { root.toggleMedia(); return root.mediaBig ? "open" : "closed"; }
        function call(action: string): string {
            if (root.callState === "")
                return "no call";
            if (action === "accept" && root.callState === "ring") calls.acceptCall();
            else if (action === "decline" && root.callState === "ring") calls.declineCall();
            else if (action === "end") calls.endCall();
            else return "ring: accept|decline, live: end";
            return root.callState === "" ? "ended" : root.callState;
        }
        function knob(name: string, value: string): string { return root.knob(name, value); }
        function chime(): void { root.chimed(); }
        function timer(secs: int, label: string): string {
            return String(Timers.start(secs, label));
        }
        function untimer(id: string): void { Timers.cancel(isNaN(parseInt(id)) ? id : parseInt(id)); }

        function begin(id: string, win: string, line: string): void { terminal.taskBegin(id, win, line); }
        function end(id: string, code: int, secs: int, win: string, line: string): void {
            terminal.shellDone(id, code, secs, line, win);
        }
        function cmd(code: int, secs: int, line: string): void { terminal.shellDone("", code, secs, line, ""); }

        function shot(path: string): string { return root.shot(path) ? "ok" : "off"; }

        function fail(text: string): void { root.fail("󰅙", text); }
        function done(text: string): void { root.done("󰄬", text); }
    }

    function knob(name, value) {
        const sp = IslandConfig.spec[name];
        if (!sp)
            return "no such knob: " + name;
        let v = value;
        if (sp.type === "bool")
            v = value === "true" || value === "1" || value === "on";
        else if (sp.type === "int")
            v = parseInt(value);
        IslandConfig.setStyle(name, v);
        return name + " = " + v;
    }

    property bool pinned: false

    Variants {
        model: Quickshell.screens

        IslandWindow {
            hub: root
        }
    }
}
