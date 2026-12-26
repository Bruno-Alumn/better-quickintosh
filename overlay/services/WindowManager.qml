pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.services
Singleton {
    id: root
    // The window that gave the keyboard to the Dock, until a window has it again.
    property string keysFrom: ""
    readonly property var chrome: ShellConfig.options.terminalChrome
    readonly property bool opaqueChrome: SettingsPreferences.accessibility.reduceTransparency ||
        SettingsPreferences.accessibility.increaseContrast
    readonly property string chromeArgs: [Number(chrome.enabled),chrome.height,chrome.titleMode,
        opaqueChrome ? 100 : chrome.opacity,chrome.radius,Number(chrome.blur && !opaqueChrome && RenderingState.blurEnabled),
        Number(chrome.glass && !opaqueChrome && RenderingState.glassEnabled),Number(chrome.doubleClick),Number(Theme.isLight)].join(" ")
    onChromeArgsChanged: chromeDelay.restart()
    Timer {
        id: chromeDelay
        interval: 100
        running: true
        onTriggered: {
            if (!Quickshell.env('HYPRLAND_INSTANCE_SIGNATURE')) return
            if (chromeRequest.running) { restart(); return }
            chromeRequest.command = ['hyprctl','quickintosh:terminal'].concat(root.chromeArgs.split(" "))
            chromeRequest.running = true
        }
    }
    Process { id: chromeRequest }
    // Managed Rice sessions use a separate Lua entry point.
    Process {
        id: bootstrap
        command: ['hyprctl','eval','if not hl._quickintoshWM then dofile('+JSON.stringify(Quickshell.shellPath('minimize.lua'))+').install(hl,function() return "tiled" end,nil,nil,true) end']
        running: !!Quickshell.env('HYPRLAND_INSTANCE_SIGNATURE')
    }
    function rank(name) {
        const match=/^special:hidden_qimin_([0-9]+)_/.exec(name || '')
        return match ? Number(match[1]) : 0
    }
    property bool macKeys:true
    FileView {
        id: keys
        path:(Quickshell.env('XDG_CONFIG_HOME') || Quickshell.env('HOME')+'/.config')+'/quickintosh/core/keyboard-profile'
        watchChanges:true
        onFileChanged:reload()
        onLoaded:root.macKeys=keys.text().trim()!=='legacy'
    }
    Connections{target:SettingsPreferences;function onFolderMade(){keys.watchChanges=false;keys.watchChanges=true;keys.reload()}}
    property var targets: ({})
    property var cache: ({})
    property var pending: []
    property var current: null
    property var client: null
    // The window in front when the running restore began.
    property var restoringOver: null
    property bool superseded: false
    property string mode: 'tiled'
    property string nativeCommand: ''
    property bool hideInFlight:false
    signal windowStateChanged()
    property bool animationDone:false
    readonly property bool reduced: SettingsPreferences.accessibility.reduceMotion
    function registerTarget(address, rect, monitor, position) {
        if (!address || !rect || rect.width<=0) return
        const value={x:rect.x,y:rect.y,width:rect.width,height:rect.height,monitor:monitor,position:position}
        if (JSON.stringify(targets[address])===JSON.stringify(value)) return
        const copy=Object.assign({},targets);copy[address]=value;targets=copy
    }
    function request(address, restoring) {
        if (!/^0x[0-9a-f]+$/i.test(address) || SettingsPreferences.locked) return
        const last=pending.slice().reverse().find(p=>p.address===address) || current
        if(last?.address===address && last.restoring===restoring)return
        pending=pending.concat([{address:address,restoring:restoring}]);advance()
    }
    function advance() {
        if(current || native.running || inventory.running || !pending.length)return
        current=pending[0];pending=pending.slice(1)
        superseded=false;restoringOver=current.restoring ? ToplevelManager.activeToplevel:null
        if(current.restoring){if(cache[current.address]){client=restoreGeometry(cache[current.address].client);animateOrApply()}else perform('restore',current.address)}else inventory.running=true
    }
    function restoreGeometry(saved) {
        const monitor=Hyprland.focusedMonitor
        const screen=Quickshell.screens.find(s=>s.name===monitor?.name)
        if(!monitor || !screen)return saved
        const value=Object.assign({},saved)
        value.monitor=monitor.id
        const oldMonitor=Hyprland.monitors.values.find(m=>m.id===saved.monitor)
        const dx=(monitor.x || 0)-(oldMonitor?.x || 0),dy=(monitor.y || 0)-(oldMonitor?.y || 0)
        const size=saved.size || [640,480]
        value.at=[Math.max(monitor.x,Math.min(saved.at[0]+dx,monitor.x+screen.width-size[0])),Math.max(monitor.y,Math.min(saved.at[1]+dy,monitor.y+screen.height-size[1]))]
        return value
    }
    function finish() {
        watchdog.stop();hideInFlight=false;animationDone=false;current=null;client=null;Qt.callLater(advance)
    }
    // Only with click-to-focus: in the other modes the pointer alone moves the focus.
    function focusMoved() {
        const active=ToplevelManager.activeToplevel
        if(root.mode==='macos' && root.current?.restoring && !native.running && active && active!==root.restoringOver)root.superseded=true
    }
    function perform(action, address) {
        // A choice made during the animation wins over the window that is arriving.
        const away=action==='restore' && superseded
        nativeCommand='assert(hl._quickintoshWM).'+action+'('+JSON.stringify(address)+(away?',false':'')+')'
        native.running=true
    }
    function animateOrApply() {
        const request=current
        if (!request || !client) {finish();return}
        if (reduced || !request.restoring && !client.quickintoshFrame) {perform(request.restoring?'restore':'minimize',request.address);return}
        if (request.restoring && !cache[request.address]) {perform('restore',request.address);return}
        scene.active=true;watchdog.restart()
    }
    Timer {
        id: watchdog
        interval: 2500
        onTriggered: if(root.current && !native.running){
            scene.active=false
            root.perform(root.current.restoring?'restore':'minimize',root.current.address)
        }
    }
    function remember(address, image, geometry) {
        const copy=Object.assign({},cache)
        copy[address]={image:image,client:geometry,time:Date.now()}
        const keys=Object.keys(copy).sort((a,b)=>copy[a].time-copy[b].time)
        while(keys.length>12)delete copy[keys.shift()]
        cache=copy
    }
    function completed(restoring) {
        if(!current)return
        if(restoring)perform('restore',current.address)
        else {animationDone=true;if(!native.running){scene.active=false;finish()}}
    }
    IpcHandler {
        target:'windowManager'
        function minimize(address:string):void{root.request(address,false)}
        function restore(address:string):void{root.request(address,true)}
        function state():string{return JSON.stringify({busy:!!root.current,mode:root.mode,cached:Object.keys(root.cache).length})}
    }
    Process {
        id:inventory;command:root.current?.restoring ? ['hyprctl','clients','-j']:['hyprctl','quickintosh:window-frame',root.current?.address || '']
        stdout:StdioCollector{id:clientsOutput}
        onExited:code=>{
            if(!root.current){root.advance();return}
            if(code!==0){root.perform(root.current.restoring?'restore':'minimize',root.current.address);return}
            try {
                const result=JSON.parse(clientsOutput.text)
                const address=root.current.address
                const live=root.current.restoring ? result.find(c=>c.address===address):result
                root.client=root.current.restoring ? root.cache[address]?.client || live:live
                if(!live?.address){root.perform(root.current.restoring?'restore':'minimize',address);return}
                root.animateOrApply()
            }catch(e){console.warn('Window animation:',e);root.perform('minimize',root.current.address)}
        }
    }
    Process {
        id:native;command:['hyprctl','eval',root.nativeCommand]
        onExited:code=>{
            if(code!==0)console.warn('Window operation failed')
            else root.windowStateChanged()
            if(root.hideInFlight){root.hideInFlight=false;if(code===0){scene.item?.start();return}}
            if(root.current?.restoring && code===0){restoreHandoff.start();return}
            scene.active=false
            if(root.current?.restoring){const c=Object.assign({},root.cache);delete c[root.current.address];root.cache=c}
            root.finish()
        }
    }
    FrameAnimation {
        id:restoreHandoff;running:false
        property int frames:0
        onRunningChanged:if(running)frames=0
        onTriggered:{
            if(++frames<2)return
            stop();scene.active=false
            if(root.current){const copy=Object.assign({},root.cache);delete copy[root.current.address];root.cache=copy}
            root.finish()
        }
    }
    LazyLoader {
        id:scene
        WindowGenie {
            request:root.current
            client:root.client
            target:root.targets[root.current?.address] || null
            snapshot:root.current?.restoring ? root.cache[root.current.address]?.image || null:null
            onCaptured:image=>root.remember(root.current.address,image,root.client)
            onHidden:{root.hideInFlight=true;root.perform('minimize',root.current.address)}
            onDone:restoring=>root.completed(restoring)
            onFailed:{if(root.current)root.perform(root.current.restoring?'restore':'minimize',root.current.address)}
        }
    }
    // Locking stops scene presentation immediately. Never show cached content on a lock screen.
    Connections{target:SettingsPreferences;function onLockedChanged(){if(SettingsPreferences.locked){scene.active=false;root.cache=({});root.pending=[];root.current=null;root.client=null}}}
    Connections{target:ToplevelManager;function onActiveToplevelChanged(){root.focusMoved()}}
    Connections{target:Hyprland;function onRawEvent(event){if(event.name==='configreloaded')bootstrap.running=true
        if(event.name==='closewindow'){const key=event.data.startsWith('0x')?event.data:'0x'+event.data;const c=Object.assign({},root.cache);delete c[key];root.cache=c}}}
    FileView {
        id:modeFile;path:Quickshell.env('XDG_RUNTIME_DIR')+'/quickintosh-window-mode';watchChanges:true
        onFileChanged:modeFile.reload()
        onLoaded:{const value=modeFile.text().trim();root.mode=['macos','tiled','canvas','scrolling'].includes(value)?value:'tiled'}
    }
}
