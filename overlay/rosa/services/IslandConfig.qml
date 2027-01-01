pragma Singleton

import Quickshell
import Quickshell.Io
import qs.services as Native
import QtQuick
import qs.rosa.services

Singleton {
    id: root

    readonly property var sources: [
        { key: "alarm",  glyph: "󰀠" },
        { key: "record", glyph: "󰑊" },
        { key: "osd",    glyph: "󰕾" },
        { key: "notif",  glyph: "󰂚" },
        { key: "bt",     glyph: "󰂱" },
        { key: "power",  glyph: "󰂄" },
        { key: "peri",   glyph: "󰍽" },
        { key: "net",    glyph: "󰖩" },
        { key: "vpn",    glyph: "󰦝" },
        { key: "print",  glyph: "󰐪" },
        { key: "route",  glyph: "󰓃" },
        { key: "focus",  glyph: "󰂛" },
        { key: "clip",   glyph: "󰅌" },
        { key: "shell",  glyph: "󰆍" },
        { key: "task",   glyph: "󰣪" },
        { key: "sys",    glyph: "󰍛" },
        { key: "shot",   glyph: "󰹑" },
        { key: "weather", glyph: "󰖗" },
        { key: "timer",  glyph: "󰔛" },
        { key: "media",  glyph: "󰎈" },
        { key: "clock",  glyph: "󰥔" }
    ]

    function sourceTitle(key) { return I18n.t("isle.src." + key); }

    readonly property var spec: ({workspaceIndicators:{type:"bool",def:false},trayShakeEnabled:{type:"bool",def:true},
        reserveClockSpace:{type:"bool",def:true},
        mediaGradient:{type:"bool",def:true},
        mediaGradientCustom:{type:"bool",def:false},
        mediaGradientEnd:{type:"text",def:"#bf5af2"},
        mediaColorMode:{type:"pick",def:"album",values:["album","system","custom"]},
        mediaCustomColor:{type:"text",def:"#64d2ff"},
        interactionPreset: {"type": "pick", "values": ["droppy", "classic", "custom"], "def": "droppy"},
        floatingPlayerSize: {"type": "pick", "values": ["mini", "player", "expanded"], "def": "player"},
        surfaceMode: {"type": "pick", "values": ["island", "notch"], "def": "island"},
        externalSurfaceMode: {"type": "pick", "values": ["island", "notch"], "def": "island"},
        shelfMaterial: {"type": "pick", "values": ["black", "glass", "dynamic"], "def": "dynamic"},
        shelfLowBatteryBlack: {"type": "bool", "def": true},
        shelfWidgetCards: {"type": "bool", "def": false},
        shelfExpandedTabs: {"type": "bool", "def": false},
        shelfAnimationMs: {"type": "int", "min": 0, "max": 600, "def": 220},
        shelfAdaptiveWidth: {"type": "bool", "def": true},
        shelfWidth: {"type": "int", "min": 600, "max": 1400, "def": 1140},
        shelfHeight: {"type": "int", "min": 200, "max": 520, "def": 216},
        shelfOpenOnHover: {"type": "bool", "def": true},
        shelfHoverDelay: {"type": "int", "min": 100, "max": 2000, "def": 250},
        shelfCollapseDelay: {"type": "int", "min": 100, "max": 2000, "def": 350},
        shelfLyricsBlank: {"type": "bool", "def": true},
        shelfSlot1: {"type": "pick", "values": ["none", "media", "calendar", "weather", "focus", "notes", "performance", "files", "clipboard", "audio", "awake", "storage", "camera", "notifications", "keys", "openrouter", "aiStats", "plane", "stocks", "sales", "breather", "vault"], "def": "media"},
        shelfWeight1: {"type": "int", "min": 1, "max": 3, "def": 1},
        shelfSlot2: {"type": "pick", "values": ["none", "media", "calendar", "weather", "focus", "notes", "performance", "files", "clipboard", "audio", "awake", "storage", "camera", "notifications", "keys", "openrouter", "aiStats", "plane", "stocks", "sales", "breather", "vault"], "def": "calendar"},
        shelfWeight2: {"type": "int", "min": 1, "max": 3, "def": 1},
        shelfSlot3: {"type": "pick", "values": ["none", "media", "calendar", "weather", "focus", "notes", "performance", "files", "clipboard", "audio", "awake", "storage", "camera", "notifications", "keys", "openrouter", "aiStats", "plane", "stocks", "sales", "breather", "vault"], "def": "weather"},
        shelfWeight3: {"type": "int", "min": 1, "max": 3, "def": 1},
        shelfSlot4: {"type": "pick", "values": ["none", "media", "calendar", "weather", "focus", "notes", "performance", "files", "clipboard", "audio", "awake", "storage", "camera", "notifications", "keys", "openrouter", "aiStats", "plane", "stocks", "sales", "breather", "vault"], "def": "none"},
        shelfWeight4: {"type": "int", "min": 1, "max": 3, "def": 1},
        enabled:     { type: "bool", def: true },
        dashboardEnabled: { type: "bool", def: true },
        commandShowMedia: { type: "bool", def: true },
        commandShowClock: { type: "bool", def: true },
        dashboardCamera: { type: "bool", def: false },
        dashboardWeatherArt: { type: "bool", def: true },
        dashboardWeatherLocation: { type: "bool", def: false },
        idleAutoHide: { type:"bool", def:false },
        idleHideSeconds: { type:"int", def:15, min:0, max:3600 },
        voiceIncoming: {type:"bool", def:true},
        voiceClassic: {type:"bool", def:true},
        voiceLayout: {type:"pick", def:"auto", values: ["auto","focus","minimized"]},
        voiceBackground: {type:"bool", def:true},
        voiceClock: {type:"bool", def:true},
        voiceJoin: {type:"bool", def:true},
        voiceDuration: {type:"bool", def:true},
        voiceGuild: {type:"bool", def:true},
        voiceControls: {type:"bool", def:true},
        voiceCardWidth: {type:"int", def:520, min: 340, max: 800},
        voiceEnabled: {type:"bool", def:true},
        voiceCanary: {type:"bool", def:true},
        voicePtb: {type:"bool", def:true},
        voiceStable: {type:"bool", def:true},
        voiceEquibop: {type:"bool", def:true},
        voiceGeneric: {type:"bool", def:true},
        voiceClient: {type:"pick", def:"auto", values: ["auto","canary","ptb","stable","equibop"]},
        voiceSelf: {type:"bool", def:true},
        voiceOthers: {type:"bool", def:true},
        voiceAvatars: {type:"bool", def:true},
        voiceAura: {type:"bool", def:true},
        voicePulse: {type:"bool", def:false},
        voiceNames: {type:"bool", def:true},
        voicePrivacy: {type:"bool", def:true},
        voiceMax: {type:"int", def:5, min: 1, max: 8},
        voiceAvatarSize: {type:"int", def:64, min: 48, max: 80},

        srcDownload: { type: "bool", def: true },
        srcLaunch: { type: "bool", def: true },
        srcRemind: { type: "bool", def: true },
        srcCall: { type: "bool", def: true },
        srcCaps: { type: "bool", def: true },
        srcWall: { type: "bool", def: true },
        srcDone: { type: "bool", def: true },
        srcFail: { type: "bool", def: true },
        downloadStaleMinutes: { type: "int", def: 15, min: 1, max: 1440 },
        centerMode: { type: "pick", def: "pill", values: ["pill", "group"] },


        srcAlarm:    { type: "bool", def: true },
        srcRecord:   { type: "bool", def: true },
        srcOsd:      { type: "bool", def: true },
        srcNotif:    { type: "bool", def: true },
        srcTimer:    { type: "bool", def: true },
        srcMedia:    { type: "bool", def: true },
        srcKeys:     { type: "bool", def: true },
        srcDesk:     { type: "bool", def: true },
        srcBt:       { type: "bool", def: true },
        srcPower:    { type: "bool", def: true },
        srcPeri:     { type: "bool", def: true },
        srcNet:      { type: "bool", def: true },
        srcVpn:      { type: "bool", def: true },
        srcPrint:    { type: "bool", def: true },
        srcSys:      { type: "bool", def: true },
        srcRoute:    { type: "bool", def: true },
        srcFocus:    { type: "bool", def: true },
        srcClip:     { type: "bool", def: false },
        srcShell:    { type: "bool", def: true },
        srcTask:     { type: "bool", def: true },
        srcShot:     { type: "bool", def: true },
        srcWeather:  { type: "bool", def: true },
        srcClock:    { type: "bool", def: false },

        inBar:       { type: "bool", def: true },
        barTakeover: { type: "bool", def: false },

        edge:        { type: "pick", def: "top", values: ["top", "bottom"] },
        align:       { type: "pick", def: "center",
                       values: ["left", "center", "right"] },
        offsetX:     { type: "int", def: 0,  min: -800, max: 800 },
        offsetY:     { type: "int", def: 3,  min: 0,    max: 400 },
        where:       { type: "pick", def: "focus", values: ["focus", "all"] },

        pillHeight:  { type: "int", def: 26,  min: 18, max: 64 },
        pillMin:     { type: "int", def: 92, min: 60, max: 420 },
        wideWidth:   { type: "int", def: 420, min: 240, max: 900 },
        wideHeight:  { type: "int", def: 96,  min: 60,  max: 320 },
        mediaHeight: { type: "int", def: 158, min: 96,  max: 320 },
        mediaBigWidth:  { type: "int", def: 660, min: 420, max: 1000 },
        mediaBigHeight: { type: "int", def: 224, min: 160, max: 400 },
        radius:      { type: "int", def: 34,  min: 0,  max: 56 },

        black:       { type: "bool", def: true },
        fill:        { type: "int", def: 100, min: 0, max: 100 },
        borderAlpha: { type: "int", def: 0, min: 0, max: 100 },
        shadow:      { type: "bool", def: true },
        tintShadow:  { type: "bool", def: true },
        glow:        { type: "bool", def: true },
        glowAlpha:   { type: "int", def: 38, min: 0, max: 100 },
        ripple:      { type: "bool", def: true },
        blurSwap:    { type: "bool", def: true },
        artTint:     { type: "bool", def: true },
        privacy:     { type: "bool", def: true },
        sheen:       { type: "bool", def: true },
        jelly:       { type: "bool", def: true },
        tintEdge:    { type: "bool", def: true },
        rim:         { type: "bool", def: true },
        rimWidth:    { type: "int", def: 2, min: 1, max: 5 },
        shimmer:     { type: "bool", def: true },
        glint:       { type: "bool", def: true },
        blot:        { type: "bool", def: true },
        trail:       { type: "bool", def: true },
        liquid:      { type: "bool", def: true },
        tide:        { type: "bool", def: true },
        suck:        { type: "bool", def: true },
        pulse:       { type: "bool", def: true },
        rubber:      { type: "bool", def: true },
        shake:       { type: "bool", def: true },
        sparks:      { type: "bool", def: true },
        hero:        { type: "bool", def: true },
        anticipate:  { type: "bool", def: true },
        comet:       { type: "bool", def: false },
        micRim:      { type: "bool", def: true },
        magnet:      { type: "bool", def: true },

        minimal:     { type: "bool", def: true },
        minimalGap:  { type: "int", def: 6, min: 4, max: 40 },
        leftSlot:    { type: "bool", def: true },
        goo:         { type: "bool", def: true },

        hoverWide:   { type: "bool", def: true },
        tapWide:     { type: "bool", def: true },
        autoWide:    { type: "bool", def: true },
        autoWideMs:  { type: "int", def: 2200, min: 400, max: 8000 },
        dwellMs:     { type: "int", def: 2600, min: 300, max: 12000 },
        hideFull:    { type: "bool", def: true },
        sleep:       { type: "bool", def: false },
        sleepSec:    { type: "int", def: 45, min: 5, max: 900 },
        eatPopups:   { type: "bool", def: true },
        sfx:         { type: "bool", def: true }
    })

    readonly property var groups: [
        {key:"shelf",names:["reserveClockSpace","interactionPreset", "floatingPlayerSize", "surfaceMode", "externalSurfaceMode", "shelfMaterial", "shelfLowBatteryBlack", "shelfWidgetCards", "shelfExpandedTabs", "shelfAnimationMs", "shelfAdaptiveWidth", "shelfWidth", "shelfHeight", "shelfOpenOnHover", "shelfHoverDelay", "shelfCollapseDelay", "shelfLyricsBlank", "shelfSlot1", "shelfWeight1", "shelfSlot2", "shelfWeight2", "shelfSlot3", "shelfWeight3", "shelfSlot4", "shelfWeight4"]},
        {key:"voice", names:["voiceIncoming", "voiceClassic", "voiceLayout", "voiceBackground", "voiceClock", "voiceJoin", "voiceDuration", "voiceGuild", "voiceControls", "voiceCardWidth", "voiceEnabled", "voiceCanary", "voicePtb", "voiceStable", "voiceEquibop", "voiceGeneric", "voiceClient", "voiceSelf", "voiceOthers", "voiceAvatars", "voiceAura", "voicePulse", "voiceNames", "voicePrivacy", "voiceMax", "voiceAvatarSize"]},
        { key: "src",    names: ["srcAlarm", "srcRecord", "srcOsd", "srcNotif",
                                 "srcTimer", "srcMedia", "srcKeys",
                                 "srcBt", "srcPower", "srcPeri", "srcNet",
                                 "srcVpn", "srcPrint", "srcRoute", "srcFocus",
                                 "srcClip", "srcShell", "srcTask", "srcSys", "srcShot", "srcWeather",
                                 "srcClock", "srcDownload", "srcLaunch", "srcRemind", "srcCall", "srcCaps", "srcWall", "srcDone", "srcFail"] },
        { key: "place",  names: ["inBar", "barTakeover", "edge", "align",
                                 "where", "offsetX", "offsetY", "centerMode"] },
        { key: "size",   names: ["pillHeight", "pillMin", "wideWidth",
                                 "wideHeight", "mediaHeight", "mediaBigWidth",
                                 "mediaBigHeight", "radius",
                                 "minimalGap"] },
        { key: "paint",  names: ["black", "fill", "borderAlpha", "tintEdge",
                                 "artTint", "rim", "rimWidth", "shimmer", "glint", "blot", "trail", "liquid", "tide", "suck", "sheen",
                                 "shadow", "tintShadow", "glow", "glowAlpha",
                                 "ripple", "blurSwap", "privacy", "jelly", "rubber",
                                 "pulse", "shake", "sparks", "hero", "anticipate",
                                 "comet", "micRim", "magnet", "minimal",
                                 "leftSlot", "goo"] },
        { key: "act",    names: ["autoWide",
                                 "autoWideMs", "dwellMs", "hideFull", "sleep", "sleepSec",
                                 "eatPopups", "sfx", "downloadStaleMinutes"] }
    ]

    function groupTitle(key) { return I18n.t("isle.sec." + key); }

    function optTitle(name) {
        const key = "isle.o." + name;
        const t = I18n.t(key);
        return t === key ? name : t;
    }

    function valueTitle(value) {
        const key = "isle.v." + value;
        const t = I18n.t(key);
        return t === key ? value : t;
    }

    property var style: ({})

    function s(name) {
        if (root.style && root.style[name] !== undefined)
            return root.style[name];
        const sp = root.spec[name];
        return sp ? sp.def : 0;
    }

    function on(key) {
        if(key === "desk")return false // Replaced by the opt-in persistent selector.
        return root.s("src" + key.charAt(0).toUpperCase() + key.slice(1)) === true;
    }

    function setStyle(name, value) {
        const sp = root.spec[name];
        if (!sp) return;
        if (sp.type === "bool") value = value === true;
        else if (sp.type === "int") {
            value = Number(value);
            if (!isFinite(value)) return;
            value = Math.max(sp.min, Math.min(sp.max, Math.round(value)));
        } else if (sp.type === "pick" && sp.values.indexOf(value) < 0) return;
        const next = {};
        for (const k in root.style)
            next[k] = root.style[k];
        next[name] = value;
        root.style = next;
        root.save();
    }

    function reset() {
        root.style = ({});
        root.save();
    }

    Timer {
        id: flush
        interval: 400
        onTriggered: root.writeNow()
    }

    function save() { flush.restart(); }

    function writeNow() {
        flush.stop();
        store.style = root.style;
        file.writeAdapter();
    }

    FileView {
        id: file
        path: Quickshell.env("HOME") + "/.config/quickintosh/rosa/island.json"
        watchChanges: true
        onFileChanged: reload()

        onLoaded: {
            if (flush.running) return;
            Native.DamagedFile.keep(file);
            const out = {};
            if (store.style) {
                for (const k in store.style)
                    out[k] = store.style[k];
            }
            root.style = out;
        }

        onLoadFailed: (error) => {
            if (error !== FileViewError.FileNotFound)
                return;
            root.style = ({});
            created = true;
            root.save();
        }
        // There was no folder to watch either: start again, or Settings is not heard until a restart.
        property bool created: false
        onSaved: if (created) { created = false; watchChanges = false; watchChanges = true }

        JsonAdapter {
            id: store
            property var style: ({})
        }
    }
}
