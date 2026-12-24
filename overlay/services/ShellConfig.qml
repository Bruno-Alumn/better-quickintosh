pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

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

    Timer{id:configurationSave;interval:0;onTriggered:configFileView.writeAdapter()}
    FileView {
        id: configFileView
        path: root.filePath
        watchChanges: true
        onFileChanged: reload()
        onAdapterUpdated: configurationSave.restart()
        onLoaded: {
            const backgrounds = configAdapter.wallpaper
            if (!backgrounds.independentLockBackground) {
                if (!backgrounds.lockscreenPath) backgrounds.lockscreenPath = backgrounds.path
                backgrounds.independentLockBackground = true
                configurationSave.restart()
            }
            const firstLoad = !root.ready
            root.ready = true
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
                // never | always | only-battery | only-ac: see BatteryHealthState.
                property string lowPowerRule: "never"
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
            property JsonObject topbar: JsonObject {
                property bool trayOnArrowOnly:false
                property bool backgroundEnabled:false
                property bool blurEnabled:false
                property string backgroundColor:"#242428"
                property real backgroundOpacity:0.65
                property string foregroundMode:"auto"
                property string foregroundColor:"#fafafa"
                property bool logoVisible:true
                property string logoType:"linux"
                property string logoSource:""
                property string logoText:""
                property string logoColorMode:"follow"
                property string logoColor:"#fafafa"
                property int logoSize:18
                property string islandProvider: "rosa"
                property bool notchVisible:      true
                property bool clockVisible:      true
                property bool clockTextVisible:  true
                property bool clockBadgeVisible: true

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

            property JsonObject dockAppearance: JsonObject {
                property string position:"bottom"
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
            }

            property JsonObject appearance: JsonObject {
                property bool wallpaperGtk:false
                property bool wallpaperFileIcons:false
                property string highlightMode:"accent"
                property string highlightColor:"#0a84ff"
                property string scrollbarVisibility:"automatic"
                property string sidebarSize:"medium"
                property string accentMode:"manual"
                property string iconStyle:"color"
                property string iconAppearance:"auto"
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
                property real   glassTintDark: 0.40
                property bool   glassAutoDarken: true
                property bool   glassAutoDarkenSeeded: false
                property real   glassDarkenThreshold: 0.70
                property real   glassDarkenStrength: 0.50
                property string accentOverride: ""
                property bool   blurApplied:  false
                property string blurStatus:   ""
            }

            property JsonObject spotlight: JsonObject {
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
            }

            property JsonObject controlCenter: JsonObject {
                property bool keepAwakeSeeded: true
                property list<var> items: [
                    { "uid": "wifiWidget", "type": "wifiWidget", "x": 0, "y": 0 },
                    { "uid": "btWidget", "type": "btWidget", "x": 2, "y": 0 },
                    { "uid": "adWidget", "type": "adWidget", "x": 3, "y": 0 },
                    { "uid": "musicWidget", "type": "musicWidget", "x": 0, "y": 1 },
                    { "uid": "focusWidget", "type": "focusWidget", "x": 2, "y": 1 },
                    { "uid": "stageWidget", "type": "stageWidget", "x": 2, "y": 2 },
                    { "uid": "shareWidget", "type": "shareWidget", "x": 3, "y": 2 },
                    { "uid": "darkWidget", "type": "darkWidget", "x": 0, "y": 3 },
                    { "uid": "calcWidget", "type": "calcWidget", "x": 2, "y": 3 },
                    { "uid": "gameModeWidget", "type": "gameModeWidget", "x": 3, "y": 3 },
                    { "uid": "displayWidget", "type": "displayWidget", "x": 0, "y": 4 },
                    { "uid": "volumeWidget", "type": "volumeWidget", "x": 0, "y": 5 }
                ]
            }
        }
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

    function setPowerProfile(profileId) {
        var valid = (profileId === "power-saver" || profileId === "balanced" || profileId === "performance")
            ? profileId : "balanced"
        root.options.battery.powerProfile = valid
        _setProfileProc.running = false
        _setProfileProc.command = [root.powerProfileScript, "set", valid]
        _setProfileProc.running = true
    }

    Process {
        id: _setProfileProc
    }

    Process {
        id: _getProfileProc
        command: [root.powerProfileScript, "get"]
        stdout: SplitParser {
            onRead: function(data) {
                var val = data.trim()
                if ((val === "power-saver" || val === "balanced" || val === "performance") && val !== root.options.battery.powerProfile) {
                    root.options.battery.powerProfile = val
                }
            }
        }
    }

    FileView {
        id: _powerModeFile
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickintosh-power-mode"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            var val = text().trim()
            if (val === "eco") val = "power-saver"
            if ((val === "power-saver" || val === "balanced" || val === "performance")
                && val !== root.options.battery.powerProfile) {
                root.options.battery.powerProfile = val
            }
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
    onEnergyVisibleChanged: {
        if (energyVisible) { root.previousTimestamp = 0; root.energyMeasured = false; root.topConsumers = []; _sampleProc.running = true; energyFirstSample.restart() }
        else { energyFirstSample.stop(); _sampleProc.running = false }
    }
    Timer { id: energyFirstSample; interval: 1000; onTriggered: { if(root.energyVisible && !_sampleProc.running) _sampleProc.running = true } }
    property var previousSample: ({})
    property double previousTimestamp: 0
    property double memTotalKb: 1
    property var topConsumers: []
    // CPU use is a difference between two samples; the first one alone says nothing.
    property bool energyMeasured: false
    readonly property bool energyLoading:_sampleProc.running || energyFirstSample.running
    readonly property bool hasCollectedOnce: root.previousTimestamp > 0

    function formatMemory(mb) {
        if (mb >= 1024) return (mb / 1024).toFixed(1) + " GB"
        return Math.round(mb) + " MB"
    }

    Process {
        id: _memTotalProc
        command: ["bash", "-c", "awk '/^MemTotal:/{print $2}' /proc/meminfo"]
        stdout: SplitParser {
            onRead: function(data) {
                var v = parseFloat(data.trim())
                if (v > 0) root.memTotalKb = v
            }
        }
    }

    Process {
        id: _sampleProc
        command: ["python3", Quickshell.shellDir + "/tools/energy-usage/sample-processes.py"]
        property var pending: ({})
        stdout: SplitParser {
            onRead: function(data) {
                var line = data.trim()
                if (line.length === 0) return
                var parts = line.split(";")
                if (parts.length === 4) {
                    _sampleProc.pending[parts[0]] = {
                        cpu:  parseFloat(parts[1]),
                        rss:  parseFloat(parts[2]),
                        swap: parseFloat(parts[3])
                    }
                }
            }
        }
        onExited: function() {
            if (!root.energyVisible) { _sampleProc.pending = ({}); return }
            var now = Date.now()
            var current = _sampleProc.pending
            _sampleProc.pending = ({})

            if (root.previousTimestamp > 0) {
                var elapsedSec = (now - root.previousTimestamp) / 1000
                if (elapsedSec > 0.2) {
                    var results = []
                    for (var key in current) {
                        var prev = root.previousSample[key]
                        if (prev) {
                            var deltaTicks = current[key].cpu - prev.cpu
                            if (deltaTicks < 0) deltaTicks = 0
                            var cpuPct = (deltaTicks / 100) / elapsedSec * 100
                            var rssMb  = current[key].rss / 1024
                            var swapMb = current[key].swap / 1024
                            if (cpuPct > 0.3) {
                                results.push({
                                    name:  key,
                                    cpu:   cpuPct,
                                    rssMb: rssMb,
                                    swap:  swapMb,
                                    icon:  IconResolver.byName(key)
                                })
                            }
                        }
                    }
                    results.sort(function(a, b) { return (b.cpu - a.cpu) || (b.rssMb - a.rssMb) })
                    root.topConsumers = results.slice(0, 3)
                    root.energyMeasured = true
                }
            }

            root.previousSample   = current
            root.previousTimestamp = now
        }
    }

    Timer {
        interval: 3000
        running: root.energyVisible
        repeat: true
        onTriggered: {
            if (!_sampleProc.running) _sampleProc.running = true
        }
    }

    Component.onCompleted: {
        _memTotalProc.running = true
        // Process sampling is requested by visible energy views.
        _getProfileProc.running = true
    }
}
