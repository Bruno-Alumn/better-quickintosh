pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import Quickshell
import Quickshell.Io
import qs.services
import qs.settingsapp as Settings
import qs.components
import qs.components.glass
import qs.ui.settings.widgets
import "../../../island-shelf"

Item {
    id: root
    // Keep the hit area outside the clipped viewport, even while the thumb expands.
    readonly property int scrollGutter: 22
    readonly property bool canGoBack: customize || advanced || group !== ""
    property var forwardPages: []
    readonly property bool canGoForward: forwardPages.length > 0
    readonly property string sectionTitle: advanced ? I18n.tr("Options") : customize ?
        I18n.tr("Wallpaper details") : collection?.title || ""
    function snapshot() {
        return {group, advanced, customize, selected, workshop, filtersOpen,
                text:search.text, sort:sort.currentIndex, type:type.currentIndex,
                offset:gallery.contentY, page}
    }
    function forward() {
        if (!canGoForward) return
        const state = forwardPages[0]
        forwardPages = forwardPages.slice(1)
        group = state.group
        selected = state.selected
        advanced = state.advanced
        customize = state.customize
        workshop = state.workshop
        filtersOpen = state.filtersOpen
        page = state.page
        search.text = state.text
        query = state.text
        sort.currentIndex = state.sort
        type.currentIndex = state.type
        Qt.callLater(()=>gallery.contentY = state.offset)
    }
    component GalleryBar: Settings.SettingsScrollBar {
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
    }
    readonly property var prefs: WallpaperSettings.options
    property string display: ""
    Connections {target:Quickshell;function onScreensChanged(){if(root.display && !Quickshell.screens.some(s=>s.name===root.display))root.display=""}}
    property string activeTarget: "desktop"
    property string group: ""
    property string query: ""
    property bool advanced: false
    property bool customize: false
    property bool workshop: false
    property int page: 1
    property bool filtersOpen:false
    function details(item) {
        forwardPages=[]
        selected=item
        customize=true
    }
    function refilter() {
        gallery.positionViewAtBeginning()
        if (workshop) find(1)
    }
    readonly property bool inEngine: group==="engine" && !customize && !advanced
    readonly property bool inLibrary: inEngine && !workshop
    readonly property bool playing: !!current && playback.path===current.path && playback.ready===true
    property var selected: null
    readonly property bool loading: !WallpaperLibrary.loaded || WorkshopWallpapers.scanning
    readonly property string currentPath: WallpaperSettings.previewPath(display,activeTarget)
    readonly property var current: WallpaperSettings.projectFor(display)
    property var playback: ({})
    Timer {
        interval: 1200
        repeat: true
        running: root.visible && !!root.current && !root.playing && !(root.playback.path===root.current.path && root.playback.error)
        onTriggered: playerStatus.reload()
    }
    FileView {
        id: playerStatus
        path: root.current ? WorkshopWallpapers.bin.split("/package/bin/")[0]+"/status-"+encodeURIComponent(root.display || Quickshell.screens[0]?.name || "")+".json":""
        watchChanges: !!root.current
        onFileChanged: reload()
        onLoaded: {try { root.playback=JSON.parse(text()) } catch(e) { root.playback={} }}
    }
    readonly property var engine: WorkshopWallpapers.projects
    readonly property var photos: WallpaperLibrary.personal.filter(p=>!p.video)
    readonly property var shipped: WallpaperLibrary.shipped
    readonly property var dynamic: shipped.concat(photos).filter(p=>/\b(light|dark|tahoe)\b/i.test(p.name) || /\.(gif|webp)$/i.test(p.path)).concat(engine.filter(p=>p.section==="default" && p.renderer==="scene"))
    readonly property var colors: ["193350", "345991", "4089bd", "8ac6dc", "367a76", "8db389", "e4b64d", "e27547", "c44a65", "855a98", "332d4e", "222222", "767676", "e5e5e5"].map(c=>({color:"#"+c,name:"#"+c,path:Quickshell.shellDir+"/assets/colors/"+c+".png"}))
    readonly property var collections: [
        {id:"dynamic",title:I18n.tr("Dynamic Wallpapers"),items:dynamic},
        {id:"photos",title:I18n.tr("Your Photos"),items:[{add:true,name:I18n.tr("Add Photo…")}].concat(photos)},
        {id:"engine",title:"Wallpaper Engine",items:engine},
        {id:"favorites",title:I18n.tr("Favorites"),items:photos.concat(shipped,engine,WallpaperLibrary.personal.filter(p=>p.video),colors).filter(p=>prefs.favorites.includes(p.path))},
        {id:"shipped",title:I18n.tr("Quickintosh Collections"),items:shipped.filter(p=>!p.video)},
        {id:"video",title:I18n.tr("Videos"),items:WallpaperLibrary.personal.concat(shipped).filter(p=>p.video)},
        {id:"colors",title:I18n.tr("Colors"),items:colors}
    ].filter(c=>c.items.length || c.id==="engine")
    readonly property var collection: collections.find(c=>c.id===group)
    readonly property var shown: {
        if (workshop) return WorkshopWallpapers.results
        const list=(collection?.items || []).filter(p=>!p.add && p.name.toLowerCase().includes(query.toLowerCase()) &&
            (group!=="engine" || !type.currentIndex || p.kind===type.keys[type.currentIndex].toLowerCase()))
        return list.sort((a,b)=>sort.currentIndex===1 ? Number(b.version||0)-Number(a.version||0):a.name.localeCompare(b.name))
    }
    readonly property color panel: Theme.isLight ? "#0a000000":"#10ffffff"
    readonly property string title: current?.name && activeTarget==="desktop" ? current.name : currentPath.split("/").pop().replace(/\.[^.]+$/,"") || I18n.tr("Wallpaper")
    function browse(id) {
        forwardPages=[]
        filtersOpen=false;query=""; search.clear(); group=id; workshop=false; type.currentIndex=0; sort.currentIndex=0
        advanced=false; customize=false; gallery.positionViewAtBeginning()
        if (!WorkshopWallpapers.busy) WorkshopWallpapers.status=""
        if (id==="engine") { WorkshopWallpapers.prepare(); WorkshopWallpapers.scan() }
    }
    function back() {
        if (!canGoBack) return
        forwardPages = [snapshot()].concat(forwardPages)
        if (customize) customize=false
        else if (advanced) advanced=false
        else { group=""; workshop=false; filtersOpen=false }
    }
    function find(pageNumber) {
        if (WorkshopWallpapers.busy) return
        gallery.positionViewAtBeginning()
        page=pageNumber
        WorkshopWallpapers.transact({action:"search",query:search.text,page,order:[3,1,12,0][ranking.currentIndex] ?? 3,
            tags:[remoteType,category,rating,resolution].filter(c=>c.currentIndex>0).map(c=>c.keys[c.currentIndex])})
    }
    function choose(item) {
        if (item.add) { file.open(); return }
        if (item.video && activeTarget!=="lockscreen") activeTarget="desktop"
        selected=item
        if (item.kind==="remote" || item.error) { details(item); return }
        WallpaperSettings.apply(display,activeTarget,item)
    }
    function refresh() { WallpaperLibrary.refresh(); WorkshopWallpapers.scan() }
    Component.onCompleted: refresh()
    Connections {
        target:WorkshopWallpapers
        function onProjectsChanged(){
            if(root.selected?.error)root.selected=root.engine.find(p=>p.path===root.selected.path) || root.selected
        }
        function onUnsubscribed(itemId) {
            if (root.customize && root.selected?.id===itemId && (root.selected.kind==="remote" || root.selected.section==="workshop")) {
                root.customize=false
                if (!root.group) root.group="engine"
            }
        }
        function onApplied(){
            root.browse("engine")
        }
    }
    Keys.onEscapePressed: back()
    Shortcut {
        sequence: "Alt+Up"
        enabled:root.visible && (!!root.group || root.customize || root.advanced)
        onActivated:root.back()
    }
    FileDialog {
        id:file
        title:I18n.tr("Choose Wallpaper")
        nameFilters:["Images and Videos (*.jpg *.jpeg *.png *.webp *.gif *.avif *.mp4 *.webm *.mkv *.mov *.m4v)"]
        onAccepted:{const path=decodeURIComponent(selectedFile.toString().replace(/^file:\/\//,""));root.choose({path,video:WallpaperSettings.isVideo(path)})}
    }
    FolderDialog {
        id:folder
        onAccepted:{
            const path=decodeURIComponent(selectedFolder.toString().replace(/^file:\/\//,""))
            if (root.group==="engine") {
                if (!root.prefs.engineFolders.includes(path)) root.prefs.engineFolders=root.prefs.engineFolders.concat([path])
                WorkshopWallpapers.scan()
            } else WallpaperSettings.addFolder(path)
        }
    }
    component LabelText: Text {
        font.family:"SF Pro Text"; font.pixelSize:13; color:Theme.textPrimary
        textFormat:Text.PlainText; elide:Text.ElideRight; verticalAlignment:Text.AlignVCenter
    }
    component Tab: AbstractButton {
        id: tab
        required property bool selected
        implicitWidth: Math.min(112,Math.max(86,root.width*.18))
        implicitHeight: 28
        hoverEnabled: true
        background: Rectangle {
            radius: 8
            color: tab.selected ? (Theme.isLight ? "white":"#56565a") : tab.hovered ? root.panel:"transparent"
            border.width: tab.activeFocus ? 1:0
            border.color: Theme.accent
        }
        contentItem: LabelText {
            text: tab.text
            font.weight: tab.selected ? Font.DemiBold:Font.Normal
            horizontalAlignment: Text.AlignHCenter
        }
    }
    FontMetrics { id:captionMetrics; font.family:"SF Pro Text"; font.pixelSize:12 }
    readonly property int captionHeight: Math.max(16, Math.ceil(captionMetrics.height))
    component Tile: AbstractButton {
        id:tile
        property bool inStrip:false
        padding:0
        required property var modelData
        readonly property var p:modelData
        readonly property bool chosen:!!p.path && (WallpaperSettings.sameWallpaper(root.currentPath,p.path) || (root.activeTarget==="desktop" && root.current?.path===p.path) || (!!p.preview && root.currentPath===p.preview))
        readonly property bool favorite:!!p.path && root.prefs.favorites.includes(p.path)
        hoverEnabled:true
        Accessible.name:p.name
        onClicked:root.choose(p)
        readonly property string thumbnailPath: p.kind ? p.preview || "" : p.path || ""
        function request(){if(thumbnailPath && !p.color && p.kind!=="remote") WallpaperLibrary.request(thumbnailPath)}
        onThumbnailPathChanged:request()
        onModelDataChanged:request()
        Component.onCompleted:request()
        background:Item{}
        contentItem:Item {
            Rectangle {
                anchors.fill:thumb; anchors.margins:-3; radius:9; color:"transparent"
                border.color:Theme.accent; border.width:tile.chosen || tile.activeFocus ? 2:0
            }
            CFClippingRect {
                id:thumb
                anchors {left:parent.left;right:parent.right;top:parent.top;bottom:parent.bottom;leftMargin:3;rightMargin:3;topMargin:4;bottomMargin:tile.inStrip ? root.captionHeight+7 : 24}
                radius:root.group ? 10:7; color:tile.p.color || root.panel
                Image {
                    anchors.fill:parent; asynchronous:true; fillMode:Image.PreserveAspectCrop
                    sourceSize:Qt.size(480,300)
                    source:tile.p.kind==="remote" ? tile.p.preview : WallpaperLibrary.thumbnails[tile.thumbnailPath] || (tile.p.preview ? QuickLookState.urlFor(tile.p.preview):"")
                }
                Image { anchors.centerIn:parent; visible:!!tile.p.add; width:24;height:24;opacity:.7;source:Quickshell.shellDir+"/assets/icons/settings-png/"+(Theme.isLight ? "light-add.png":"add.png");sourceClipRect:Qt.rect(37,36,49,48);sourceSize:Qt.size(128,128);smooth:true }
                Rectangle { anchors.fill:parent;color:"#18ffffff";visible:tile.hovered }
                LabelText {
                    anchors { left:parent.left;bottom:parent.bottom;margins:8 }
                    visible: !root.group
                    text:tile.p.error ? "⚠":tile.p.video || tile.p.kind==="video" ? "▶":tile.p.kind ? "◉":""
                    color:"white"; style:Text.Outline;styleColor:"#70000000"
                }
                Rectangle {
                    visible:root.inEngine && (!!tile.p.kind && (!root.workshop || !!tile.p.subscribed))
                    anchors {left:parent.left;bottom:parent.bottom;margins:7}
                    height:20;width:kindLabel.implicitWidth+14;radius:6
                    color:"#aa101014"
                    LabelText {
                        id:kindLabel
                        anchors.centerIn:parent;color:"white";font.pixelSize:11
                        text:root.workshop ? "✓  "+I18n.tr("Subscribed") : tile.p.error ? I18n.tr("Static preview") : I18n.tr(({scene:"Scene",video:"Video",web:"Web",preset:"Preset"})[tile.p.kind] || "")
                    }
                }
                AbstractButton {
                    id:more
                    objectName:visible ? "wallpaperDetails" : ""
                    visible:!!root.group && !!tile.p.kind && !!tile.p.path
                    anchors {right:parent.right;bottom:parent.bottom;margins:6}
                    width:29;height:25;hoverEnabled:true
                    Accessible.name:I18n.tr("Details")+" · "+tile.p.name
                    ToolTip.visible:hovered;ToolTip.delay:500;ToolTip.text:I18n.tr("Details")
                    background:Rectangle {
                        radius:13;color:more.down ? Theme.accent:more.hovered ? "#ed48484a":"#b51c1c1e"
                        border.width:more.activeFocus ? 2:0;border.color:Theme.accent
                    }
                    contentItem:Image{source:Quickshell.shellDir+"/island-shelf/icons/review/more.png";fillMode:Image.PreserveAspectFit;smooth:true;mipmap:true}
                    onClicked:root.details(tile.p)
                }
                TapHandler {
                    enabled:!!root.group && !!tile.p.kind
                    acceptedButtons:Qt.RightButton
                    onTapped:root.details(tile.p)
                }
                RoundButton {
                    anchors { right:parent.right;top:parent.top;margins:4 }
                    visible:!!tile.p.path && (tile.hovered || tile.favorite || tile.activeFocus || activeFocus || hovered)
                    width:26;height:26;Accessible.name:I18n.tr("Favorites")
                    background:Rectangle{radius:13;color:tile.favorite ? Theme.accent:"#aa202024"}
                    contentItem:Image{source:Quickshell.shellDir+"/island-shelf/icons/review/heart.png";fillMode:Image.PreserveAspectFit;smooth:true;mipmap:true}
                    onClicked:WallpaperSettings.favorite(tile.p.path)
                }
            }
            LabelText {
                objectName:"wallpaper-caption"
                anchors {left:parent.left;right:parent.right;bottom:parent.bottom;leftMargin:3;rightMargin:3;bottomMargin:tile.inStrip ? 0 : 3}
                height:tile.inStrip ? root.captionHeight : implicitHeight
                maximumLineCount:1
                ToolTip.visible:visible && truncated && (tile.hovered || tile.activeFocus)
                ToolTip.delay:500
                ToolTip.text:text
                horizontalAlignment:Text.AlignLeft;font.pixelSize:root.group ? 13:12;font.weight:tile.chosen ? Font.DemiBold:Font.Normal;text:tile.p.name
                visible:root.prefs.showNames || root.group!=="" || !!tile.p.kind || !!tile.p.add || (!tile.p.color && !root.photos.includes(tile.p))
            }
        }
    }
    ColumnLayout {
        anchors.fill:parent; anchors.margins:16; anchors.leftMargin:24; anchors.rightMargin:12; spacing:14
        RowLayout {
            Layout.rightMargin:root.scrollGutter;visible:root.inEngine
            Layout.fillWidth:true
            Item { Layout.fillWidth:true }
            Rectangle {
                visible:root.inEngine
                implicitWidth:tabs.implicitWidth+6;implicitHeight:34;radius:11
                color:Theme.isLight ? "#11000000":"#18ffffff"
                Row {
                    id:tabs;anchors.centerIn:parent
                    Tab {text:I18n.tr("Library");selected:!root.workshop;onClicked:if(root.workshop)root.browse("engine")}
                    Tab {enabled:!WorkshopWallpapers.busy;text:I18n.tr("Workshop");selected:root.workshop;onClicked:if(!root.workshop){root.forwardPages=[];root.workshop=true;search.clear();root.find(1)}}
                }
            }
        }
        Rectangle {
            Layout.rightMargin:root.scrollGutter;visible:root.inLibrary && !!root.current && root.height>430
            Layout.fillWidth:true;implicitHeight:84;radius:14;color:root.panel
            RowLayout {
                anchors.fill:parent;anchors.margins:10;spacing:12
                CFClippingRect {
                    Layout.preferredWidth:Math.min(110,root.width*.20);Layout.fillHeight:true;radius:10;color:root.panel
                    Image {
                        anchors.fill:parent;asynchronous:true;fillMode:Image.PreserveAspectCrop
                        sourceSize:Qt.size(240,144)
                        source:root.current ? QuickLookState.urlFor(root.playing ? root.playback.still:root.current.preview):""
                    }
                }
                ColumnLayout {
                    Layout.fillWidth:true;spacing:4
                    LabelText {Layout.fillWidth:true;text:root.current?.name || "";font.pixelSize:15;font.weight:Font.DemiBold}
                    LabelText {
                        Layout.fillWidth:true;color:Theme.textSecondary
                        text:root.playing ? I18n.tr("Current wallpaper") : root.playback.path===root.current?.path && root.playback.error ? I18n.tr("Static preview"):I18n.tr("Loading wallpaper…")
                    }
                }
                TahoeButton { settingsAction:true;text:I18n.tr("Customize");onClicked:{root.details(root.engine.find(p=>p.path===root.current.path) || root.current)}}
            }
        }
        RowLayout {
            Layout.rightMargin:root.scrollGutter
            visible:!root.advanced && !root.customize && !root.group
            spacing:14
            CFClippingRect {
                Layout.preferredWidth:Math.min(250,root.width*.32); Layout.preferredHeight:width*.625
                Layout.alignment:Qt.AlignTop;radius:8;color:root.panel
                Image {
                    anchors.fill:parent; fillMode:Image.PreserveAspectCrop;asynchronous:true;sourceSize:Qt.size(600,375)
                    source:root.playback.ready && root.playback.path===root.current?.path && root.activeTarget==="desktop" ? QuickLookState.urlFor(root.playback.still):WallpaperSettings.isVideo(root.currentPath) ? WallpaperLibrary.thumbnails[root.currentPath] || "" : root.currentPath ? QuickLookState.urlFor(root.currentPath):""
                }
                Connections {target:root;function onCurrentPathChanged(){if(WallpaperSettings.isVideo(root.currentPath))WallpaperLibrary.request(root.currentPath)}}
                Component.onCompleted:if(WallpaperSettings.isVideo(root.currentPath))WallpaperLibrary.request(root.currentPath)
            }
            ColumnLayout {
                Layout.alignment:Qt.AlignTop;Layout.fillWidth:true; spacing:9
                Rectangle {
                    Layout.fillWidth:true;implicitHeight:86;radius:12;color:root.panel
                    ColumnLayout {
                        anchors.fill:parent;anchors.leftMargin:12;anchors.rightMargin:12;spacing:0
                        RowLayout {
                            Layout.fillHeight:true
                            LabelText {Layout.fillWidth:true;text:root.title;font.weight:Font.Medium}
                            TahoeCombo {model:[I18n.tr("Desktop"),I18n.tr("Lock Screen")];currentIndex:["desktop","lockscreen"].indexOf(root.activeTarget);onActivated:i=>root.activeTarget=["desktop","lockscreen"][i]}
                        }
                        Rectangle {visible:!root.group && !root.customize && !root.advanced;Layout.fillWidth:true;implicitHeight:1;color:root.panel}
                        RowLayout {
                            Layout.fillHeight:true
                            TahoeCombo { Layout.fillWidth:true;model:[root.width<590 ? I18n.tr("All"):I18n.tr("All Displays")].concat(Quickshell.screens.map(s=>s.name));currentIndex:Math.max(0,root.display ? model.indexOf(root.display):0);onActivated:i=>root.display=i ? model[i]:"" }
                            TahoeCombo {model:["Fill","Fit","Stretch","Center"].map(v=>I18n.tr(v));currentIndex:["fill","fit","stretch","center"].indexOf(root.prefs.fit);onActivated:i=>root.prefs.fit=["fill","fit","stretch","center"][i]}
                        }
                    }
                }
                RowLayout {
                    Layout.alignment:Qt.AlignRight
                    TahoeButton { settingsAction:true;visible:!!root.current && root.activeTarget==="desktop";text:I18n.tr("Customize");onClicked:{root.details(root.engine.find(p=>p.path===root.current.path) || root.current)}}
                    TahoeButton { settingsAction:true;text:I18n.tr("Options…");onClicked:{root.forwardPages=[];root.advanced=true}}
                }
            }
        }
        Rectangle {visible:!root.group && !root.customize && !root.advanced;Layout.fillWidth:true;Layout.rightMargin:root.scrollGutter;implicitHeight:1;color:root.panel}
        LabelText {
            visible:!root.customize && !root.workshop && !!root.current && root.playback.path===root.current?.path && !!root.playback.error
            text:I18n.tr(root.playback.error || "")+" · "+I18n.tr("Static preview")
            Layout.fillWidth:true;color:Theme.textSecondary
        }
        ProgressBar { visible:WorkshopWallpapers.installing;indeterminate:visible;Layout.fillWidth:true }
        LabelText {
            Layout.rightMargin:root.scrollGutter;visible:!!WorkshopWallpapers.status && (root.inEngine || root.customize || WorkshopWallpapers.installing || WorkshopWallpapers.busy)
            Layout.fillWidth:true;wrapMode:Text.Wrap;text:WorkshopWallpapers.status;color:Theme.textSecondary
        }
        Item {
            id: rowsPane
            visible:!root.group && !root.advanced && !root.customize
            Layout.fillWidth:true;Layout.fillHeight:true
            ListView {
                id:rows
                objectName:"wallpaper-rows"
                anchors.fill:parent;anchors.rightMargin:root.scrollGutter
                clip:true;spacing:21
                model:root.collections
                ScrollBar.vertical:GalleryBar { id: rowsBar; parent: rowsPane }
                delegate:Column {
                    id:section
                    required property var modelData
                    width:rows.width;spacing:8
                    RowLayout {
                        x:3;width:parent.width-6
                        LabelText {Layout.fillWidth:true;font.pixelSize:14;font.weight:Font.DemiBold;text:section.modelData.title}
                        AbstractButton {
                            id:all
                            visible:section.modelData.id!=="photos" || section.modelData.items.length>1
                            contentItem:LabelText {color:all.hovered || all.activeFocus ? Theme.accent:Theme.textSecondary;font.pixelSize:12;text:root.loading && !section.modelData.items.length ? I18n.tr("Loading wallpapers…"):I18n.tr("Show All")+(section.modelData.items.length ? " ("+(section.modelData.items.length-(section.modelData.id==="photos" ? 1:0))+")":"")}
                            activeFocusOnTab:true;Accessible.name:contentItem.text;onClicked:root.browse(section.modelData.id)
                        }
                    }
                    ListView {
                        id:strip
                        readonly property int columns:Math.max(1,Math.floor((width+8)/148))
                        readonly property real tileWidth:(width-8*(columns-1))/columns
                        width:parent.width; spacing:8
                        objectName:"wallpaper-strip-"+section.modelData.id
                        // Keep the track outside the tile, including while fading or dragging.
                        readonly property real tileHeight: Math.round(tileWidth*.625)+3+7+root.captionHeight
                        readonly property bool overflows: count>columns
                        height:count ? tileHeight+(overflows ? 10+stripBar.implicitHeight+4 : 0) : 0
                        orientation:ListView.Horizontal;clip:true;model:section.modelData.items
                        boundsBehavior:Flickable.StopAtBounds
                        ScrollBar.horizontal:Settings.SettingsScrollBar {
                            id:stripBar
                            onPressedChanged:if (pressed) wheelMotion.stop()
                            objectName:"wallpaper-strip-bar"
                            parent:strip
                            orientation:Qt.Horizontal;sidebar:true
                            x:0;y:strip.tileHeight+10;width:strip.width
                        }
                        // Accumulate wheel notches without moving the parent list at either end.
                        NumberAnimation {
                            id:wheelMotion
                            target:strip;property:"contentX"
                            duration:ShellMotion.duration(150)
                            easing.type:Easing.OutCubic
                        }
                        onDraggingChanged:if (dragging) wheelMotion.stop()
                        onWidthChanged:wheelMotion.stop()
                        onCountChanged:wheelMotion.stop()
                        WheelHandler {
                            parent:strip
                            enabled:strip.overflows
                            acceptedDevices:PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel:event=>{
                                const pixels=event.pixelDelta.y
                                const delta=pixels || event.angleDelta.y*(strip.tileWidth+strip.spacing)/120
                                if (!delta || Math.abs(event.pixelDelta.x)>Math.abs(pixels) ||
                                        (!pixels && Math.abs(event.angleDelta.x)>Math.abs(event.angleDelta.y))) {
                                    event.accepted=false
                                    return
                                }
                                event.accepted=true
                                const start=wheelMotion.running ? wheelMotion.to : strip.contentX
                                const end=strip.originX+strip.contentWidth-strip.width
                                const next=Math.max(strip.originX,Math.min(end,start-delta))
                                if (next===start) return
                                strip.cancelFlick()
                                wheelMotion.stop()
                                if (pixels || !wheelMotion.duration) strip.contentX=next
                                else {
                                    wheelMotion.from=strip.contentX
                                    wheelMotion.to=next
                                    wheelMotion.start()
                                }
                            }
                        }
                        delegate:Tile {inStrip:true;width:strip.tileWidth;height:strip.tileHeight}
                    }
                }
            }
        }
        ColumnLayout {
            visible:!!root.group && !root.customize && !root.advanced
            Layout.fillWidth:true;Layout.fillHeight:true
            spacing:12
            RowLayout {
                Layout.rightMargin:root.scrollGutter;Layout.fillWidth:true;spacing:8
                TahoeField {
                    id:search;Layout.fillWidth:true;Layout.minimumWidth:70
                    placeholderText:I18n.tr("Search wallpapers")
                    onTextChanged:{root.query=text;gallery.positionViewAtBeginning()}
                    onAccepted:if(root.workshop)root.find(1)
                }
                TahoeButton { settingsAction:true;
                    visible:root.workshop;text:I18n.tr("Filters");highlighted:root.filtersOpen
                    onClicked:root.filtersOpen=!root.filtersOpen
                }
                TahoeButton { settingsAction:true;visible:root.workshop;enabled:!WorkshopWallpapers.busy;text:I18n.tr("Search");onClicked:root.find(1)}
                TahoeCombo {
                    id:type;visible:root.inEngine && !root.workshop
                    readonly property var keys:["Type","Scene","Video","Web","Preset"];model:keys.map(v=>I18n.tr(v))
                    onActivated:i=>{currentIndex=i;root.refilter()}
                }
                TahoeCombo {
                    id:sort;visible:!root.workshop
                    model:[I18n.tr("Name"),I18n.tr("Newest")]
                    onActivated:i=>{currentIndex=i;root.refilter()}
                }
            }
            Rectangle {
                Layout.rightMargin:root.scrollGutter;visible:root.workshop && root.filtersOpen
                enabled:!WorkshopWallpapers.busy
                Layout.fillWidth:true;implicitHeight:filterFlow.implicitHeight+14
                radius:13;color:root.panel
                Flow {
                    id:filterFlow;x:8;y:7;width:parent.width-16;spacing:4
                    TahoeCombo {id:remoteType;readonly property var keys:["Type","Scene","Video","Web"];model:keys.map(v=>I18n.tr(v));onActivated:i=>{currentIndex=i;root.refilter()}}
                    TahoeCombo {id:category;readonly property var keys:["Category","Anime","Nature","Landscape","Abstract","Game","Music","Technology","Space","Fantasy","Vehicle","Relaxing"];model:keys.map(v=>I18n.tr(v));onActivated:i=>{currentIndex=i;root.refilter()}}
                    TahoeCombo {id:rating;readonly property var keys:["Rating","Everyone","Questionable","Mature"];model:keys.map(v=>I18n.tr(v));currentIndex:1;onActivated:i=>{currentIndex=i;root.refilter()}}
                    TahoeCombo {id:resolution;readonly property var keys:["Resolution","1920 x 1080","2560 x 1440","3840 x 2160","3440 x 1440","Dual 3840 x 1080"];model:keys.map(v=>I18n.tr(v));onActivated:i=>{currentIndex=i;root.refilter()}}
                    TahoeCombo {id:ranking;model:["Trending","Newest","Popular","Top rated"].map(v=>I18n.tr(v));onActivated:i=>{currentIndex=i;root.refilter()}}
                }
            }
            Item {
                id: galleryPane
                Layout.fillWidth:true;Layout.fillHeight:true
                GridView {
                    id:gallery
                    anchors.fill:parent;anchors.rightMargin:root.scrollGutter
                    clip:true
                    model:root.group ? root.shown:[]
                    boundsBehavior:Flickable.StopAtBounds
                    cellWidth:width/Math.max(2,Math.round(width/Math.max(185,root.prefs.thumbnailSize)));cellHeight:cellWidth*.58+42
                    delegate:Tile {width:gallery.cellWidth;height:gallery.cellHeight-9}
                    ScrollBar.vertical:GalleryBar { id: gridBar; parent: galleryPane }
                    LabelText {anchors.centerIn:parent;visible:!gallery.count;text:WorkshopWallpapers.busy || root.loading ? I18n.tr("Loading wallpapers…"):I18n.tr("No wallpapers found")}
                }
            }
            Rectangle {Layout.fillWidth:true;implicitHeight:1;color:root.panel}
            RowLayout {
                Layout.rightMargin:root.scrollGutter;Layout.fillWidth:true;spacing:8
                Item {visible:root.workshop;Layout.fillWidth:true}
                TahoeButton { settingsAction:true;visible:!root.workshop;text:I18n.tr("Add Folder…");onClicked:folder.open()}
                TahoeButton { settingsAction:true;visible:!root.workshop;text:I18n.tr("Refresh");onClicked:root.refresh()}
                TahoeButton { settingsAction:true;visible:!root.workshop;text:I18n.tr("Shuffle");enabled:!!gallery.count;onClicked:root.choose(root.shown[Math.floor(Math.random()*gallery.count)])}
                TahoeButton { settingsAction:true;visible:root.workshop;text:I18n.tr("Previous");enabled:root.page>1 && !WorkshopWallpapers.busy;onClicked:root.find(root.page-1)}
                LabelText {visible:root.workshop;text:root.page+" / "+Math.max(1,Math.ceil(WorkshopWallpapers.total/50))}
                TahoeButton { settingsAction:true;visible:root.workshop;text:I18n.tr("Next");enabled:root.page*50<WorkshopWallpapers.total && !WorkshopWallpapers.busy;onClicked:root.find(root.page+1)}
                Item {Layout.fillWidth:true}
                LabelText {visible:!root.workshop && root.width>510;text:String(gallery.count)+" "+(gallery.count===1 ? I18n.tr("item") : I18n.tr("items"));color:Theme.textSecondary}
            }
        }
        Loader {
            Layout.fillWidth:true;Layout.fillHeight:true;active:root.customize;visible:active
            sourceComponent:EngineControls {project:root.selected;output:root.display}
        }
        ScrollView{id:optionsScroll;ScrollBar.horizontal.policy:ScrollBar.AlwaysOff;ScrollBar.vertical:GalleryBar{parent:optionsScroll} visible:root.advanced;Layout.fillWidth:true;Layout.fillHeight:true;clip:true
   padding:0
   background:Item{}
   ColumnLayout{width:Math.max(0,optionsScroll.availableWidth-root.scrollGutter);spacing:16
    ContentSection {
        title:I18n.tr("Folders & displays")
        Flow {
            Layout.fillWidth:true;spacing:8
            TahoeButton { settingsAction:true;text:I18n.tr("Add Folder…");onClicked:folder.open()}
            TahoeButton { settingsAction:true;text:I18n.tr("Refresh");onClicked:root.refresh()}
            TahoeButton { settingsAction:true;visible:root.display!=="";text:I18n.tr("Use All Displays Settings");onClicked:WallpaperSettings.inherit(root.display)}
            TahoeButton { settingsAction:true;visible:root.display==="";text:I18n.tr("Apply to all displays");onClicked:root.prefs.perDisplay=({})}
        }
    Repeater{model:root.prefs.folders;delegate:RowLayout{id:photoFolder;required property string modelData;Text{font.family:'SF Pro Text';font.pixelSize:13;text:photoFolder.modelData;elide:Text.ElideMiddle;color:Theme.textSecondary;Layout.fillWidth:true}TahoeButton { settingsAction:true;text:I18n.tr('Remove');onClicked:WallpaperSettings.removeFolder(photoFolder.modelData)}}}
        Repeater{model:root.prefs.engineFolders;delegate:RowLayout{ id:folderRow;required property string modelData;LabelText{text:folderRow.modelData;Layout.fillWidth:true}TahoeButton { settingsAction:true;text:I18n.tr("Remove");onClicked:{root.prefs.engineFolders=root.prefs.engineFolders.filter(v=>v!==folderRow.modelData);WorkshopWallpapers.scan()}}}}
    }
    ContentSection {
        title:I18n.tr("Appearance")
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';font.pixelSize:13;text:I18n.tr('Picture position');color:Theme.textPrimary;Layout.fillWidth:true}TahoeCombo{model:['Fill','Fit','Stretch','Center'];currentIndex:['fill','fit','stretch','center'].indexOf(root.prefs.fit);onActivated:i=>root.prefs.fit=['fill','fit','stretch','center'][i]}}
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';font.pixelSize:13;text:I18n.tr('Transition');color:Theme.textPrimary;Layout.fillWidth:true}TahoeCombo{model:['Instant','Fast','Smooth'];currentIndex:root.prefs.transitionMs===0 ? 0:root.prefs.transitionMs<400 ? 1:2;onActivated:i=>root.prefs.transitionMs=[0,350,700][i]}}
    ColorSetting{label:I18n.tr('Background Color');value:root.prefs.backgroundColor;onPicked:value=>root.prefs.backgroundColor=String(value)}
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';font.pixelSize:13;text:I18n.tr('Dim');color:Theme.textPrimary;Layout.fillWidth:true}TahoeSlider{Layout.preferredWidth:150;from:0;to:.8;value:root.prefs.dim;onMoved:root.prefs.dim=value}}
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';font.pixelSize:13;text:I18n.tr('Thumbnail size');color:Theme.textPrimary;Layout.fillWidth:true}TahoeSlider{Layout.preferredWidth:150;from:120;to:260;value:root.prefs.thumbnailSize;onMoved:root.prefs.thumbnailSize=Math.round(value)}}
    ConfigSwitch{text:I18n.tr('Show filenames');checked:root.prefs.showNames;onToggled:v=>root.prefs.showNames=v}
    }
    ContentSection { title:I18n.tr("Animated wallpaper performance")
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';font.pixelSize:13;text:I18n.tr('Video resolution');color:Theme.textPrimary;Layout.fillWidth:true}TahoeCombo{model:['Original','720p HD','1080p Full HD','1440p QHD','2160p 4K'];currentIndex:Math.max(0,[0,720,1080,1440,2160].indexOf(root.prefs.videoHeight));onActivated:i=>root.prefs.videoHeight=[0,720,1080,1440,2160][i]}}
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';font.pixelSize:13;text:I18n.tr('Video frame rate');color:Theme.textPrimary;Layout.fillWidth:true}TahoeCombo{model:['Original','15 FPS','24 FPS','30 FPS','60 FPS','120 FPS'];currentIndex:Math.max(0,[0,15,24,30,60,120].indexOf(root.prefs.videoFps));onActivated:i=>root.prefs.videoFps=[0,15,24,30,60,120][i]}}
    Text{font.family:'SF Pro Text';visible:WallpaperVideo.busy || WallpaperVideo.error!=='';Layout.fillWidth:true;wrapMode:Text.WordWrap;text:WallpaperVideo.busy ? I18n.tr('Preparing optimized wallpaper…'):WallpaperVideo.error;color:Theme.textSecondary;font.pixelSize:12}
    WallpaperDiagnostics{}
    ConfigSwitch{text:I18n.tr('Play animated wallpapers');checked:root.prefs.videoEnabled;onToggled:v=>root.prefs.videoEnabled=v}
    ConfigSwitch{text:I18n.tr('Pause videos on battery');checked:root.prefs.videoPauseBattery;onToggled:v=>root.prefs.videoPauseBattery=v}
    ConfigSwitch{text:I18n.tr('Pause videos when maximized');checked:root.prefs.pauseMaximized;onToggled:v=>root.prefs.pauseMaximized=v}
    ConfigSwitch{text:I18n.tr('Pause videos in full screen');checked:root.prefs.pauseFullscreen;onToggled:v=>root.prefs.pauseFullscreen=v}
    }
    ContentSection { title:I18n.tr("Shuffle")
    RowLayout{Layout.fillWidth:true;ConfigSwitch{Layout.fillWidth:true;text:I18n.tr('Change wallpaper');checked:root.prefs.shuffleEnabled;onToggled:v=>root.prefs.shuffleEnabled=v}TahoeCombo{model:['15 seconds','1 minute','15 minutes','1 hour','1 day'];currentIndex:Math.max(0,[15,60,900,3600,86400].indexOf(root.prefs.shuffleSeconds));onActivated:i=>root.prefs.shuffleSeconds=[15,60,900,3600,86400][i]}}
    ConfigSwitch{Layout.fillWidth:true;text:I18n.tr('Random order');checked:root.prefs.shuffleRandom;onToggled:v=>root.prefs.shuffleRandom=v}
    ConfigSwitch{Layout.fillWidth:true;text:I18n.tr('Favorites only');checked:root.prefs.shuffleFavorites;onToggled:v=>root.prefs.shuffleFavorites=v}
    }
    TahoeButton { settingsAction:true;Layout.alignment:Qt.AlignRight;text:I18n.tr('Restore playback defaults');onClicked:{root.prefs.videoHeight=0;root.prefs.videoFps=0;root.prefs.videoEnabled=true;root.prefs.videoPauseBattery=false;root.prefs.pauseFullscreen=true;root.prefs.pauseMaximized=false}}
   }
  }
    }
}
