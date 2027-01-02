pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

Singleton {
    id: root

    reloadableId: "mprisState"

    readonly property var players: Mpris.players.values

    property var preferredPlayer:null
    function selectPlayer(player){preferredPlayer=player}
    // The one that played last: a pause must not hand the controls to another player.
    property var lastPlayer:null
    function remember(){if(root.isPlaying)root.lastPlayer=root.activePlayer}
    onActivePlayerChanged:Qt.callLater(remember)
    onIsPlayingChanged:Qt.callLater(remember)
    readonly property MprisPlayer activePlayer: {
        if(root.preferredPlayer && root.players.includes(root.preferredPlayer))return root.preferredPlayer;
        for (var i = 0; i < root.players.length; i++) {
            if (root.players[i].isPlaying) return root.players[i]
        }
        if (root.lastPlayer && root.players.includes(root.lastPlayer)) return root.lastPlayer
        return root.players.length > 0 ? root.players[0] : null
    }

    readonly property bool hasPlayer: root.activePlayer !== null
    readonly property bool isPlaying: root.activePlayer !== null && root.activePlayer.isPlaying

    readonly property string trackTitle:  root.activePlayer ? (root.activePlayer.trackTitle  || "") : ""
    readonly property string trackArtist: root.activePlayer ? (root.activePlayer.trackArtist || "") : ""
    readonly property string trackAlbum:  root.activePlayer ? (root.activePlayer.trackAlbum  || "") : ""
    readonly property string nativeArtUrl: root.activePlayer ? (root.activePlayer.trackArtUrl || "") : ""
    readonly property string artUrl: expandedArtUrl
    readonly property string compactArtUrl: root.browserPlayer ? root.applicationArtUrl : root.nativeArtUrl || root.applicationArtUrl
    readonly property var playerApplication:root.activePlayer ? AppRegistry.lookup(root.activePlayer.desktopEntry || root.activePlayer.identity || ''):null
    readonly property bool browserPlayer:!!root.activePlayer && (/webbrowser/i.test(String(root.playerApplication?.categories || '')) || /(?:ardia|chromium|chrome|firefox|brave|vivaldi|microsoft.?edge|opera|thorium|helium|librewolf|floorp|waterfox|epiphany|falkon|browser|\bzen\b)/i.test([root.activePlayer.desktopEntry,root.activePlayer.identity,root.activePlayer.dbusName].join(' ')))
    function applicationArtFor(player) {
        if (!player) return ""
        const name=player.desktopEntry || player.identity || ""
        // Missing QIcon image-provider requests can crash Qt's asynchronous
        // pixmap reader. Prefer real files and keep a local PNG as last resort.
        const candidates=[IconResolver.forApp(AppRegistry.lookup(name)),IconResolver.byName(name),IconResolver.byName(String(player.identity || "").toLowerCase())]
        return candidates.find(url=>url && !String(url).startsWith("image://")) || Quickshell.shellPath("assets/control-gallery/music.png")
    }
    function artworkFor(player) {
        if (!player) return ""
        return player===root.activePlayer ? root.expandedArtUrl : player.trackArtUrl || root.applicationArtFor(player)
    }
    readonly property string applicationArtUrl: root.applicationArtFor(root.activePlayer)
    readonly property string expandedFallbackArtUrl: (root.browserPlayer ? root.youtubeThumbnail : "") || root.applicationArtUrl
    readonly property string expandedArtUrl: root.nativeArtUrl || root.expandedFallbackArtUrl
    property string youtubeThumbnail: ""
    readonly property string youtubeKey: root.browserPlayer && !root.nativeArtUrl && root.activePlayer
        ? JSON.stringify([root.activePlayer.dbusName, root.trackTitle, String(root.activePlayer.metadata["xesam:url"] || ""), root.nativeArtUrl, String(root.activePlayer.metadata["mpris:trackid"] || "")]) : ""
    property int youtubeGeneration: 0
    property string youtubeRequest: ""
    onYoutubeKeyChanged: {
        youtubeThumbnail=""
        youtubeGeneration++
        youtubeWorker.running=false
        youtubeDelay.restart()
    }
    Timer {
        id: youtubeDelay; interval: 160
        onTriggered: {
            if (!root.youtubeKey || youtubeWorker.running) return
            const request=JSON.parse(root.youtubeKey)
            request.push(root.youtubeGeneration)
            root.youtubeRequest=JSON.stringify(request)
            youtubeWorker.running=true
        }
    }
    Process {
        id: youtubeWorker
        command: ["/nix/store/2xls1fgrdvrdvg33swl8vv0q3nmk3cri-python3-3.14.7-env/bin/python3", Quickshell.shellPath("island-shelf/youtube_thumbnail.py"), root.youtubeRequest]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const value=JSON.parse(text), request=JSON.parse(value.request)
                    const generation=request.pop()
                    if (generation===root.youtubeGeneration && JSON.stringify(request)===root.youtubeKey)
                        root.youtubeThumbnail=value.art || ""
                } catch (_) {}
            }
        }
        onExited: if (root.youtubeKey && JSON.stringify(JSON.parse(root.youtubeKey).concat([root.youtubeGeneration]))!==root.youtubeRequest) youtubeDelay.restart()
    }

    readonly property string identity:    root.activePlayer ? (root.activePlayer.identity     || "") : ""

    readonly property real position: root.activePlayer ? root.activePlayer.position : 0
    readonly property real length:   root.lengthOf(root.activePlayer)
    // 0 when it has no end, like a live stream. Firefox says nothing then, and Quickshell gives the position instead;
    // Chromium says the largest number there is.
    function lengthOf(player) { return player && player.lengthSupported && player.length < 1e8 ? Math.max(0, player.length) : 0 }

    readonly property bool canGoNext:       root.activePlayer ? root.activePlayer.canGoNext       : false
    readonly property bool canGoPrevious:   root.activePlayer ? root.activePlayer.canGoPrevious   : false
    readonly property bool canTogglePlaying: root.activePlayer ? root.activePlayer.canTogglePlaying : false
    readonly property bool canSeek:          root.activePlayer ? (root.activePlayer.canSeek && root.activePlayer.positionSupported && root.activePlayer.lengthSupported) : false

    readonly property bool shuffleSupported: root.activePlayer ? (root.activePlayer.shuffleSupported && root.activePlayer.canControl) : false
    readonly property bool shuffle:          root.activePlayer ? root.activePlayer.shuffle : false
    readonly property bool loopSupported:    root.activePlayer ? (root.activePlayer.loopSupported && root.activePlayer.canControl) : false
    readonly property bool loopActive:       root.activePlayer ? root.activePlayer.loopState !== MprisLoopState.None : false
    readonly property bool loopTrack:        root.activePlayer ? root.activePlayer.loopState === MprisLoopState.Track : false

    property int positionWatchers: 0
    property int fastWatchers: 0

    Timer {
        interval: root.fastWatchers > 0 ? 250 : 1000
        repeat: true
        running: root.positionWatchers > 0 && root.isPlaying && root.activePlayer !== null && root.activePlayer.positionSupported
        onTriggered: root.activePlayer.positionChanged()
    }

    function watchPosition(on) { root.positionWatchers = Math.max(0, root.positionWatchers + (on ? 1 : -1)) }

    // The media keys (hypr/hyprland.lua): the player on display, which need not be the first one. "ok" or why not.
    function key(name) {
        const player = root.activePlayer
        if (!player) return "no player"
        if (name === "play-pause" && player.canTogglePlaying) player.togglePlaying()
        else if (name === "next" && player.canGoNext) player.next()
        else if (name === "previous" && player.canGoPrevious) player.previous()
        else return "cannot"
        return "ok"
    }
    // 1:15:12, not 75:12, as soon as it is an hour.
    function timeText(seconds) {
        const s = Math.max(0, Math.floor(seconds || 0)), two = n => String(n).padStart(2, "0")
        return (s >= 3600 ? Math.floor(s / 3600) + ":" + two(Math.floor(s / 60) % 60) : Math.floor(s / 60)) + ":" + two(s % 60)
    }
    function togglePlaying() { if (root.activePlayer) root.activePlayer.togglePlaying() }
    function next()          { if (root.activePlayer) root.activePlayer.next() }
    function previous()      { if (root.activePlayer) root.activePlayer.previous() }
    function seek(pos)       { if (root.activePlayer && root.canSeek) root.activePlayer.position = pos }
    function toggleShuffle() { if (root.shuffleSupported) root.activePlayer.shuffle = !root.activePlayer.shuffle }

    function cycleLoop() {
        if (!root.loopSupported) return
        var next = root.activePlayer.loopState === MprisLoopState.None ? MprisLoopState.Playlist
                 : root.activePlayer.loopState === MprisLoopState.Playlist ? MprisLoopState.Track
                 : MprisLoopState.None
        root.activePlayer.loopState = next
    }
}
