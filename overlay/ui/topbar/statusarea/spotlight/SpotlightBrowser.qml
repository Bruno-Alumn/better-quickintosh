import QtQuick
import QtQuick.Controls.Basic
import Quickshell
import qs.services
import "Library.js" as Library
import "SpotlightQuery.js" as Query

Item {
    id: nav
    required property var win
    required property var field
    required property var grid
    required property var results
    required property var host
    readonly property var prefs: ShellConfig.options.spotlight
    readonly property string section: win.selectedAction
    readonly property bool apps: section === "applications"
    readonly property bool files: section === "files"
    readonly property bool actions: section === "actions" && field.text === ">"
    readonly property bool browsing: apps || files || actions
    readonly property bool gridMode: browsing && (prefs.layoutMode === "grid" ||
        (prefs.layoutMode === "auto" && !actions && !field.text))
    readonly property var favorites: prefs.favoriteIds
    readonly property var current: win.answers[win.currentIdx] || null
    readonly property var formats: files ? Library.fileTypes(filter) : []
    readonly property bool menuOpen: menu.visible
    readonly property bool previewing: previewPath !== ""
    property string previewPath: ""
    property string filter: ""
    property bool explicitSelection: false
    property var history: []
    property var target: null
    property bool expanded: false
    readonly property var calculation: {
        if (expanded || field.hasPreedit || !field.text || !/[+*/^%!()-]/.test(field.text)) return null
        // A sum leads the answers; "2024-12-23" has its result further down.
        return win.answers[0]?.isCalc ? win.answers[0] : null
    }
    readonly property var filters: {
        const tags = [{key:"", label:I18n.tr("All")}]
        if (apps) {
            tags.push({key:"favorites", label:I18n.tr("Favorites"), icon:"star"})
            if (prefs.suggestApps) tags.push({key:"suggested", label:I18n.tr("Suggestions"), icon:"suggest"})
            for (const label of host.appCategoryOrder)
                if (win.appItems.some(app => app._category === label)) tags.push({key:label, label:I18n.tr(label)})
        } else if (files) {
            const titles = {documents:I18n.tr("Documents"), images:I18n.tr("Images"), videos:I18n.tr("Videos"),
                audio:I18n.tr("Audio"), tables:I18n.tr("Spreadsheets"), archives:I18n.tr("Archives"), code:I18n.tr("Development")}
            for (const key of Object.keys(titles)) tags.push({key, label:titles[key]})
            for (const group of Object.values(Library.extensions)) for (const ext of group) tags.push({key:"."+ext, label:ext.toUpperCase()})
        } else if (actions) {
            const titles = {system:I18n.tr("System"), capture:I18n.tr("Screenshots"), appearance:I18n.tr("Appearance"),
                productivity:I18n.tr("Productivity"), search:I18n.tr("Search"), apps:I18n.tr("Applications"),
                custom:I18n.tr("Custom commands"), power:I18n.tr("Power and Session")}
            for (const key of Object.keys(titles)) tags.push({key, label:titles[key]})
        }
        return tags
    }
    function filterApps() {
        const rows = Library.applicationRows(win.appItems, filter, favorites, prefs.recentIds, host.appUsage, "", prefs.suggestApps)
        if (!field.text.trim()) return rows
        const found = Query.matchingApps(field.text, host).map(entry => Query.appRow(entry, Query.appCategory(entry)))
        return filter ? found.filter(app => rows.some(row => row.id === app.id)) : found
    }
    function refreshFiles() {
        host.queueFileSearch(files || section === "search" ? field.text : "")
        if (files) win.refreshFiles(field.text)
    }
    onSectionChanged: {
        filter = ""
        explicitSelection = false
        expanded = false
        if (files) Qt.callLater(refreshFiles)
    }
    onFilterChanged: {
        win.currentIdx = 0
        explicitSelection = false
        if (files) Qt.callLater(refreshFiles)
        if (grid) grid.resetPosition()
        if (results) results.positionViewAtBeginning()
    }
    function reset() {
        pendingRestore = null; restore.stop()
        history = []
        previewPath = ""
        menu.close()
        explicitSelection = expanded = false
        filter = ""
    }
    function select(index) {
        if (!win.answers.length) return
        win.currentIdx = Math.max(0, Math.min(win.answers.length - 1,index))
        explicitSelection = true
        if (gridMode) grid.reveal(win.currentIdx)
        else results.positionViewAtIndex(win.currentIdx,ListView.Contain)
    }
    function switchTo(name) {
        if (section === name || (name !== "clipboard" && !prefs.sources[name])) return
        if (section && section !== "clipboard") {
            history = history.slice(-7).concat([{section, query:field.text, filter, index:win.currentIdx,
                offset:gridMode ? grid.offset : results.contentY, selected:explicitSelection}])
        }
        field.text = ""
        win.clickAction(name)
    }
    function back() {
        if (menu.visible) { menu.close(); return }
        if (previewing) { previewPath = ""; win.focusInput(); return }
        if (history.length) {
            const previous = history[history.length-1]
            history = history.slice(0,-1)
            field.text = ""
            win.clickAction(previous.section)
            field.text = previous.query
            filter = previous.filter
            pendingRestore = previous
            restore.restart()
        } else if ((apps || files) && section === win.openedIn) {
            if (field.text !== "") field.text = ""
            else win.closeGracefully()
        } else if (browsing || section === "actions") {
            field.text = ""
            win.clickAction("spotlight")
        } else win.closeGracefully()
    }
    property var pendingRestore: null
    Timer {
        id: restore
        interval: 45
        property int tries: 0
        onTriggered: {
            const prev = nav.pendingRestore
            if (!prev || nav.section !== prev.section || nav.field.text !== prev.query) return
            if (nav.files && nav.win.answers.length <= prev.index && ++tries < 15) { restart(); return }
            tries = 0
            nav.win.currentIdx = Math.min(prev.index, Math.max(0,nav.win.answers.length-1))
            nav.explicitSelection = prev.selected
            if (nav.gridMode) nav.grid.offset = prev.offset
            else nav.results.contentY = prev.offset
            nav.pendingRestore = null
        }
    }
    function preview(row) {
        if (prefs.filePreviews && row?.path && !row.isWallpaper) {
            select(win.answers.indexOf(row))
            previewPath = row.path
        }
    }
    function step(direction) {
        for (let i=win.currentIdx+direction; i>=0 && i<win.answers.length; i+=direction) {
            const row = win.answers[i]
            if (row.path && !row.isWallpaper) { preview(row); return }
        }
    }
    function openPath(path, reveal) {
        if (!path) return
        if (reveal) Quickshell.execDetached(["nautilus", "--select", path])
        else Quickshell.execDetached(["xdg-open", path])
        win.closeGracefully()
    }
    function favorite(id, delta) {
        const next = Array.from(favorites)
        const index = next.indexOf(id)
        if (index < 0) next.push(id)
        else {
            next.splice(index,1)
            if (delta) next.splice(Math.max(0,index+delta),0,id)
        }
        prefs.favoriteIds = next
    }
    function context(item,x,y,row) {
        if (!row) return
        const options = []
        if (row.path && !row.isWallpaper) {
            if (prefs.filePreviews) options.push({key:"preview", icon:"eye", label:I18n.tr("Quick Look")})
            options.push({key:"open",icon:"open",label:I18n.tr("Open")},{key:"reveal",icon:"location",label:I18n.tr("Reveal in Finder")})
        } else if (typeof row.execute === "function" && row.id) {
            const pos = favorites.indexOf(row.id)
            options.push({key:"open",icon:"open",label:I18n.tr("Open")},
                {key:"favorite",icon:"star",label:pos < 0 ? I18n.tr("Add to Favorites") : I18n.tr("Remove from Favorites")})
            if (pos > 0) options.push({key:"earlier",icon:"back",label:I18n.tr("Move earlier")})
            if (pos >= 0 && pos < favorites.length-1) options.push({key:"later",icon:"list",label:I18n.tr("Move later")})
        } else return
        target = row
        select(win.answers.indexOf(row))
        menu.show(item,x,y,options)
    }
    readonly property int visibleRows: gridMode ? Library.clampCount(prefs.gridRows, Library.gridRows) : Library.clampCount(prefs.listRows, Library.listRows)
    readonly property int gridColumns: Library.clampCount(prefs.gridColumns, Library.gridColumns)
    // Applications keep one width while typing in the automatic layout; the window clamps it to the screen.
    readonly property int panelWidth: apps && prefs.layoutMode !== "list" ? Library.gridPanelWidth(gridColumns) : 680
    function chooseCount(name) {
        const range = name === "columns" ? Library.gridColumns : gridMode ? Library.gridRows : Library.listRows
        const current = name === "columns" ? gridColumns : visibleRows
        const icon = name === "columns" || gridMode ? "grid" : "list"
        menu.show(more,more.width-254,more.height,Library.counts(range).map(n => ({key:name+":"+n, label:String(n), icon, checked:n === current})))
    }
    readonly property string askLabel: I18n.lang === "pt_BR" ? "Buscar ou perguntar" : I18n.lang === "es" ? "Buscar o preguntar" : "Search or Ask"
    readonly property string questionLabel: I18n.lang === "pt_BR" ? "Perguntar à IA" : I18n.lang === "es" ? "Preguntar a la IA" : "Ask AI"
    function ask(voice) {
        const draft = voice ? "" : field.text.trim()
        if (!voice && !draft) return
        win.doClose()
        host.askAssistant(draft,voice)
    }
    function options() {
        const list = []
        for (const pair of [["auto",I18n.tr("Automatic"),"suggest"],["grid",I18n.tr("Grid"),"grid"],["list",I18n.tr("List"),"list"]])
            list.push({key:pair[0],label:pair[1],icon:pair[2],checked:prefs.layoutMode === pair[0]})
        if (apps) list.push({key:"rows", label:I18n.tr("Visible rows") + " · " + visibleRows, icon:gridMode ? "grid" : "list"})
        if (apps && gridMode) list.push({key:"columns", label:I18n.tr("Columns") + " · " + gridColumns, icon:"grid"})
        const sources = list.length
        for (const pair of [["applications",I18n.tr("Applications"),"apps"],["files",I18n.tr("Files"),"folder"],
                            ["actions",I18n.tr("Actions"),"actions"],["clipboard",I18n.tr("Clipboard","clipboard"),"files"]])
            if (pair[0] === "clipboard" || prefs.sources[pair[0]]) list.push({key:pair[0],label:pair[1],icon:pair[2],divider:list.length===sources})
        if (host.askMode && field.text.trim()) list.push({key:"question",label:questionLabel,icon:"suggest"})
        if (prefs.searchOrAsk) list.push({key:"changeSearch",label:host.askMode ? I18n.tr("Spotlight Search") : askLabel,icon:"search",divider:true})
        if (host.askMode) list.push({key:"assistantSettings",label:I18n.lang === "pt_BR" ? "Ajustes do assistente" : I18n.lang === "es" ? "Ajustes del asistente" : "Assistant Settings",icon:"suggest"})
        list.push({key:"settings",label:I18n.tr("Spotlight Settings"),icon:"search",divider:true})
        menu.show(more,more.width-254,more.height,list)
    }
    function activate(row) {
        if (!row) return
        if (row.dummy && row.targetPrefix) field.applyPrefix(row.targetPrefix)
        else results.run(row)
    }
    function key(event) {
        const k = event.key, ctrl = event.modifiers & Qt.ControlModifier
        const i = win.currentIdx
        if (event.isAutoRepeat && (k === Qt.Key_Return || k === Qt.Key_Enter)) return true // held, it would do the next row too
        if (k === Qt.Key_Escape) back()
        else if (ctrl && k >= Qt.Key_1 && k <= Qt.Key_4) switchTo(["applications","files","actions","clipboard"][k-Qt.Key_1])
        else if (ctrl && k === Qt.Key_Y) preview(current)
        else if (k === Qt.Key_Space && explicitSelection && current?.path && prefs.filePreviews && !current.isWallpaper) preview(current)
        else if (k === Qt.Key_Menu || (k === Qt.Key_F10 && event.modifiers & Qt.ShiftModifier)) context(more,-200,30,current)
        else if (k === Qt.Key_Tab && !field.text.startsWith(">")) {
            const targets = filters
            if (browsing) filter = targets[(targets.findIndex(t=>t.key===filter)+1)%targets.length].key
            else if (!field.text) options()
            else return false
        } else if ([Qt.Key_Up,Qt.Key_Down,Qt.Key_PageDown,Qt.Key_PageUp].includes(k)) {
            if (calculation) { expanded = true; return true }
            const stride = gridMode ? grid.columns : 1
            const jump = (k===Qt.Key_PageDown || k===Qt.Key_PageUp) ? Math.max(1,Math.floor((gridMode ? grid.height:results.height)/(gridMode ? 100:44)))*stride : stride
            select(!explicitSelection && gridMode ? 0 : i+((k===Qt.Key_Up || k===Qt.Key_PageUp)?-jump:jump))
        } else if (gridMode && (explicitSelection || !field.text) && (k===Qt.Key_Left || k===Qt.Key_Right))
            select(!explicitSelection ? 0 : i+(k===Qt.Key_Left?-1:1))
        // Cmd+Return arrives as Ctrl+Return.
        else if ((k === Qt.Key_Return || k === Qt.Key_Enter) && ctrl && current?.path && !current.isWallpaper) openPath(current.path, true)
        else if (k === Qt.Key_Return || k === Qt.Key_Enter) activate(calculation || current)
        else { if (event.text || k===Qt.Key_Backspace) explicitSelection = false; return false }
        return true
    }
    SpotlightMenu {
        id: menu
        objectName: "spotlight-options"
        onClosed: if (nav.win.visible && !nav.previewing) nav.win.focusInput()
        onChosen: key => {
            if (key === "question") nav.ask(false)
            else if (key === "assistantSettings") { nav.win.closeGracefully(); SettingsLauncher.open("ai") }
            else if (key === "changeSearch") {
                nav.host.askMode = !nav.host.askMode
                nav.win.clickAction("spotlight")
            } else if (key === "rows" || key === "columns") Qt.callLater(()=>nav.chooseCount(key))
            else if (key.startsWith("rows:") || key.startsWith("columns:")) {
                const count = Number(key.split(":")[1])
                if (key.startsWith("columns:")) nav.prefs.gridColumns = count
                else if (nav.gridMode) nav.prefs.gridRows = count
                else nav.prefs.listRows = count
                Qt.callLater(()=>nav.select(nav.win.currentIdx))
            } else if (["grid","list","auto"].includes(key)) {
                nav.prefs.layoutMode = key
                Qt.callLater(()=>nav.select(nav.win.currentIdx))
            } else if (key === "settings") { nav.win.closeGracefully(); SettingsLauncher.open("spotlight") }
            else if (key === "preview") nav.preview(nav.target)
            else if (key === "open") nav.activate(nav.target)
            else if (key === "reveal") nav.openPath(nav.target.path,true)
            else if (["favorite","earlier","later"].includes(key)) nav.favorite(nav.target.id,key==="earlier"?-1:key==="later"?1:0)
            else nav.switchTo(key)
        }
    }
    Row {
        id: buttons
        anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        SpotlightButton {
            visible: nav.browsing || nav.history.length > 0
            suppressTip: true
            symbol: "back"; text: I18n.tr("Back"); onClicked: nav.back()
        }
        SpotlightButton {
            visible: !!nav.current?.path && !nav.current?.isWallpaper && nav.prefs.filePreviews
            symbol: "eye"; text: I18n.tr("Quick Look"); onClicked: nav.preview(nav.current)
        }
        SpotlightButton {
            visible: nav.host.askMode && !nav.browsing
            symbol: "microphone"; size: 16
            text: I18n.lang === "pt_BR" ? "Microfone" : "Microphone"
            onClicked: nav.ask(true)
        }
        SpotlightButton {
            visible: nav.host.askMode && !nav.browsing && !!nav.field.text.trim()
            caption: nav.questionLabel; text: caption; symbol: "suggest"
            onClicked: nav.ask(false)
        }
        SpotlightButton {
            id: more
            suppressTip: nav.menuOpen
            objectName: "spotlight-more"
            symbol: "more"; size: 20; text: I18n.tr("More","clipboard")
            onClicked: nav.options()
        }
    }
    width: buttons.implicitWidth
}
