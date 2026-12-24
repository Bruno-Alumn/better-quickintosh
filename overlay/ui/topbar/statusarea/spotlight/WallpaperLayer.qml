import qs.startup as Startup
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.components.glass
import qs.services

// The desktop background of every screen, and the wallpapers chosen by name, by preview or at random.
Scope {
    id: root

    property string previewed: ""
    // Chosen ahead, so that it is decoded by the time it is applied.
    property string next: ""
    readonly property var personal: WallpaperLibrary.personal
    readonly property string current: previewed || (GlassWallpaper.videoActive ? "" : GlassWallpaper.stillPath)

    // The library is only read when it is needed; the choice then waits for it.
    property bool randomPending: false
    onPersonalChanged: {
        if (next === "") pickNext()
        if (randomPending) {
            randomPending = false
            if (next !== "") apply(next)
        }
    }

    function isVideo(path) { return /\.(mp4|webm|mkv|mov)$/i.test(path) }

    function pickNext() {
        const others = personal.filter(item => item.path !== current)
        next = others.length ? others[Math.floor(Math.random() * others.length)].path : ""
    }

    // Shows a picture until another call; "" returns to the applied wallpaper.
    function preview(path) {
        if (!isVideo(path)) previewed = path
    }

    function apply(path) {
        const wallpaper = ShellConfig.options.wallpaper
        if (isVideo(path)) wallpaper.videoPath = path
        else {
            wallpaper.videoPath = ""
            wallpaper.path = path
        }
        previewed = ""
        pickNext()
    }

    function applyRandom() {
        if (next === "") pickNext()
        if (next !== "") apply(next)
        else {
            randomPending = true
            WallpaperLibrary.refresh()
        }
    }

    Binding {
        target: GlassWallpaper
        property: "preview"
        value: root.previewed
    }

    Variants {
        model: Quickshell.screens
        PanelWindow {
            id: bgWin
            Binding on visible { when: Startup.Gate.pending; value: false }
            WallpaperEngine { id: enginePlayer; output: bgWin.modelData.name }
            property string failedPath: ""
            onFailedPathChanged:GlassWallpaper.videoError(modelData.name,failedPath)
            onScreenVideoChanged:failedPath=""
            readonly property bool liveBackground: enginePlayer.showing && !GlassWallpaper.preview
            mask: Region {}
            required property var modelData
            screen: modelData
            WlrLayershell.layer:     WlrLayer.Background
            WlrLayershell.namespace: "quickshell:wallpaper"
            exclusiveZone: -1
            anchors { top: true; left: true; right: true; bottom: true }
            color: liveBackground ? "transparent" : ShellConfig.options.wallpaper.backgroundColor

            property string source: ""
            readonly property string candidate: GlassWallpaper.preview || WallpaperSettings.pathFor(screen.name) ||
                (bgWin.screenVideo && !bgWin.failedPath ? "" : GlassWallpaper.originalPath)
            Binding {
                target: bgWin
                property: "source"
                value: bgWin.candidate
                when: !enginePlayer.waiting || !!GlassWallpaper.preview
                restoreMode: Binding.RestoreNone
            }
            readonly property string screenVideo:!WallpaperSettings.options.videoEnabled || GlassWallpaper.preview ? '' : WallpaperSettings.videoFor(screen.name) || (!WallpaperSettings.independent(screen.name) && GlassWallpaper.videoActive ? ShellConfig.options.wallpaper.videoPath:'')
            property var currentImg: null

            onSourceChanged: {
                if (source === "") {
                    currentImg = null
                    for (var i = bgContent.children.length - 1; i >= 0; i--) bgContent.children[i].destroy()
                    return
                }
                currentImg = imgComp.createObject(bgContent, { path: source })
                if (currentImg.status === Image.Ready) GlassWallpaper.settle(currentImg.path)
            }

            Component.onCompleted: {
                if (source !== "") {
                    currentImg = imgComp.createObject(bgContent, { path: source })
                    if (currentImg.status === Image.Ready) GlassWallpaper.settle(currentImg.path)
                }
            }

            Item {
                id: bgContent
                visible:!videoLayer.active || !!GlassWallpaper.preview || bgWin.failedPath===bgWin.screenVideo
                opacity: bgWin.liveBackground ? 0 : 1
                Behavior on opacity { NumberAnimation { duration: ShellConfig.options.wallpaper.transitionMs } }
                anchors.fill: parent
            }

            Loader {
                id: videoLayer
                anchors.fill: parent
                active: bgWin.screenVideo!==""
                source: "../../../../components/VideoWallpaper.qml"
                onLoaded: {
                    GlassWallpaper.videoError(bgWin.modelData.name,"")
                    item.decodeFailed.connect(function(file) {
                        if(file===bgWin.screenVideo)bgWin.failedPath=file
                        if (file && file === WallpaperSettings.sharedVideos[bgWin.modelData.name])
                            enginePlayer.failedVideo=enginePlayer.selectedPath
                    })
                    item.source = Qt.binding(function() { return bgWin.screenVideo })
                    item.paused = Qt.binding(function() { return WallpaperVideo.pauseReason(bgWin.screen.name)!=='' })
                }
            }

            Rectangle{anchors.fill:parent;color:"black";opacity:ShellConfig.options.wallpaper.dim;z:2}
            Column {
                anchors.centerIn: parent
                spacing: 8
                visible: !bgWin.liveBackground && ShellConfig.ready && I18n.ready && bgWin.source === "" && !GlassWallpaper.videoActive

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: I18n.tr("Aucun fond d'écran")
                    color: "#ffffff"
                    opacity: 0.9
                    font.pixelSize: 24
                    font.weight: Font.Medium
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: I18n.tr("Choisis une image dans Réglages › Fond d'écran, ou ajoute-en dans") + " " + ShellConfig.options.spotlight.indexing.wallpaperDir
                    color: "#ffffff"
                    opacity: 0.55
                    font.pixelSize: 14
                }
            }

            Image {
                visible: false
                width: 1
                height: 1
                source: root.next !== "" ? "file://" + root.next : ""
                asynchronous: true
                cache: true
                sourceSize: Qt.size(bgWin.width * (bgWin.screen?.devicePixelRatio ?? 1),
                                     bgWin.height * (bgWin.screen?.devicePixelRatio ?? 1))
            }

            Component {
                id: imgComp
                Image {
                    id: img
                    property string path
                    anchors.fill: parent
                    source: path !== "" ? "file://" + path : ""
                    fillMode: ShellConfig.options.wallpaper.fit==='fit' ? Image.PreserveAspectFit:ShellConfig.options.wallpaper.fit==='stretch' ? Image.Stretch:ShellConfig.options.wallpaper.fit==='center' ? Image.Pad:Image.PreserveAspectCrop
                    asynchronous: true

                    cache: true
                    sourceSize: Qt.size(bgWin.width * (bgWin.screen?.devicePixelRatio ?? 1),
                                         bgWin.height * (bgWin.screen?.devicePixelRatio ?? 1))
                    opacity: 0

                    onStatusChanged: if (status === Image.Ready) { fadeAnim.start(); if (bgWin.currentImg === img) GlassWallpaper.settle(path) }

                    NumberAnimation on opacity {
                        id: fadeAnim
                        running: false
                        from: 0
                        to: 1
                        duration: ShellConfig.options.wallpaper.transitionMs
                    }

                    Timer {
                        running: bgWin.currentImg !== img && bgWin.currentImg !== null && bgWin.currentImg.status === Image.Ready
                        interval: ShellConfig.options.wallpaper.transitionMs+10
                        onTriggered: img.destroy()
                    }
                }
            }
        }
    }
}
