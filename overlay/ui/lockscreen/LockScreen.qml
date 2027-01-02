pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.components.glass
import qs.services

Scope {
    id: root

    property bool _sessionLocked:false
    readonly property bool locked:_sessionLocked || hyprlocked

    // The usual lock screen is hyprlock. lock-screen.sh keeps this file for as long as it is up.
    property bool hyprlocked: false
    FileView {
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickintosh-lock-active"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.hyprlocked = true
        onLoadFailed: root.hyprlocked = false
    }
    // The file of a script that was killed stays behind. Hyprland knows better, and is asked while it lies there only.
    Timer {
        interval: 30000
        repeat: true
        running: root.hyprlocked
        onTriggered: stillLocked.running = true
    }
    Process {
        id: stillLocked
        command: ["hyprctl", "-j", "locked"]
        stdout: StdioCollector { onStreamFinished: if (/"locked":\s*false/.test(text)) root.hyprlocked = false }
    }

    function synchronizeLockState() {
        const current = lock.locked
        if (root._sessionLocked === current) return
        root._sessionLocked = current
        if (current) {
            if (root.capturePath !== "") captureTimer.restart()
            root.lockRequested()
        } else {
            lockContext.reset()
            lockContext.triggerWallpaperCache() // another picture may have the same name by now
            root.unlockRequested()
        }
    }
    signal lockRequested
    signal unlockRequested

    property bool lockPending: false

    property real lockRequestedAt: 0

    property string capturePath: ""

    Timer {
        id: captureTimer
        interval: 2500
        onTriggered: {
            Quickshell.execDetached(["grim", root.capturePath])
            root.capturePath = ""
        }
    }

    function imageIsSettled(img) {
        return img.status === Image.Ready || img.status === Image.Error
    }

    readonly property bool wallpaperPreloadReady: root.imageIsSettled(wallpaperPreloader) && lockContext.wallpaperCacheAttempted
    readonly property bool avatarPreloadReady: lockContext.avatarDetectionDone
        && (lockContext.avatarUrl.toString().length === 0 || root.imageIsSettled(avatarPreloader))
    readonly property bool readyForLock: wallpaperPreloadReady && avatarPreloadReady

    onReadyForLockChanged: {
        if (root.lockPending && root.readyForLock) {
            root.commitLock()
        }
    }

    function lock() {
        root.lockRequestedAt = Date.now()

        if (lock.locked || root.lockPending) {
            return
        }
        lockContext.checkFprintAvailable()

        if (root.readyForLock) {
            root.commitLock()
        } else {
            root.lockPending = true
            lockTimeoutTimer.restart()
        }
    }

    function commitLock() {
        root.lockPending = false
        lockTimeoutTimer.stop()
        lock.locked = true
        Qt.callLater(root.synchronizeLockState)
    }

    Timer {
        id: lockTimeoutTimer

        interval: 1500
        onTriggered: {
            if (root.lockPending) {
                root.commitLock()
            }
        }
    }

    LockContext {
        id: lockContext

        onUnlocking: unlockCloseTimer.restart()
        onUnlocked: {
            lock.locked = false
            Qt.callLater(root.synchronizeLockState)
        }
    }

    readonly property var primaryScreen: Quickshell.screens[0] ?? null

    readonly property size primaryPixels: GlassTracker.pixels(root.primaryScreen)

    // Once the displays are known: each new size makes one more scaled copy on the disk.
    readonly property bool sizeKnown: !!root.primaryScreen
        && (root.waited || GlassTracker.monitorSnapshots.some(m => m.name === root.primaryScreen.name))
    property bool waited: false
    Timer { interval: 5000; running: !root.sizeKnown; onTriggered: root.waited = true }
    function prepareWallpaper() {
        // One copy for all displays: that of the largest, or it is blurred there.
        const largest = Quickshell.screens.map(GlassTracker.pixels).reduce((a, b) => b.width * b.height > a.width * a.height ? b : a, root.primaryPixels)
        if (root.sizeKnown) lockContext.setWallpaperTargetSize(largest.width, largest.height)
    }
    onSizeKnownChanged: prepareWallpaper()
    onPrimaryPixelsChanged: prepareWallpaper()
    Connections { target: Quickshell; function onScreensChanged() { root.prepareWallpaper() } }
    Connections { target: GlassTracker; function onMonitorSnapshotsChanged() { root.prepareWallpaper() } }
    Component.onCompleted: {
        prepareWallpaper()
        // After a reload it may be locked already.
        root.synchronizeLockState()
    }

    Image {
        id: wallpaperPreloader
        visible: false
        asynchronous: true
        cache: true
        // Everything here is part of the key of the picture cache: as in LockSurface, or it is loaded twice.
        source: GlassWallpaper.lockSource(lockContext)
        fillMode: Image.PreserveAspectCrop
        sourceSize: root.primaryPixels
    }

    Image {
        id: avatarPreloader
        visible: false
        asynchronous: true
        cache: true
        source: lockContext.avatarUrl
        sourceSize: root.primaryScreen
            ? Qt.size(56 * (root.primaryScreen.devicePixelRatio ?? 1), 56 * (root.primaryScreen.devicePixelRatio ?? 1))
            : undefined
    }

    Timer {
        id: unlockCloseTimer
        interval: lockContext.unlockAnimDuration
        onTriggered: lockContext.unlocked()
    }

    Binding {
        target: GlassTracker
        property: "sessionLocked"
        value: root._sessionLocked // not for hyprlock: the glass would need a moment to come back after it
    }

    Binding { target: lockContext; property: "videoActive"; value: root._sessionLocked }

    // onLockedChanged does not come for every end of a lock, nor when the compositor refuses one.
    Timer { interval: 750; repeat: true; running: root._sessionLocked || lock.locked; onTriggered: root.synchronizeLockState() }

    WlSessionLock {
        id: lock

        onLockedChanged: Qt.callLater(root.synchronizeLockState)

        LockSurface {
            lock: lock
            context: lockContext
        }
    }

    IpcHandler {
        target: "lock"

        function lock(): void {
            root.lock()
        }

        function capture(path: string): void {
            root.capturePath = path
            if (lock.locked) {
                captureTimer.restart()
            } else {
                root.lock()
            }
        }

        function state(): string {
            return JSON.stringify({nativeLocked:lock.locked,publishedLocked:root._sessionLocked,
                captureBlocked:GlassTracker.captureBlocked,pending:root.lockPending,videoReady:lockContext.videoReady,videoPosition:lockContext.videoPosition,desktopVideoPaused:WallpaperVideo.pauseReason("")==="locked"})
        }
        function isLocked(): bool {
            return lock.locked
        }
    }

    GlobalShortcut {
        appid: "quickintosh"
        name: "lock"
        description: I18n.tr("Lock the session")
        onPressed: root.lock()
    }
}
