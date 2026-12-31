pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs.services
import qs.components

FocusScope {
    id:hub
    required property var audio
    readonly property string mode:audio.page
    readonly property bool typing:!!editing || !!picker.item?.typing
    readonly property bool playback:["now","lyrics"].includes(mode)
    readonly property bool collecting:["all","albums","artists","liked","playlist","recent","search","artist","album","web","radio"].includes(mode)
    readonly property alias sheet:pages
    readonly property var now:player.item
    readonly property var entry:form.item
    readonly property var shelf:collectionPane.item
    readonly property var equalizer:equalizerPane.item
    readonly property bool discovering:mode==="discover"
    readonly property var discovery:discoveryPane.item
    readonly property bool shelfVisible:mode==="home"
    property var samples:({})
    property int category:0
    property int pick:0
    property bool onRight:false
    property int nextSelection:0
    property int queuedPick:-1
    property bool reorder:false
    function updateShelf() {
        if(visible && shelfVisible && !audio.busy && !audio.error && !pending && !audio.request && !typing &&
            typeof samples.all==="undefined")audio.ask("shelf")
    }
    onShelfVisibleChanged:if(shelfVisible)Qt.callLater(updateShelf)
    readonly property var library:audio.library
    readonly property var prefs:audio.prefs
    readonly property var current:audio.current
    readonly property string streamKey:MprisState.activePlayer?.dbusName || ""
    readonly property bool following:!!streamKey && (mode==="queue" || playback) && visible
    readonly property var queue:ShelfState.queueData.player===streamKey?ShelfState.queueData:({})
    readonly property string observer:"gaming-music-hub-"+Date.now()
    property string watching:""
    property string editing:""
    property string importing:""
    property string provider:""
    property string localQuery:""
    property string webQuery:""
    property string pending:""
    property var activeList:null
    property var activeFolder:null
    property var collection:({items:[],more:false,start:0})
    property var request:({})
    property var song:null
    property var stack:[]
    property string custom:""
    property var row:null
    property bool interrupted:false
    focus:true
    function sync() {
        const watch=following ? streamKey:""
        if(watching===watch)return
        if(watching)ShelfState.watchQueue(observer,watching,false)
        watching=watch
        if(watch)ShelfState.watchQueue(observer,watch,true)
    }
    onFollowingChanged:Qt.callLater(sync)
    onStreamKeyChanged:Qt.callLater(sync)
    Component.onDestruction:if(watching)ShelfState.watchQueue(observer,watching,false)
    Component.onCompleted:{sync();Qt.callLater(restore)}
    function restore(){
        if(!visible || typing || importing)return
        if(mode==="tone")equalizer?.forceActiveFocus()
        else if(playback)now?.forceActiveFocus()
        else if(discovering)discovery?.forceActiveFocus()
        else if(shelfVisible)shelf?.forceActiveFocus()
        else pages.forceActiveFocus()
    }
    function push(){
        stack=stack.concat([{mode:mode,index:pages.index,request:request,collection:collection,
                song:song,activeList:activeList,activeFolder:activeFolder}])
    }
    function go(name,index=0) {
        audio.error=""
        reorder=false
        audio.page=name
        pages.index=Math.max(0,Math.min(index,pages.rows.length-1))
        Qt.callLater(restore)
        Qt.callLater(pages.reveal)
    }
    function open(name,index=0) {
        if(name===mode)return
        push()
        go(name,index)
    }
    function switchTab(name) {
        if(name===mode)return
        if(["now","queue","lyrics"].includes(mode)) {
            if(stack.length && stack[stack.length-1].mode===name)back()
            else go(name)
        } else open(name)
    }
    function cycleTab(forward) {
        const pages=["now","lyrics","queue"]
        switchTab(pages[(pages.indexOf(mode)+(forward?1:2))%3])
    }
    function back() {
        if(editing || importing){editing="";importing="";Qt.callLater(restore);return}
        if(audio.error){audio.error="";return}
        if(audio.busy && pending){interrupted=true;pending="";return}
        if(!stack.length){audio.close();return}
        const old=stack[stack.length-1]
        stack=stack.slice(0,-1)
        request=old.request;collection=old.collection;song=old.song;activeList=old.activeList;activeFolder=old.activeFolder
        go(old.mode,old.index)
    }
    function to(name) {
        let pos=stack.map(q=>q.mode).lastIndexOf(name)
        if(pos<0){stack=[];go(name);return}
        stack=stack.slice(0,pos+1)
        back()
    }
    function edit(key) {
        if(!audio.busy)editing=key
    }
    function submit(key,value) {
        editing=""
        importing=""
        Qt.callLater(restore)
        if(key==="search"){localQuery=value;browse({view:"search",query:value});return}
        if(key==="web" || key==="url") {
            if(key==="web")webQuery=value
            pending="web"
            interrupted=false
            audio.ask("web",{query:value,provider:key==="url"?"url":provider})
            return
        }
        if(key==="preset"){audio.set("custom",value);return}
        if(key==="make" || key==="rename") {
            audio.ask(key,{name:value,song:mode==="addList"?song?.id:"",id:activeList?.id})
            return
        }
        audio.ask("import",{path:value})
    }
    // A transition to Home also schedules a shelf refresh. Reserve the catalog
    // for the requested page before that refresh can start a competing process.
    function deferBrowse(params) {
        const screen=audio.screen
        const page=mode
        pending=params.view
        interrupted=false
        Qt.callLater(()=>{
            if(audio.screen!==screen || interrupted || pending!==params.view)return
            if(!visible || mode!==page){pending="";return}
            browse(params)
        })
    }
    function browse(params,selection=0) {
        if(audio.busy)return
        nextSelection=selection
        pending=params.view
        interrupted=false
        nextRequest=params
        audio.ask("browse",params)
    }
    property var nextRequest:({})
    function navigate(button) {
        if(form.active){form.item?.navigate(button);return}
        if(picker.active){picker.item?.navigate(button);return}
        if(button===1 && mode==="tone" && equalizer?.adjusting){equalizer.adjusting=false;return}
        if(button===1 && reorder){reorder=false;return}
        if(button===1 && shelfVisible && onRight && !audio.error){onRight=false;return}
        if(button===1){back();return}
        if(button===5 && audio.host.gameVisible){audio.close();audio.host.resume();return}
        if(discovering){discovery?.navigate(button);return}
        if(playback){now?.navigate(button);return}
        if(shelfVisible){shelf?.navigate(button);return}
        if(mode==="tone"){equalizer?.navigate(button);return}
        if((button===3 || button===4) && mode==="playlist" && pages.selected?.item){reorder=!reorder;return}
        if(reorder) {pages.navigate(button);return}
        if(button===3 && !audio.busy){open("find");return}
        if(button===6){more();return}
        pages.navigate(button)
    }
    function reorderTrack(delta) {
        const index=pages.index
        if(!reorder || mode!=="playlist" || !pages.selected?.item || audio.busy || !activeList)return
        if(index+delta<0 && collection.start===0 || index+delta>=collection.items.length && !collection.more)return
        queuedPick=collection.start+index+delta
        audio.ask("reorder",{id:pages.selected.item.id,list:activeList.id,delta:delta})
    }
    function more() {
        if(audio.busy || reorder)return
        if(mode==="queue" && pages.selected?.item) {
            row=pages.selected.item
            open("queueEdit")
        } else if(collecting && pages.selected?.item && !pages.selected.item.size) {
            const item=pages.selected.item
            push()
            song=item
            go("song")
        } else if(mode==="lists" && pages.selected?.item) {
            activeList=pages.selected.item
            open("listEdit")
        } else if(mode!=="effects")open("effects")
    }
    function playAt(index) {
        if(!collection.items[index])return
        const list=collection.items.slice(index).concat(collection.items.slice(0,index))
        const play={op:"play",ids:list.map(item=>item.id)}
        // This is one page of a longer list; the player finds the rest. Radio comes in another order every time.
        if((collection.more || collection.start>0) && request.view!=="web" && request.view!=="radio")
            play.view=Object.assign({},request,{start:(collection.start || 0)+index})
        audio.send(play)
        open("now")
    }
    function queueAt(op,track) {
        if(!queue.items?.some(item=>item.id===track?.id))return
        if(op==="up" || op==="down") {
            let i=queue.items.findIndex(t=>t.id===track.id)
            const other=queue.items[i+(op==="up"?-1:1)]
            if(other && !ShelfState.queueReordering)ShelfState.moveQueue(streamKey,track.id,other.id,op==="up"?"before":"after",String(queue.revision || ""))
        } else ShelfState.send({action:"queueAction",player:streamKey,operation:op,id:track.id})
    }
    function press(key,delta=0) {
        if(audio.busy)return
        if(reorder){reorder=false;return}
        audio.error=""
        const step=delta || 1
        if(key==="back")back()
        else if(key==="local")edit("search")
        else if(key==="youtube" || key==="soundcloud"){provider=key;edit("web")}
        else if(key==="folder" || key==="file" || key==="list")importing=key
        else if(["make","rename","url","preset"].includes(key))edit(key)
        else if(key==="lyrics" || key==="now" || key==="queue")open(key)
        else if(key==="resume"){audio.send({op:"toggle"});open("now")}
        else if(key==="restore"){audio.send({op:"jump",handle:current.handle});open("now")}
        else if(key==="shuffle" || key==="eq" || key==="normalize")audio.set(key,!prefs[key])
        else if(key==="volume")audio.set("volume",Math.max(0,Math.min(100,prefs.volume+step*5)))
        else if(key==="pitch")audio.set("pitch",Math.max(-6,Math.min(6,prefs.pitch+step)))
        else if(key==="speed")audio.rotate(key,audio.state.speeds,step)
        else if(key==="loop")audio.rotate(key,["None","Playlist","Track"],step)
        else if(key==="sleep")audio.rotate(key,[0,10,15,30,45,60,90,120,"track","queue"],step)
        else if(key.startsWith("freq:")) {
            const gains=prefs.gains.slice(),i=Number(key.slice(5))
            gains[i]=Math.max(-12,Math.min(12,gains[i]+step))
            audio.set("gains",gains)
        } else if(key.startsWith("tone:"))audio.set("preset",key.slice(5))
        else if(key.startsWith("custom:")) {custom=key.slice(7);open("custom")}
        else if(key==="removePreset"){audio.set("delete",custom);back()}
        else if(key.startsWith("player:")) {
            MprisState.selectPlayer(MprisState.players[Number(key.slice(7))])
            open("now")
        } else if(["all","albums","artists","liked","recent"].includes(key))browse({view:key})
        else if(key==="album" || key==="artist")browse({view:key,label:song[key],artist:key==="album" && song.owner || song.artist})
        else if(key==="radio")browse({view:"radio",id:song.id})
        else if(key.startsWith("track:")) {
            let n=Number(key.slice(6))
            const item=collection.items[n]
            if(mode==="albums" || mode==="artists") {
                const view=mode==="albums"?"album":"artist"
                browse({view:view,label:item[view],artist:item.artist})
            } else playAt(n)
        } else if(key==="nextPage" || key==="prevPage")browse(Object.assign({},request,{start:Math.max(0,collection.start+(key==="nextPage"?40:-40))}))
        else if(key.startsWith("folder:")) {
            activeFolder=library.folders.find(t=>t.id===key.slice(7))
            open("manage")
        } else if(key==="forget" || key==="scan")audio.ask(key,{id:activeFolder.id})
        else if(key.startsWith("list:")) {
            activeList=library.lists.find(t=>t.id===key.slice(5))
            if(mode==="addList")audio.ask("add",{id:song.id,list:activeList.id})
            else browse({view:"playlist",label:activeList.id})
        } else if(key==="delete")audio.ask("delete",{id:activeList.id})
        else if(key==="like" || key==="save" || key==="drop")audio.ask(key,{id:song.id,list:activeList?.id})
        else if(key==="play" || key==="next" || key==="append") {
            if(key==="play"){playAt(collection.items.findIndex(t=>t.id===song.id));return}
            audio.send({op:key,ids:[song.id]})
            back()
        } else if(key.startsWith("jump:"))queueAt("jump",queue.items[Number(key.slice(5))])
        else if(["remove","up","down","jump"].includes(key)) {queueAt(key,row);back()}
        else if(key==="clear") {audio.send({op:"clear"});back()}
        else if(key==="stop") {audio.send({op:"quit"});to("home")}
        else open(key)
    }
    Connections {
        target:hub.audio
        function onErrorChanged(){if(hub.audio.error)hub.pending=""}
        function onResult(op,data) {
            if(op==="shelf"){hub.samples=data.samples;return}
            if(!["lyrics","browse","state","web"].includes(op))hub.samples=({})
            if(op==="reorder"){
                const pick=hub.queuedPick
                hub.queuedPick=-1
                if(pick>=0 && hub.mode==="playlist")Qt.callLater(()=>{
                    if(hub.mode==="playlist")hub.browse(Object.assign({},hub.request,{start:Math.floor(pick/40)*40}),pick%40)
                })
                return
            }
            if(op==="state" && hub.audio.request) {
                const action=hub.audio.request
                hub.audio.request=null
                if(action.view && hub.mode==="home"){
                    if(action.view==="playlist")hub.activeList=hub.library.lists.find(t=>t.id===action.label) || null
                    hub.deferBrowse(action)
                }
                else if(action.song) {
                    hub.song=action.song
                    hub.collection={items:[action.song],more:false,start:0}
                    hub.open("song")
                }
            } else if(op==="browse" || op==="web") {
                if(hub.interrupted || !hub.pending)return
                if(hub.mode!==hub.pending)hub.push()
                hub.request=op==="browse"?hub.nextRequest:({view:"web"})
                hub.collection=data
                const page=hub.pending
                hub.pending=""
                const moving=hub.reorder
                hub.go(page,hub.nextSelection)
                hub.reorder=moving && page==="playlist"
                hub.nextSelection=0
            } else if(op==="import" || op==="scan"){
                hub.to("home")
                hub.deferBrowse(data.playlist?{view:"playlist",label:data.playlist}:{view:"all"})
            } else if(op==="add" || op==="make" && hub.mode==="addList")hub.back()
            else if(op==="delete") {
                // Not to the options of a playlist that is gone.
                if(hub.stack.length && hub.stack[hub.stack.length-1].mode==="listEdit")hub.stack=hub.stack.slice(0,-1)
                hub.back()
            } else if(op==="rename" || op==="forget")hub.back()
            else if(op==="drop"){hub.back();hub.deferBrowse(hub.request)}
            else if(data.song) {
                hub.song=data.song
                if(hub.collection.items)hub.collection=Object.assign({},hub.collection,{items:hub.collection.items.map(item=>item.id===data.song.id?data.song:item)})
                for(const page of hub.stack) {
                    if(page.collection?.items)page.collection=Object.assign({},page.collection,{items:page.collection.items.map(item=>item.id===data.song.id?data.song:item)})
                }
            }
            if(hub.shelfVisible)Qt.callLater(hub.updateShelf)
        }
    }
    Loader {
        id:discoveryPane
        anchors.fill:parent
        active:hub.discovering
        focus:active
        sourceComponent:GameMediaHome {library:hub.audio.host.browser;flow:hub}
    }
    Loader {
        id:collectionPane
        anchors.fill:parent
        active:hub.shelfVisible
        enabled:!form.active && !picker.active
        focus:active
        sourceComponent:GameCollection {hub:hub}
    }
    Loader {
        id:equalizerPane
        anchors.fill:parent
        active:hub.mode==="tone" && !!hub.audio.state
        enabled:!form.active
        focus:active
        sourceComponent:GameEqualizer {hub:hub}
    }
    GameMusicPages {
        id:pages;anchors.fill:parent
        visible:!hub.discovering && !hub.playback && !hub.shelfVisible && !equalizerPane.active
        reorderMode:hub.reorder
        onMoveSelection:delta=>hub.reorderTrack(delta)
        enabled:!form.active && !picker.active
        hub:hub
        onChoose:(key,delta)=>hub.press(key,delta)
        onDismissed:if(hub.reorder)hub.reorder=false;else hub.back()
        onMore:hub.more()
        onShortcutPressed:hub.more()
        onShoulder:forward=>{
            if(hub.mode==="queue")hub.cycleTab(forward)
            else if(hub.collecting && (forward?hub.collection.more:hub.collection.start>0))hub.press(forward?"nextPage":"prevPage")
            else if(MprisState.hasPlayer)hub.open(forward?"queue":"now")
        }
    }
    Loader {
        id:player
        anchors.fill:parent
        active:hub.playback;focus:active
        sourceComponent:GameMusicNow {flow:hub}
    }
    Loader {
        id:form
        anchors.fill:parent
        active:!!hub.editing;focus:active
        sourceComponent:GameTextEntry {
            context:I18n.tr("Music")
            scene:pages.item?.art || hub.current?.art || ""
            tint:"#352952"
            fieldIcon:["search","web"].includes(hub.editing)?"search":"music"
            acceptLabel:I18n.tr(["search","web"].includes(hub.editing)?"Search":hub.editing==="url"?"Add":"Save")
            title:I18n.tr(({make:"New playlist",rename:"Rename playlist",search:"Search music",url:"Music link",web:"Search online",preset:"Save preset"})[hub.editing] || "Music")
            initial:hub.editing==="search"?hub.localQuery:hub.editing==="web"?hub.webQuery:hub.editing==="rename"?hub.activeList.title:""
            placeholder:hub.editing==="url"?"https://…":hub.editing==="web"?hub.provider==="youtube"?"YouTube":"SoundCloud":""
            limit:hub.editing==="url"?400:hub.editing==="preset"?30:80
            lowercase:hub.editing==="url"
            onAccepted:value=>hub.submit(hub.editing,value)
            onCanceled:hub.back()
        }
    }
    Loader {
        id:picker
        anchors.fill:parent
        active:!!hub.importing;focus:active
        sourceComponent:Rectangle {
            color:"#f00a101a"
            readonly property alias typing:tree.typing
            function navigate(button){tree.navigate(button)}
            ControllerFilePicker {
                id:tree
                anchors.fill:parent
                consoleMode:true
                title:I18n.tr(kind==="folder"?"Choose folder":"Choose file")
                kind:hub.importing==="folder"?"folder":"file"
                filters:kind==="folder"?["*"]:hub.importing==="list"?["*.m3u","*.m3u8","*.pls"]:
                    ["*.mp3","*.flac","*.wav","*.m4a","*.aac","*.ogg","*.opus","*.oga","*.mp4","*.aif","*.aiff","*.wma","*.ape","*.wv"]
                onAccepted:value=>hub.submit(hub.importing,value)
                onCanceled:hub.back()
            }
        }
    }
}
