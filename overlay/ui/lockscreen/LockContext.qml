pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import qs.services
import Quickshell.Services.UPower

Scope {
    id: root

    signal unlocked
    signal unlocking
    signal failed

    readonly property int unlockAnimDuration: 320

    function toFileUrl(path) {
        return Qt.url("file://" + path.split("/").map(encodeURIComponent).join("/"))
    }

    readonly property string wallpaperRawPath: {
        return ShellConfig.options.wallpaper.lockscreenPath
    }

    readonly property bool wallpaperIsVideo: WallpaperSettings.isVideo(wallpaperRawPath)
    readonly property string wallpaperVideoPath: wallpaperIsVideo ? wallpaperRawPath : ""
    property bool videoActive: false
    property var videoOutputs: ({})
    readonly property var primaryVideoOutput: Object.values(videoOutputs).find(output=>!!output) || null
    readonly property var videoSink: primaryVideoOutput?.videoSink || null
    readonly property bool videoReady: videoLoader.item?.ready || false
    readonly property bool videoFailed: videoLoader.item?.failed || false
    readonly property real videoPosition: videoLoader.item?.position || 0
    function registerVideoOutput(name, output) {
        const next=Object.assign({},videoOutputs);next[name]=output;videoOutputs=next
    }
    function unregisterVideoOutput(name, output) {
        if(videoOutputs[name]!==output)return
        const next=Object.assign({},videoOutputs);delete next[name];videoOutputs=next
    }
    Loader {
        id: videoLoader
        active: root.videoActive && root.wallpaperIsVideo && ShellConfig.options.wallpaper.videoEnabled &&
            !ShellConfig.options.appearance.reduceMotion && !SettingsPreferences.accessibility.reduceMotion &&
            !(ShellConfig.options.wallpaper.videoPauseBattery && UPower.onBattery)
        sourceComponent: LockVideoPlayer {path: root.wallpaperVideoPath;output: root.primaryVideoOutput}
    }

    readonly property string wallpaperCacheDir: (Quickshell.env("HOME") || "") + "/.cache/quickshell/lockscreen-wallpaper"

    property int wallpaperTargetWidth: 0
    property int wallpaperTargetHeight: 0

    function setWallpaperTargetSize(w, h) {
        const iw = Math.round(w)
        const ih = Math.round(h)
        if (iw === root.wallpaperTargetWidth && ih === root.wallpaperTargetHeight) return
        root.wallpaperTargetWidth = iw
        root.wallpaperTargetHeight = ih
    }

    function simpleHash(str) {
        let h = 0
        for (let i = 0; i < str.length; i++) {
            h = ((h << 5) - h + str.charCodeAt(i)) | 0
        }
        return (h >>> 0).toString(16)
    }

    readonly property string wallpaperCacheFileName: root.wallpaperTargetWidth > 0
        ? root.simpleHash(root.wallpaperRawPath + "|" + root.wallpaperTargetWidth + "x" + root.wallpaperTargetHeight) + ".png"
        : ""
    readonly property string wallpaperCachePath: root.wallpaperCacheFileName.length > 0
        ? root.wallpaperCacheDir + "/" + root.wallpaperCacheFileName
        : ""

    property bool wallpaperCacheReady: false

    property bool wallpaperCacheAttempted: false

    property string wallpaperCacheMtime: ""

    onWallpaperCachePathChanged: {
        root.wallpaperCacheReady = false
        root.wallpaperCacheAttempted = false
        root.triggerWallpaperCache()
    }

    function triggerWallpaperCache() {
        if (root.wallpaperCachePath.length === 0) return

        Qt.callLater(root.startWallpaperCheck)
    }

    function startWallpaperCheck() {
        if (root.wallpaperCachePath.length === 0) return
        wallpaperCacheCheckProc.running = true
    }

    Process {
        id: wallpaperCacheCheckProc
        command: ["sh", "-c",
            "mkdir -p '" + root.wallpaperCacheDir.replace(/'/g, "'\\''") + "'; " +
            "F='" + root.wallpaperCachePath.replace(/'/g, "'\\''") + "'; " +
            "S='" + root.wallpaperRawPath.replace(/'/g, "'\\''") + "'; " +
            // Older than the picture (its ctime: another one moved to that name may have any date).
            "echo \"$F\"; if [ -f \"$F\" ] && [ \"$(stat -c %Y \"$F\")\" -ge \"$(stat -L -c %Z \"$S\" 2>/dev/null || echo 0)\" ]; then echo exists; stat -c %Y \"$F\"; else echo missing; fi"]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n")
                const checkedPath = lines[0]
                const state = lines.length > 1 ? lines[1] : ""
                if (checkedPath !== root.wallpaperCachePath) {
                    Qt.callLater(root.startWallpaperCheck)
                    return
                }
                if (state === "exists") {
                    root.wallpaperCacheMtime = lines.length > 2 ? lines[2] : ""
                    root.wallpaperCacheReady = true
                    root.wallpaperCacheAttempted = true
                } else {
                    if(root.wallpaperIsVideo)videoPosterProc.running=true
                    else wallpaperConvertProc.running = true
                }
            }
        }
    }

    Process {
        id: wallpaperConvertProc
        command: ["sh", "-c",
            "SRC=$1; DST=$2; " +
            "echo \"$DST\"; " +
            "TMP=\"$DST.tmp.$$\"; " +
            "if command -v magick >/dev/null 2>&1; then " +
            "  magick \"$SRC\" -resize " + root.wallpaperTargetWidth + "x" + root.wallpaperTargetHeight + "^ -gravity center -extent " + root.wallpaperTargetWidth + "x" + root.wallpaperTargetHeight + " \"$TMP\" && mv \"$TMP\" \"$DST\"; " +
            "elif command -v convert >/dev/null 2>&1; then " +
            "  convert \"$SRC\" -resize " + root.wallpaperTargetWidth + "x" + root.wallpaperTargetHeight + "^ -gravity center -extent " + root.wallpaperTargetWidth + "x" + root.wallpaperTargetHeight + " \"$TMP\" && mv \"$TMP\" \"$DST\"; " +
            "else " +
            "  echo 'NO_IMAGEMAGICK' >&2; exit 42; " +
            "fi; " +
            "find \"${DST%/*}\" -maxdepth 1 -type f \\( -name '*.png' -o -name '*.png.tmp.*' \\) ! -path \"$DST\" -mtime +30 -delete 2>/dev/null; " +
            "[ -f \"$DST\" ] && stat -c %Y \"$DST\"",
            "sh", root.wallpaperRawPath, root.wallpaperCachePath]
        stdout: StdioCollector { id: wallpaperConvertOut }
        onExited: code => {
            const out = wallpaperConvertOut.text.trim().split("\n")
            const convertedPath = out[0]

            if (convertedPath !== root.wallpaperCachePath) {
                return
            }

            if (code === 0) {
                root.wallpaperCacheMtime = out.length > 1 ? out[1] : ""
            }
            root.wallpaperCacheReady = (code === 0)
            root.wallpaperCacheAttempted = true
        }
    }

    Process {
        id: videoPosterProc
        command: ["/nix/store/b5bpi6zfajzzrwwpgba2q6li3nnya4bs-python3-3.14.7/bin/python3", Quickshell.shellDir + "/tools/lock-video-poster.py",root.wallpaperRawPath,
                  root.wallpaperCachePath,String(root.wallpaperTargetWidth),String(root.wallpaperTargetHeight)]
        stdout: StdioCollector { id: videoPosterOutput }
        onExited: code => {
            let data
            try { data=JSON.parse(videoPosterOutput.text) } catch (_) { data={} }
            if(data.path!==root.wallpaperCachePath){root.triggerWallpaperCache();return}
            root.wallpaperCacheMtime=code===0 ? data.mtime || "" : ""
            root.wallpaperCacheReady=code===0
            root.wallpaperCacheAttempted=true
        }
    }

    readonly property url wallpaperSource: root.wallpaperCacheReady && root.wallpaperCachePath.length > 0
        ? Qt.url(root.toFileUrl(root.wallpaperCachePath) + (root.wallpaperCacheMtime.length > 0 ? "#" + root.wallpaperCacheMtime : ""))
        : (root.wallpaperIsVideo || !root.wallpaperRawPath) ? "" : root.toFileUrl(root.wallpaperRawPath)

    readonly property string displayName:ProfileState.displayName
    readonly property string avatarSource:ProfileState.avatarPath
    readonly property url avatarUrl:ProfileState.avatarUrl
    readonly property bool avatarDetectionDone:ProfileState.ready

    property string currentText: ""
    readonly property bool nativeArchPam: Quickshell.env("QUICKINTOSH_PLATFORM") === "arch"
    property bool unlockInProgress: false
    property bool authServiceError: false

    Process {
        id: nativeAuth
        stdinEnabled: true
        environment: ({LD_LIBRARY_PATH:null, LD_PRELOAD:null, PYTHONPATH:null, PYTHONHOME:null})
        command: ["/usr/bin/python3", "-I",
                  Quickshell.shellPath("tools/arch-pam.py")]
        property bool received: false
        property var reply: null
        onStarted: { received = false; reply = null; write(JSON.stringify({password:root.currentText}) + "\n") }
        stdout: SplitParser { onRead: line => {
            try {
                nativeAuth.reply = JSON.parse(line)
                nativeAuth.received = true
            } catch (error) { console.warn("Invalid host PAM response") }
        } }
        onExited: code => {
            if (!root.unlockInProgress) return
            root.unlockInProgress = false
            root.currentText = ""
            const result = nativeAuth.reply
            if (!nativeAuth.received || !result || result.kind === "service-error") {
                root.authServiceError = true
                root.lockMessage = I18n.tr("Authentication service unavailable. Run Quickintosh Doctor.")
                root.showFailure = false
            } else if (result.success === true) {
                root.failCount = 0
                root.showFailure = false
                root.lockMessage = ""
                root.unlocking()
            } else {
                root.authServiceError = false
                root.lockMessage = result.message || I18n.tr("Incorrect password")
                root.failCount += 1
                root.showFailure = true
                root.failed()
            }
        }
    }
    property bool showFailure: false

    property string lockMessage: ""

    property int failCount: 0

    property bool fprintEnabled: true
    readonly property int fprintMaxTries: 3

    property bool fprintAvailable: false
    readonly property bool fprintActive: fprint.active
    property int fprintTries: 0
    readonly property bool fprintCanAttempt: root.fprintEnabled
        && !root.nativeArchPam
        && root.fprintAvailable
        && root.fprintTries < root.fprintMaxTries
        && !root.unlockInProgress

    function updateText(text) {
        root.currentText = text
        root.showFailure = false
        root.authServiceError = false
        root.lockMessage = ""
        if (text.length > 0) root.abortFprint()
    }

    function tryUnlock() {
        if (root.unlockInProgress) return
        if (root.currentText.length === 0) return

        root.abortFprint()
        root.unlockInProgress = true
        root.authServiceError = false
        root.lockMessage = ""
        if (root.nativeArchPam) nativeAuth.running = true
        else if (!pam.start()) {
            root.unlockInProgress = false; root.authServiceError = true
            root.lockMessage = I18n.tr("Authentication service unavailable. Run Quickintosh Doctor.")
        }
    }

    function checkFprintAvailable() {
        if (!root.fprintEnabled) return
        fprintAvailProc.running = true
    }

    function startFprint() {
        if (!root.fprintCanAttempt) return
        if (fprint.active) return
        fprint.start()
    }

    function abortFprint() {
        if (fprint.active) fprint.abort()
    }

    function reset() {
        nativeAuth.running = false
        pam.abort()
        root.abortFprint()
        root.currentText = ""
        root.showFailure = false
        root.unlockInProgress = false
        root.lockMessage = ""
        root.fprintTries = 0
    }

    PamContext {
        id: pam

        configDirectory: "/etc/pam.d"
        config: Quickshell.env("QUICKINTOSH_PAM_SERVICE") || "quickintosh-lock"

        onError: error => {
            if (root.nativeArchPam) return
            root.unlockInProgress = false
            root.authServiceError = true
            root.lockMessage = I18n.tr("Authentication service unavailable. Run Quickintosh Doctor.")
        }
        // PAM conversation text is transient; only the final auth result may change UI feedback.
        onMessageChanged: {}
        onResponseRequiredChanged: {
            if (!responseRequired) return
            respond(responseVisible ? Quickshell.env("USER") || "" : root.currentText)
        }

        onCompleted: result => {
            if (root.nativeArchPam) return
            root.unlockInProgress = false

            if (result === PamResult.Success) {
                root.authServiceError = false
                root.showFailure = false
                root.failCount = 0
                root.currentText = ""
                root.lockMessage = ""
                root.unlocking()
                return
            }

            root.failCount += 1
            root.lockMessage = I18n.tr("Incorrect password")
            root.showFailure = true
            root.currentText = ""
            root.failed()
        }
    }

    Process {
        id: fprintAvailProc
        command: ["sh", "-c", "fprintd-list \"$USER\""]
        onExited: code => {
            root.fprintAvailable = (code === 0)
            if (root.fprintAvailable) root.startFprint()
        }
    }

    PamContext {
        id: fprint

        configDirectory: "/etc/pam.d"
        config: Quickshell.env("QUICKINTOSH_PAM_FPRINT_SERVICE") || "quickintosh-lock-fprint"

        onResponseRequiredChanged: {
            if (responseRequired) respond("")
        }

        onCompleted: result => {
            if (result === PamResult.Success) {
                root.fprintTries = 0
                root.unlocking()
                return
            }

            root.fprintTries += 1
            if (root.fprintCanAttempt) {
                fprintRetryTimer.restart()
            }
        }
    }

    Timer {
        id: fprintRetryTimer
        interval: 600
        onTriggered: root.startFprint()
    }
}
