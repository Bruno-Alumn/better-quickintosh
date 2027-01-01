import qs.startup as Startup
import "Library.js" as Library
import "SpotlightQuery.js" as Query
import "SpotlightRank.js" as Rank
import QtQuick
import QtQuick.Controls
import QtQuick.Controls.impl as Impl
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs as PadUI
import qs.components as Components
import qs.components.glass
import qs.services
import qs.ui.topbar.statusarea

Scope {
    id: root

    property bool opened: false
    signal closeRequested()
    signal openRequested()
    signal askAssistant(string draft, bool voice)
    property bool askMode: false

    Connections {
        target: LauncherState
        function onRequested() {
            if(LauncherState.pendingAction==='emoji'){LauncherState.pendingAction='';root.closeRequested();EmojiState.toggle();return}
            if (!root.opened) root.openRequested()
            // Asked again for what it shows: the shortcut closes it, as on a Mac.
            else if (root.shows(LauncherState.pendingAction)) { LauncherState.pendingAction = ""; spotlightLoader.item.closeGracefully() }
            else {if(spotlightLoader.item)spotlightLoader.item.reopen();root.applyPending()}
        }
    }

    function shows(action) {
        const win = spotlightLoader.item
        if (!win || win.closing || root.askMode || !["spotlight", "applications", "files", "actions", "clipboard"].includes(action)) return false
        return win.selectedAction === (action === "spotlight" ? "" : action)
    }

    Timer{id:appsWarmup;interval:250;onTriggered:{if(!root.opened && spotlightLoader.item)spotlightLoader.item.prepareApps()}}
    function takePending() {
        const action = LauncherState.pendingAction
        LauncherState.pendingAction = ""
        root.askMode = action === "ask" && ShellConfig.options.spotlight.searchOrAsk
        return action === "ask" ? "spotlight" : action
    }
    function applyPending() {
        if (LauncherState.pendingAction === "" || !spotlightLoader.item) return
        spotlightLoader.item.clickAction(takePending())
        spotlightLoader.item.openedIn = spotlightLoader.item.selectedAction
    }

    GlobalShortcut {
        name: "spotlight"
        description: I18n.tr("Toggle Spotlight")
        onPressed: {
            if (root.opened) {
                if (spotlightLoader.item) spotlightLoader.item.closeGracefully()
            } else {
                root.askMode = WindowManager.macKeys && ShellConfig.options.spotlight.searchOrAsk
                root.openRequested()
            }
        }
    }

    readonly property color glassColor: Theme.pick("#c0f2f2f2", "#c01e1e1e")
    readonly property color textColor:  Theme.textPrimary

    FileIndex {
        id: files
        launcherOpen: root.opened
        onFound: query => {
            const win = spotlightLoader.item
            if (win && win.selectedAction === "files" && win.query === query) win.refreshFiles(query)
        }
        // The first opening shows the newest files as soon as the list is loaded.
        onNewestChanged: {
            const win = spotlightLoader.item
            if (win && win.selectedAction === "files" && win.query === "") win.refreshFiles("")
        }
    }
    function queueFileSearch(query) { files.search(query, spotlightLoader.item?.fileTypes || []) }

    property bool _spotlightLoaded: false
    Timer { interval: 650; running: RenderingState.prewarm; onTriggered: root._spotlightLoaded = true }
    property double lastMetadataRefresh: 0
    Timer {
        id: metadataRefresh
        interval: 180
        onTriggered: {
            if (root.opened) files.refresh()
            if (!root.opened || Date.now() - root.lastMetadataRefresh < 10000) return
            root.lastMetadataRefresh = Date.now()
            RecentFiles.refresh()
            userActionsProc.running = true
        }
    }

    onOpenedChanged: {
        if (root.opened) {
            const wasLoaded = spotlightLoader.item !== null
            root._spotlightLoaded = true
            if (wasLoaded) { spotlightLoader.item.reopen(); root.applyPending() }
            metadataRefresh.restart()
        } else if (spotlightLoader.item) {
            spotlightLoader.item.closeGracefully()
        } else {
            root._spotlightLoaded = false
        }
    }

    ClipboardHistory {
        id: clipboardStore
        launcherOpen: root.opened
        presented: root.opened && spotlightLoader.item?.clipboardMode === true
        onCloseForPaste: spotlightLoader.item?.closeGracefully()
    }

    // What a query can find; see SpotlightQuery.js.
    readonly property var applications: DesktopEntries.applications.values
    readonly property var searchableApps: Query.searchableApps(root.applications)
    readonly property alias fileIndex: files
    readonly property var wallpapers: WallpaperLibrary.personal.map(item => Query.wallpaperRow(item, WallpaperLibrary.thumbnails[item.path]))
    readonly property var tasks: TasksState.tasks
    readonly property var actions: Query.systemActions().concat(userActions)
        .filter(action => Query.isOn(action, ShellConfig.options.spotlight.disabledActions))
    property var userActions: []

    Process {
        id: userActionsProc
        running: true
        command: ["bash", "-c", "dir=~/.config/quickintosh/spotlight/actions; mkdir -p \"$dir\"; find \"$dir\" -maxdepth 1 -type f -executable -printf '%f\\n' 2>/dev/null | sort"]
        stdout: StdioCollector { id: userActionsOut }
        onExited: root.userActions = userActionsOut.text.trim().split("\n").filter(Boolean).map(Query.userAction)
    }

    readonly property var appCategoryOrder: Query.appCategories()

    property var appUsage: ({})

    function recordAppUsage(data) {
        if (!data || typeof data.execute !== "function") return
        var key = data.name
        if (!key) return
        const prefs = ShellConfig.options.spotlight
        if (data.id) prefs.recentIds = [data.id].concat(Array.from(prefs.recentIds).filter(id=>id!==data.id)).slice(0,24)
        const counts = Object.assign({}, root.appUsage)
        counts[key] = (counts[key] || 0) + 1
        root.appUsage = counts
        usageSaveProc.command = ["sh", "-c", "d=~/.cache/quickshell; mkdir -p $d && printf %s \"$1\" > $d/.usage.$$ && mv -f $d/.usage.$$ $d/spotlight_app_usage.json", "sh", JSON.stringify(counts)]
        usageSaveProc.running = true
    }

    // What was picked for a query before. Queries are kept on this machine only, at most
    // 200 of them, and lose half their weight every 30 days without use.
    property var picks: ({})
    FileView {
        id: picksFile
        path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/quickintosh/spotlight-picks.json"
        printErrors: false
        onLoaded: {
            try {
                const saved = JSON.parse(text())
                if (saved && typeof saved === "object" && !Array.isArray(saved)) root.picks = saved
            } catch (_) {}
        }
    }
    function rememberPick(query, row) {
        const key = Query.rowKey(row)
        if (!key || query.trim() === "" || query.startsWith(">")) return
        root.picks = Rank.remember(root.picks, query, key, Query.today())
        picksFile.setText(JSON.stringify(root.picks))
    }

    Connections {
        target: ShellConfig.options.spotlight
        function onUsageResetChanged() {
            if (!ShellConfig.ready) return
            root.appUsage = {}
            root.picks = {}
            picksFile.setText("{}")
            Quickshell.execDetached(["rm","-f",Quickshell.env("HOME")+"/.cache/quickshell/spotlight_app_usage.json"])
        }
    }

    // Sorted twice on purpose: Qt's sort may reorder applications of the same name.
    readonly property var alphabeticalApps: root.applications.slice().sort((a, b) => a.name.localeCompare(b.name))
    readonly property var cachedAppItems: {
        const usage = root.appUsage, favorites = ShellConfig.options.spotlight.favoriteIds, seen = new Set()
        return root.alphabeticalApps.slice().sort((a, b) => (usage[b.name] || 0) - (usage[a.name] || 0) || a.name.localeCompare(b.name))
            .filter(entry => {
                const name = entry.name.trim().toLowerCase()
                if (!favorites.includes(entry.id) && (!name || seen.has(name) || Query.isClutter(entry))) return false
                seen.add(name)
                return true
            })
            .map(entry => Query.appRow(entry, Query.appCategory(entry)))
    }

    Process {
        id: usageLoadProc
        running: true
        command: ["sh", "-c", "cat ~/.cache/quickshell/spotlight_app_usage.json 2>/dev/null || echo '{}'"]
        stdout: StdioCollector { id: usageLoadOut }
        onExited: {
            try { root.appUsage = JSON.parse(usageLoadOut.text.trim() || "{}") } catch(e) { root.appUsage = {} }
        }
    }

    Process { id: usageSaveProc }

    WallpaperLayer { id: wallpaperLayer }

    FocusedScreen { id: panelScreen; held: root.opened || (spotlightLoader.item !== null && spotlightLoader.item.visible) }

    Loader {
        id: spotlightLoader
        active: !Startup.Gate.pending && root._spotlightLoaded
        asynchronous: !root.opened
        sourceComponent: Component {
            PanelWindow {
                id: win
                Binding on visible { when: Startup.Gate.pending; value: false }

                PadUI.ControllerScope {
                    id:spotlightPad
                    area:"spotlight"
                    scope:win.contentItem
                    active:root.opened && !win.closing && win.visible
                    priority:65
                    autoSelect:false
                    onDismissed:win.closeGracefully()
                    handler: button=>{
                        if(button===3) {spotlightPad.edit(searchField);return true}
                        if(button===1) {win.closeGracefully();return true}
                        if(win.gridMode && !win.showingShellOutput) {grid.navigatePad(button);return true}
                        if(button===11 || button===12 || button===101 || button===102)
                            win.currentIdx=Math.max(0,Math.min(win.answers.length-1,win.currentIdx+(button===11?-1:button===12?1:button===101?-5:5)))
                        if(button===0 && win.answers[win.currentIdx]) {
                            const item=win.answers[win.currentIdx]
                            if(item.dummy && item.targetPrefix) searchField.applyPrefix(item.targetPrefix)
                            else results.activateIndex(win.currentIdx)
                        }
                        return true
                    }
                }
                visible: root.opened || hideAnim.running
                mask: Region {x:0;y:32;width:win.width;height:root.opened && !win.closing ? Math.max(0,win.height-32):0}

                screen: panelScreen.screen
                // Its monitor was unplugged: without this the panel still counts as open.
                onClosed: if (root.opened) root.closeRequested()

                WlrLayershell.layer:         WlrLayer.Overlay
                WlrLayershell.namespace:     "quickshell:spotlight"
                WlrLayershell.keyboardFocus: root.opened && !win.closing ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
                color:         "transparent"
                exclusiveZone: -1
                anchors { top: true; left: true; right: true; bottom: true }

                Components.TypeAhead { namespace: "quickshell:spotlight" }

                property bool   actionsShown:   false
                property bool   closing:        false
                readonly property bool splitTarget: actionsShown && !closing
                property real   splitProgress:  splitTarget ? 1 : 0
                Behavior on splitProgress { NumberAnimation { duration: win.splitTarget ? splitGlass.totalDuration : splitGlass.totalDuration * 0.7; easing.type: Easing.Linear } }
                property string selectedAction: "applications"
                // The section it was opened in: Escape leaves that one by closing.
                property string openedIn: ""
                property string preparedGrid:"applications"
                onSelectedActionChanged:if(selectedAction==="applications" || selectedAction==="files")preparedGrid=selectedAction
                property string hoveredAction:  ""
                property int    currentIdx:     0
                property var    fileAnswers:    []
                readonly property bool clipboardMode: selectedAction === "clipboard"

                readonly property bool gridMode: nav.gridMode
                readonly property var fileTypes: nav.formats
                readonly property string query: searchField.text
                readonly property var browser: nav
                readonly property bool wallpaperMode: win.answers.length > 0 && win.answers[0].isWallpaper === true

                // What the user moved to. File results arrive a moment after the rest, and
                // must not put another row under the selection.
                property string selectedKey: ""
                function answerKey(row) { return row ? Query.rowKey(row) || String(row.title || row.name || "") : "" }

                onAnswersChanged: {
                    if (win.currentIdx > 0 && win.selectedKey !== "" && win.answerKey(win.answers[win.currentIdx]) !== win.selectedKey) {
                        const at = win.answers.findIndex(row => win.answerKey(row) === win.selectedKey)
                        if (at >= 0) win.currentIdx = at
                    }
                    if (win.currentIdx >= win.answers.length) win.currentIdx = Math.max(0, win.answers.length - 1)
                    // A new filter can put another wallpaper on the same row.
                    const current = win.answers[win.currentIdx]
                    if (root.opened && !win.closing && current && current.isWallpaper) wallPreviewDebounce.trigger(current.path)
                }

                onWallpaperModeChanged: {
                    if (win.wallpaperMode) {
                        if (win.answers.length > 0) wallPreviewDebounce.trigger(win.answers[win.currentIdx].path)
                    } else {
                        wallPreviewDebounce.stop()
                        wallpaperLayer.preview("")
                    }
                }
                onCurrentIdxChanged: {
                    win.selectedKey = win.currentIdx > 0 ? win.answerKey(win.answers[win.currentIdx]) : ""
                    if (win.wallpaperMode && win.answers[win.currentIdx]) wallPreviewDebounce.trigger(win.answers[win.currentIdx].path)
                }

                Timer {
                    id: wallPreviewDebounce
                    interval: 120
                    repeat: false
                    property string pendingPath: ""
                    function trigger(path) { pendingPath = path; restart() }
                    onTriggered: wallpaperLayer.preview(pendingPath)
                }

                readonly property var answers: {
                    if (nav.apps) return nav.filterApps()
                    if (nav.actions && nav.filter) return rows.filter(row => Library.actionGroup(row) === nav.filter)
                    return rows
                }
                readonly property var rows: {
                    const text = searchField.text
                    if (text.startsWith(">")) return Query.commandRows(text, root)
                    if (win.selectedAction === "search") return Query.searchRows(text, root)
                    return win.selectedAction === "files" ? win.fileAnswers : []
                }

                readonly property string topHitLabel: searchField.text === "" ? "" : Query.verb(win.answers[win.currentIdx] || win.answers[0])

                readonly property var appItems: root.cachedAppItems

                function refreshFiles(query) {
                    const prefs = ShellConfig.options.spotlight
                    const indexed = query || nav.formats.length ? files.matches(query) : files.newest
                    const paths = Library.filePaths(RecentFiles.files,indexed,query,nav.formats,prefs.indexing.excludePaths)
                    win.fileAnswers = paths.map((path,i) => {
                        const row = Query.fileRow(path)
                        if (!query) row._section = prefs.suggestFiles && i < 6 ? I18n.tr("Suggestions") : I18n.tr("Recents")
                        return row
                    })
                }
                Connections {
                    target: RecentFiles
                    function onFilesChanged() { if (nav.files && !searchField.text) win.refreshFiles("") }
                }

                function clickAction(action) {
                    if (action === "favorites") {
                        win.clickAction("applications")
                        if (nav.apps) nav.filter = "favorites"
                        return
                    }
                    if (action === "emoji") {
                        root.closeRequested()
                        EmojiState.toggle()
                        return
                    }
                    if (action === "spotlight" || action === "applications") {
                        searchField.text = ""
                        if (action === "spotlight") action = ""
                    } else if (action === "command") {
                        searchField.text = ">sh "
                        action = "actions"
                    }
                    if (action === "applications" && !ShellConfig.options.spotlight.sources.applications) return
                    if (action === "files" && !ShellConfig.options.spotlight.sources.files) return
                    if (action === "actions" && !ShellConfig.options.spotlight.sources.actions) return
                    hoveredAction  = ""
                    selectedAction = action
                    actionsShown   = false
                    currentIdx     = 0
                    if (action === "clipboard") {
                        searchField.text = ""
                        clipboardPanel.begin()
                    } else searchField.forceActiveFocus()
                    if (action === "files") win.refreshFiles(searchField.text)
                    if (action === "actions") {
                        if (!searchField.text.startsWith(">")) searchField.text = ">"
                    }
                }

                function prepareApps(){if(!root.opened)selectedAction="applications"}
                function doClose() {
                    root.askMode = false
                    nav.reset()
                    win.closing      = true
                    searchField.text = ""
                    actionsShown     = false
                    hoveredAction    = ""
                    // Preserve the prepared grid while the window is unmapped.
                    currentIdx       = 0
                    fileAnswers      = []
                    shellOutput.cancel()
                    shellOutput.showing = false
                    root.closeRequested()
                    appsWarmup.restart()
                    // Retain the compiled popup; visible=false unmaps the window.
                }

                function closeGracefully() {
                    if (win.closing) return
                    win.closing = true
                    shellOutput.cancel()
                    showAnim.stop()
                    hideAnim.start()
                }

                function reopen() {
                    win.closing = false
                    hideAnim.stop()
                    nav.reset()
                    openedIn = ""
                    if (LauncherState.pendingAction === "") selectedAction = ""
                    root.applyPending()
                    win.focusInput()
                    showAnim.start()
                    Qt.callLater(function(){if(root.opened && !win.closing)win.focusInput()})
                }

                Shortcut { sequence:"Escape";context:Qt.WindowShortcut;enabled:root.opened && !win.closing && !win.clipboardMode && !nav.previewing && !nav.menuOpen && !searchField.hasPreedit;onActivated:nav.back() }

                function focusInput() {
                    if (win.clipboardMode) clipboardPanel.focusSearch()
                    else searchField.forceActiveFocus()
                }

                property alias showingShellOutput: shellOutput.showing
                property var markedTask: null
                property double markedAt: 0

                Component.onCompleted: {
                    if (root.opened) {
                        win.reopen()
                    }
                    if (LauncherState.pendingAction !== "") {
                        win.clickAction(root.takePending())
                        win.openedIn = win.selectedAction
                    }
                }

                SequentialAnimation {
                    id: showAnim
                    PropertyAnimation { target: bgPanel; property: "opacity"; from: 0; to: 1; duration: Math.min(160, ShellMotion.enter()); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                }
                SequentialAnimation {
                    id: hideAnim
                    PauseAnimation { duration: win.splitProgress > 0.02 ? splitGlass.totalDuration * 0.4 : 0 }
                    PropertyAnimation { target: bgPanel; property: "opacity"; to: 0; duration: Math.min(120, ShellMotion.exit(1.5)); easing.type: Easing.InOutCubic }
                    ScriptAction { script: win.doClose() }
                }

                MouseArea { anchors.fill: parent; onClicked: win.closeGracefully() }

                SplitGlass {
                    id: splitGlass
                    visible: win.splitProgress > 0
                    progress: win.splitProgress
                    bar: Qt.rect(bgPanel.x, bgPanel.y, bgPanel.width, bgPanel.height)
                    barRadius: bgPanel.radius
                    bubbleCenterY: bgPanel.y + 32
                    rightEdge: win.width / 2 + 442
                    baseColor: registered?.nativeOverride && !Theme.plainSurfaces
                        ? Qt.alpha(Theme.window, Math.max(.01,Theme.glassValue("spotlight","tintAlpha")))
                        : Theme.plainSurfaces ? root.glassColor : Theme.glassTintFor("spotlight")
                    rimColor: "transparent"
                    opacity: bgPanel.opacity
                }

                Item {
                    id: bgPanel
                    readonly property bool compactAsk: root.askMode && !win.selectedAction && !searchField.text
                    z: 1; opacity: 0
                    anchors.top:              parent.top
                    anchors.topMargin: Math.max(36, Math.min(200, win.height - height - 16))
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(win.width - 24, bgPanel.compactAsk ? 320 : nav.previewing ? 760 : win.clipboardMode ? 540 :
                        (win.gridMode || win.showingShellOutput || nav.files || nav.apps) ? (nav.apps && !win.showingShellOutput ? nav.panelWidth : 680) : (win.actionsShown ? 340 : 540))
                    Behavior on width { enabled:root.opened && !win.gridMode && !win.clipboardMode; NumberAnimation { duration: Math.min(180, ShellMotion.split(1.5)); easing.type: Easing.InOutCubic } }
                    implicitHeight: nav.previewing ? Math.min(win.height - 64,600) : win.clipboardMode ? clipboardPanel.implicitHeight :
                        !root.askMode && !win.selectedAction && !searchField.text && !nav.browsing && !win.showingShellOutput
                        ? 64 : panelCol.implicitHeight + 8
                    readonly property real radius: Math.min(30, height/2)
                    BoxGlass {
                        objectName: "spotlight-control-glass"
                        anchors.fill: parent
                        radius: bgPanel.radius
                        color: "transparent"
                        light: "transparent"
                        visible: !splitGlass.visible
                    }

                    Loader {
                        id: quickPreview
                        anchors.fill: parent; z: 5
                        active: nav.previewing
                        sourceComponent: SpotlightPreview {
                            anchors.fill: parent
                            path: nav.previewPath
                            onStep: direction => nav.step(direction)
                            onBack: nav.back()
                            onLaunch: reveal => nav.openPath(path,reveal)
                        }
                    }
                    ClipboardPanel {
                        id: clipboardPanel
                        visible: win.clipboardMode
                        anchors.fill: parent
                        store: clipboardStore
                        onDismiss: nav.back()
                        onCategory: name => win.clickAction(name)
                    }
                    MouseArea {
                        visible: !win.clipboardMode && !nav.previewing
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked:    mouse.accepted = true
                        onPositionChanged: {
                            if (root.askMode || win.selectedAction !== "" || nav.menuOpen) return
                            win.actionsShown  = true
                            win.hoveredAction = ""
                        }

                        ColumnLayout {
                            id:              panelCol
                            anchors.left:    parent.left
                            anchors.right:   parent.right
                            anchors.top:     parent.top
                            anchors.margins: 4
                            spacing:         0

                            Item {
                                Layout.fillWidth:       true
                                Layout.preferredHeight: bgPanel.compactAsk ? 44 : 56

                                Impl.IconImage {
                                    id: searchIcon
                                    objectName: "spotlight-search-icon"
                                    readonly property string category: searchField.text.startsWith(">") ? "actions" : win.selectedAction
                                    readonly property bool apps: category === "applications"
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.leftMargin: 26 - width / 2
                                    width: (apps || bgPanel.compactAsk) ? 18 : 24
                                    height: width
                                    source: {
                                        switch (category) {
                                        case "applications": return LayeredIcons.customApps ? LayeredIcons.appsSymbol : Qt.resolvedUrl("icons/apps.png")
                                        case "files": return Qt.resolvedUrl("icons/folder.png")
                                        case "actions": return Qt.resolvedUrl("icons/actions.png")
                                        case "clipboard": return Qt.resolvedUrl("icons/files.png")
                                        default: return Qt.resolvedUrl("icons/search.png")
                                        }
                                    }
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    mipmap: true
                                    sourceSize: apps ? Qt.size(192,192) : Qt.size(0,0)
                                    color: Library.symbolTint(root.textColor, apps, LayeredIcons.customApps)
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left:           parent.left
                                    anchors.leftMargin:     52
                                    anchors.right:          parent.right
                                    anchors.rightMargin:    nav.visible ? nav.width + 10 : 8
                                    font.family:    "SF Pro Text"
                                    font.pixelSize: bgPanel.compactAsk ? 14 : 26
                                    font.weight:    Font.Medium
                                    color:          root.textColor
                                    opacity:        0.5
                                    renderType:     Text.NativeRendering
                                    id: searchPlaceholder
                                    visible: searchField.text === "" && !searchField.hasPreedit
                                    elide:          Text.ElideRight
                                    text: {
                                        if (win.hoveredAction === "" && win.selectedAction === "") return root.askMode ? nav.askLabel : I18n.tr("Spotlight Search")
                                        var act = win.hoveredAction !== "" ? win.hoveredAction : win.selectedAction
                                        if (act === "applications") return I18n.tr("Applications")
                                        if (act === "files")        return I18n.tr("Fichiers")
                                        if (act === "actions")      return I18n.tr("Actions")
                                        if (act === "clipboard")    return I18n.tr("Presse-papier")
                                        return root.askMode ? nav.askLabel : I18n.tr("Spotlight Search")
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: searchField.verticalCenter
                                    id: completionHint
                                    x: searchField.textEnd + 2
                                    text: Query.completion(searchField.text)
                                    visible: text !== "" && searchField.fitsAnnotation(x, implicitWidth)
                                    color:   root.textColor
                                    opacity: 0.35
                                    font.family:    "SF Pro Text"
                                    font.pixelSize: bgPanel.compactAsk ? 14 : 26
                                    font.weight:    Font.Medium
                                    renderType:     Text.NativeRendering
                                }

                                Rectangle {
                                    id: topHitBadge
                                    visible: !nav.calculation && !searchField.text.startsWith(">") && win.topHitLabel !== "" && searchField.fitsAnnotation(x, width)
                                    anchors.verticalCenter: searchField.verticalCenter
                                    x: searchField.textEnd + 10
                                    width: badgeLabel.implicitWidth + 16
                                    height: 24
                                    radius: 12
                                    color: Theme.fillControl
                                    Text {
                                        id: badgeLabel
                                        anchors.centerIn: parent
                                        text: I18n.tr("—  ") + win.topHitLabel
                                        color: root.textColor
                                        opacity: 0.7
                                        font.family:    "SF Pro Text"
                                        font.pixelSize: 13
                                        font.weight:    Font.Medium
                                        renderType:     Text.NativeRendering
                                    }
                                }

                                Text {
                                    anchors.right: nav.left; anchors.rightMargin: 6
                                    anchors.verticalCenter: parent.verticalCenter
                                    font.family: "SF Pro Text"; font.pixelSize: 23; font.weight: Font.Medium
                                    color: Theme.textPrimary
                                    visible: !!nav.calculation && searchField.fitsAnnotation(searchField.textEnd, implicitWidth)
                                    text: nav.calculation ? "= " + nav.calculation.title : ""
                                }
                                SpotlightBrowser {
                                    id: nav
                                    anchors.right: parent.right; anchors.rightMargin: 9
                                    height: parent.height
                                    visible: (root.askMode || !!win.selectedAction) && !win.clipboardMode
                                    win: win; host: root; field: searchField; grid: grid; results: results
                                    z: 3
                                }
                                TextField {
                                    id: searchField
                                    objectName:'launcher-search-field'
                                    SearchEditMenu{id:searchEditMenu;field:searchField;parent:Overlay.overlay}
                                    MouseArea{anchors.fill:parent;acceptedButtons:Qt.RightButton;onPressed:event=>searchEditMenu.openAt(searchField,event.x,event.y)}
                                    readonly property bool hasPreedit: inputMethodComposing || preeditText.length > 0
                                    readonly property real textEnd: x + leftPadding + Math.ceil(contentWidth)
                                    function fitsAnnotation(start, extent) {
                                        return activeFocus && !hasPreedit && start + Math.ceil(extent) <= x + width - rightPadding
                                    }
                                    leftPadding:0;rightPadding:0
                                    anchors.fill:        parent
                                    anchors.leftMargin:  50
                                    anchors.rightMargin: 14 + (nav.visible ? nav.width : 0)
                                    font.family:         "SF Pro Text"
                                    font.pixelSize:      bgPanel.compactAsk ? 14 : 26
                                    font.weight:         Font.Medium
                                    color:               root.textColor
                                    renderType:          Text.NativeRendering
                                    background:          Item {}
                                    focus: root.opened && !win.closing

                                    function applyPrefix(p) {
                                        text = p
                                        cursorPosition = p.length
                                    }

                                    cursorVisible: root.opened && !win.closing && activeFocus
                                    onTextChanged: {
                                        nav.expanded = false
                                        nav.explicitSelection = false
                                        win.currentIdx = 0
                                        root.queueFileSearch(text.startsWith(">") || nav.apps ? "" : text)
                                        var t = text
                                        shellOutput.cancel() // or it would come up over the next search
                                        if (win.showingShellOutput) win.showingShellOutput = false
                                        if (t.startsWith(">")) {
                                            if (win.selectedAction !== "actions") {
                                                win.hoveredAction = ""; win.selectedAction = "actions"; win.actionsShown = false; win.currentIdx = 0
                                            }
                                            return
                                        }
                                        if (t === "") {
                                            if (win.selectedAction === "files") { win.refreshFiles(""); return }
                                            if (win.selectedAction === "applications") { return }
                                            if (win.clipboardMode) return
                                            win.clickAction("")
                                            win.fileAnswers = []
                                            return
                                        }
                                        if (win.selectedAction === "" || win.selectedAction === "actions") {
                                            win.clickAction("search")
                                        }
                                        if (win.selectedAction === "files") win.refreshFiles(t)
                                    }

                                    Keys.onPressed: function(event) {
                                        if (searchField.hasPreedit) { event.accepted = false; return }
                                        if (Query.heldLetter(event)) { event.accepted = true; return }
                                        if (nav.key(event)) { event.accepted = true; return }
                                        if (event.key === Qt.Key_Tab) {
                                            const t = searchField.text
                                            if (t.startsWith(">")) {
                                                const hint = Query.completion(t)
                                                if (hint !== "") searchField.applyPrefix(t + hint)
                                            } else if (win.topHitLabel !== "") {
                                                var top = win.answers[win.currentIdx] || win.answers[0]
                                                var full = top && (top.name || top.title)
                                                if (full) searchField.applyPrefix(full)
                                            }
                                            event.accepted = true; return
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth:   true
                                Layout.leftMargin:  12
                                Layout.rightMargin: 12
                                height: 1; radius: 1; color: Theme.separator
                                objectName: "results-divider"
                                visible: nav.browsing || win.answers.length > 0
                            }
                            SpotlightFilters {
                                nav: win.browser
                                visible: win.browser.browsing && !win.showingShellOutput
                                Layout.fillWidth: true; Layout.leftMargin: 11; Layout.rightMargin: 11
                                Layout.topMargin: 7; Layout.preferredHeight: 30
                            }
                            SpotlightButton {
                                Layout.alignment: Qt.AlignHCenter
                                objectName: "show-results"
                                Layout.topMargin: 9
                                Layout.bottomMargin: 6
                                visible: !!nav.calculation
                                text: I18n.tr("Show Results"); caption: text; symbol: "list"
                                onClicked: { nav.expanded = true; searchField.forceActiveFocus() }
                            }

                            Item {
                                id: resultsContainer
                                Layout.fillWidth: true
                                Layout.preferredHeight: Math.max(0,Math.min(win.height - 164,
                                    win.showingShellOutput ? 320 : nav.calculation ? 0 :
                                    win.gridMode ? Math.min(nav.apps ? nav.visibleRows * 100 + 20 : nav.files ? 399 : 319, Math.max(70,Math.ceil(win.answers.length / grid.columns) * 100 + (nav.files ? 76 : 20))) :
                                    win.answers.length ? Math.min(nav.apps ? nav.visibleRows * (44 + results.spacing) - results.spacing : nav.actions ? 319 : 400,results.implicitHeight + 16) : nav.browsing ? 70 : 0))
                                Text {
                                    visible: nav.browsing && !win.answers.length
                                    anchors.centerIn: parent; text: I18n.tr("No matching items")
                                    color: Theme.textSecondary; font.pixelSize: 13
                                }
                                Behavior on Layout.preferredHeight { enabled: root.opened && !win.gridMode && (searchField.text.length > 0 || nav.browsing); NumberAnimation { duration: ShellMotion.spatial(0.8); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve } }
                                clip: true

                                SpotlightCategoryGrid {
                                    id: grid
                                    x: 10
                                    y: 10
                                    readonly property bool trackSize: win.gridMode && !win.showingShellOutput
                                    function updateGridSize() {
                                        if (!trackSize) return
                                        width = Math.max(0, resultsContainer.width - 20)
                                        height = Math.max(0, resultsContainer.height - 20)
                                    }
                                    onTrackSizeChanged: updateGridSize()
                                    Component.onCompleted: updateGridSize()
                                    Connections {
                                        target: resultsContainer
                                        enabled: grid.trackSize
                                        function onWidthChanged() { grid.updateGridSize() }
                                        function onHeightChanged() { grid.updateGridSize() }
                                    }
                                    visible: win.gridMode && !win.showingShellOutput
                                    items: win.gridMode ? win.answers : []
                                    browser: win.browser
                                    categoryOrder: []
                                    sectioned: nav.files && !searchField.text && nav.prefs.suggestFiles
                                    mode: nav.apps ? "apps" : nav.files ? "files" : "actions"
                                    fontFamily:       "SF Pro Text"
                                    fontFamilyMedium: "SF Pro Text"
                                    onItemClicked: function(data) { root.recordAppUsage(data); win.closeGracefully() }
                                }

                                SpotlightResults {
                                    id: results
                                    anchors.fill: parent
                                    visible: !win.gridMode && !win.showingShellOutput
                                    searchText:       searchField.text
                                    answers: win.gridMode || nav.calculation ? [] : win.answers
                                    fontFamily:       "SF Pro Text"
                                    fontFamilyMedium: "SF Pro Text"
                                    currentIdx:       win.currentIdx
                                    showWhenEmpty: nav.browsing
                                    browser: win.browser
                                    sectioned: win.selectedAction === "search" || (nav.files && !searchField.text)
                                    onHoveredIdx:     function(idx) { win.currentIdx = idx }
                                    onItemClicked:    function(data) {
                                        if (data.clearClipboard) {
                                            win.clickAction("clipboard")
                                            clipboardPanel.request("clear")
                                            return
                                        }
                                        if (data.isWallpaper) { wallpaperLayer.apply(data.path) } else { root.recordAppUsage(data); root.rememberPick(searchField.text, data) }
                                        if (data.instantClose) { win.doClose() } else { win.closeGracefully() }
                                    }
                                    onReindexRequested: files.rebuild()
                                    onShellCmdRequested: command => shellOutput.run(command)
                                    onTodoAddRequested: function(text) { TasksState.addTask(text); win.closeGracefully() }
                                    onTodoItemActivated: function(id, done) {
                                        // The second click of a double-click does not delete what the first one marked.
                                        if (!done) { TasksState.toggleTask(id); win.markedTask = id; win.markedAt = Date.now() }
                                        else if (id !== win.markedTask || Date.now() - win.markedAt > 500) TasksState.removeTask(id)
                                    }
                                    onRandomWallpaperRequested: wallpaperLayer.applyRandom()
                                }

                                ShellOutput {
                                    id: shellOutput
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    onSentToTerminal: win.closeGracefully()
                                }
                            }
                        }
                    }
                }

                Item {
                    anchors.fill: parent
                    opacity: bgPanel.opacity
                    Repeater {
                        model: ["applications", "files", "actions", "clipboard"]
                        SpotlightActionBtn {
                            required property string modelData
                            required property int index
                            action: modelData
                            bud: splitGlass.buds[index]
                            textColor: root.textColor
                            onHovered: action => win.hoveredAction = action
                            onSelected: action => win.clickAction(action)
                        }
                    }
                }

                GlassBackdrop {
                    element: "spotlight"
                    preload:true;hostWindow:win;warmItem:bgPanel;preparationRegion:Qt.rect((screenSize.width-bgPanel.width)/2,Math.max(0,bgPanel.y),bgPanel.width,Math.max(520,bgPanel.height));presentationActive:root.opened || hideAnim.running
                    ready: !nativeOverride && !Theme.plainSurfaces && (root.opened || hideAnim.running || prewarming)
                }
            }
        }
    }

    component SpotlightActionBtn: Item {
        id: btn
        required property string action
        required property var    bud
        required property color  textColor
        readonly property bool   active: btn.bud.t > 0.9
        signal hovered(string action)
        signal selected(string action)
        width: 58; height: 58
        x: btn.bud.x - btn.width / 2
        y: btn.bud.y - btn.height / 2
        Impl.IconImage {
            anchors.centerIn: parent
            // Account for the transparent margins of each PNG inside the 58 px buttons.
            width: ({applications:22, files:27, actions:24, clipboard:30})[btn.action] || 24
            height: width
            source: btn.action === "applications" && LayeredIcons.customApps ? LayeredIcons.appsSymbol :
                "icons/" + ({applications:"apps",files:"folder",actions:"actions",clipboard:"files"})[btn.action] + ".png"
            mipmap: true
            opacity: Math.max(0, Math.min(1, (btn.bud.r / 29 - 0.7) / 0.3))
            color: Library.symbolTint(btn.textColor, btn.action === "applications", LayeredIcons.customApps)
        }
        MouseArea { anchors.fill:parent;enabled:btn.active;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onEntered:btn.hovered(btn.active?btn.action:"");onExited:btn.hovered("");onClicked:btn.selected(btn.action) }
    }
}
