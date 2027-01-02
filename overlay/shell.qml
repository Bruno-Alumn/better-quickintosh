import qs.startup as Startup
import Quickshell.Services.Pipewire as AudioGraph
import qs.file_drag
import "island-shelf"
import qs.services as RenderPolicy
import qs.components
import qs.settingsapp
import qs.quicklook
import qs.theming
import qs.capture
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import Quickshell.Services.Notifications
import qs.services
import qs.ui.topbar.statusarea
import qs.ui.topbar.statusarea.ai
import qs.ui.topbar.statusarea.battery
import qs.ui.topbar.statusarea.volume
import qs.ui.topbar.statusarea.controlcenter.panels
import qs.ui.topbar.statusarea.notifcenter
import qs.ui.topbar
import qs.ui.topbar.statusarea.controlcenter
import qs.ui.topbar.menubar.applemenu
import qs.ui.dock
import qs.ui.topbar.statusarea.spotlight
import qs.ui.osd
import qs.ui.switcher
import qs.workspaceoverview
import qs.ui.lockscreen
import qs.ui.desktop
import qs.ui.widgets

ShellRoot {
    id: appRoot
    property bool bootReady:false
    readonly property var batteryHistory:BatteryHistoryState // or nobody would collect it before Settings opens
    // Only a boot or restart that puts up the startup screen has something to wait for.
    property bool startupCovered:Startup.Gate.pending || !!Quickshell.env("QUICKINTOSH_BOOT_QS")
    onStartupCoveredChanged: if (!startupCovered) Startup.Gate.pending = false
    Timer {
        interval:160;repeat:true;triggeredOnStart:true
        running:appRoot.bootReady && appRoot.startupCovered
        onTriggered:if(!bootLayers.running)bootLayers.running=true
    }
    Process {
        id:bootLayers
        command:["hyprctl","-j","layers"]
        stdout:StdioCollector {onStreamFinished:if(!text.includes("quickintosh:startup"))appRoot.startupCovered=false}
        onExited:code=>{if(code!==0)appRoot.startupCovered=false}
    }
    readonly property bool dockReady: !ShellConfig.options.dockAppearance.enable ||
        (bootDock.active && !bootDock.loading && bootDock.item !== null)
    readonly property bool desktopReady: (GameMode.enabled && !KeepAwake.enabled && KeepAwake.active !== true) ||
        (bootDesktop.active && !bootDesktop.loading && bootDesktop.item !== null)
    readonly property int bootStage: {
        if (bootReady) return 5
        if (!ShellConfig.ready) return 0
        if (!startupDecided) return 1
        if (lockScreen.locked) return 4
        if (!interfaceShown) return 2
        return 2 + Number(dockReady) + Number(desktopReady)
    }
    // Recheck after component construction and pending startup bindings settle.
    function commitBoot() {
        if (!bootReady && bootStage === 4) {
            bootReady = true
            if (Quickshell.env("QUICKINTOSH_BOOT_QS")) bootNotify.running = true
        }
    }
    onBootStageChanged: if (bootStage === 4) Qt.callLater(commitBoot)
    Process {
        id: bootNotify
        command: ["timeout", "2", Quickshell.env("QUICKINTOSH_BOOT_QS") || "qs",
                  "-p", Quickshell.shellDir + "/BootScreen.qml", "ipc", "call", "startup", "finish"]
    }

    readonly property bool desktopVisible: appRoot.interfaceShown && !quickGaming.immersive
    Binding { target: GameMode; property:"quickGaming"; value:quickGaming.immersive }
    readonly property var inbox: NotifService
    Gaming { id:quickGaming; active: appRoot.interfaceShown; locked: lockScreen.locked; onRequestPanel: name => { if(name==="notifications") Panels.notifCenterOpened=true } }
    Connections {
        target: Controllers
        function onPageChanged() { if (Controllers.page) Panels.ccOpened = false }
    }
    Connections {
        target: quickGaming
        function onImmersiveChanged() {
            Panels.closeMenus()
            Panels.aboutOpened = false
            if (quickGaming.immersive) {
                WidgetState.closeGallery()
                MenuCoordinator.close()
            }
        }
    }
    ControllerDesktop { shell: Panels }

    WifiJoinPolicy {}
    property var windowManager:WindowManager
    property var macKeyboard: MacKeyboard
    Connections {
        target: AudioGraph.Pipewire.nodes
        function onValuesChanged() { restoreEffects.restart() }
    }
    Timer {
        id:restoreEffects
        running:true
        interval:1100
        property var endpoints:null
        onTriggered:{
            const nodes=AudioGraph.Pipewire.nodes.values.filter(n=>n.audio && !n.isStream)
            if(endpoints && nodes.length===endpoints.length && nodes.every(n=>endpoints.includes(n)))return
            if(effectRestore.running){restart();return}
            endpoints=nodes
            monitorRetry.stop()
            effectRestore.running=true
        }
    }
    Timer {
        id:monitorRetry
        property int attempt:0
        interval:attempt?1200:50
        onTriggered:if(monitorRestore.running)restart();else monitorRestore.running=true
    }
    Process {
        id:monitorRestore
        command:["python3",Quickshell.shellPath("settingsapp/monitor_audio.py")]
        stdinEnabled:true
        onStarted:{write(JSON.stringify({op:"restore"}));stdinEnabled=false}
        onExited:code=>{
            stdinEnabled=true
            if(code && monitorRetry.attempt++<4)monitorRetry.restart()
        }
    }
    Process {
        id:effectRestore
        command:["python3",Quickshell.shellPath("settingsapp/soundfx.py")]
        stdinEnabled:true
        onStarted:{write(JSON.stringify({op:"restore"}));stdinEnabled=false}
        onExited:{
            stdinEnabled=true
            monitorRetry.attempt=0
            monitorRetry.restart()
        }
    }
    // Less and less often while there is no PipeWire.
    Timer { id: retryAudio; interval: 5000; onTriggered: { interval = Math.min(60000, interval * 2); shareRouter.running = true } }
    Timer { interval: 60000; running: shareRouter.running; onTriggered: retryAudio.interval = 5000 }
    Process {
        id: shareRouter
        command: ["python3", Quickshell.shellPath("intelligence/share_audio.py"), "--service"]
        running: true
        stdinEnabled: true
        onExited: code => { if (code !== 0) retryAudio.restart() }
    }

    LazyLoader {
        active:appRoot.desktopVisible
        Scope {
            IntelligenceEdgeGlow{}
            EmojiPicker{}
            SocketServer {
                active: Quickshell.env("XDG_RUNTIME_DIR") !== ""
                path: Theme.glassSocket
                handler: Socket {
                    parser: SplitParser { onRead: line => Theme.receiveGlass(line) }
                }
            }
        
            SelectionActions {}
            ActionRing {}
            DragBasket {}
            TransformWindow {}
            FloatingMusic {}
            FloatingTray {}
        }
    }
    property var renderPolicy:RenderingState
    readonly property var displayManager:MonitorState
    readonly property var notificationAudio:NotificationAudio
    LazyLoader{active:appRoot.desktopVisible;DesktopMenuLayer{}}
    FullscreenPrivacy{}
    Binding{target:AudioFeedback;property:"panelOpen";value:Panels.volumeOpened || Panels.ccOpened}
    Binding{target:AudioFeedback;property:"nativeVisible";value:osdLoader.item?.visibleOSD || false}
    function lockWithTouchId() {
        Quickshell.execDetached([Quickshell.env("HOME") + "/.config/quickintosh/hypr/lock-screen.sh"])
    }
    // Its picture is made now if it takes long, not while somebody waits for the lock. An older script would lock.
    readonly property string lockPicture: ShellConfig.options.wallpaper.lockscreenPath || ShellConfig.options.wallpaper.path
    onLockPictureChanged: lockPictureTimer.restart()
    Timer {
        id: lockPictureTimer
        interval: 3000
        running: true
        onTriggered: Quickshell.execDetached(["sh", "-c", 'grep -q -e "= --picture" "$1" && exec "$1" --picture', "sh",
            Quickshell.env("HOME") + "/.config/quickintosh/hypr/lock-screen.sh"])
    }
    SettingsRuntime{enabled:appRoot.interfaceShown;locked:lockScreen.locked;onLockRequested:appRoot.lockWithTouchId()}
    LazyLoader{active:appRoot.desktopVisible;WidgetSettings{}}
    QuickLookIntegration {enabled:appRoot.desktopVisible;locked:lockScreen.locked}
    WallpaperTheming {enabled:appRoot.desktopVisible && !lockScreen.locked}
    GlobalShortcut {appid:"quickintosh";name:"clipboard";description:I18n.tr("Open clipboard history");onPressed:{LauncherState.pendingAction="clipboard";LauncherState.requested()}}
    CaptureIntegration {
        enabled:appRoot.interfaceShown
        locked:lockScreen.locked
        onCaptured: Panels.closeMenus()
    }
    Connections{
        target:MenuCoordinator
        function onOpening() { Panels.closeMenus() }
    }
    Connections {
        target: Panels
        function onAnyOpenedChanged() { if (Panels.anyOpened) MenuCoordinator.close() }
    }
    ScreenEdges{enabled:appRoot.desktopVisible && !lockScreen.locked}
    LazyLoader{id:quickNoteLoader;active:appRoot.desktopVisible;QuickNote{}}
    HotCorners{
        enabled:appRoot.desktopVisible && !lockScreen.locked
        onActionRequested:action=>{
            MenuCoordinator.close()
            if(lockScreen.locked)return
            if(action==="controlCenter")Panels.ccOpened=true
            else if(action==="notifications")Panels.notifCenterOpened=true
            else if(action==="launchpad")LauncherState.openApplications()
            else if(action==="spotlight"){LauncherState.pendingAction="spotlight";LauncherState.requested()}
            else if(action==="clipboard"){LauncherState.pendingAction="clipboard";LauncherState.requested()}
            else if(action==="widgets")WidgetState.galleryZone="desktop"
            else if(action==="quickNote")quickNoteLoader.item?.open()
            else if(action==="focus")NotifService.dndEnabled=!NotifService.dndEnabled
            else if(action==="missionControl")Quickshell.execDetached(["hyprctl","eval","if MACOS_EXPOSE then MACOS_EXPOSE.toggle() end"])
            else if(action==="desktop")Quickshell.execDetached(["hyprctl","eval","if MACOS_REVEAL then MACOS_REVEAL.toggle() end"])
            else if(action==="lock")appRoot.lockWithTouchId()
            else if(action==="sleep")Quickshell.execDetached(["hyprctl","eval","hl.dispatch(hl.dsp.dpms({ action = \"disable\" }))"])
        }
    }
    RosaIntegration {
        id: rosaIsland
        enabled: !appRoot.startupCovered && appRoot.interfaceShown && appRoot.riceBarVisible && ShellConfig.options.topbar.notchVisible && !quickGaming.immersive
                 && ShellConfig.options.topbar.islandProvider === "rosa"
        locked: lockScreen.locked
        // Not brtValue: ambient and polled changes must not flash the island either.
        brightness: osdLoader.item?.brightness ?? -1
        onSettingsOpening: { Panels.ccOpened = false; Panels.notifCenterOpened = false; Panels.spotlightOpened = false; NotchState.close() }
    }

    GlobalShortcut {
        appid: "quickintosh"
        name: "spotlight"
        description: I18n.tr("Open Spotlight")
        onPressed: { LauncherState.pendingAction = "spotlight"; LauncherState.requested() }
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "launchpad"
        description: I18n.tr("Open Launchpad")
        onPressed: LauncherState.openApplications()
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "control-center"
        description: I18n.tr("Toggle Control Center")
        onPressed: Panels.ccOpened = !Panels.ccOpened
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "notifications"
        description: I18n.tr("Toggle Notification Center")
        onPressed: Panels.notifCenterOpened = !Panels.notifCenterOpened
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "close-panels"
        description: I18n.tr("Close active shell panels")
        onPressed: appRoot.closePanels()
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "emoji"
        description: I18n.tr("Toggle Emoji Picker")
        onPressed: {
            Panels.spotlightOpened = false
            Panels.ccOpened = false
            Panels.notifCenterOpened = false
            Panels.appleMenuOpened = false
            EmojiState.toggle()
        }
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "settings"
        description: I18n.tr("Open Settings")
        onPressed: SettingsLauncher.open("")
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "session"
        description: I18n.tr("Toggle Apple menu")
        onPressed: Panels.appleMenuOpened = !Panels.appleMenuOpened
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "logout"
        description: I18n.tr("Log Out")
        onPressed: PowerState.request("logout")
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "bar-toggle"
        description: I18n.tr("Toggle menu bar")
        onPressed: appRoot.riceBarVisible = !appRoot.riceBarVisible
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "dock-toggle"
        description: I18n.tr("Toggle Dock")
        onPressed: ShellConfig.options.dockAppearance.enable = !ShellConfig.options.dockAppearance.enable
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "dock-autohide"
        description: I18n.tr("Toggle Dock Auto-Hide")
        onPressed: ShellConfig.options.dockAppearance.hoverToReveal = !ShellConfig.options.dockAppearance.hoverToReveal
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "theme-mode"
        description: I18n.tr("Toggle dark mode")
        onPressed: ShellConfig.options.appearance.mode = Theme.isDark ? "light" : "dark"
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "nightlight"
        description: I18n.tr("Toggle Night Shift")
        onPressed: NightShift.toggle()
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "dnd"
        description: I18n.tr("Toggle Do Not Disturb")
        onPressed: NotifService.dndEnabled = !NotifService.dndEnabled
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "ai"
        description: I18n.tr("Toggle AI Assistant")
        onPressed: { if (AiConfig.provider === "chatgpt") appRoot.openAccountAssistant("voice"); else Panels.aiOpened = !Panels.aiOpened }
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "game-mode"
        description: I18n.tr("Toggle Game Mode")
        onPressed: GameMode.toggle()
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "keep-awake"
        description: I18n.tr("Toggle Keep Awake")
        onPressed: KeepAwake.toggle()
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "command-runner"
        description: I18n.tr("Open Command Runner")
        onPressed: { LauncherState.pendingAction = "command"; LauncherState.requested() }
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "wallpaper-picker"
        description: I18n.tr("Open Wallpaper Picker")
        onPressed: SettingsLauncher.open("WallpaperPage")
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "desktop-widgets"
        description: I18n.tr("Edit Desktop Widgets")
        onPressed: WidgetState.galleryZone = WidgetState.galleryZone === "desktop" ? "" : "desktop"
    }

    // Local Nix integration: no installer or compositor keybind replacement.
    PersistentProperties {
        id: riceReloadState
        reloadableId: "rice-shell-runtime"
        property bool barVisible: true
        property double requestedAt: 0
        property double completedAt: 0
        property string lastError: ""
    }
    property alias riceBarVisible: riceReloadState.barVisible
    Connections {
        target: Quickshell
        function onReloadCompleted() {
            riceReloadState.completedAt = Date.now()
            riceReloadState.lastError = ""
            Quickshell.inhibitReloadPopup()
        }
        function onReloadFailed(errorString) { riceReloadState.lastError = errorString }
    }
    function riceReload() {
        riceReloadState.requestedAt = Date.now()
        riceReloadState.lastError = ""
        FileDragState.reload()
    }
    GlobalShortcut {
        id: riceReloadShortcut
        appid: "quickintosh"
        name: "reload"
        description: I18n.tr("Reload Quickintosh")
        onPressed: Qt.callLater(appRoot.riceReload)
    }
    IpcHandler {
        target: "mediaKeys"
        function press(name: string): string { return MprisState.key(name) }
    }
    IpcHandler {
        target: "rice"
        function status(): string { return appRoot.bootReady ? "ready" : "loading" }
        function bootProgress(): int { return appRoot.bootStage }
        function reloadStatus(): string {
            return JSON.stringify({requestedAt: riceReloadState.requestedAt,
                completedAt: riceReloadState.completedAt, error: riceReloadState.lastError})
        }
        function reload(): void {
            // Coalesce queued requests and reply before replacing the graph.
            Qt.callLater(appRoot.riceReload)
        }
        function state(): string {
            return JSON.stringify({ launcher: Panels.spotlightOpened,
                controlCenter: Panels.ccOpened, notifications: Panels.notifCenterOpened,
                session: Panels.appleMenuOpened, bar: appRoot.riceBarVisible,
                dock: ShellConfig.options.dockAppearance.enable,
                theme: ShellConfig.options.appearance.mode, widgets: WidgetState.galleryZone,
                dnd: NotifService.dndEnabled, unread: NotifService.unreadCount, ai: Panels.aiOpened,
                gameMode: GameMode.enabled, keepAwake: KeepAwake.enabled,
                nightlight: NightShift.enabled, locked: lockScreen.locked })
        }
        function prepareStop(): void { if (GameMode.enabled) GameMode.disable() }
        function clipboard(): void { LauncherState.pendingAction = "clipboard"; LauncherState.requested() }
        function emoji(): void { Panels.spotlightOpened=false;Panels.ccOpened=false;Panels.notifCenterOpened=false;Panels.appleMenuOpened=false;EmojiState.toggle() }
        function command(): void { LauncherState.pendingAction = "command"; LauncherState.requested() }
        function launchpad(): void { LauncherState.openApplications() }
        function searchOrAsk(): void {
            LauncherState.pendingAction = "ask"
            LauncherState.requested()
        }
        function spotlightFavorites(): void {
            LauncherState.pendingAction = "favorites"
            LauncherState.requested()
        }
        function spotlight(): void { LauncherState.pendingAction = "spotlight"; LauncherState.requested() }
        function launcher(): void { Panels.spotlightOpened = !Panels.spotlightOpened }
        function controlCenter(): void { Panels.ccOpened = !Panels.ccOpened }
        function notifications(): void { Panels.notifCenterOpened = !Panels.notifCenterOpened }
        function session(): void { Panels.appleMenuOpened = !Panels.appleMenuOpened }
        function bar(): void { appRoot.riceBarVisible = !appRoot.riceBarVisible }
        function dock(): void { ShellConfig.options.dockAppearance.enable = !ShellConfig.options.dockAppearance.enable }
        function quickNote(): void { quickNoteLoader.item?.open() }
        function settings(): void { SettingsLauncher.open("") }
        function about(): void { Panels.aboutOpened=true }
        function applyBackground(target:string,encoded:string):void {
            const path=decodeURIComponent(encoded)
            if(!path.startsWith("/") || !["wallpaper","lockscreen"].includes(target))return
            WallpaperSettings.apply("",target,{path:path,video:WallpaperSettings.isVideo(path)})
        }
        function wallpaper(): void { SettingsLauncher.open("WallpaperPage") }
        function theme(): void { ShellConfig.options.appearance.mode = Theme.isDark ? "light" : "dark" }
        function nightlight(): void { NightShift.toggle() }
        function widgetGallery(zone: string): void { WidgetState.galleryZone = ["desktop", "notifCenter"].includes(zone) ? zone : "" }
        function widgets(): void { WidgetState.galleryZone = WidgetState.galleryZone === "desktop" ? "" : "desktop" }
        function dnd(): void { NotifService.dndEnabled = !NotifService.dndEnabled }
        function ai(): void {if(AiConfig.provider==='chatgpt'){appRoot.openAccountAssistant('voice')}else Panels.aiOpened=!Panels.aiOpened}
        function padMenu(): void { if(Controllers.desktop && !Controllers.locked) Controllers.systemAction(109) }
        function gaming(): void { Controllers.openQuickGaming() }
        function controllers(): void { Controllers.open("controllers") }
        function gamingOverlay(): void { Controllers.open("overlay") }
        function gameMode(): void { GameMode.toggle() }
        function keepAwake(): void { KeepAwake.toggle() }
        function closePanels(): void { appRoot.closePanels() }
    }

    function closePanels() {
        WorkspaceOverviewState.close()
        EmojiState.close()
        Panels.closeMenus()
        Panels.aboutOpened = false
        StatusMenuState.brightnessOpened = false
        MenuCoordinator.close()
        if (StatusMenuState.activeMenu) StatusMenuState.activeMenu.closeRequested()
        WidgetState.galleryZone = ""
    }
    function openAccountAssistant(mode) {
        IntelligencePopupState.present(mode)
    }
    property bool interfaceShown:    false
    property bool startupDecided:    false

    Connections {
        target: WorkspaceWatcher

        function onChanged() {
            Panels.closeMenus()
            StatusMenuState.brightnessOpened = false
        }
    }

    // Keeps an auto-hiding menu bar on screen. Unlike Panels.anyOpened this counts app
    // menus, tray menus and menu bar extras, but not the About window, which is an
    // ordinary window that can stay open.
    readonly property bool barHeld: Panels.ccOpened || Panels.appleMenuOpened || Panels.spotlightOpened || Panels.aiOpened ||
        Panels.notifCenterOpened || Panels.wifiOpened || Panels.ethernetOpened || Panels.bluetoothOpened || Panels.batteryOpened ||
        Panels.volumeOpened || StatusMenuState.brightnessOpened || NotchState.expanded || !!StatusMenuState.activeMenu

    Variants {
        model: appRoot.desktopVisible && appRoot.riceBarVisible ? Quickshell.screens : []
        PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

            id: topBarWindow
            readonly property bool overviewVisible: !!desktopWindows.item?.overviewPresented && screen?.name === WorkspaceOverviewState.output
            required property var modelData
            property bool _revealed: true
            readonly property int barHeight: 32
            screen: modelData
            anchors { top: true; left: true; right: true }
            implicitHeight: (NotchState.visualState === "idle" && !ShellConfig.options.topbar.notchVisible) ? barHeight : 420
            color: "transparent"
            exclusionMode: ExclusionMode.Normal
            exclusiveZone: topBarWindow.hideBar ? 0 : barHeight
            Binding { target: WorkspaceOverviewState; property: "menuBarZone"; when: topBarWindow.screen?.name === WorkspaceOverviewState.output; value: topBarWindow.exclusiveZone }
            WlrLayershell.keyboardFocus: NotchState.expanded ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

            // Without the built-in notch its hidden pill must not take clicks below the bar.
            mask: NotchState.visualState === "idle" || !_topBarItem.notchEnabled ? _barMask : _fullMask

            Region {
                id: _barMask
                item: _topBarItem
                Region { item: _topBarTriggerZone }
            }

            Region {
                id: _fullMask
                item: _topBarItem
                Region { item: _topBarTriggerZone }
                Region { item: _topBarItem.notchExpandedPanel }
            }

            HyprlandFocusGrab {
                active: NotchState.expanded
                windows: [topBarWindow]
                onCleared: NotchState.close()
            }

            readonly property bool hideBar: MenuBarMetrics.hides(MenuBarMetrics.hideMode,
                PrivacyPresentation.fullscreen(topBarWindow.screen?.name || ""))
            onHideBarChanged: {
                if (hideBar && !appRoot.barHeld && !_topBarLeaveDetector.hovered)
                    _topBarHideTimer.restart()
                else {
                    _topBarHideTimer.stop()
                    _revealed = true
                }
            }

            Connections {
                target: appRoot
                function onBarHeldChanged() {
                    if (!topBarWindow.hideBar) return
                    if (appRoot.barHeld) {
                        _topBarHideTimer.stop()
                        topBarWindow._revealed = true
                    } else if (!_topBarLeaveDetector.hovered) {
                        _topBarHideTimer.restart()
                    }
                }
            }

            Component.onCompleted: {
                if (topBarWindow.hideBar && !appRoot.barHeld) _topBarHideTimer.restart()
            }

            MouseArea {
                id: _topBarTriggerZone
                anchors { top: parent.top; left: parent.left; right: parent.right }
                height: 4
                hoverEnabled: true
                visible: topBarWindow.hideBar && !topBarWindow._revealed
                z: 10
                onEntered: {
                    _topBarHideTimer.stop()
                    topBarWindow._revealed = true
                }
            }

            Timer {
                id: _topBarHideTimer
                interval: 700
                onTriggered: {
                    if (topBarWindow.hideBar && !appRoot.barHeld) topBarWindow._revealed = false
                }
            }

            MenuBarBackground {
                anchors.fill:_topBarItem
                overviewVisible: topBarWindow.overviewVisible
                fullscreen:PrivacyPresentation.fullscreen(topBarWindow.screen.name)
            }
            TopBar {
                id: _topBarItem
                overviewVisible: topBarWindow.overviewVisible
                hostWindow:       topBarWindow
                notifServer:      _globalNotifServer
                anchors.topMargin: (topBarWindow.hideBar && !topBarWindow._revealed) ? -topBarWindow.barHeight : 0
                Behavior on anchors.topMargin {
                    enabled: topBarWindow.hideBar
                    NumberAnimation { duration:RenderPolicy.ShellMotion.duration(220); easing.type: Easing.OutCubic }
                }

                HoverHandler {
                    id: _topBarLeaveDetector
                    enabled: topBarWindow.hideBar
                    onHoveredChanged: {
                        if (!topBarWindow.hideBar) return
                        if (hovered) {
                            _topBarHideTimer.stop()
                        } else if (!appRoot.barHeld) {
                            _topBarHideTimer.restart()
                        }
                    }
                }
                appleMenuOpened:  Panels.appleMenuOpened
                spotlightOpened:  Panels.spotlightOpened
                notifUnreadCount: NotifService.unreadCount
                onToggleCC:           Panels.ccOpened           = !Panels.ccOpened
                onToggleAppleMenu:    Panels.appleMenuOpened    = !Panels.appleMenuOpened
                onToggleSpotlight:    Panels.spotlightOpened    = !Panels.spotlightOpened
                onToggleAI:{if(AiConfig.provider==='chatgpt'){appRoot.openAccountAssistant('text')}else Panels.aiOpened=!Panels.aiOpened}
                onToggleNotifCenter:  Panels.notifCenterOpened  = !Panels.notifCenterOpened
                onToggleWifi:         x => Panels.toggleAt("wifi", x)
                onToggleEthernet:         x => Panels.toggleAt("ethernet", x)
                onToggleBluetooth:    x => Panels.toggleAt("bluetooth", x)
                onToggleBattery:      x => Panels.toggleAt("battery", x)
                onToggleVolume:       x => Panels.toggleAt("volume", x)
            }
        }
    }

    LazyLoader {
        active:appRoot.desktopVisible
        Scope {
            AppleMenuWindow {
                opened: Panels.appleMenuOpened
                onCloseRequested: Panels.appleMenuOpened = false
                onStepRequested:  direction => MenuCoordinator.entered(direction)
                onOpenAbout:      Panels.aboutOpened     = true
                onLockRequested:  appRoot.lockWithTouchId()
                onPowerRequested: function(action) { PowerState.request(action) }
            }
        }
    }
    PowerConfirmWindow {
        action: PowerState.action
        onCancelled: PowerState.clear()
        onConfirmed: function(action) {
            PowerState.clear()
            var cmd = ""
            if (action === "poweroff")
                cmd = "hyprshutdown -t 'Shutting down...' --post-cmd 'systemctl poweroff' || systemctl poweroff"
            else if (action === "reboot")
                cmd = "hyprshutdown -t 'Restarting...' --post-cmd 'systemctl reboot' || systemctl reboot"
            else if (action === "bios")
                cmd = "hyprshutdown -t 'Restarting to BIOS...' --post-cmd 'systemctl reboot --firmware-setup' || systemctl reboot --firmware-setup"
            else if (action === "logout")
                cmd = "hyprshutdown -t 'Logging out...' || hyprctl dispatch 'hl.dsp.exit()'"
            if (cmd.length > 0)
                Quickshell.execDetached(["sh", "-c", cmd])
        }
    }
    LazyLoader {
        active:appRoot.desktopVisible
        Scope {
            AboutWindow {
                opened: Panels.aboutOpened
                onCloseRequested: Panels.aboutOpened = false
            }
            ControlCenter {
                opened: Panels.ccOpened
                onClosing: Panels.ccOpened = false
            }
            ControlGallery {}
        }
    }
    LazyLoader { id: bootDesktop; activeAsync: appRoot.desktopVisible && (!GameMode.enabled || KeepAwake.enabled || KeepAwake.active === true); DesktopLayer {} }
    LazyLoader{active:appRoot.desktopVisible;WidgetGallery{}}
    LazyLoader { id: bootDock; activeAsync: appRoot.desktopVisible && ShellConfig.options.dockAppearance.enable; Dock {} }
    LazyLoader {
        active:appRoot.desktopVisible
        id:desktopWindows
        Scope {
            readonly property bool overviewPresented: missionControl.presented
            WindowSwitcher {}
            WorkspaceOverview { id: missionControl }
            StageManager {}
            SpotlightWindow {
                opened: Panels.spotlightOpened
                onAskAssistant: (draft,voice) => {
                    if (AiConfig.provider === "chatgpt") {
                        if (voice) IntelligencePopupState.present("voice")
                        else IntelligencePopupState.draft(draft)
                    } else {
                        assistantWindow.pendingDraft = draft
                        assistantWindow.startVoice = voice
                        Panels.aiOpened = true
                    }
                }
                onCloseRequested: Panels.spotlightOpened = false
            	onOpenRequested:  Panels.spotlightOpened = true
            }
            AiWindow {
                id: assistantWindow
                opened: Panels.aiOpened
                onClosing: Panels.aiOpened = false
            }
            NotifCenter {
                opened:      Panels.notifCenterOpened
                notifServer: _globalNotifServer
                onClosing:   Panels.notifCenterOpened = false
            }
            NotifPopup {
                notifServer: _globalNotifServer
            }
        }
    }
    LazyLoader {
        active:appRoot.desktopVisible
        id:osdLoader
        Scope {
            readonly property bool visibleOSD: _osd._visible
            readonly property real brightness: _osd.islandBrtValue
            OSD {
                id: _osd
                blocked: rosaIsland.osdActive || Panels.ccOpened
                         || Panels.wifiOpened || Panels.ethernetOpened
                         || Panels.bluetoothOpened
                         || Panels.aiOpened
                         || Panels.notifCenterOpened
                         || Panels.spotlightOpened
                         || StatusMenuState.brightnessOpened
                batteryShowing: _batteryOSD.isShowing
            }
        
            BatteryOSD {
                id: _batteryOSD
            }
        }
    }
    NotificationServer {
        inlineReplySupported:true
        id: _globalNotifServer
        onNotification: notification => NotifService.receive(notification)
        keepOnReload:        true
        bodyMarkupSupported: true
        actionsSupported:    true
        imageSupported:      true
    }

    LockScreen {
        id: lockScreen
    }

    Process {
        id: startupLockCheck
        command: ["sh", "-c", "m=\"${XDG_RUNTIME_DIR:-/tmp}/quickintosh-startup-lock-$HYPRLAND_INSTANCE_SIGNATURE\"; if [ -e \"$m\" ]; then echo skip; else : > \"$m\"; echo lock; fi"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.trim() === "lock") lockScreen.lock()
                else appRoot.interfaceShown = true
            }
        }
    }

    function decideStartup() {
        if (startupDecided || !ShellConfig.ready) return
        startupDecided = true
        if (ShellConfig.options.lockscreen.lockAtStartup) startupLockCheck.running = true
        else interfaceShown = true
    }

    Connections {
        target: ShellConfig
        function onReadyChanged() { appRoot.decideStartup() }
    }

    Connections {
        target: lockScreen
        function onLockedChanged() {
            if (lockScreen.locked) appRoot.closePanels()
            else if (appRoot.startupDecided) appRoot.interfaceShown = true
        }
    }

    Timer {
        interval: 6000
        running: true
        onTriggered: {
            if (!appRoot.interfaceShown && !lockScreen.locked) appRoot.interfaceShown = true
        }
    }

    Component.onCompleted: { Theme.appliesToApps=true; ShelfState.desktop=true; appRoot.decideStartup() }

    LazyLoader {
        active:appRoot.desktopVisible
        Scope {
            StatusSubMenuWindow {
                opened: StatusMenuState.brightnessOpened
                xPos: StatusMenuState.brightnessX
                onCloseRequested: StatusMenuState.brightnessOpened=false
                contentComponent: Component { DisplayPanel {} }
            }
            StatusSubMenuWindow {
                opened: Panels.wifiOpened
                xPos: Panels.wifiX
                onCloseRequested: Panels.wifiOpened = false
                contentComponent: Component {
                    CCWifiPanel { opened: Panels.wifiOpened }
                }
            }
        
            StatusSubMenuWindow {
                opened: Panels.ethernetOpened
                xPos: Panels.ethernetX
                onCloseRequested: Panels.ethernetOpened = false
                contentComponent: Component {
                    EthernetPanel {}
                }
            }
        
            StatusSubMenuWindow {
                opened: Panels.bluetoothOpened
                xPos: Panels.bluetoothX
                onCloseRequested: Panels.bluetoothOpened = false
                contentComponent: Component {
                    CCBluetoothPanel { panelOpen: Panels.bluetoothOpened }
                }
            }
        
            StatusSubMenuWindow {
                opened: Panels.batteryOpened
                xPos: Panels.batteryX
                onCloseRequested: Panels.batteryOpened = false
                contentComponent: Component {
                    BatteryPanel {}
                }
            }
        
            StatusSubMenuWindow {
                glassMaterial:true
                opened: Panels.volumeOpened
                xPos: Panels.volumeX
                onCloseRequested: Panels.volumeOpened = false
                contentComponent: Component {
                    VolumePanel {}
                }
            }
        }
    }

}
