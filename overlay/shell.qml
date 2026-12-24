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
import qs.ui.lockscreen
import qs.ui.desktop
import qs.ui.widgets

ShellRoot {
    id: appRoot
    property bool bootReady:false
    property bool startupCovered:false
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

    function publishMenuButtons(){StatusMenuState.openedPanels=({ccOpened:appRoot.ccOpened,wifiOpened:appRoot.wifiOpened,ethernetOpened:appRoot.ethernetOpened,bluetoothOpened:appRoot.bluetoothOpened,batteryOpened:appRoot.batteryOpened,volumeOpened:appRoot.volumeOpened})}
    Connections {target:appRoot
        function onCcOpenedChanged(){appRoot.publishMenuButtons()}
        function onWifiOpenedChanged(){appRoot.publishMenuButtons()}
        function onEthernetOpenedChanged(){appRoot.publishMenuButtons()}
        function onBluetoothOpenedChanged(){appRoot.publishMenuButtons()}
        function onBatteryOpenedChanged(){appRoot.publishMenuButtons()}
        function onVolumeOpenedChanged(){appRoot.publishMenuButtons()}
        Component.onCompleted:appRoot.publishMenuButtons()
    }

    property var topBarMenuOwners:({})
    function syncTopBarPanel(name) {
        let owner=topBarMenuOwners[name]
        if(!owner){owner={closeRequested:()=>{appRoot[name]=false}};topBarMenuOwners[name]=owner}
        if(appRoot[name])StatusMenuState.activate(owner)
        else StatusMenuState.release(owner)
    }
    Connections {
        target:appRoot
        function onCcOpenedChanged(){appRoot.syncTopBarPanel("ccOpened")}
        function onNotifCenterOpenedChanged(){appRoot.syncTopBarPanel("notifCenterOpened")}
        function onAppleMenuOpenedChanged(){appRoot.syncTopBarPanel("appleMenuOpened")}
        function onSpotlightOpenedChanged(){appRoot.syncTopBarPanel("spotlightOpened")}
        function onAiOpenedChanged(){appRoot.syncTopBarPanel("aiOpened")}
    }
    IntelligenceEdgeGlow{}
    EmojiPicker{}
    SelectionActions {}
    ActionRing {}
    DragBasket {}
    TransformWindow {}
    FloatingMusic {}
    FloatingTray {}
    property var renderPolicy:RenderingState
    readonly property var displayManager:MonitorState
    readonly property var notificationAudio:NotificationAudio
    LazyLoader{active:appRoot.interfaceShown;DesktopMenuLayer{}}
    FullscreenPrivacy{}
    Binding{target:AudioFeedback;property:"panelOpen";value:appRoot.volumeOpened || appRoot.ccOpened}
    Binding{target:AudioFeedback;property:"nativeVisible";value:_osd._visible}
    function lockWithTouchId() {
        Quickshell.execDetached([Quickshell.env("HOME") + "/.config/quickintosh/hypr/lock-screen.sh"])
    }
    SettingsRuntime{enabled:appRoot.interfaceShown;locked:lockScreen.locked;onLockRequested:appRoot.lockWithTouchId()}
    WidgetSettings{}
    QuickLookIntegration {enabled:appRoot.interfaceShown;locked:lockScreen.locked}
    WallpaperTheming {enabled:appRoot.interfaceShown && !lockScreen.locked}
    GlobalShortcut {appid:"quickintosh";name:"clipboard";description:I18n.tr("Open clipboard history");onPressed:{LauncherState.pendingAction="clipboard";LauncherState.requested()}}
    CaptureIntegration {
        enabled:appRoot.interfaceShown
        locked:lockScreen.locked
        onCaptured: {appRoot.spotlightOpened=false;appRoot.aiOpened=false;appRoot.ccOpened=false;appRoot.notifCenterOpened=false;appRoot.appleMenuOpened=false;appRoot.wifiOpened=false;appRoot.ethernetOpened=false;appRoot.bluetoothOpened=false;appRoot.batteryOpened=false;appRoot.volumeOpened=false;NotchState.close()}
    }
    Connections{
        target:MenuCoordinator
        function onOpening(){
            appRoot.ccOpened=false;appRoot.notifCenterOpened=false;appRoot.appleMenuOpened=false
            appRoot.wifiOpened=false;appRoot.ethernetOpened=false;appRoot.bluetoothOpened=false;appRoot.batteryOpened=false
            appRoot.volumeOpened=false;appRoot.spotlightOpened=false;appRoot.aiOpened=false;NotchState.close()
        }
    }
    onAnySubmenuOpenedChanged:if(appRoot.anySubmenuOpened)MenuCoordinator.close()
    ScreenEdges{enabled:appRoot.interfaceShown && !lockScreen.locked}
    QuickNote{id:quickNote}
    HotCorners{
        enabled:appRoot.interfaceShown && !lockScreen.locked
        onActionRequested:action=>{
            MenuCoordinator.close()
            if(lockScreen.locked)return
            if(action==="controlCenter")appRoot.ccOpened=true
            else if(action==="notifications")appRoot.notifCenterOpened=true
            else if(action==="launchpad")LauncherState.openApplications()
            else if(action==="spotlight"){LauncherState.pendingAction="spotlight";LauncherState.requested()}
            else if(action==="clipboard"){LauncherState.pendingAction="clipboard";LauncherState.requested()}
            else if(action==="widgets")WidgetState.galleryZone="desktop"
            else if(action==="quickNote")quickNote.open()
            else if(action==="focus")NotifService.dndEnabled=!NotifService.dndEnabled
            else if(action==="missionControl")Quickshell.execDetached(["hyprctl","eval","if MACOS_EXPOSE then MACOS_EXPOSE.toggle() end"])
            else if(action==="desktop")Quickshell.execDetached(["hyprctl","eval","if MACOS_REVEAL then MACOS_REVEAL.toggle() end"])
            else if(action==="lock")appRoot.lockWithTouchId()
            else if(action==="sleep")Quickshell.execDetached(["hyprctl","eval","hl.dispatch(hl.dsp.dpms({ action = \"disable\" }))"])
        }
    }
    RosaIntegration {
        id: rosaIsland
        enabled: !appRoot.startupCovered && appRoot.interfaceShown && appRoot.riceBarVisible && ShellConfig.options.topbar.notchVisible
                 && ShellConfig.options.topbar.islandProvider === "rosa"
        locked: lockScreen.locked
        // Not brtValue: ambient and polled changes must not flash the island either.
        brightness: _osd.islandBrtValue
        onSettingsOpening: { appRoot.ccOpened = false; appRoot.notifCenterOpened = false; appRoot.spotlightOpened = false; NotchState.close() }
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
        onPressed: appRoot.ccOpened = !appRoot.ccOpened
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "notifications"
        description: I18n.tr("Toggle Notification Center")
        onPressed: appRoot.notifCenterOpened = !appRoot.notifCenterOpened
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "close-panels"
        description: I18n.tr("Close active shell panels")
        onPressed: {
            EmojiState.close()
            appRoot.spotlightOpened = false
            appRoot.ccOpened = false
            appRoot.notifCenterOpened = false
            appRoot.appleMenuOpened = false
            appRoot.aboutOpened = false
            appRoot.aiOpened = false
            appRoot.wifiOpened = false
            appRoot.ethernetOpened = false
            appRoot.bluetoothOpened = false
            appRoot.batteryOpened = false
            appRoot.volumeOpened = false
            NotchState.close()
            if (StatusMenuState.activeMenu) StatusMenuState.activeMenu.closeRequested()
            WidgetState.galleryZone = ""
        }
    }
    GlobalShortcut {
        appid: "quickintosh"
        name: "emoji"
        description: I18n.tr("Toggle Emoji Picker")
        onPressed: {
            appRoot.spotlightOpened = false
            appRoot.ccOpened = false
            appRoot.notifCenterOpened = false
            appRoot.appleMenuOpened = false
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
        onPressed: appRoot.appleMenuOpened = !appRoot.appleMenuOpened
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
        onPressed: { if (AiConfig.provider === "chatgpt") appRoot.openAccountAssistant("voice"); else appRoot.aiOpened = !appRoot.aiOpened }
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
            return JSON.stringify({ launcher: appRoot.spotlightOpened,
                controlCenter: appRoot.ccOpened, notifications: appRoot.notifCenterOpened,
                session: appRoot.appleMenuOpened, bar: appRoot.riceBarVisible,
                dock: ShellConfig.options.dockAppearance.enable,
                theme: ShellConfig.options.appearance.mode, widgets: WidgetState.galleryZone,
                dnd: NotifService.dndEnabled, ai: appRoot.aiOpened,
                gameMode: GameMode.enabled, keepAwake: KeepAwake.enabled,
                nightlight: NightShift.enabled, locked: lockScreen.locked })
        }
        function prepareStop(): void { if (GameMode.enabled) GameMode.disable() }
        function clipboard(): void { LauncherState.pendingAction = "clipboard"; LauncherState.requested() }
        function emoji(): void { appRoot.spotlightOpened=false;appRoot.ccOpened=false;appRoot.notifCenterOpened=false;appRoot.appleMenuOpened=false;EmojiState.toggle() }
        function command(): void { LauncherState.pendingAction = "command"; LauncherState.requested() }
        function launchpad(): void { LauncherState.openApplications() }
        function spotlight(): void { LauncherState.pendingAction = "spotlight"; LauncherState.requested() }
        function launcher(): void { appRoot.spotlightOpened = !appRoot.spotlightOpened }
        function controlCenter(): void { appRoot.ccOpened = !appRoot.ccOpened }
        function notifications(): void { appRoot.notifCenterOpened = !appRoot.notifCenterOpened }
        function session(): void { appRoot.appleMenuOpened = !appRoot.appleMenuOpened }
        function bar(): void { appRoot.riceBarVisible = !appRoot.riceBarVisible }
        function dock(): void { ShellConfig.options.dockAppearance.enable = !ShellConfig.options.dockAppearance.enable }
        function quickNote(): void { quickNote.open() }
        function settings(): void { SettingsLauncher.open("") }
        function about(): void { appRoot.aboutOpened=true }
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
        function ai(): void {if(AiConfig.provider==='chatgpt'){appRoot.openAccountAssistant('voice')}else appRoot.aiOpened=!appRoot.aiOpened}
        function gameMode(): void { GameMode.toggle() }
        function keepAwake(): void { KeepAwake.toggle() }
        function closePanels(): void {
            EmojiState.close()
            appRoot.spotlightOpened = false
            appRoot.ccOpened = false
            appRoot.notifCenterOpened = false
            appRoot.appleMenuOpened = false
            appRoot.aboutOpened = false
            appRoot.aiOpened = false
            appRoot.wifiOpened = false
            appRoot.ethernetOpened = false
            appRoot.bluetoothOpened = false
            appRoot.batteryOpened = false
            appRoot.volumeOpened = false
            NotchState.close()
            if (StatusMenuState.activeMenu) StatusMenuState.activeMenu.closeRequested()
            WidgetState.galleryZone = ""
        }
    }

    onCcOpenedChanged: { if (ccOpened) notifCenterOpened = false }
    onNotifCenterOpenedChanged: { if (notifCenterOpened) ccOpened = false }
    property bool ccOpened:          false
    property bool appleMenuOpened:   false
    property bool aboutOpened:       false
    property bool spotlightOpened:   false

    function openAccountAssistant(mode) {
        IntelligencePopupState.present(mode)
    }
    property bool aiOpened:          false
    property bool notifCenterOpened: false
    property bool wifiOpened:        false
    property bool ethernetOpened:        false
    property bool bluetoothOpened:   false
    property int  wifiX:             0
    property int  ethernetX:             0
    property int  bluetoothX:        0
    property bool batteryOpened:     false
    property int  batteryX:          0
    property bool volumeOpened:      false
    property int  volumeX:           0
    property bool interfaceShown:    false
    property bool startupDecided:    false

    Connections {
        target: WorkspaceWatcher

        function onChanged() {
            appRoot.ccOpened          = false
            appRoot.appleMenuOpened   = false
            appRoot.spotlightOpened   = false
            appRoot.aiOpened          = false
            appRoot.notifCenterOpened = false
            appRoot.wifiOpened        = false
            appRoot.ethernetOpened        = false
            appRoot.bluetoothOpened   = false
            appRoot.batteryOpened     = false
            appRoot.volumeOpened      = false
            NotchState.close()
        }
    }

    readonly property bool anySubmenuOpened: ccOpened || appleMenuOpened || aboutOpened ||
        spotlightOpened || aiOpened || notifCenterOpened || wifiOpened || ethernetOpened || bluetoothOpened ||
        batteryOpened || volumeOpened || NotchState.expanded

    // Keeps an auto-hiding menu bar on screen. Unlike anySubmenuOpened this counts app
    // menus, tray menus and menu bar extras, but not the About window, which is an
    // ordinary window that can stay open.
    readonly property bool barHeld: ccOpened || appleMenuOpened || spotlightOpened || aiOpened ||
        notifCenterOpened || wifiOpened || ethernetOpened || bluetoothOpened || batteryOpened ||
        volumeOpened || NotchState.expanded || !!StatusMenuState.activeMenu

    Variants {
        model: appRoot.interfaceShown && appRoot.riceBarVisible ? Quickshell.screens : []
        PanelWindow {
            id: topBarWindow
            required property var modelData
            property bool _revealed: true
            readonly property int barHeight: 32
            screen: modelData
            anchors { top: true; left: true; right: true }
            implicitHeight: (NotchState.visualState === "idle" && !ShellConfig.options.topbar.notchVisible) ? barHeight : 420
            color: "transparent"
            exclusionMode: ExclusionMode.Normal
            exclusiveZone: ShellConfig.options.menuBar.autoHide ? 0 : barHeight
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

            Connections {
                target: ShellConfig.options.menuBar
                function onAutoHideChanged() {
                    if (ShellConfig.options.menuBar.autoHide) {
                        if (!appRoot.barHeld) _topBarHideTimer.restart()
                    } else {
                        _topBarHideTimer.stop()
                        topBarWindow._revealed = true
                    }
                }
            }

            Connections {
                target: appRoot
                function onBarHeldChanged() {
                    if (!ShellConfig.options.menuBar.autoHide) return
                    if (appRoot.barHeld) {
                        _topBarHideTimer.stop()
                        topBarWindow._revealed = true
                    } else if (!_topBarLeaveDetector.hovered) {
                        _topBarHideTimer.restart()
                    }
                }
            }

            Component.onCompleted: {
                if (ShellConfig.options.menuBar.autoHide && !appRoot.barHeld) _topBarHideTimer.restart()
            }

            MouseArea {
                id: _topBarTriggerZone
                anchors { top: parent.top; left: parent.left; right: parent.right }
                height: 4
                hoverEnabled: true
                visible: ShellConfig.options.menuBar.autoHide && !topBarWindow._revealed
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
                    if (ShellConfig.options.menuBar.autoHide && !appRoot.barHeld) topBarWindow._revealed = false
                }
            }

            MenuBarBackground {
                anchors.fill:_topBarItem
                fullscreen:PrivacyPresentation.fullscreen(topBarWindow.screen.name)
            }
            TopBar {
                id: _topBarItem
                hostWindow:       topBarWindow
                notifServer:      NotifService.server
                anchors.topMargin: (ShellConfig.options.menuBar.autoHide && !topBarWindow._revealed) ? -topBarWindow.barHeight : 0
                Behavior on anchors.topMargin {
                    enabled: ShellConfig.options.menuBar.autoHide
                    NumberAnimation { duration:RenderPolicy.ShellMotion.duration(220); easing.type: Easing.OutCubic }
                }

                HoverHandler {
                    id: _topBarLeaveDetector
                    enabled: ShellConfig.options.menuBar.autoHide
                    onHoveredChanged: {
                        if (!ShellConfig.options.menuBar.autoHide) return
                        if (hovered) {
                            _topBarHideTimer.stop()
                        } else if (!appRoot.barHeld) {
                            _topBarHideTimer.restart()
                        }
                    }
                }
                appleMenuOpened:  appRoot.appleMenuOpened
                spotlightOpened:  appRoot.spotlightOpened
                notifUnreadCount: NotifService.unreadCount
                onToggleCC:           appRoot.ccOpened           = !appRoot.ccOpened
                onToggleAppleMenu:    appRoot.appleMenuOpened    = !appRoot.appleMenuOpened
                onToggleSpotlight:    appRoot.spotlightOpened    = !appRoot.spotlightOpened
                onToggleAI:{if(AiConfig.provider==='chatgpt'){appRoot.openAccountAssistant('text')}else appRoot.aiOpened=!appRoot.aiOpened}
                onToggleNotifCenter:  appRoot.notifCenterOpened  = !appRoot.notifCenterOpened
                onToggleWifi:         (x) => { appRoot.wifiX = x; appRoot.wifiOpened = !appRoot.wifiOpened }
                onToggleEthernet:         (x) => { appRoot.ethernetX = x; appRoot.ethernetOpened = !appRoot.ethernetOpened }
                onToggleBluetooth:    (x) => { appRoot.bluetoothX = x; appRoot.bluetoothOpened = !appRoot.bluetoothOpened }
                onToggleBattery:      (x) => { appRoot.batteryX = x; appRoot.batteryOpened = !appRoot.batteryOpened }
                onToggleVolume:       (x) => { appRoot.volumeX = x; appRoot.volumeOpened = !appRoot.volumeOpened }
            }
        }
    }

    AppleMenuWindow {
        opened: appRoot.appleMenuOpened
        onCloseRequested: appRoot.appleMenuOpened = false
        onOpenAbout:      appRoot.aboutOpened     = true
        onLockRequested:  appRoot.lockWithTouchId()
        onPowerRequested: function(action) { PowerState.request(action) }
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
    AboutWindow {
        opened: appRoot.aboutOpened
        onCloseRequested: appRoot.aboutOpened = false
    }
    ControlCenter {
        opened: appRoot.ccOpened
        onClosing: appRoot.ccOpened = false
    }
    ControlGallery {}
    LazyLoader { id: bootDesktop; activeAsync: appRoot.interfaceShown && (!GameMode.enabled || KeepAwake.enabled || KeepAwake.active === true); DesktopLayer {} }
    WidgetGallery {}
    LazyLoader { id: bootDock; activeAsync: appRoot.interfaceShown && ShellConfig.options.dockAppearance.enable; Dock {} }
    WindowSwitcher {}
    SpotlightWindow {
        opened: appRoot.spotlightOpened
        onCloseRequested: appRoot.spotlightOpened = false
    	onOpenRequested:  appRoot.spotlightOpened = true
    }
    AiWindow {
        opened: appRoot.aiOpened
        onClosing: appRoot.aiOpened = false
    }
    NotifCenter {
        opened:      appRoot.notifCenterOpened
        notifServer: NotifService.server
        onClosing:   appRoot.notifCenterOpened = false
    }
    NotifPopup {
        notifServer: NotifService.server
    }

    OSD {
        id: _osd
        blocked: rosaIsland.osdActive || appRoot.ccOpened
                 || appRoot.wifiOpened || appRoot.ethernetOpened
                 || appRoot.bluetoothOpened
                 || appRoot.aiOpened
                 || appRoot.notifCenterOpened
                 || appRoot.spotlightOpened
        batteryShowing: _batteryOSD.isShowing
    }

    BatteryOSD {
        id: _batteryOSD
    }

    LockScreen {
        id: lockScreen
    }

    Process {
        id: startupLockCheck
        command: ["sh", "-c", "m=\"${XDG_RUNTIME_DIR:-/tmp}/quickintosh-startup-lock\"; if [ -e \"$m\" ]; then echo skip; else : > \"$m\"; echo lock; fi"]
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
            if (!lockScreen.locked && appRoot.startupDecided) appRoot.interfaceShown = true
        }
    }

    Timer {
        interval: 6000
        running: true
        onTriggered: {
            if (!appRoot.interfaceShown && !lockScreen.locked) appRoot.interfaceShown = true
        }
    }

    Component.onCompleted: appRoot.decideStartup()

    StatusSubMenuWindow {
        opened: appRoot.wifiOpened
        xPos: appRoot.wifiX
        onCloseRequested: appRoot.wifiOpened = false
        contentComponent: Component {
            CCWifiPanel { panelOpen: appRoot.wifiOpened }
        }
    }

    StatusSubMenuWindow {
        opened: appRoot.ethernetOpened
        xPos: appRoot.ethernetX
        onCloseRequested: appRoot.ethernetOpened = false
        contentComponent: Component {
            EthernetPanel {}
        }
    }

    StatusSubMenuWindow {
        opened: appRoot.bluetoothOpened
        xPos: appRoot.bluetoothX
        onCloseRequested: appRoot.bluetoothOpened = false
        contentComponent: Component {
            CCBluetoothPanel { panelOpen: appRoot.bluetoothOpened }
        }
    }

    StatusSubMenuWindow {
        opened: appRoot.batteryOpened
        xPos: appRoot.batteryX
        onCloseRequested: appRoot.batteryOpened = false
        contentComponent: Component {
            BatteryPanel {}
        }
    }

    StatusSubMenuWindow {
        glassMaterial:true
        opened: appRoot.volumeOpened
        xPos: appRoot.volumeX
        onCloseRequested: appRoot.volumeOpened = false
        contentComponent: Component {
            VolumePanel {}
        }
    }
}
