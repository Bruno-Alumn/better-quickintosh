pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "SavedJson.js" as Saved

Singleton {
    id: root

    reloadableId: "shellConfig"

    Process {
        running: true
        command: ["mkdir", "-p", Quickshell.env("HOME") + "/.config/quickintosh/core"]
    }

    readonly property string filePath: Quickshell.env("HOME") + "/.config/quickintosh/shell-config.json"
    property alias options: configAdapter

    property bool ready: false
    // The file is there and cannot be read: go on with the defaults, and do not write them over it.
    property bool unreadable: false
    // The Settings app has this file too, and each writes all of it: see SavedJson.js.
    property bool _written: false
    readonly property var _side: Saved.side(configAdapter, value => value instanceof QtObject)
    function _parsed(view) { const raw = view.text(); return raw && raw.trim() && !Saved.damaged(raw) ? JSON.parse(raw) : null }
    function _store() {
        if (root.unreadable) return
        onDisk.reload()
        onDisk.waitForJob()
        const disk = root._parsed(onDisk)
        if (!disk) DamagedFile.keep(onDisk)
        root._side.merge(disk)
        root._written = true
        configFileView.writeAdapter()
        if (root._written) root._side.agree(disk) // or what is not on the disk would count as undone there
    }
    FileView { id: onDisk; path: root.filePath; blockLoading: true; printErrors: false }

    function deferGlassWrite() { glassWrite.restart() }
    Timer { id: glassWrite; interval: 90; onTriggered: configurationSave.start() }
    // When the configuration is loaded again. At the end of the process nothing of QML runs.
    Component.onDestruction: if (glassWrite.running || configurationSave.running) root._store()
    // Not put off by the next step of a slider: the shell shows what Settings writes.
    Timer{id:configurationSave;interval:50;onTriggered:root._store()}
    // Never over a change that is not written yet.
    Timer { id: configReload; interval: 30; onTriggered: if (configurationSave.running || glassWrite.running) restart(); else { configFileView.reload(); configFileView.waitForJob() } }
    FileView {
        id: configFileView
        path: root.filePath
        watchChanges: true
        blockWrites: true
        onSaveFailed: root._written = false
        onFileChanged: configReload.restart()
        // Before it is loaded there are only the defaults to write.
        onAdapterUpdated: if (root.ready && !glassWrite.running) configurationSave.start()
        onLoaded: {
            root.unreadable = false
            DamagedFile.keep(configFileView)
            // First: what is migrated below is a change of this side.
            root._side.loaded(root._parsed(configFileView))
            const backgrounds = configAdapter.wallpaper
            if (!backgrounds.independentLockBackground) {
                if (!backgrounds.lockscreenPath) backgrounds.lockscreenPath = backgrounds.path
                backgrounds.independentLockBackground = true
                configurationSave.start()
            }
            const firstLoad = !root.ready
            // Migrate once before publishing the first frame. Preserve output
            // overrides, playlists, favorites and the independent lock screen.
            const legacy = backgrounds.perWorkspace || {}
            if (Object.keys(legacy).length) {
                const first = legacy["1"] || {}
                const displays = Object.assign({}, backgrounds.perDisplay)
                for (const [output, choice] of Object.entries(first)) {
                    if (!choice || typeof choice !== "object") continue
                    const target = output ? Object.assign({}, displays[output]) : backgrounds
                    for (const field of ["path", "pathLight", "pathDark", "videoPath", "engine"]) {
                        if (choice[field] !== undefined) target[field] = choice[field]
                    }
                    if (output) displays[output] = target
                }
                backgrounds.perDisplay = displays
                backgrounds.perWorkspace = {}
                configurationSave.start()
            }
            // SettingsRuntime takes "never" for a wish to be in balanced mode. Without a rule it
            // leaves a profile picked by hand alone.
            if (configAdapter.battery.lowPowerRule === "never") configAdapter.battery.lowPowerRule = ""
            root.ready = true
            root._adoptPowerMode()
            if (configAdapter.spotlight.indexing.wallpaperDir === "~/Pictures/wallpaper") configAdapter.spotlight.indexing.wallpaperDir = "~/Pictures/Wallpapers"
            root.seedKeepAwake()
            root.seedCaptureWindows()
            root.seedAutoDarken()
            // Later changes arrive through _powerModeFile. Asking on every config reload can
            // read the old profile while a new one is still being applied.
            if (firstLoad && !_getProfileProc.running) _getProfileProc.running = true
        }
        onLoadFailed: function(error) {
            if (error === FileViewError.FileNotFound) {
                root.ready = true
                writeAdapter()
            } else if (!root.ready) { // later the values in memory are the right ones
                root.unreadable = true
                root.ready = true
            }
        }

        JsonAdapter {
            id: configAdapter

            property JsonObject dock: JsonObject {
                property list<var> pinnedApps: [
                    { "name": "Launchpad", "cmd": "__launchpad__", "icon": "", "iconPath": "", "autostart": false },
                    { "name": "Finder",   "cmd": "quickintosh-finder", "icon": "system-file-manager", "iconPath": "", "autostart": false },
                    { "name": "Terminal", "cmd": "kitty",   "icon": "kitty",               "iconPath": "", "autostart": false },
                    { "name": "Browser",  "cmd": "brave",   "icon": "brave-browser",       "iconPath": "", "autostart": false },
                    { "name": "Settings", "cmd": "",        "icon": "preferences-system",  "iconPath": "", "autostart": false }
                ]
                property list<var> pinnedFiles: []
            }

            property JsonObject battery: JsonObject {
                property string powerProfile: ""
                // "" | always | only-battery | only-ac: see BatteryHealthState.
                property string lowPowerRule: ""
            }

            property JsonObject capture: JsonObject {
                property bool recordSystemAudio:false
                property bool recordMic:false
                property bool recordCursor:true
                property int recordMaxSeconds:120
                property string videoDirectory:"~/Videos/Screencasts"
                property string translateLanguage:"pt"
                property bool autoSave:false
                property bool screenshotCursor:false
                property string directory:"~/Desktop"
                property string filenameTemplate:"Screenshot_{datetime}_{w}x{h}.png"
                property string feedback:"notification"
                property bool magnifier:true
                property string ocrLanguages:"eng+por"
                property string lastSaveDirectory:""
            }
            property JsonObject wifiJoin: JsonObject {
                property bool notify: false
                property string personal: "never"
            }
            property JsonObject topbar: JsonObject {
                property bool bluetoothActiveOnly: false
                property bool wifiActiveOnly: false
                property bool ethernetActiveOnly: false
                property bool soundActiveOnly: false
                property bool showWorkspaceManager: false
                property bool workspaceNumbers: true
                property string workspaceColorMode: "bar"
                property string workspaceCustomColor: "#007aff"
                property bool trayOnArrowOnly:false
                property bool backgroundEnabled:false
                property bool blurEnabled:false
                property bool liquidGlassEnabled:false
                property string backgroundColor:"#242428"
                property real backgroundOpacity:0.65
                property string foregroundMode:"auto"
                property string foregroundColor:"#fafafa"
                property bool logoVisible:true
                property string logoType:"mac"
                property string logoSource:""
                property string logoText:""
                property string logoColorMode:"follow"
                property string logoColor:"#fafafa"
                property int logoSize:18
                property string islandProvider: "rosa"
                property bool notchVisible:      true
                property bool weatherVisible:false
                property bool clockVisible:      true
                property bool clockTextVisible:  true
                property bool clockBadgeVisible: true

                property bool brightnessVisible:false
                property bool volumeVisible:true
                property bool batteryVisible:      true
                property bool batteryTextVisible:  true
                property bool batteryIconVisible:  true

                property bool showBluetooth:  true
                property bool showEthernet: true
                property bool showWifi:       true
                property bool showSystemTray: true
                property bool showControlCenter: true
                property bool showAI:            true
                property bool showSpotlight:     true
                property string clockFormat:  "ddd d MMM HH:mm"
                property int    barHeight:    30
            }

            property JsonObject terminalChrome: JsonObject {
                property bool enabled:true
                property int height:30
                property int titleMode:1
                property int opacity:20
                property int radius:13
                property bool blur:true
                property bool glass:true
                property bool doubleClick:true
            }
            property JsonObject dockAppearance: JsonObject {
                property string position:"bottom"
                property int innerPadding:8
                property int iconSpacing:3
                property int edgeDistance:4
                property string clickAction:"default"
                property list<var> clickOverrides: []
                property bool showTrash:true
                property bool confirmEmptyTrash:true
                property bool showDownloads:true
                property bool showRecentFiles:true
                property bool showRecentApps:true
                property int recentAppCount:3
                property list<var> recentAppBlacklist: []
                property string stackDisplay:"stack"
                property list<var> stackPreferences: []
                property string stackView:"automatic"
                property string stackSort:"modified"
                property bool minimizeToAppIcon:true
                property string minimizeEffect:"genie"
                property bool animateOpening:true
                property bool showIndicators:true
                property int hideDelay:500

                property bool enable:            true
                property bool showPinButton:     true
                property real height:            60
                property bool hoverToReveal:     true
                property bool monochromeIcons:   false
                property bool iconTint:          false
                property string iconTintColor:   "#0a84ff"
                property real iconTintStrength:  1.0
                property int  iconSize:          54
                property real iconScale:         1.15
                property int  iconOverflow:      4
                property real magnification:     1.50
                property bool magnificationEnabled: true
            }

            property JsonObject general: JsonObject {
                property string language: "auto"
                property real shellScale: 1.0
            }

            property JsonObject menuBar: JsonObject {
                property bool autoHide: false
                property string hideMode: ""
            }

            property JsonObject appearance: JsonObject {
                property var applicationIcons: ({})
                property string appsIconSource: ""
                property string appStoreIconSource: ""
                property bool wallpaperGtk:false
                property bool wallpaperFileIcons:false
                property string highlightMode:"accent"
                property string highlightColor:"#0a84ff"
                property string scrollbarVisibility:"always"
                property string sidebarSize:"medium"
                property string accentMode:"manual"
                property string iconStyle:"color"
                property string iconAppearance:"auto"
                property bool darkIconsAutomatic:false
                property string iconPaletteRole:"primary"
                property string iconLightColor:"#0061a4"
                property string iconDarkColor:"#9ecaff"
                property real iconTreatmentStrength:1.0
                property string iconTintMode:"auto"
                property string iconTintColor:"#0a84ff"
                property string accentColor:  "#1C7AFF"
                property real   panelOpacity: 0.85
                property bool   reduceMotion: false
                property string mode:         "glass"
                property string blurPreset:   ""
                property real   blurWindowOpacity: 0.80
                property real   blurWindowOpacityInactive: 0.80
                property var    blurParams:   ({})
                property var    glassElements: ({})
                property bool   blurLayers:   true
                property bool   blurLayerPopups: true
                property real   layerIgnoreAlpha: 0.05
                property real   blurSurfaceAlpha: 0.30
                property real   glassTintLight: 0.45
                property real   glassTintDark: 0.55
                property bool   glassAutoDarken: true
                property bool   glassAutoDarkenSeeded: false
                property real   glassDarkenThreshold: 0.70
                property real   glassDarkenStrength: 0.50
                property string accentOverride: ""
                property bool   blurApplied:  false
                // What the other apps were told last: prefer-light | prefer-dark.
                property string appScheme:    ""
                property string blurStatus:   ""
            }

            property JsonObject spotlight: JsonObject {
                property string layoutMode: "auto"
                property bool searchOrAsk: true
                property int listRows: 9
                property int gridRows: 4
                property int gridColumns: 7
                property bool suggestApps: true
                property bool suggestFiles: true
                property bool filePreviews: true
                property list<string> favoriteIds: []
                property list<string> recentIds: []
                property int usageReset: 0
                property string hotkey: "Super"

                property JsonObject aliases: JsonObject {
                    property string calc:     "="
                    property string search:   "?"
                    property string wall:     "~"
                    property string emoji:    ":"
                    property string sh:       "$"
                    property string todo:     "+"
                }

                property JsonObject sources: JsonObject {
                    property bool applications: true
                    property bool files:        true
                    property bool actions:      true
                    property bool webSearch:    true
                }

                property JsonObject clipboard: JsonObject {
                    property bool enabled: true
                    property int retentionMinutes: 480
                    property bool enableText:  true
                    property bool enableImage: true
                    property int  maxEntries:  60
                }

                property JsonObject indexing: JsonObject {
                    property string wallpaperDir:       "~/Pictures/Wallpapers"
                    property list<string> excludePaths: ["node_modules", "target", "dist", "build", "vendor", "venv", "__pycache__"]
                    property int fullReindexHours:       24
                    property int incrementalMinutes:     5
                }

                property list<string> disabledActions: []
            }

            property JsonObject notifications: JsonObject {
                property bool enable:      true
                property int  timeoutSecs: 5
            }

            property JsonObject sound: JsonObject {
                property bool  showOsd:    true
                property real  osdTimeout: 1.5
            }

            property JsonObject wallpaper: JsonObject {
                property var folders:[]
                property var favorites:[]
                property var perDisplay:({})
                property var engine:({})
                property var engineFolders:[]
                property var pendingWorkshopRemoval:[]
                property var engineControls:({})
                property var playlist:[]
                property int duration:900
                property bool cycling:false
                property bool randomize:false
                property string schedule:""
                property var perWorkspace:({})
                property string fit:'fill'
                property string backgroundColor:'#000000'
                property real dim:0
                property bool pauseFullscreen:true
                property bool pauseMaximized:false
                property int videoHeight:0
                property int videoFps:0
                property bool videoEnabled:true
                property bool videoPauseBattery:false
                property bool shuffleEnabled:false
                property int shuffleSeconds:900
                property bool shuffleRandom:true
                property bool shuffleFavorites:false
                property double shuffleLast:0 // when the picture changed by itself, in ms
                property bool showNames:false
                property int thumbnailSize:166
                property int transitionMs:350
                property string path: ""
                property string videoPath: ""
                property string pathDark: ""
                property string pathLight: ""

                property string lockscreenPath: ""
                property bool independentLockBackground: false
            }

            property JsonObject performance:JsonObject{
                property int maximumFps:0
                property int glassFps:0
                property int geometryFps:0
                property real textureScale:.5
                property real blurScale:.5
                property real motionScale:1
                property bool glassEnabled:true
                property bool blurEnabled:true
                property bool shadows:true
                property bool ambientAnimations:true
                property bool prewarm:true
                property bool measureFrames:false
                property bool cacheWidgetDrag:false
                property string renderer:"auto"
            }
            property JsonObject glass: JsonObject {
                property bool captureWindows: true
                property bool captureWindowsSeeded: false
                property int captureIntervalMs: 400
                property real windowOpacity: 1.0
                property var windowOpacityByClass: ({ "kitty": 0.3 })
            }

            property JsonObject edges:JsonObject{
                property bool roundedCorners:true
                property bool topCornersOnly:true
                property int cornerRadius:10
                property bool hideCornersFullscreen:true
                property bool roundMenuBackground:false
                property int menuCornerRadius:12
                property bool hotCorners:false
                property bool hideHotCornersFullscreen:true
                property int hotCornerDelay:200
                property string topLeftAction:"none"
                property string topRightAction:"none"
                property string bottomLeftAction:"none"
                property string bottomRightAction:"none"
                property int topLeftModifiers:0
                property int topRightModifiers:0
                property int bottomLeftModifiers:0
                property int bottomRightModifiers:0
            }
            property JsonObject lockscreen: JsonObject {
                property bool showOwnerMessage:false
                property string ownerMessage:""
                property int    clockStyle:  0

                property real   clockWeight: 1.0
                property bool   clockLarge:  true

                property bool   showNotifications:         true
                property bool   showNotificationPreviews:  true
                property bool   showMediaPlayer:            true
                property bool   showControlCenter:          true
                property bool   lockAtStartup:              false
            }

            property JsonObject session: JsonObject {
                property bool focus: false
                property bool focusOwned: false
                property bool keepAwake: false
                property double keepAwakeUntil: 0
                property bool gameMode: false
                property bool nightShift: false
                property int nightTemperature: 4000
                // off | sun: from sunset to sunrise, see NightShift.
                property string nightShiftSchedule: "off"
                // The half of the day the schedule applied last: day | night.
                property string nightShiftPhase: ""
                property bool nightSchedule: false
                property string nightFrom: "21:00"
                property string nightTo: "07:00"
                // What the hours applied last, see SettingsRuntime.
                property string nightHoursApplied: ""
            }

            property JsonObject controlCenter: JsonObject {
                property bool keepAwakeSeeded: true
                property list<var> items: [{"type": "wifiWidget", "uid": "wifiWidget", "x": 0, "y": 0}, {"type": "musicWidget", "uid": "musicWidget", "x": 2, "y": 0}, {"type": "btWidget", "uid": "btWidget", "x": 0, "y": 1}, {"type": "adWidget", "uid": "adWidget", "x": 1, "y": 1}, {"type": "focusWidget", "uid": "focusWidget", "x": 0, "y": 2}, {"type": "stageManagerWidget", "uid": "stageManagerWidget", "x": 2, "y": 2}, {"type": "mirrorWidget", "uid": "mirrorWidget", "x": 3, "y": 2}, {"type": "displayWidget", "uid": "displayWidget", "x": 0, "y": 3}, {"type": "volumeWidget", "uid": "volumeWidget", "x": 0, "y": 4}, {"type": "darkWidget", "uid": "darkWidget", "x": 0, "y": 5}, {"type": "calcWidget", "uid": "calcWidget", "x": 1, "y": 5}, {"type": "timerWidget", "uid": "timerWidget", "x": 2, "y": 5}, {"type": "shareWidget", "uid": "shareWidget", "x": 3, "y": 5}]
            }
        }
    }

    // For times beside other text: 12 or 24 hours, as in the menu bar.
    readonly property string timeFormat: /H/.test(String(options.topbar.clockFormat)) ? "HH:mm" : "h:mm AP"
    // For a clock that stands alone: 9:41, without AM or PM.
    function clockText(date) {
        const minutes = String(date.getMinutes()).padStart(2, "0")
        return timeFormat.startsWith("H") ? String(date.getHours()).padStart(2, "0") + ":" + minutes
                                          : (date.getHours() % 12 || 12) + ":" + minutes
    }
    // The "18:00–19:30" of a calendar, as in the menu bar: "6:00–7:30 PM".
    function eventTime(text) {
        const times = String(text || "").split("–").map(time => /^(\d\d):(\d\d)$/.exec(time))
        if (timeFormat.startsWith("H") || times.some(time => !time)) return text
        const half = time => time[1] < 12 ? " AM" : " PM"
        return times.map((time, i) => (time[1] % 12 || 12) + ":" + time[2]
            + (i + 1 < times.length && half(time) === half(times[i + 1]) ? "" : half(time))).join("–")
    }
    readonly property var pinnedApps:  options.dock.pinnedApps
    readonly property var pinnedFiles: options.dock.pinnedFiles

    function ccWidgetVisible(type) {
        var list = root.options.controlCenter.items
        for (var i = 0; i < list.length; i++) {
            if (list[i].type === type) return true
        }
        return false
    }

    function seedAutoDarken() {
        if (root.options.appearance.glassAutoDarkenSeeded) return
        root.options.appearance.glassAutoDarken = true
        root.options.appearance.glassAutoDarkenSeeded = true
    }

    function seedCaptureWindows() {
        if (root.options.glass.captureWindowsSeeded) return
        root.options.glass.captureWindows = true
        root.options.glass.captureWindowsSeeded = true
    }

    function seedKeepAwake() {
        if (root.options.controlCenter.keepAwakeSeeded) return
        root.setCcWidgetVisible("keepAwakeWidget", true)
        root.options.controlCenter.keepAwakeSeeded = true
    }

    function setCcWidgetVisible(type, visible) {
        var list = root.options.controlCenter.items.slice()
        if (visible) {
            if (root.ccWidgetVisible(type)) return
            list.push({ uid: type + "_" + Date.now(), type: type })
        } else {
            list = list.filter(function(item) { return item.type !== type })
        }
        root.options.controlCenter.items = list
    }

    readonly property string powerProfileScript: Quickshell.env("HOME") + "/.config/quickintosh/hypr/power-profile.sh"
    readonly property string powerProfile: options.battery.powerProfile
    readonly property bool profileBusy: _getProfileProc.running || _setProfileProc.running || pendingProfile !== ""
    property string pendingProfile: ""
    property string pendingRule: ""
    property string profileError: ""
    property bool profileAvailable: false
    function setPowerProfile(profileId,rule) {
        if (profileBusy || !["balanced","performance","power-saver"].includes(profileId)) return
        profileError = ""
        pendingProfile = profileId
        pendingRule = rule || ""
        _setProfileProc.running = true
    }
    function profileFailed() {
        pendingProfile = ""
        pendingRule = ""
        profileError = "Could not confirm the power profile."
    }
    function verifyProfile() {
        if (!_getProfileProc.running && !_setProfileProc.running) _getProfileProc.running = true
    }
    Process {
        id: _setProfileProc
        command: ["sh","-c",'exec "$1" set "$2"',"profile",root.powerProfileScript,root.pendingProfile]
        onExited: code => {
            if (code !== 0) root.profileFailed()
            else _getProfileProc.running = true
        }
    }
    Process {
        id: _getProfileProc
        command: ["sh","-c",'exec "$1" get',"profile",root.powerProfileScript]
        stdout: StdioCollector { id: profileOutput }
        onExited: code => {
            const reported = profileOutput.text.trim()
            root.profileAvailable = code === 0 && ["balanced","performance","power-saver"].includes(reported)
            if (root.profileAvailable && root.options.battery.powerProfile !== reported) root.options.battery.powerProfile = reported
            if (!root.pendingProfile) { if (root.profileAvailable) root.profileError = ""; return }
            if (!root.profileAvailable || root.pendingProfile !== reported) {
                root.profileFailed()
                return
            }
            root.options.battery.lowPowerRule = root.pendingRule
            root.pendingRule = ""
            root.pendingProfile = ""
            root.profileError = ""
        }
    }

    FileView {
        id: _powerModeFile
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickintosh-power-mode"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root._adoptPowerMode()
    }
    function _adoptPowerMode() {
        if (!root.ready || !_powerModeFile.loaded) return
        var val = _powerModeFile.text().trim()
        if (val === "eco") val = "power-saver"
        if ((val === "power-saver" || val === "balanced" || val === "performance")
            && val !== root.options.battery.powerProfile) {
            root.options.battery.powerProfile = val
        }
    }

    property var energyObservers: ({})
    readonly property bool energyVisible: Object.keys(root.energyObservers).length > 0
    function watchEnergy(id, active) {
        var next = Object.assign({}, root.energyObservers)
        if (active) next[id] = true
        else delete next[id]
        root.energyObservers = next
    }
    property var topConsumers: []
    property bool hasCollectedOnce: false
    readonly property bool energyLoading: energyVisible && !hasCollectedOnce
    function formatMemory(mb) {
        return mb >= 1024 ? (mb / 1024).toFixed(1) + " GB" : Math.round(mb) + " MB"
    }
    onEnergyVisibleChanged: {
        if (energyVisible) energyStart.restart()
        else {
            energyStart.stop()
            _sampleProc.running = false
        }
    }
    // Skip pages crossed during navigation and let the opening frame finish.
    Timer {
        id: energyStart
        interval: 120
        onTriggered: if (root.energyVisible) _sampleProc.running = true
    }
    Process {
        id: _sampleProc
        command: ["python3", Quickshell.shellDir + "/tools/energy-usage/sample-processes.py"]
        stdout: SplitParser {
            onRead: line => {
                if (!root.energyVisible) return
                const top = JSON.parse(line)
                for (const item of top) {
                    const prior = root.topConsumers.find(row => row.id === item.name)
                    const entry = item.app && !prior ? DesktopEntries.heuristicLookup(item.name) : null
                    item.id = item.name
                    item.icon = prior ? prior.icon : entry ? IconResolver.forApp(entry) : IconResolver.byName(item.name)
                    item.name = prior ? prior.name : entry?.name || item.name
                }
                root.topConsumers = top
                root.hasCollectedOnce = true
            }
        }
        onExited: {
            if (root.energyVisible) energyRetry.restart()
        }
    }
    Timer {
        id: energyRetry
        interval: 3000
        onTriggered: if (root.energyVisible && !_sampleProc.running) energyStart.restart()
    }
    Component.onCompleted: {
        _getProfileProc.running = true
    }
}
