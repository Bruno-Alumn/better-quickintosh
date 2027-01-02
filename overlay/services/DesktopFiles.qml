pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Hyprland
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root

    reloadableId: "desktopFiles"

    property string dir: Quickshell.env("HOME") + "/Desktop"
    // Without its folder the model shows the working directory: nothing until the folder is there.
    property bool folderReady: false
    readonly property var model: folderReady ? folderModel : noFiles
    ListModel { id: noFiles }
    // When a file gets new contents, Qt has the new size and date but says so for the last row only.
    property int contents: 0
    Connections { target: folderModel; function onDataChanged() { root.contents++ } }
    function versionAt(index) {
        const size = root.model.get(index, "fileSize")
        return size === undefined ? "" : size + ":" + Number(root.model.get(index, "fileModified")) // none: the row is going away
    }
    property bool desktopFocused:false
    // From a click on the desktop until it has the keyboard (DesktopLayer.qml). What Hyprland says about
    // windows meanwhile is older than the click: right after a window opened, the desktop gave up again.
    property bool taking:false
    property bool clicked:false // and no window became active since
    function windowActive(active){if(active && root.taking)return;if(active)root.clicked=false;root.desktopFocused=!active}
    Connections{target:Hyprland;function onActiveToplevelChanged(){root.windowActive(!!Hyprland.activeToplevel)}function onRawEvent(event){if((event.name==="activewindow" || event.name==="activewindowv2") && String(event.data || "").replace(/,/g,"").trim())root.windowActive(true)}}
    property var queuedFileCommands:[]
    property bool fileWorkerReady:false
    function fileCommand(operation,paths,name,destination,mode,token){
        const request=JSON.stringify({operation:operation,paths:paths || [],name:name || '',destination:destination || root.dir,mode:mode || 'copy',token:token || 0})+'\n'
        if(fileWorkerReady){fileWorker.write(request);return}
        queuedFileCommands.push(request)
        if(!fileWorker.running)fileWorker.running=true
    }
    function copySelection(cut){if(root.selection.length)root.fileCommand(cut ? 'cut':'copy',root.selection.slice())}
    function pasteSelection(){root.fileCommand('paste',[])}
    function undoFiles(redo){root.fileCommand(redo ? 'redo':'undo',[])}
    function duplicateSelection(){if(root.selection.length)root.fileCommand('duplicate',root.selection.slice())}
    Process {
        id:fileWorker;command:['/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3',Quickshell.shellDir+'/desktop-files/operations.py'];stdinEnabled:true
        // Preserve the worker and its undo stack after first use.
        onStarted:{
            root.fileWorkerReady=true
            for(const request of root.queuedFileCommands)fileWorker.write(request)
            root.queuedFileCommands=[]
        }
        onExited:{root.fileWorkerReady=false;root.queuedFileCommands=[]}
        stdout:SplitParser{onRead:line=>{try{
            const data=JSON.parse(line)
            if(!data.ok){
                Quickshell.execDetached(['notify-send','-a','Files','--',I18n.tr('Unable to complete file operation'),I18n.problem(data.message)])
                // Of several files, some may have made it.
                if(!(data.paths || []).length && !(data.changes || []).length){if(data.token)QuickLookState.transferFailed(data.token);return}
            }
            for(const change of data.changes || []){if(change.old.slice(0,change.old.lastIndexOf('/'))===root.dir && change.new.slice(0,change.new.lastIndexOf('/'))===root.dir)WidgetState.renameIcon(root.nameOfPath(change.old),root.nameOfPath(change.new))}
            if(data.paths && data.paths.length)root.selectMany(data.paths)
            if(WidgetState.iconsShown && (data.operation==='new-folder' || data.operation==='new-file'))root.renaming=data.paths[0]
            if(data.operation==='trash')root.clearSelection()
            if(data.token)QuickLookState.transferred(data.paths,data.token)
        }catch(error){console.warn('Desktop files:',error)}}}
    }
    // Qt/Wayland may propose Copy even for a local move. Honor explicit intent,
    // then prefer Move only when the source advertises that capability.
    function dropOperation(drop){
        if(!drop.hasUrls || !drop.urls.every(url=>/^(file|trash):\/\//.test(String(url))))return ''
        const supported=drop.supportedActions
        function allowed(mode){return mode==='move' ? !!(supported & Qt.MoveAction):mode==='copy' ? !!(supported & Qt.CopyAction):mode==='link' ? !!(supported & Qt.LinkAction):false}
        if(drop.modifiers & Qt.ControlModifier)return allowed('copy') ? 'copy':''
        if(drop.modifiers & Qt.AltModifier)return allowed('link') ? 'link':''
        const format='application/x-quickintosh-file-action'
        const requested=drop.formats.indexOf(format)!==-1 ? drop.getDataAsString(format):''
        if(['copy','move','link'].includes(requested))return allowed(requested) ? requested:''
        if(allowed('move'))return 'move'
        if(allowed('copy'))return 'copy'
        return allowed('link') ? 'link':''
    }
    Connections{target:WidgetState;function onIconsShownChanged(){if(!WidgetState.iconsShown){root.selection=[];root.renaming=''}}}
    property var selection: []
    property string grabbed: "" // the icon under the pointer when a drag began
    property var layout: []

    function isSelected(path) {
        return root.selection.indexOf(path) >= 0
    }

    function selectOnly(path) {
        if(!WidgetState.iconsShown){root.selection=[];return}
        root.selection = [path]
    }

    function selectMany(paths) {
        if(!WidgetState.iconsShown){root.selection=[];return}
        root.selection = paths
    }

    function toggleSelected(path) {
        if(!WidgetState.iconsShown){root.selection=[];return}
        var index = root.selection.indexOf(path)
        var next = root.selection.slice()
        if (index >= 0) next.splice(index, 1)
        else next.push(path)
        root.selection = next
    }

    function clearSelection() {
        root.selection = []
    }

    function targetsOf(target) {
        return root.isSelected(target.path) ? root.selection.slice() : [target.path]
    }

    function nameOfPath(path) {
        return path.slice(path.lastIndexOf("/") + 1)
    }
    property string renaming: ""
    // The icons are made anew when a file arrives: { path, text, cursor } of the name being typed.
    property var renameDraft: null
    onRenamingChanged: renameDraft = null
    property var infoTarget: null

    // Where downloads arrive: "Descargas" on a system that was set up in Spanish.
    property string downloads: Quickshell.env("HOME") + "/Downloads"
    Process {
        running: true
        command: ["sh", "-c",
            'folder() { d=; command -v xdg-user-dir >/dev/null 2>&1 && d=$(xdg-user-dir "$1"); ' +
            'case "$d" in ""|"$HOME"|"$HOME/") d="$HOME/$2";; esac; printf "%s\n" "$d"; }; ' +
            'folder DESKTOP Desktop; mkdir -p -- "$d"; folder DOWNLOAD Downloads']
        stdout: StdioCollector {
            onStreamFinished: {
                var [path, downloads] = text.split("\n")
                if (path) root.dir = path
                if (downloads) root.downloads = downloads
                folderModel.folder = Qt.binding(() => "file://" + root.dir)
                root.folderReady = true
            }
        }
    }

    FolderListModel {
        id: folderModel
        folder: "file://" + root.dir
        showDirs: true
        showDirsFirst: true
        showHidden: WidgetState.showHidden
        showDotAndDotDot: false
        sortField: root.sortFieldFor(WidgetState.desktopSort)
        // Not reversed: by itself Qt puts the newest and the largest first.
    }

    function sortFieldFor(key) {
        if (key === "kind") return FolderListModel.Type
        if (key === "date") return FolderListModel.Time
        if (key === "size") return FolderListModel.Size
        return FolderListModel.Name
    }

    function run(script, args) {
        Quickshell.execDetached(["sh", "-c", script, "sh"].concat(args))
    }

    function isVideo(name){return /\.(mp4|mov|m4v|mkv|webm|avi|mpe?g|ogv|3gp)$/i.test(name)}
    function isImage(name) {
        return /\.(png|jpe?g|webp|gif|bmp|svg)$/i.test(name)
    }

    function extensionOf(name) {
        return name.indexOf(".") > 0 ? name.split(".").pop().toLowerCase() : ""
    }

    function entryFor(name) {
        if (!name.endsWith(".desktop")) return null
        return DesktopEntries.byId(name.slice(0, -8))
    }

    property var launcherIcons: ({})

    function scanLaunchers() {
        launcherDebounce.restart()
    }

    Timer {
        id: launcherDebounce
        interval: 300
        onTriggered: launcherScan.running = true
    }

    Process {
        id: launcherScan
        running: true
        command: ["sh", "-c",
            'for f in "$1"/*.desktop "$1"/.[!.]*.desktop; do [ -f "$f" ] || continue; ' +
            'printf "%s\\t%s\\n" "${f##*/}" "$(sed -n "s/^Icon=//p" "$f" | head -n 1)"; done',
            "sh", root.dir]
        stdout: StdioCollector {
            onStreamFinished: {
                var icons = {}
                var lines = text.split("\n")
                for (var i = 0; i < lines.length; i++) {
                    var parts = lines[i].split("\t")
                    if (parts.length >= 2 && parts[1].trim() !== "") icons[parts[0]] = parts[1].trim()
                }
                root.launcherIcons = icons
            }
        }
    }

    onDirChanged: root.scanLaunchers()

    Connections {
        target: folderModel
        function onCountChanged() { root.scanLaunchers() }
    }

    function iconPathFor(name, isDir) {
        if (isDir) return IconResolver.forFolder()
        if (name.endsWith(".desktop")) {
            var fromEntry = IconResolver.forApp(root.entryFor(name))
            if (fromEntry !== "") return fromEntry
            var fromFile = IconResolver.resolve(root.launcherIcons[name] || "")
            return fromFile !== "" ? fromFile : IconResolver.generic()
        }
        var path = IconResolver.forFile(name)
        return path !== "" ? path : IconResolver.generic()
    }

    function labelFor(name) {
        if (!name.endsWith(".desktop")) return name
        var entry = root.entryFor(name)
        return entry ? entry.name : name.slice(0, -8)
    }

    function kindFor(name, isDir) {
        if (isDir) return "Folder"
        if (name.endsWith(".desktop")) return "Application"
        var ext = root.extensionOf(name)
        return ext === "" ? "Document" : ext.toUpperCase() + " file"
    }

    function formatSize(bytes) {
        if (bytes < 1024) return bytes + " B"
        var units = ["KB", "MB", "GB", "TB"]
        var value = bytes / 1024
        var i = 0
        while (value >= 1024 && i < units.length - 1) {
            value /= 1024
            i++
        }
        return value.toFixed(value < 10 ? 1 : 0) + " " + units[i]
    }

    function open(path, name) {
        var entry = root.entryFor(name)
        if (entry) {
            RunningApps.open(entry)
            return
        }
        Quickshell.execDetached(["xdg-open", path])
    }

    Process {
        id: creator
        stdout: StdioCollector {
            onStreamFinished: {
                var path = text.trim()
                if (path === "") return
                root.selectOnly(path)
                root.renaming = path
            }
        }
    }

    function create(script) {
        if (creator.running) return
        creator.command = ["sh", "-c", script, "sh", root.dir]
        creator.running = true
    }

    function newFolder() {root.fileCommand('new-folder',[])}

    function newFile() {root.fileCommand('new-file',[])}

    function pathOfUrl(url) {
        return decodeURIComponent(String(url).replace(/^file:\/\//, ""))
    }

    function importUrls(urls,operation) {const token=++QuickLookState.transferSerial;root.fileCommand('transfer',urls.map(String),'',root.dir,operation,token);return token}
    function linkNames(urls) {
        var names = []
        var paths = []
        for (var i = 0; i < urls.length; i++) {
            var path = root.pathOfUrl(urls[i])
            if (path === "" || path.indexOf(root.dir + "/") === 0) continue
            paths.push(path)
            names.push(path.split("/").filter(function(part) { return part !== "" }).pop())
        }
        if (paths.length > 0) {
            root.run('d="$1"; shift; for f in "$@"; do b="$(basename -- "$f")"; [ -e "$d/$b" ] || [ -L "$d/$b" ] || ln -s -- "$f" "$d/$b"; done', [root.dir].concat(paths))
        }
        return names
    }

    function trashMany(paths) {if(paths.length)root.fileCommand('trash',paths)}

    function trash(path) {
        root.trashMany([path])
    }

    function copyPath(path) {
        Quickshell.execDetached(["wl-copy", path])
    }

    function reveal(path) {
        Quickshell.execDetached(["xdg-open", path.slice(0, path.lastIndexOf("/"))])
    }

    function rename(path,newName) {root.fileCommand('rename',[path],newName)}

    function cleanUp() {
        WidgetState.iconPositions = []
    }

    function setSort(key) {
        WidgetState.desktopSort = key
        root.cleanUp()
    }

    function openSettings() {
        SettingsLauncher.open("WallpaperPage")
    }

    function desktopMenu() {
        const locks=WidgetState.desktop.filter(w=>w.locked===true).map(w=>({label:I18n.tr(WidgetRegistry.resolve(w).title || w.type),action:'unlock-widget:'+w.id,checkable:true,checked:true}))
        var s = WidgetState.desktopSort
        return [
            { label: I18n.tr("New Folder"), action: "new-folder" },
            { label: I18n.tr("New File"), action: "new-file" },
            { label: I18n.tr("Paste"), action: "paste-files" },
            { label: I18n.tr("Undo"), action: "undo-files" },
            { label: I18n.tr("Redo"), action: "redo-files" },
            { separator: true },
            { label: I18n.tr("Change Wallpaper…"), action: "wallpaper" },
            { label: I18n.tr("Desktop View Options…"), action: "desktop-options" },
            { separator: true },
            {label:I18n.tr("Snap to Grid"),action:"desktop-snap",checkable:true,checked:WidgetState.snapDesktopIcons},
            { label: I18n.tr("Sort By"), children: [
                { label: I18n.tr("Name"), action: "sort:name", checkable: true, checked: s === "name" },
                { label: I18n.tr("Kind"), action: "sort:kind", checkable: true, checked: s === "kind" },
                { label: I18n.tr("Date Modified"), action: "sort:date", checkable: true, checked: s === "date" },
                { label: I18n.tr("Size"), action: "sort:size", checkable: true, checked: s === "size" }
            ] },
            {label:I18n.tr(WidgetState.showDesktopIcons ? "Hide Desktop Items":"Show Desktop Items"),action:"desktop-items"},
            { label: I18n.tr("Show Hidden Files"), action: "hidden", checkable: true, checked: WidgetState.showHidden },
            { separator: true },
            ...(locks.length ? [{label:I18n.tr('Locked Widgets'),children:locks}] : []),
            { label: I18n.tr("Edit Widgets…"), action: "edit" }
        ]
    }

    function quickActions(path, directory) {
        const items=[{label:I18n.tr("Make Shortcut"), action:"file:shortcut"}]
        if(directory)return items
        const raster=/\.(png|jpe?g|webp)$/i.test(path)
        const picture=raster || /\.(gif|avif)$/i.test(path)
        if(picture || WallpaperSettings.isVideo(path))
            items.push({label:I18n.tr("Set Desktop Picture"),action:"file:wallpaper"})
        if(picture)items.push({label:I18n.tr("Set Lock Screen"),action:"file:lockscreen"})
        if(raster)items.push(
            {label:I18n.tr("Rotate Left"),action:"file:rotate-left"},
            {label:I18n.tr("Rotate Right"),action:"file:rotate-right"},
            {label:I18n.tr("Convert to PNG"),action:"file:png"},
            {label:I18n.tr("Convert to JPEG"),action:"file:jpeg"},
            {label:I18n.tr("Convert to WebP"),action:"file:webp"})
        return items
    }
    function runQuick(action,path) {
        Quickshell.execDetached(["/nix/store/llizr8bc9xhq78wqmgy48g46gwi3qb72-quickintosh-file-actions",action.slice(5),path])
    }
    property var openChoices: []
    property string choicesPath: ""
    Process {
        id: applications
        // Another file was asked about meanwhile.
        onExited: if(command[2]!==root.choicesPath)Qt.callLater(root.findApplications)
        stdout: StdioCollector {
            onStreamFinished: {
                if(!text.trim() || applications.command[2]!==root.choicesPath)return
                const apps=JSON.parse(text).slice(0,7).map(app=>({label:app.name,action:"file:launch:"+app.id}))
                root.openChoices.splice(0,0,...apps)
            }
        }
    }
    function findApplications() {
        if(applications.running)return
        applications.command=["/nix/store/llizr8bc9xhq78wqmgy48g46gwi3qb72-quickintosh-file-actions","apps",root.choicesPath]
        applications.running=true
    }
    function fileMenu(target) {
        const count=root.targetsOf(target).length
        const single=count===1
        const rows=[]
        function add(label,action){rows.push({label:label,action:action})}
        function divider(){rows.push({separator:true})}
        add(I18n.tr("Open"),"open")
        if(single && !target.isDir){
            root.choicesPath=target.path
            root.openChoices=[{label:I18n.tr("Other Application…"),action:"chooser"}]
            root.findApplications()
            rows.push({label:I18n.tr("Open With"),children:root.openChoices})
        }
        divider()
        rows.push({label:single ? I18n.tr("Move to Trash"):I18n.tr("Move %1 Items to Trash").arg(count),action:"trash"})
        divider()
        if(single){
            add(I18n.tr("Get Info"),"info")
            add(I18n.tr("Rename"),"rename")
        }
        add(single ? I18n.tr("Compress “%1”").arg(target.name):I18n.tr("Compress"),"compress")
        add(I18n.tr("Duplicate"),"duplicate")
        if(single){
            const actions=quickActions(target.path,target.isDir)
            rows.push(actions.shift())
            if(!target.isDir)add(I18n.tr("Quick Look"),"preview")
            add(I18n.tr("Show in Finder"),"reveal")
            if(actions.length)rows.push({label:I18n.tr("Quick Actions"),children:actions})
        }
        divider()
        add(I18n.tr("Copy"),"copy-files")
        add(I18n.tr("Cut"),"cut-files")
        add(single ? I18n.tr("Copy Path"):I18n.tr("Copy Paths"),"copy-path")
        return rows
    }
    function handle(action, target) {
        if(action.startsWith("file:")){runQuick(action,target.path);return}
        if(action==="chooser"){QuickLookState.send({action:"chooseApp",path:target.path});return}
        if(action==="preview"){QuickLookState.show([target.path],0,"desktop");return}
        if(action==="desktop-items"){WidgetState.showDesktopIcons=!WidgetState.showDesktopIcons;return}
        if(action==='paste-files'){root.pasteSelection();return}
        if(action==='undo-files' || action==='redo-files'){root.undoFiles(action==='redo-files');return}
        if(action==='copy-files' || action==='cut-files'){root.fileCommand(action==='cut-files' ? 'cut':'copy',root.targetsOf(target));return}

        if(action.indexOf('unlock-widget:')===0){WidgetState.applyAction('desktop',action.slice(14),'lock');return}
        if(action==="desktop-options"){SettingsLauncher.open("DockPage");return}
        if(action==="desktop-snap"){WidgetState.snapDesktopIcons=!WidgetState.snapDesktopIcons;return}
        if (action === "new-folder") root.newFolder()
        else if (action === "new-file") root.newFile()
        else if (action === "wallpaper") root.openSettings()
        else if (action === "cleanup") root.cleanUp()
        else if (action === "hidden") WidgetState.showHidden = !WidgetState.showHidden
        else if (action === "edit") WidgetState.openGallery("desktop")
        else if (action.indexOf("sort:") === 0) root.setSort(action.slice(5))
        else if (action === "reveal") root.reveal(target.path)
        else if (action === "rename") root.renaming = target.path
        else if (action === "info") root.infoTarget = target
        else if (action === "copy-path") root.copyPath(root.targetsOf(target).join("\n"))
        else if (action === "open") root.targetsOf(target).forEach(function(path) { root.open(path, root.nameOfPath(path)) })
        else if (action === "duplicate") root.fileCommand("duplicate", root.targetsOf(target)) // one step for Undo
        else if (action === "compress") root.fileCommand("compress", root.targetsOf(target))
        else if (action === "trash") root.trashMany(root.targetsOf(target))
    }
}
