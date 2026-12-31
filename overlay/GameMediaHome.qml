pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import qs.services
import qs.components

Item {
    id:media
    readonly property Item glassScene:scene
    required property var library
    property var flow:null
    readonly property var market:library?.market
    readonly property var audio:flow?.audio || market.host.audio
    readonly property real factor:library?.fontScale || Math.max(.8,unit)
    readonly property real unit:Math.max(.52,Math.min(width/1600,height/900))
    readonly property real typeSize:Math.min(factor,Math.max(.76,unit)*Math.min(1.4,SettingsPreferences.accessibility.textScale))
    readonly property real margin:library?.margin || width*.057
    readonly property bool solid:SettingsPreferences.accessibility.reduceTransparency || SettingsPreferences.accessibility.increaseContrast
    readonly property bool small:width<1140*typeSize || height<670*typeSize
    readonly property bool thin:width<850*typeSize
    readonly property bool active:visible && !flow && !!library && !library.covered && enabled
    readonly property bool hasPlayer:MprisState.hasPlayer
    readonly property bool pausable:MprisState.canTogglePlaying
    readonly property var picks:{
        const items=audio.library.picks || []
        return audio.own && items.length>1?items.filter(t=>t.id!==audio.current?.id):items
    }
    readonly property var first:picks[0] || null
    readonly property string cover:hasPlayer?MprisState.nativeArtUrl || "":first?.art || ""
    readonly property string title:hasPlayer?MprisState.trackTitle || MprisState.identity:first?.title || I18n.tr("Music")
    readonly property string byline:(hasPlayer?[MprisState.trackArtist,MprisState.trackAlbum]:[first?.artist,first?.album]).filter(Boolean).join("  ·  ")
    readonly property var links:[
        {key:"find",icon:"search",label:I18n.tr("Search music")},
        {key:"albums",icon:"disc",label:I18n.tr("Albums")},
        {key:"home",icon:"grid",label:I18n.tr("Your collection")},
        {key:"artists",icon:"users",label:I18n.tr("Artists")},
        {key:"recent",icon:"clock",label:I18n.tr("Listening history")}
    ].concat(flow?[]:[{key:"clips",icon:"video",label:I18n.tr("Game clips")},
        {key:"apps",icon:"monitor",label:I18n.tr("Media apps")}])
    readonly property var bands:{
        const lib=audio.library
        const live=audio.own?audio.current?.id:""
        const rows=[]
        function add(key,title,items){
            if(items?.length)rows.push({key:key,title:I18n.tr(title),items:items})
        }
        add("picks",first?.heard?"Listen again":"From your library",picks)
        add("suggest","Music suggestions",(lib.suggestions || []).filter(t=>t.id!==live))
        add("history","Recently played",(lib.history || []).filter(t=>t.id!==live))
        add("albums","Library albums",lib.releases)
        add("lists","Playlists",lib.lists?.filter(t=>t.count))
        if(!rows.length)add("start","Find a song or import your music.",[
            {key:"find",icon:"search",label:I18n.tr("Search music")},
            {key:"importMusic",icon:"folder-plus",label:I18n.tr("Import music")},
            {key:"home",icon:"heart",label:I18n.tr("Your collection")}])
        return rows
    }
    property int region:2
    property int link:0
    property int band:0
    property int current:0
    readonly property var row:bands[band] || bands[0]
    readonly property var shelf:row?.items || []
    readonly property var selected:shelf[current]
    readonly property var focused:region===2?selected:region===1?links[link]:null
    readonly property bool isAlbum:row?.key==="albums" || !!selected?.isAlbum
    readonly property string accept:region===0?I18n.tr(hasPlayer?"Open player":"Search music"):
        focused?.label || I18n.tr(isAlbum?"View album":row?.key==="lists"?"Open":"Play track")
    onActiveChanged:if(active)audio.previewLibrary()
    Component.onCompleted:if(active)audio.previewLibrary()
    onBandsChanged:band=Math.min(band,Math.max(0,bands.length-1))
    onShelfChanged:current=Math.min(current,Math.max(0,shelf.length-1))
    function open(key,params=null){
        if(!flow){audio.open(key,params);return}
        if(params?.view==="playlist")flow.press("list:"+params.label)
        else if(params?.view)flow.browse(params)
        else if(params?.song){flow.song=params.song;flow.collection={items:[params.song],more:false,start:0};flow.open("song")}
        else flow.open(key)
    }
    function invoke(key) {
        if(key==="clips")market.host.capture.browse()
        else if(key==="apps"){
            if(library.filtered.length)library.showMedia(0,false)
            else library.run("browse")
        } else if(["albums","artists","recent"].includes(key))open("home",{view:key})
        else open(key)
    }
    function choose(i,j){
        band=i;current=j;region=2
        const t=selected
        if(!t)return
        if(t.key){invoke(t.key);return}
        if(row.key==="lists"){open("home",{view:"playlist",label:t.id});return}
        if(isAlbum){open("home",{view:"album",label:t.album,artist:t.owner || t.artist});return}
        const order=shelf.slice(j).concat(shelf.slice(0,j))
        open("now")
        if(audio.visible)audio.send({op:"play",ids:order.map(track=>track.id)})
    }
    readonly property bool inHeader:!!header.cursor
    function headerInput(b){return header.navigate(b,region===0 || (region===1 && link===0))}
    function navigate(b) {
        if(headerInput(b))return
        if(b===2){open("home");return}
        if(b===3){open("find");return}
        if(b===4 && !flow){library.organize();return}
        if(b===8 && hasPlayer){open("now");return}
        if(b===6){
            if(region===2 && selected?.id && row.key!=="lists")open("home",{song:selected})
            else open("effects")
            return
        }
        if(b===0){
            if(region===2)choose(band,current)
            else if(region===1)invoke(links[link].key)
            else open(hasPlayer?"now":"find")
        } else if(region===2){
            if(b===11 && band===0){region=0;return}
            if(b===11 || b===12){
                band=Math.max(0,Math.min(bands.length-1,band+(b===11?-1:1)))
                current=Math.min(current,shelf.length-1)
            } else if(b===13 || b===14)current=Math.max(0,Math.min(shelf.length-1,current+(b===13?-1:1)))
        } else if(region===1){
            if(b===13 || b===11){if(link>(hasPlayer?0:1))link--;else region=0}
            if(b===14 || b===12){if(link<links.length-1)link++;else region=2}
        } else if(b===14){link=hasPlayer?0:1;region=1}
        else if(b===12)region=2
    }
    GameAtmosphere {
        id:scene
        music:true
        picture:GameImages.musicScene
        base:"black"
        amount:.7
    }
    GameHeader {
        id:header
        visible:!media.flow
        x:media.margin
        y:Math.round(39*media.unit)
        width:parent.width-x*2
        height:implicitHeight
        scene:scene
        tabs:media.library?.tabs || []
        current:3
        downloading:media.market?.working.length || 0
        community:media.market?.host.community || null
        onSocial:media.market.host.community.open("me")
        onDownloads:media.market.open("downloads")
        factor:media.factor
        ink:"white"
        playing:!!media.library?.playing
        runningEntry:media.library?.runningEntry || null
        runningTitle:media.library?.runningTitle || ""
        runningCount:media.library?.runningGames.length || 0
        onResume:media.library.manageGames()
        solid:media.solid
        seeking:false
        onChange:index=>media.library.changeTab(index)
        onCycle:next=>media.library.shoulder(next)
        onSettings:media.library.go(4)
        onFindGames:media.audio.open("find")
    }
    component LabelText:Text {
        property real px:20
        textFormat:Text.PlainText
        font.pixelSize:Math.round(px*media.typeSize)
        elide:Text.ElideRight
        maximumLineCount:1
        color:"white"
    }
    component Action:Button {
        id:action
        required property var spec
        required property bool marked
        property bool primary:false
        property bool compact:false
        property bool menu:false
        text:spec.label
        padding:0
        hoverEnabled:true
        implicitWidth:Math.ceil(content.implicitWidth+40*media.typeSize)
        implicitHeight:Math.round((menu?61:47)*media.typeSize)
        background:Item {
            GameGlass {
                anchors.fill:parent
                visible:!action.menu
                scene:media.glassScene
                solid:media.solid
                light:false
                primary:action.primary
                action:true
                focused:action.marked && !primary
                hovered:action.hovered
                down:action.down
            }
            Rectangle {
                anchors.fill:parent
                visible:action.menu
                radius:height*.27
                color:action.marked || action.hovered?"#35ffffff":"transparent"
                border.color:action.marked?"white":"transparent"
                border.width:2
            }
            Rectangle {
                visible:action.marked && action.primary
                anchors.fill:parent
                anchors.margins:-4
                radius:height/2
                color:"transparent"
                border.width:2
                border.color:"white"
            }
        }
        contentItem:Item {
            Row {
                id:content
                anchors.verticalCenter:parent.verticalCenter
                x:action.menu?19*media.typeSize:Math.round((parent.width-width)/2)
                spacing:12*media.typeSize
                GameSymbol {
                    anchors.verticalCenter:parent.verticalCenter
                    iconName:action.spec.icon
                    size:Math.round((action.menu?23:19)*media.typeSize)
                    foreground:action.primary?"#15161d":"white"
                }
                LabelText {
                    visible:!action.compact
                    anchors.verticalCenter:parent.verticalCenter
                    width:action.menu?Math.max(0,action.width-92*media.typeSize):implicitWidth
                    text:action.text
                    color:action.primary?"#15161d":"white"
                    px:action.menu?20:18
                    font.weight:Font.Medium
                }
            }
            GameSymbol {
                visible:action.menu
                anchors.right:parent.right
                anchors.rightMargin:12*media.typeSize
                anchors.verticalCenter:parent.verticalCenter
                iconName:"chevron-down"
                rotation:-90
                size:Math.round(16*media.typeSize)
                foreground:"#c7ffffff"
            }
        }
    }
    Item {
        id:hero
        x:media.margin;width:parent.width-2*x
        y:header.visible?header.y+header.height+32*media.unit:60*media.unit
        height:82*media.unit
        GameCover {
            id:jacket
            visible:media.hasPlayer
            width:visible?parent.height:0
            picture:media.cover
        }
        Column {
            x:jacket.width+(jacket.visible?20*media.unit:0)
            width:Math.min(parent.width*.43,buttons.x-x-16*media.unit)
            anchors.verticalCenter:parent.verticalCenter
            LabelText {
                width:parent.width
                text:media.hasPlayer?media.title:I18n.tr("Music")
                font.weight:Font.DemiBold;px:media.hasPlayer?29:43
            }
            LabelText {
                visible:media.hasPlayer;width:parent.width
                text:media.byline;color:"#c6ffffff";px:18
            }
            TapHandler {onTapped:media.open(media.hasPlayer?"now":"find")}
        }
        Row {
            id:buttons
            anchors.right:parent.right;anchors.verticalCenter:parent.verticalCenter
            spacing:10*media.unit
            Action {
                spec:({icon:media.hasPlayer?"play":"search",label:I18n.tr(media.hasPlayer?"Open player":"Search music")})
                primary:true;marked:!media.inHeader && media.region===0
                compact:media.thin
                onClicked:media.open(media.hasPlayer?"now":"find")
            }
            Repeater {
                model:media.links
                Action {
                    required property int index
                    required property var modelData
                    spec:modelData
                    visible:index!==0 || media.hasPlayer
                    marked:!media.inHeader && media.region===1 && media.link===index
                    compact:media.small || index>2 || index===0
                    onClicked:{media.region=1;media.link=index;media.invoke(spec.key)}
                    ToolTip.visible:hovered
                    ToolTip.text:text
                    Accessible.name:text
                }
            }
        }
    }
    ListView {
        id:rows
        x:media.margin-9*media.unit;width:parent.width-2*x
        y:hero.y+hero.height+34*media.unit
        height:footer.y-y-19*media.unit
        clip:true
        boundsBehavior:Flickable.StopAtBounds
        model:media.bands
        currentIndex:media.band
        highlightMoveDuration:GameMotion.duration(280)
        preferredHighlightBegin:0
        preferredHighlightEnd:Math.min(height,352*media.unit)
        highlightRangeMode:ListView.ApplyRange
        delegate:Item {
            id:line
            required property int index
            required property var modelData
            readonly property bool current:index===media.band
            readonly property bool albums:modelData.key==="albums"
            readonly property bool shortcuts:modelData.key==="start"
            readonly property real side:Math.min(198*media.unit,rows.width/6-20*media.unit)
            width:rows.width;height:side+146*media.unit
            LabelText {
                x:9*media.unit
                text:line.modelData.title;px:25;font.weight:Font.DemiBold
            }
            ListView {
                id:rail
                y:52*media.unit;width:line.width;height:line.height-y
                orientation:ListView.Horizontal
                currentIndex:line.current?media.current:0
                clip:true
                boundsBehavior:Flickable.StopAtBounds
                highlightMoveDuration:GameMotion.duration(240)
                model:line.modelData.items
                delegate:Item {
                    id:card
                    required property var modelData
                    required property int index
                    readonly property bool picked:line.current && !media.inHeader && media.region===2 && media.current===index
                    readonly property bool albumEntry:line.albums || modelData.isAlbum===true
                    readonly property string label:line.shortcuts?modelData.label:albumEntry?modelData.album || "":modelData.title || ""
                    width:line.shortcuts?rail.width/3:line.side+26*media.unit;height:rail.height
                    Accessible.role:Accessible.Button
                    Accessible.name:label
                    Accessible.onPressAction:media.choose(line.index,index)
                    GameCover {
                        id:tile
                        visible:!line.shortcuts
                        x:9*media.unit;y:x;width:line.shortcuts?card.width-2*x:line.side
                        height:line.side
                        picture:card.modelData.art || "";symbol:card.modelData.icon || "music"
                        tint:"#242427"
                        scale:card.picked && !SettingsPreferences.accessibility.reduceMotion?1.018:1
                        Behavior on scale {NumberAnimation {duration:GameMotion.duration(220);easing.type:Easing.OutCubic}}
                    }
                    Rectangle {
                        visible:line.shortcuts
                        anchors.fill:tile;radius:22*media.unit
                        color:"#17171a";border.color:"#27ffffff"
                        Column {
                            x:26*media.unit;anchors.verticalCenter:parent.verticalCenter
                            spacing:19*media.unit
                            GameSymbol {iconName:card.modelData.icon || "music";size:Math.round(45*media.unit)}
                            LabelText {width:tile.width-parent.x*2;text:card.label;px:23;font.weight:Font.DemiBold}
                            LabelText {
                                width:tile.width-parent.x*2;px:16;color:"#bfc0c9"
                                text:card.index===0?"YouTube   ·   SoundCloud":card.index===1?"M3U   ·   M3U8   ·   PLS":
                                    I18n.tr("Playlists")+"   ·   "+I18n.tr("Albums")
                            }
                        }
                    }
                    Rectangle {
                        anchors.fill:tile;anchors.margins:-5*media.unit
                        border.width:Math.max(2,3*media.unit);border.color:"white"
                        radius:line.shortcuts?27*media.unit:tile.radius+5*media.unit;color:"transparent"
                        opacity:card.picked || hover.hovered?1:0
                        Behavior on opacity {NumberAnimation {duration:GameMotion.duration(160)}}
                    }
                    LabelText {
                        id:album
                        visible:!line.shortcuts
                        x:tile.x;y:tile.y+tile.height+11*media.unit;width:tile.width
                        text:card.label;font.weight:Font.DemiBold;px:18
                    }
                    LabelText {
                        x:tile.x;y:album.y+album.height+2*media.unit;width:tile.width
                        text:card.modelData.artist || "";color:"#baffffff";px:16
                    }
                    HoverHandler {id:hover}
                    TapHandler {onTapped:media.choose(line.index,card.index)}
                }
            }
        }
    }
    Rectangle {
        anchors.left:parent.left;anchors.right:parent.right
        y:rows.y+rows.height-height
        height:Math.min(50*media.unit,rows.height*.11)
        visible:rows.contentY+rows.height<rows.contentHeight-1
        gradient:Gradient {
            GradientStop {position:0;color:"transparent"}
            GradientStop {position:1;color:GameImages.musicScene?"#9b030406":"black"}
        }
    }
    component Hint:ControllerPrompt {
        foreground:"white"
        factor:media.typeSize*1.13
        actionable:true
        onActivated:if(media.flow)media.flow.navigate(action);else media.library.navigate(action)
    }
    Item {
        id:footer
        x:media.margin
        y:parent.height-79*media.unit
        width:parent.width-2*x
        Row {
            spacing:Math.round(37*media.unit)
            Hint {action:8;caption:I18n.tr("Open player");visible:media.hasPlayer && !media.thin}
            Hint {action:2;caption:I18n.tr("Your collection");visible:!media.hasPlayer && !media.thin}
            Hint {action:3;caption:I18n.tr("Search music");visible:!media.small}
            Hint {action:6;caption:I18n.tr(media.region===2 && media.selected?.id && media.row.key!=="lists"?"Track options":"Playback");visible:!media.thin}
        }
        Row {
            anchors.right:parent.right
            spacing:Math.round(37*media.unit)
            Hint {action:1;caption:I18n.tr("Back")}
            Hint {action:0;caption:media.inHeader?I18n.tr("Select"):media.accept;prominent:true}
        }
    }
}
