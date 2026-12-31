import "MessageSequence.js" as MessageSequence
import Quickshell
import QtQuick
import "../design"
import qs.rosa.services

// The notifications on the Island: the short stack, the one on show and those still flying in.
Scope {
    id: root
    required property var hub

    property string notifSummary: ""
    property string notifBody: ""
    property string notifApp: ""
    property color notifTint: Colors.accent
    property string notifImage: ""
    property string notifIcon: ""
    property int notifCount: 1
    property var notifMsgs: []
    property bool notifCritical: false

    readonly property string notifIconUrl:
        root.notifIcon === "" ? ""
        : root.notifIcon.startsWith("/") || root.notifIcon.startsWith("file:")
          || root.notifIcon.startsWith("image:")
          ? root.notifIcon : Quickshell.iconPath(root.notifIcon, true)

    property var notifLive: null
    property string replyOn: ""

    property var notifStack: []
    property int notifIndex: 0
    readonly property int notifTotal: root.notifStack.length

    property string lastNotifKey: ""
    property real lastNotifAt: 0
    property int lastNotifCount: 0
    property var lastNotifMsgs: []

    function pushNotif(e) {
        const key = e.app + "\n" + e.summary;
        const now = Date.now();
        const next = root.notifStack.slice();
        // While a reply is written, its notification stays in front.
        const answered = root.replyOn !== "" && root.hub.flashKind === "notif" ? next[root.notifIndex] : undefined;
        const at = next.findIndex(x => x.key === key);
        let count = 1;
        let msgs = [e.body];
        if (at >= 0) {
            const old = next.splice(at, 1)[0];
            const replacement = e.id !== undefined && old.id === e.id;
            count = old.count + (replacement ? 0 : 1);
            msgs = MessageSequence.merge(old.msgs || [old.body], e.body, replacement);
        } else if (key === root.lastNotifKey && now - root.lastNotifAt < 15000) {
            count = root.lastNotifCount + 1;
            msgs = root.lastNotifMsgs.concat([e.body]).slice(-3);
        }
        e.key = key;
        e.count = count;
        e.msgs = msgs;
        root.lastNotifMsgs = msgs;
        next.unshift(e);
        // Only the island forgets it: in Notification Center it keeps its buttons.
        while (next.length > 5)
            next.splice(next.length - (next[next.length - 1] === answered ? 2 : 1), 1);
        root.lastNotifKey = key;
        root.lastNotifAt = now;
        root.lastNotifCount = count;
        root.notifStack = next;
        if (answered) {
            const kept = next.indexOf(answered);
            root.notifIndex = Math.max(0, kept);
            if (kept < 0) root.fillNotif(); // from the same person: shown, and what the reply goes to
            return;
        }
        root.notifIndex = 0;
        root.showNotif();
    }

    property var cometQueue: []
    property bool demoAfterComet: false

    function arrive(e) {
        if (!IslandConfig.s("comet") || !IslandConfig.s("enabled") || !IslandConfig.on("notif")) {
            root.pushNotif(e);
            root.hub.flash("notif", "󰂚", root.notifSummary, -1);
            return;
        }
        root.cometQueue = root.cometQueue.concat([e]);
        root.hub.incoming(e);
        if (!cometLand.running || root.cometQueue.length >= 3)
            cometLand.restart();
    }

    Timer {
        id: cometLand
        interval: Motion.isleCometMs
        onTriggered: {
            const q = root.cometQueue;
            root.cometQueue = [];
            if (q.length === 0)
                return;
            for (const e of q)
                root.pushNotif(e);
            root.hub.absorbed();
            root.hub.flash("notif", "󰂚", root.notifSummary, -1, root.demoAfterComet);
            if (root.demoAfterComet) {
                root.demoAfterComet = false;
                root.hub.demos.hold("notif");
            }
        }
    }

    function showNotif() {
        root.fillNotif();
        root.replyOn = "";
    }

    function fillNotif() {
        const e = root.notifStack[root.notifIndex];
        if (!e)
            return;
        root.notifSummary = e.summary;
        root.notifBody = e.body;
        root.notifApp = e.app;
        root.notifTint = NotifHistory.appColor(e.app);
        root.notifImage = e.image;
        root.notifIcon = e.icon;
        root.notifCount = e.count;
        root.notifMsgs = e.msgs || [e.body];
        root.notifCritical = e.critical === true;
        root.notifLive = e.live || null;
    }

    function scrollNotif(step) {
        const n = Math.max(0, Math.min(root.notifTotal - 1, root.notifIndex + step));
        if (n === root.notifIndex)
            return;
        root.notifIndex = n;
        root.showNotif();
        root.hub.prolong();
    }

    function doneNotif() {
        const next = root.notifStack.slice();
        next.splice(root.notifIndex, 1);
        root.notifStack = next;
        if (next.length === 0) {
            root.hub.dismiss();
            return;
        }
        root.notifIndex = Math.min(root.notifIndex, next.length - 1);
        root.showNotif();
        root.hub.prolong();
    }

    function dropNotif() {
        root.notifStack = [];
        root.notifIndex = 0;
        root.notifLive = null;
        root.replyOn = "";
    }

    Connections {
        target: root.notifLive
        ignoreUnknownSignals: true
        function onClosed() {
            root.notifLive = null;
            root.replyOn = "";
        }
    }
}
