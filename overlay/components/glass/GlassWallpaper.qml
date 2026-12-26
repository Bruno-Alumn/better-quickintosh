pragma Singleton
import QtQuick
import Quickintosh.Render
import Quickshell
import qs.services

Singleton {
    property var videoFailures:({})
    function videoError(name,path){videoFailures=Object.assign({},videoFailures,{[name]:path})}
    Instantiator {
        model: Quickshell.screens
        delegate: EngineFrameSink {
            id: reader
            required property var modelData
            readonly property string key: "engine:" + modelData.name
            output: WallpaperSettings.projectFor(modelData.name) && !WallpaperSettings.sharedVideos[modelData.name] && WallpaperSettings.options.videoEnabled ? modelData.name : ""
            Component.onCompleted: GlassWallpaper.registerVideo(key,reader)
            Component.onDestruction: GlassWallpaper.unregisterVideo(key,reader)
        }
    }
    property var videoSinks:({})
    function registerVideo(path,sink){const next=Object.assign({},videoSinks);next[path]=sink;videoSinks=next}
    function unregisterVideo(path,sink){if(videoSinks[path]!==sink)return;const next=Object.assign({},videoSinks);delete next[path];videoSinks=next}
    property double videoPosition:0
    property bool videoPlaying:false
    property string preview: ""
    property string videoUrl: ""
    property var videoGrab: null

    function pairOf(p, kind) {
        var m = /^(.*macOS Tahoe 26 )(Light|Dark)( Wallpaper\.[a-z]+)$/.exec(p)
        return m ? m[1] + kind + m[3] : p
    }

    readonly property string modePath: Theme.isDark ? ShellConfig.options.wallpaper.pathDark
        : (Theme.isLight ? ShellConfig.options.wallpaper.pathLight : "")

    readonly property bool videoActive: preview === "" && ShellConfig.options.wallpaper.videoPath !== "" && modePath === ""

    readonly property string basePath: ShellConfig.options.wallpaper.path

    readonly property string stillPath: preview || WallpaperSettings.primaryFrame || originalPath
    readonly property string originalPath: {
        if (preview !== "") return preview
        if (Theme.isDark) {
            var dark = ShellConfig.options.wallpaper.pathDark
            return dark !== "" ? dark : pairOf(basePath, "Dark")
        }
        if (Theme.isLight) {
            var light = ShellConfig.options.wallpaper.pathLight
            return light !== "" ? light : pairOf(basePath, "Light")
        }
        return basePath
    }

    property string settled: ""

    readonly property string path: videoActive && videoUrl !== ""
        ? videoUrl : (settled !== "" ? settled : stillPath)

    function settle(p) {
        if (p !== stillPath) return
        settleTimer.stop()
        settled = p
    }

    onStillPathChanged: if (settled !== "" && settled !== stillPath) settleTimer.restart()

    Timer {
        id: settleTimer
        interval: 2000
        onTriggered: GlassWallpaper.settled = GlassWallpaper.stillPath
    }

    // The lock screen's picture: the one of the desktop if it is the same, which is in memory already.
    function lockSource(context) {
        const path = context.wallpaperRawPath
        return path !== "" && !context.wallpaperIsVideo && path === originalPath ? sourceUrl(path) : context.wallpaperSource
    }

    function sourceUrl(p) {
        if (p === "") return ""
        return (p.indexOf("image://") === 0 || p.indexOf("itemgrabber") === 0) ? p
            : "file://" + encodeURI(p).replace(/[#?]/g, encodeURIComponent)
    }
}
