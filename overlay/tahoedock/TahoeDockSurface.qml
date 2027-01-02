import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import qs.services as RenderPolicy
import qs.components
import QtQuick
import "DockPolicy.js" as Policy
import "DockMenuModel.js" as MenuModel
import "../components/MenuKeys.js" as MenuKeys
import "AppIdentity.js" as AppIdentity
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services
import qs.components.glass
Scope {
 id:root
 property bool nativeDockGlassAvailable:false
 property int nativeProbeAttempts:0
 Timer{id:dockNativeRetry;interval:1500;onTriggered:if(!dockNativeProbe.running)dockNativeProbe.running=Qt.binding(()=>root.requestDockGlass)}
 Connections{target:Hyprland;function onRawEvent(event){
  // The plugin only comes and goes with the config. A workspace change is one more chance to find it, not ten.
  if(event.name==='configreloaded')root.nativeProbeAttempts=0
  else if(root.nativeDockGlassAvailable || !['workspace','activespecial'].includes(event.name))return
  dockNativeRetry.restart()}}

 // Hyprglass compiles on first draw. Publish the region while shaders are
 // pending, then let the native renderer take over from the QML backdrop.
 readonly property bool requestDockGlass:!Theme.plainSurfaces && NativeGlassState.applied("dock")
     && SettingsPreferences.inputOverrides["native-glass:dock:enabled"] !== false
 readonly property bool nativeDockGlass:requestDockGlass && nativeDockGlassAvailable
 function retryDockGlass(){
  if(requestDockGlass && !nativeDockGlassAvailable){nativeProbeAttempts=0;dockNativeRetry.restart()}
 }
 onRequestDockGlassChanged:if(requestDockGlass)Qt.callLater(retryDockGlass)
 Process{id:dockNativeProbe;running:root.requestDockGlass;onExited:{if(!root.nativeDockGlassAvailable && ++root.nativeProbeAttempts<10)dockNativeRetry.restart()}
 command:['hyprctl','-j','hyprglass','status'];stdout:StdioCollector{onStreamFinished:{try{const status=JSON.parse(text);root.nativeDockGlassAvailable=status.active===true && status.shaders==='ready' && status.versionCheck==='match' && status.features?.layers?.active===true}catch(_){root.nativeDockGlassAvailable=false}}}}

 function hiddenApp(value){return DockIcons.hiddenApp(value)}
 function blocked(key){return options.recentAppBlacklist.some(item=>String(item.key || item).toLowerCase()===String(key).toLowerCase())}
 function removeRecent(key,name,permanent){if(permanent && !blocked(key))options.recentAppBlacklist=options.recentAppBlacklist.concat([{key:key,name:name || key}]);recentApps=recentApps.filter(app=>app.key!==key);send({action:'forget',key:key})}
 function focusWindow(address,candidates){
  const minimized=entries.some(e=>(e.instances || []).some(w=>w.address===address && MenuModel.native(w) && MenuModel.minimized(w)))
  if(WorkspaceOverviewState.opened){
   // What comes back does so once the overview has gone: it covers the window, and takes the keyboard from it.
   if(minimized || !/^0x[0-9a-f]+$/i.test(address))WorkspaceOverviewState.leaveThen(()=>root.focusWindow(address,candidates))
   else WorkspaceOverviewState.showWindow(address)
   return
  }
  if(StageManagerState.selectAddress(address))return
  if(minimized){WindowManager.request(address,true);return}
  send({action:'focusWindow',address:address,candidates:candidates || []})}
 function emptyTrash(){if(trashCount>0)Quickshell.execDetached(['pw-play','--volume','0.60',Quickshell.env('HOME')+'/.local/share/quickintosh/sounds/empty-trash.wav']);root.emptyAsked=Date.now();send({action:'empty'})}
 // When the Trash was last asked to be emptied; 0 once the worker has said that it is done.
 property double emptyAsked:0
 function requestEmptyTrash(){if(options.confirmEmptyTrash)trashConfirm=true;else emptyTrash()}
 Connections{target:DockDrag;function onStackDraggingChanged(){if(DockDrag.stackDragging){root.revealed=true;hideDelay.stop()}else if(root.options.hoverToReveal)hideDelay.restart()}function onDesktopDraggingChanged(){if(DockDrag.desktopDragging){root.revealed=true;hideDelay.stop()}else if(root.options.hoverToReveal)hideDelay.restart()}}
 required property var controller
 readonly property var menuScreen:dock.screen
 readonly property var options:ShellConfig.options.dockAppearance
 readonly property bool activeCall:MediaCaptureState.callActive
 readonly property bool vertical:options.position!=='bottom'
 readonly property int size:Math.round((resizeArea.resizing ? resizeArea.previewSize : options.iconSize)*options.iconScale)
 property real lensPointer:0
 property bool lensHovered:false
 property bool dragLensActive:false
 function trackDrag(area,drag){const p=area.mapToItem(dock.contentItem,drag.x,drag.y);root.lensPointer=root.vertical ? p.y:p.x;root.dragLensActive=true;root.revealed=true;hideDelay.stop()}
 function finishDragLens(){root.dragLensActive=false}
 property real lensStrength:options.magnificationEnabled && !resizeArea.resizing && (lensHovered || dragLensActive || keyIndex>=0) && !dockDragging && !stackOpen && !stackPending && !controller.menuVisible ? 1:0
 Behavior on lensStrength{NumberAnimation{duration:ShellMotion.duration(135);easing.type:Easing.OutCubic}}
 readonly property var lensBase:{
  const base=[];let cursor=0
  for(const entry of root.entries){const span=entry.kind==='separator' ? 12:root.actualSize;base.push({center:cursor+span/2,span:span,separator:entry.kind==='separator'});cursor+=span+metrics.gap}
  return {cells:base,length:Math.max(0,cursor-metrics.gap)}
 }
 readonly property var lensLayout:{
  const base=root.lensBase.cells,length=root.lensBase.length,origin=((root.vertical ? dock.height:dock.width)-length)/2
  const zooms=[];let total=0
  for(const cell of base){const distance=Math.abs((root.keyIndex>=0 ? root.lensBase.cells[root.keyIndex]?.center || 0:root.lensPointer-origin)-cell.center)/(root.actualSize+metrics.gap);const weight=distance<2.6 ? (1+Math.cos(Math.PI*distance/2.6))/2:0;const zoom=cell.separator ? 1:1+Math.max(0,root.options.magnification-1)*weight*root.lensStrength;zooms.push(zoom);total+=root.actualSize*(zoom-1)}
  const allowed=Math.max(0,root.available-length-2*root.metrics.padding)
  if(total>allowed && total>0){const factor=allowed/total;for(let i=0;i<zooms.length;i++)zooms[i]=1+(zooms[i]-1)*factor;total=allowed}
  const offsets=[];let extra=0
  for(let i=0;i<base.length;i++){const width=root.actualSize*(zooms[i]-1);offsets.push(extra+width/2-total/2);extra+=width}
  return {zooms:zooms,offsets:offsets,extra:total}
 }
 property DockTile dragSource:null
 readonly property bool dockDragging:dragSource !== null
 // Keep the pointer grab on the original tile. Only the artwork crosses the panel edge.
 LazyLoader {
  active:root.dockDragging
  PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

   id:dragWindow
   screen:dock.screen
   anchors{top:true;bottom:true;left:true;right:true}
   exclusionMode:ExclusionMode.Ignore
   color:"transparent"
   mask:Region{}
   WlrLayershell.namespace:"quickintosh-dock-drag"
   WlrLayershell.layer:WlrLayer.Overlay
   WlrLayershell.keyboardFocus:WlrKeyboardFocus.None
   DockTile {
    readonly property DockTile sourceTile:root.dragSource
    enabled:false
    indicators:false
    entry:sourceTile?.entry ?? ({})
    thumbnailMap:root.thumbnails
    iconSize:root.actualSize
    vertical:root.vertical
    x:root.origin.x+(sourceTile?.dragSceneX ?? 0)-width/2
    y:root.origin.y+(sourceTile?.dragSceneY ?? 0)-height/2
   }
  }
 }
 // Running applications share the row but never become pins through dragging.
 property var appOrder:[]
 property var dragOrder:[]
 property int dragOriginIndex:-1
 function dragItem(entry,tile,delta,outside){
  if(!dockDragging){
   dragSource=tile
   dragOrder=entries.filter(e=>e.dockApp).map(e=>e.key)
   dragOriginIndex=entry.dockApp ? dragOrder.indexOf(entry.key) : -1
  }
  if(dragOriginIndex<0 || outside>actualSize)return
  const step=(vertical ? tile.height : tile.width)+tiles.spacing
  const target=Math.max(0,Math.min(dragOrder.length-1,dragOriginIndex+Math.round(delta/step)))
  if(appOrder[target]===entry.key && appOrder.length===dragOrder.length)return
  const order=dragOrder.slice()
  order.splice(target,0,order.splice(dragOriginIndex,1)[0])
  appOrder=order
 }
 function finishDrag(tile,outside){
  if(dragSource!==tile)return
  const index=dragOriginIndex
  const before=dragOrder
  dragSource=null
  dragOrder=[]
  dragOriginIndex=-1
  if(index<0)return
  if(outside<0 || outside>actualSize){appOrder=before;return}
  const moved=entries.find(e=>e.dockApp && e.key===before[index])
  if(!moved?.pinned)return
  const pins=entries.filter(e=>e.dockApp && e.pinned)
  const destination=pins.map(e=>e.index).sort((a,b)=>a-b)[pins.indexOf(moved)]
  if(destination>=0 && moved.index!==destination)
   controller.reorderPinnedApps(moved.index,destination)
 }
 // Keep the existing shared geometry inventory updating even while hidden.
 // This subscription creates no screencopy surfaces or additional IPC process.
 Loader {
  id:windowWatcher
  active:root.options.hoverToReveal
  sourceComponent:DockOcclusion {
   // Repair missed/in-flight workspace events even while the surface is hidden.
   property Timer visibilityInventory:Timer{interval:30000;repeat:true;running:true;onTriggered:GlassTracker.refreshMonitorSnapshot()}
   property bool subscribed:false
   Component.onCompleted:{subscribed=true;GlassTracker.inventoryUsers++;GlassTracker.refreshMonitorSnapshot();GlassTracker.refreshWindows()}
   Component.onDestruction:if(subscribed)GlassTracker.inventoryUsers--
   clients:GlassTracker.clientsSnapshot
   monitors:GlassTracker.monitorSnapshots
   monitorName:dock.screen?.name || ''
   shellScale:Number(Quickshell.env('QT_SCALE_FACTOR') || 1)
   // Use resting bounds: hover magnification and the hide animation must not
   // change collision detection and cause the dock to oscillate in/out.
   dockRect:Qt.rect(root.origin.x+(root.vertical ? (options.position==='right' ? dock.width-root.thickness-root.metrics.edge:0):(dock.width-tiles.implicitWidth-2*root.metrics.padding)/2),
                    root.origin.y+(root.vertical ? (dock.height-tiles.implicitHeight-2*root.metrics.padding)/2:dock.height-root.thickness-root.metrics.edge),
                    root.vertical ? root.thickness+root.metrics.edge:tiles.implicitWidth+2*root.metrics.padding,
                    root.vertical ? tiles.implicitHeight+2*root.metrics.padding:root.thickness+root.metrics.edge)
  }
 }
 IpcHandler {
  target:'dock'
  function state():string {
   const r=windowWatcher.item?.dockRect
   return JSON.stringify({keyboard:root.keyIndex,automatic:options.hoverToReveal,visible:dock.shown,presented:root.displayShown,nativeGlass:root.nativeDockGlass,nativeAvailable:root.nativeDockGlassAvailable,
    glassReady:dock.shown && plate.visible && (root.nativeDockGlass
     ? dock.BackgroundEffect.blurRegion===dockBlurRegion && dockBlurRegion.width>0 && dockBlurRegion.height>0
     : dockGlass.ready && dockGlass.captureSettled),
    obstructed:!!windowWatcher.item?.settledBlocked,monitor:dock.screen?.name,
    applications:controller.groupedClients.map(g=>({id:g.key,name:g.displayName,icon:g.iconPath,windows:g.instances.length})),
    entries:root.entries.map((e,i)=>({kind:e.kind,key:e.key || '',name:e.name,pinned:!!e.pinned,running:!!e.running,windows:(e.instances||[]).length,at:(p=>[p.x,p.y])(root.anchorOf(i))})).filter(e=>e.kind==='app'),
    rectangle:r ? [r.x,r.y,r.width,r.height]:null,
    scale:windowWatcher.item?.shellScale || 1})
  }
  function openMenu(key:string):string {
   const k=String(key || '').toLowerCase()
   const entry=root.entries.find(e=>e.kind==='app' && (String(e.key || '').toLowerCase()===k || String(e.name || '').toLowerCase()===k))
   if(!entry)return 'not-found'
   root.menu(entry,root.entries.indexOf(entry))
   return 'ok'
  }
  function focus():string {root.takeKeys();return root.keyIndex<0 ? 'none':root.label(root.entries[root.keyIndex])}
  function closeMenu():string {
   controller.closeContextMenu()
   return 'ok'
  }
  function activateApp(key:string):string {
   const k=String(key || '').toLowerCase()
   const entry=root.entries.find(e=>e.kind==='app' && (String(e.key || '').toLowerCase()===k || String(e.name || '').toLowerCase()===k))
   if(!entry)return 'not-found'
   root.activate(entry,0,null)
   return 'ok'
  }
 }
 Presence{id:dockGlassPresence;wanted:dock.shown || dockSlideX.running || dockSlideY.running;exitDuration:0}
 property bool glassPresented:false
 property int glassFrames:0
 readonly property bool displayShown:dock.shown
 Connections{target:dockGlassPresence;function onPresentChanged(){if(!dockGlassPresence.present){root.glassPresented=false;root.glassFrames=0}}}
 FrameAnimation{running:dock.shown && !Theme.plainSurfaces && dockGlass.captureSettled && !root.glassPresented;onTriggered:if(++root.glassFrames>=2)root.glassPresented=true}
 property bool revealed:false
 Timer{id:revealRecovery;interval:600;repeat:true;running:root.options.hoverToReveal && root.revealed && !!windowWatcher.item?.settledBlocked && !root.stackOpen && !root.stackPending && !root.controller.menuVisible && !root.dockDragging && !DockDrag.desktopDragging && !DockDrag.stackDragging;onTriggered:if(!cursorRecovery.running)cursorRecovery.running=true}
 Process{id:cursorRecovery;command:['hyprctl','cursorpos','-j'];stdout:StdioCollector{onStreamFinished:{try{const p=JSON.parse(text),r=windowWatcher.item?.dockRect,m=GlassTracker.monitorSnapshots.find(m=>m.name===dock.screen?.name),scale=Number(Quickshell.env('QT_SCALE_FACTOR') || 1);if(!r || !m)return;const ov=root.enlarged ? root.lensOverflow*scale:0,pos=root.options.position;const x=m.x+r.x*scale-(pos==='right' ? ov:0),y=m.y+r.y*scale-(pos==='bottom' ? ov:0),w=r.width*scale+(root.vertical ? ov:0),h=r.height*scale+(pos==='bottom' ? ov:0);if(p.x<x-8 || p.x>x+w+8 || p.y<y-8 || p.y>y+h+8){root.lensHovered=false;root.hoveredIndex=-1;root.hoverLabel='';root.revealed=false}}catch(_){}}}}

 // How far the magnified icon stands out of the plate: that part is still the icon.
 readonly property real lensOverflow:Math.ceil(Math.max(0,(Math.max(1,...lensLayout.zooms)-1)*actualSize-(thickness-actualSize)/2+options.iconOverflow))
 // Where a click is for the Dock. Keep the box tight to the plate while covering any magnified icon overflow.
 readonly property bool enlarged:options.magnificationEnabled && lensOverflow>0
 ClickBox{layer:'quickshell:dock';display:dock.screen?.name || '';boxes:{
  if(!dock.visible || !dock.shown)return []
  const length=Math.min(root.vertical ? dock.height:dock.width,Math.ceil(root.vertical ? plate.height:plate.width))
  const across=root.thickness+root.metrics.edge+(root.enlarged ? root.lensOverflow:0)
  return [root.vertical ? Qt.rect(root.options.position==='right' ? dock.width-across:0,(dock.height-length)/2,across,length):Qt.rect((dock.width-length)/2,dock.height-across,length,across)]}}
 property int hoveredIndex:-1
 // The item the keyboard is on; -1 while the Dock does not have the keyboard (Control-F3).
 property int keyIndex:-1
 property string keyItem:''
 function entryId(entry){return entry ? entry.kind+':'+(entry.key || entry.path || '')+':'+(entry.instances && entry.instances.length && !entry.running ? entry.instances[0].address:''):''}
 function keyTo(index){
  if(index<0)return
  keyIndex=index;keyItem=entryId(entries[index]);revealed=true;hideDelay.stop()
 }
 function keyStep(from,by,fits){return MenuKeys.step(entries.length,from,by,i=>entries[i].kind!=='separator' && (!fits || fits(entries[i])))}
 // The window that had the keyboard, and its Space.
 property var keyHome:null
 function takeKeys(){
  if(keyIndex>=0){giveKeysBack();return}
  // About is a window: it stays open without holding the keyboard.
  if(Panels.spotlightOpened || Panels.anyOpened && !Panels.aboutOpened || MenuCoordinator.owner || WorkspaceOverviewState.opened || trashConfirm || clearRecentConfirm
     || stackOpen || stackPending || controller.menuVisible || dockDragging)return
  keyBack.stop();keyHome={address:controller.focusedAddress,space:Hyprland.focusedWorkspace?.id};WindowManager.keysFrom=keyHome.address
  keyTo(keyStep(-1,1))
 }
 // Hyprland alone would give it to the window under the pointer, on another display too.
 function giveKeysBack(){
  // Which Space is in front is asked now: with two displays the answer changes with the window under the pointer.
  const here=keyHome?.space===Hyprland.focusedWorkspace?.id
  leaveKeys();if(here)keyBack.restart()
 }
 Timer{
  id:keyBack;interval:80
  onTriggered:{
   const home=root.keyHome
   if(/^0x[0-9a-f]+$/i.test(home?.address || ''))
    Hyprland.dispatch(Hyprland.usingLua ? 'hl.dsp.focus({window="address:'+home.address+'"})':'focuswindow address:'+home.address)
  }
 }
 function leaveKeys(){
  if(keyIndex<0)return
  keyIndex=-1;keyItem=''
  if(options.hoverToReveal || controller.fullscreenActive)hideDelay.restart()
 }
 // Applications come and go: stay on the same item, or on the one that took its place.
 function keepKeys(){
  if(keyIndex<0 || entryId(entries[keyIndex])===keyItem)return
  const same=entries.findIndex(e=>entryId(e)===keyItem)
  const next=same>=0 ? same:keyStep(Math.min(keyIndex,entries.length)-1,1)
  if(next<0)leaveKeys();else keyTo(next)
 }
 function pressed(key,modifiers,text,repeated){
  const at=keyIndex,back=vertical ? Qt.Key_Up:Qt.Key_Left,on=vertical ? Qt.Key_Down:Qt.Key_Right
  const away=!vertical ? Qt.Key_Up:options.position==='left' ? Qt.Key_Right:Qt.Key_Left
  // Command starts a shortcut (Command-Tab) that Hyprland refuses while the Dock holds the keyboard.
  if([Qt.Key_Meta,Qt.Key_Super_L,Qt.Key_Super_R,Qt.Key_Alt].includes(key)){leaveKeys();return false}
  if(key===Qt.Key_Escape)giveKeysBack()
  else if(key===back || key===Qt.Key_Backtab)keyTo(keyStep(at,-1))
  else if(key===on || key===Qt.Key_Tab)keyTo(keyStep(at,1))
  else if(key===Qt.Key_Home)keyTo(keyStep(-1,1))
  else if(key===Qt.Key_End)keyTo(keyStep(-1,-1))
  else if(key===away || key===Qt.Key_Menu || key===Qt.Key_F10 && (modifiers & Qt.ShiftModifier)){if(!repeated && entries[at].kind!=='pin'){leaveKeys();menu(entries[at],at)}}
  else if(key===Qt.Key_Return || key===Qt.Key_Enter || key===Qt.Key_Space){if(!repeated)openAt(at,modifiers)}
  else if(text && text>' ' && !(modifiers & (Qt.ControlModifier|Qt.AltModifier|Qt.MetaModifier))){const typed=text.toLowerCase();keyTo(keyStep(at,1,e=>label(e).toLowerCase().startsWith(typed)))}
  else return false
  return true
 }
 // The keyboard first goes back to the window that had it: that would come after what is asked for here.
 Timer{
  id:keyPress;interval:80
  property var entry:null
  property int index:-1
  property int modifiers:0
  onTriggered:{
   const id=root.entryId(entry),at=root.entryId(root.entries[index])===id ? index:root.entries.findIndex(e=>root.entryId(e)===id),tile=slots.itemAt(at)?.dockTile
   if(tile){tile.launch();root.activate(root.entries[at],modifiers,tile)}
  }
 }
 GlobalShortcut{appid:'quickintosh';name:'dock-focus';description:I18n.tr('Move Focus to the Dock');onPressed:root.takeKeys()}
 property string hoverLabel:''
 // The Dock's own default entries have translated names; everything else is named by its application.
 function label(entry){return entry.pinned && ['Settings','Browser'].includes(entry.name) ? I18n.tr(entry.name):entry.name || ''}
 property var recentApps:[]
 property int trashCount:0
 property var files:[]
 property string folder:''
 property string stackRoot:'' // the item of the Dock it was opened from, also inside its subfolders
 property int stackTotal:0
 property string stackTitle:''
 property bool stackOpen:false
 property bool stackPending:false
 property bool stackMenuOnly:false
 property bool stackDropMode:false
 property string dragHoveredPath:''
 property var folderPreviews:({})
 property var thumbnails:({})
 property real frozenZoomIndex:-1
 property bool trashConfirm:false
 property bool clearRecentConfirm:false
 property var processIdentities:({})
 property var identityClients:[]
 property string identitySignature:''
 property var minimizedWindows:[]
 function identifyClients(clients){
  // Capture these before Dock.qml filters out utilities such as Quick Look.
  const hidden=clients.filter(c=>WindowManager.rank(c.workspace?.name) || c.workspace?.name==='special:minimized').map(c=>({
   address:c.address,pid:c.pid,cls:c.class || c.initialClass,title:c.title,ws:-1,wsName:c.workspace.name,
   w:c.size?.[0],h:c.size?.[1]
  }))
  if(JSON.stringify(hidden)!==JSON.stringify(minimizedWindows))minimizedWindows=hidden
  const seen={}
  identityClients=clients.filter(c=>Number(c.pid)>0).map(c=>({id:controller.windowKey(c),pid:c.pid,class:c.class || c.cls,initialClass:c.initialClass})).filter(c=>!seen[c.id] && (seen[c.id]=true))
  const signature=JSON.stringify(identityClients);if(signature===identitySignature)return;identitySignature=signature
  send({action:'identities',clients:identityClients})
 }
 function ungroupedMinimized(apps){
  if(!minimizedWindows.length)return []
  const covered=new Set()
  for(const app of apps)for(const w of app.instances || [])covered.add(w.address)
  return minimizedWindows.filter(w=>!covered.has(w.address)).map(w=>({
   kind:'app',window:true,name:w.title || w.cls,key:'minimized-'+w.address,
   icon:appIcon(w.cls) || DockIcons.byName('preferences-system'),running:false,instances:[w]
  }))
 }
 // By window, and by process while all its windows are the same application.
 function publishIdentities(){
  const all=Object.assign({},processIdentities),byPid={}
  for(const c of identityClients){const found=processIdentities[c.id];if(found){if(!byPid[c.pid])byPid[c.pid]=[];byPid[c.pid].push(found)}}
  for(const pid in byPid)if(byPid[pid].every(a=>a.key===byPid[pid][0].key))all[pid]=byPid[pid][0]
  AppRegistry.clients=all
 }
 onProcessIdentitiesChanged:{publishIdentities();controller._rebuildGroupedClients();const active=processIdentities[controller.activeClientKey];if(active)controller.activeAppId=active.key.toLowerCase()}
 property bool workerReady:false
 property var stackPoint:Qt.point(0,0)
 readonly property var pinnedKeys:controller.pinnedApps.map(e=>controller.pinnedKey(e))
 function same(a,b){return AppIdentity.same(a,b)}
 function appIcon(name){return controller.resolveIcon(name)}
 function themeIcon(name){return 'file://'+Quickshell.shellDir+'/assets/icons_desktop/MacTahoe-light/places/scalable/'+name+'.svg'}
 // What the person asked for must survive a restart of the worker; what it only shows is asked for again.
 readonly property var lasting:['trash','restore','recentDrop','removeRecentFiles','renameRecentFiles','recent','forget','focusWindow']
 property var waiting:[]
 function send(data){
  if(workerReady)worker.write(JSON.stringify(data)+'\n')
  else if(lasting.includes(data.action))waiting=waiting.concat([{data:data,until:Date.now()+(data.action==='focusWindow' ? 4000:120000)}]).slice(-64)
 }
 function sendWaiting(){
  const queued=waiting,now=Date.now();waiting=[]
  for(const item of queued)if(now<item.until)send(item.data)
  // The worker went away before it had emptied the Trash. Not much later: new files may be in it by then.
  if(emptyAsked>0){if(now-emptyAsked<120000)send({action:'empty'});else emptyAsked=0}
 }
 // The worker reads the window list without starting a process. False: ask for it another way.
 function requestWindows(full){if(!workerReady || Quickshell.env('QUICKINTOSH_ISOLATED')==='1')return false;send({action:'windows',full:!!full});return true}
 function preference(path,key){const setting=options.stackPreferences.find(p=>p.path===path);return setting && setting[key]!==undefined ? setting[key] : options[key==='display' ? 'stackDisplay' : key==='view' ? 'stackView' : 'stackSort']}
 function setPreference(path,key,value){let prefs=options.stackPreferences.slice();let i=prefs.findIndex(p=>p.path===path);const entry=i>=0 ? Object.assign({},prefs[i]) : {path:path};entry[key]=value;if(i>=0)prefs[i]=entry;else prefs.push(entry);options.stackPreferences=prefs;refreshPreviews();if(stackOpen && !stackMenuOnly && path===folder)send({action:'list',folder:path,sort:preference(path,'sort')})}
 function openStack(path,title,point,dropMode){if(root.stackOpen && root.folder===path && !root.stackMenuOnly){stackRoot=path;if(!dropMode)root.stackDropMode=false;return;}stackDropMode=!!dropMode;stackMenuOnly=false;folder=stackRoot=path;stackTitle=title;stackPoint=point;frozenZoomIndex=hoveredIndex;stackPending=true;send({action:'list',folder:path,sort:preference(path,'sort')})}
 function dropFiles(urls,operation,destination){
  if(destination==='trash'){Quickshell.execDetached(['pw-play','--volume','0.55',Quickshell.env('HOME')+'/.local/share/quickintosh/sounds/move-to-trash.wav']);send({action:'trash',urls:urls})}
  else if(destination==='recent')send({action:'recentDrop',urls:urls})
  else QuickLookState.transfer(urls,destination,operation)
 }
 function operationFor(drop){const fmt='application/x-quickintosh-file-action';const value=drop.formats.indexOf(fmt)!==-1 ? drop.getDataAsString(fmt):'';return ['copy','move','link'].includes(value) ? value:drop.proposedAction===Qt.MoveAction ? 'move':drop.proposedAction===Qt.LinkAction ? 'link':'copy'}
 function fileAction(operation,entries,name,destination){
  const paths=entries.map(e=>e.trashUri || e.path)
  if(operation==='open'){QuickLookState.show(entries.map(e=>e.path),0,'stack')}
  else if(operation==='preview'){QuickLookState.show(entries.map(e=>e.path),0,'stack')}
  else if(operation==='chooseApp' && entries.length){QuickLookState.send({action:'chooseApp',path:entries[0].path});root.stackOpen=false}
  else if(operation==='reveal'){Quickshell.execDetached(['quickintosh-finder','--select'].concat(paths));root.stackOpen=false}
  else if(operation==='removeRecent'){send({action:'removeRecentFiles',paths:entries.map(e=>e.path)});stackRefresh.restart();previewsDelay.restart()}
  else QuickLookState.fileAction(operation,paths,name,destination)
 }
 function refreshPreviews(){if(!workerReady)return;const folders=['recent',DesktopFiles.downloads].concat(controller.pinnedFiles.filter(f=>f.isDir).map(f=>f.path));for(const path of folders)send({action:'previews',folders:[path],sort:preference(path,'sort')})}
 function updateThumbnail(path,url){const map=Object.assign({},thumbnails);map[path]=url;thumbnails=map}

 // Launchpad and Dock share the installed DesktopEntry, including Exec flags.
 // A pinned command is also an identity key; it is not necessarily an executable.
 function launchApplication(entry){
  const cmd=String(entry.cmd || '').trim()
  if(cmd==='__settings-app__'){SettingsLauncher.open('');return}
  const key=String(entry.key || '').toLowerCase()
  const tok=AppIdentity.commandName(cmd)
  // For an application that is not pinned, cmd is the window class: never a command line.
  if(cmd.indexOf('env ')===0 && cmd.toLowerCase()!==key){controller.launchDetached(cmd);return}
  if(key==='com.mitchellh.ghostty' || tok==='ghostty'){controller.launchDetached('env -u LD_LIBRARY_PATH -u LD_PRELOAD ghostty --gtk-single-instance=true');return}
  if(key==='org.gnome.nautilus' || cmd==='quickintosh-finder'){controller.launchDetached('quickintosh-finder');return}
  const app=DesktopEntries.heuristicLookup(entry.desktopId || entry.key || entry.cmd)
  if(app)app.execute();else launchFallback(cmd,entry.key,label(entry))
 }
 // No desktop entry: the remaining string may be a window class the client
 // picked itself, so only ever launch a single plain word (never arguments).
 function launchFallback(cmd,key,name){
  const c=String(cmd || '').trim(),k=key || c
  if(c && c.indexOf(' ')<0)startWord(c,k,name)
  else if(!c && /^[A-Za-z0-9._+-]+$/.test(String(key || '')))startWord(String(key),k,name)
  else{console.warn('Dock: no desktop entry for '+JSON.stringify(c || key)+'; not launching');notInstalled(k,name || c || key)}
 }
 // The icon of an application stays in the Dock when it is removed from the computer.
 property var pendingWords:[]
 function startWord(word,key,name){
  pendingWords=pendingWords.concat([{word:word,key:key || word,name:name || word}])
  runNextWord()
 }
 function runNextWord(){
  if(program.running || !pendingWords.length)return
  const next=pendingWords[0];pendingWords=pendingWords.slice(1)
  program.word=next.word;program.appKey=next.key;program.name=next.name
  program.command=['sh','-c','command -v -- "$1" >/dev/null','_',next.word]
  program.running=true
 }
 Process{id:program;property string word:'';property string appKey:'';property string name:''
  onExited:code=>{const w=word,k=appKey,n=name;if(code===0)root.controller.launchDetached(w);else root.notInstalled(k,n);root.runNextWord()}}
 function notInstalled(key,name){
  if(key && starting[key]!==undefined){const left=Object.assign({},starting);delete left[key];starting=left}
  const title=I18n.tr('“%1” can’t be opened').arg(name),body=I18n.tr('The application is no longer installed.')
  Quickshell.execDetached(['sh','-c','notify-send -a Dock -- "$1" "$2" 2>/dev/null || python3 -c "import sys; from gi.repository import Gio, GLib; Gio.bus_get_sync(Gio.BusType.SESSION).call_sync(\'org.freedesktop.Notifications\', \'/org/freedesktop/Notifications\', \'org.freedesktop.Notifications\', \'Notify\', GLib.Variant(\'(susssasa{sv}i)\', (\'Dock\', 0, \'\', sys.argv[1], sys.argv[2], [], {}, -1)), None, 0, 5000)" "$1" "$2"','_',title,body])
 }
 function launchNewWindow(cmd,key,name){
  const rawCmd=String(cmd || '').trim()
  const k=String(key || '').toLowerCase()
  const tok=AppIdentity.commandName(rawCmd) || AppIdentity.commandName(k)
  if(k==='org.gnome.nautilus' || rawCmd==='quickintosh-finder' || tok==='nautilus'){
   controller.launchDetached('quickintosh-finder');return
  }
  if(k==='com.mitchellh.ghostty' || tok==='ghostty'){
   controller.launchDetached('env -u LD_LIBRARY_PATH -u LD_PRELOAD ghostty --gtk-single-instance=true');return
  }
  if(rawCmd.indexOf('env ')===0 && rawCmd.toLowerCase()!==k){
   controller.launchDetached(rawCmd);return
  }
  const newWinApps=['antigravity','code','code-oss','cursor','codium','firefox','firefox-developer-edition','librewolf','zen','brave','brave-browser','chromium','google-chrome','google-chrome-stable','vivaldi','microsoft-edge','ardia']
  if(newWinApps.indexOf(tok)!==-1 || newWinApps.indexOf(k)!==-1){
   const bin=(rawCmd && rawCmd.indexOf(' ')<0 && rawCmd.indexOf('__')!==0) ? rawCmd : (newWinApps.indexOf(tok)!==-1 ? tok : k)
   controller.launchDetached(bin + ' --new-window')
   return
  }
  const app=DesktopEntries.heuristicLookup(key || rawCmd)
  if(app)app.execute();else launchFallback(rawCmd,key,name || '')
 }
 // A pin may store a command ("brave") whose desktop entry has another id ("brave-browser"): its theme icon then carries the id.
 // Looked up by identity: a minimized window's own tile is not marked as pinned.
 function desktopOf(entry){
  const pin=controller.pinnedApps.find(p=>controller.pinnedKey(p)===entry.key)
  for(const name of [entry.desktopId,entry.key,entry.cmd,pin?.icon]){
   const found=name ? DesktopEntries.heuristicLookup(name):null
   if(found)return found
  }
  return null
 }
 // When applications were started that have no window yet. Until then their icon bounces, and another click does not
 // start them a second time. Not for long: some only open in the menu bar, or under another name.
 property var starting:({})
 function noteStart(entry){
  starting=Object.assign({},starting,{[entry.key || entry.cmd]:Date.now()})
  expectWindow(entry)
 }
 // The person asked for a window of this application, and goes along to the Space it is assigned to.
 function expectWindow(entry){RunningApps.expect(desktopOf(entry)?.id || entry.key || entry.cmd)}
 function settleStarts(){
  const left={},now=Date.now()
  for(const key in starting)if(now-starting[key]<10000 && !entries.some(e=>(e.key || e.cmd)===key && e.instances?.length))left[key]=starting[key]
  if(Object.keys(left).length!==Object.keys(starting).length)starting=left
 }
 onEntriesChanged:settleStarts()
 Timer{interval:1000;repeat:true;running:Object.keys(root.starting).length>0;onTriggered:root.settleStarts()}
 function launchOnce(entry){
  if(starting[entry.key || entry.cmd])return
  noteStart(entry)
  launchApplication(entry)
 }
 function activate(entry,modifiers,tile){
  if(entry.kind==='pin'){options.hoverToReveal=!options.hoverToReveal;return}
  if(entry.kind==='trash'){const p=tile.mapToItem(dock.contentItem,tile.width/2,tile.height/2);openStack('trash',I18n.tr('Trash'),Qt.point(p.x+root.origin.x,p.y+root.origin.y));return}
  if(entry.kind==='stack'){const p=tile.mapToItem(dock.contentItem,tile.width/2,tile.height/2);openStack(entry.path,entry.name,Qt.point(p.x+root.origin.x,p.y+root.origin.y));return}
  if(entry.kind==='file'){send({action:'recent',path:entry.path});Quickshell.execDetached(['xdg-open',entry.path]);return}
  if((modifiers & Qt.ShiftModifier) && entry.cmd && !String(entry.cmd).startsWith('__')){newWindow(entry);return}
  if(entry.instances && entry.instances.length){
   const decision=Policy.choose(clickAction(entry),entry.instances,controller.focusedAddress,MenuModel.minimized)
   if(decision.op==='new' && entry.cmd && !String(entry.cmd).startsWith('__'))newWindow(entry)
   else if(decision.op==='minimize')WindowManager.request(decision.target.address,false)
   else if(decision.op==='window')focusWindow(decision.target.address)
   else bring(entry,true)
   return}
  if(entry.cmd==='__launchpad__'){LauncherState.openApplications();return}
  if(entry.cmd==='__settings-app__' || (!entry.cmd && entry.name==='Settings')){SettingsLauncher.open('');return}
  root.launchOnce(entry)
 }
 function newWindow(entry){expectWindow(entry);launchNewWindow(entry.cmd,entry.key,label(entry))}
 function clickAction(entry){return Policy.actionFor(options,entry.key,desktopOf(entry)?.id)}
 // The wheel turns many times in a row: it shows windows, and neither opens new ones nor minimizes any.
 function scroll(entry,tile){
  if(entry.kind!=='app' || clickAction(entry)==='cycle')activate(entry,0,tile)
  else if(entry.instances?.length)bring(entry)
 }
 // Its windows that are nearest, last used first: one on this Space comes before any on another.
 function nearest(entry,clicked){
  const spaces=Hyprland.monitors.values.map(m=>m.activeWorkspace?.id)
  return clicked ? Policy.onward(entry.instances,spaces,controller.focusedAddress):Policy.nearest(entry.instances,spaces)
 }
 // Its last used window to the front, from the Dock or another Space if need be.
 function bring(entry,clicked){
   const visible=nearest(entry,clicked && !WorkspaceOverviewState.opened)
   if(visible.length){focusWindow(visible[0].address,visible.filter(w=>w.ws>=0).map(w=>w.address));return}
   if(WorkspaceOverviewState.opened){WorkspaceOverviewState.leaveThen(()=>root.bring(entry));return}
   const hidden=entry.instances.filter(w=>!MenuModel.minimized(w))
   const appHidden=hidden.find(w=>!w.hidden && /^0x[0-9a-f]+$/i.test(w.address) && String(w.wsName).startsWith('special:hidden_') && !controller.hiddenDestinations[w.address])
   if(appHidden && WindowManager.macKeys){
    Quickshell.execDetached(['hyprctl','eval','local s=hl._quickintoshMacState;if s and s.unhide then s.unhide('+JSON.stringify(appHidden.address)+') end'])
    return
   }
   if(hidden.length){controller.cycleWindow(entry.key,hidden);return}
   const latest=entry.instances.slice().sort((a,b)=>(WindowManager.rank(b.wsName)-WindowManager.rank(a.wsName)) || (a.focusOrder-b.focusOrder))[0]
   if(!latest)return
   WindowManager.request(latest.address,true)
 }
 // For Spotlight (RunningApps.qml), with the application's desktop entry. False: it has to be started.
 function raiseRunning(desktop){
  const own=String(desktop.startupClass || '').toLowerCase()
  const known=root.entries.filter(e=>e.kind==='app' && (own!=='' && String(e.key || '').toLowerCase()===own || desktopOf(e)?.id===desktop.id))
  // The class of a window of Electron does not say which application it is.
  const whose=w=>own!=='' && String(w.cls).toLowerCase()===own ? desktop.id:/^(electron|org\.quickshell)/i.test(w.cls) ? '':DesktopEntries.heuristicLookup(w.cls || '')?.id || ''
  let entry=null
  for(const e of root.entries){
   const windows=e.kind==='app' && !entry ? Policy.belonging(e.instances || [],desktop.id,whose,known.includes(e)):[]
   if(windows.length)entry=Object.assign({},e,{instances:windows})
  }
  if(!entry){
   if(known.some(e=>starting[e.key || e.cmd]))return true
   if(known.length)noteStart(known[0])
   return false
  }
  raising.entry=entry
  if(raising.panels>0)raising.restart();else bringNow()
  return true
 }
 // Hyprland gives the keyboard to the window behind the panel when the panel goes, and says so ("closelayer") before
 // it does anything else: one request then comes after that, and before the window that is chosen next.
 function panelEvent(name,data){
  if(name==='activespecial')raising.special=!data.startsWith(',')
  if(data!=='quickshell:spotlight')return
  if(name==='openlayer')raising.panels++
  if(name==='closelayer' && raising.panels>0 && --raising.panels===0)bringNow()
 }
 function bringNow(){
  raising.stop()
  const entry=raising.entry
  raising.entry=null
  if(!entry)return
  // Here on the desktop: without the worker, which asks Hyprland three things first and can be a second late.
  const here=nearest(entry)[0]
  if(here && here.ws>0 && here.ws===Hyprland.focusedWorkspace?.id && !raising.special && !WorkspaceOverviewState.opened && /^0x[0-9a-f]+$/i.test(here.address)){
   Hyprland.dispatch(Hyprland.usingLua ? 'hl.dsp.focus({window="address:'+here.address+'"})':'focuswindow address:'+here.address)
   // The keyboard alone leaves it behind the windows that cover it.
   Hyprland.dispatch(Hyprland.usingLua ? 'hl.dsp.window.alter_zorder({mode="top",window="address:'+here.address+'"})':'alterzorder top,address:'+here.address)
  }else bring(entry)
 }
 Connections{target:Hyprland;function onRawEvent(event){root.panelEvent(event.name,event.data)}}
 // Should the panel never say that it is gone.
 Timer{id:raising;interval:3000;property var entry:null;property int panels:0;property bool special:false;onTriggered:{panels=0;root.bringNow()}}
 Component.onDestruction:if(RunningApps.dock===root)RunningApps.dock=null
 // Where the middle of an icon at rest meets the edge of the plate: magnification settles as the menu opens.
 function anchorOf(index){
  const cell=lensBase.cells[index],length=lensBase.length,span=vertical ? dock.height:dock.width
  const along=(span-length)/2+(cell ? cell.center:length/2),edge=options.position==='left' ? plate.x+plate.width:vertical ? plate.x:plate.y
  return Qt.point(origin.x+(vertical ? edge:along),origin.y+(vertical ? along:edge))
 }
 function menu(entry,index){
  if(!entry || entry.kind==='pin')return
  const anchor=anchorOf(index)
  hoverLabel=''
  if(entry.kind==='stack'){
   folder=stackRoot=entry.path;stackTitle=entry.name;stackPoint=anchor;frozenZoomIndex=hoveredIndex;stackMenuOnly=true;stackOpen=true
   return
  }
  controller.menuEntry=entry
  controller.openContextMenu(anchor.x,anchor.y,entry.name || 'Dock',entry.key || entry.path || '',entry.instances || [],entry.icon || '')
 }
 readonly property var entries:{
  let list=[];const groups=controller.groupedClients.filter(group=>!hiddenApp(group.key) && !hiddenApp(group.displayName))
  for(let i=0;i<controller.pinnedApps.length;i++){
   const a=controller.pinnedApps[i];if(hiddenApp(a.cmd) || hiddenApp(a.name))continue;const instances=controller.pinnedGroupInstances(a)
   list.push({kind:'app',name:a.name,cmd:a.cmd,key:controller.pinnedKey(a),icon:controller.pinnedIconFor(a),pinned:true,index:i,running:instances.length>0,instances:instances})
  }
  for(const g of groups){if(controller.pinnedApps.some(a=>controller.pinnedMatchesAppId(a,g.key)))continue;list.push({kind:'app',name:g.displayName,key:g.key,cmd:g.key,icon:g.iconPath,running:true,instances:g.instances})}
  for(const app of list)app.dockApp=true
  if(appOrder.length){
   const byKey=new Map(list.map(app=>[app.key,app]))
   const ordered=[]
   for(const key of appOrder){
    if(byKey.has(key)){ordered.push(byKey.get(key));byKey.delete(key)}
   }
   list=ordered.concat(Array.from(byKey.values()))
  }
  const recent=options.showRecentApps ? recentApps.filter(a=>!hiddenApp(a.key) && !hiddenApp(a.name) && !blocked(a.key) && !controller.pinnedApps.some(p=>controller.pinnedMatchesAppId(p,a.key)) && !groups.some(g=>same(g.key,a.key))).slice(0,options.recentAppCount) : []
  if(recent.length){list.push({kind:'separator'});for(const a of recent)list.push({kind:'app',name:a.name,key:a.key,cmd:a.key,icon:appIcon(a.key) || a.icon,running:false,instances:[],recent:true})}
  const minimized=ungroupedMinimized(list)
  if(!options.minimizeToAppIcon){
   for(const g of groups)for(const c of g.instances)if(MenuModel.minimized(c))minimized.push({kind:'app',window:true,name:c.title || g.displayName,key:g.key,icon:g.iconPath,running:false,instances:[c]})
  }
  if(minimized.length){list.push({kind:'separator'});list=list.concat(minimized)}
  if(controller.pinnedFiles.length || options.showDownloads || options.showRecentFiles || options.showTrash)list.push({kind:'separator'})
  for(const f of controller.pinnedFiles)list.push({kind:f.isDir ? 'stack':'file',name:f.path.split('/').pop(),path:f.path,icon:controller.fileIconPath(f),stack:!!f.isDir})
  if(options.showRecentFiles)list.push({kind:'stack',name:I18n.tr('Recent Files'),path:'recent',stack:true,icon:themeIcon('folder')})
  if(options.showDownloads)list.push({kind:'stack',name:I18n.tr('Downloads'),path:DesktopFiles.downloads,stack:true,icon:themeIcon('folder-download')})
  if(options.showTrash)list.push({kind:'trash',name:trashCount ? I18n.tr('Trash')+' · '+I18n.plural('%1 item','%1 items',trashCount).arg(trashCount) : I18n.tr('Trash'),icon:themeIcon(trashCount ? 'user-trash-full':'user-trash')})
  if(options.showPinButton)list.push({kind:'pin',name:options.hoverToReveal ? I18n.tr('Keep Dock visible'):I18n.tr('Hide Dock automatically'),icon:Qt.resolvedUrl('../layered-icons/native/'+(Theme.isLight?'light':'dark')+'/pinapp.png').toString()})
  for(const entry of list)if(entry.kind==='stack'){entry.previews=folderPreviews[entry.path] || [];entry.display=preference(entry.path,'display')}
  return list
 }
 readonly property real available:vertical ? dock.screen.height-100 : dock.screen.width-24
 readonly property var metrics:Policy.metrics(options,size,available,entries.length,entries.filter(e=>e.kind==='separator').length)
 readonly property real actualSize:metrics.size
 readonly property real thickness:metrics.thickness
 readonly property point origin:Qt.point(options.position==='right' ? dock.screen.width-dock.width : 0,vertical ? 0 : dock.screen.height-dock.height)
 Process {
  id:worker;running:true;stdinEnabled:true
  command:['/nix/store/vq4nai7cxppipd3qgirdnma27hxm0m8y-python3-3.14.7-env/bin/python3',Quickshell.shellDir+'/tahoedock/backend.py']
  stdout:SplitParser {onRead:line=>{
   try{
    const e=JSON.parse(line)
    if(e.type==='ready'){root.workerReady=true;root.send({action:'identities',clients:root.identityClients});root.recentApps=e.apps;root.trashCount=e.trash;root.sendWaiting();root.requestWindows(true);root.remember();root.refreshPreviews()
     // A stack clicked while the worker was starting was never asked for: ask now, or the Dock waits for it for good.
     if(root.stackPending)root.send({action:'list',folder:root.folder,sort:root.preference(root.folder,'sort')})}
    else if(e.type==='identities'){if(JSON.stringify(e.clients)!==JSON.stringify(root.processIdentities))root.processIdentities=e.clients}
    else if(e.type==='windows'){if(e.failed)controller.queryWindows();else controller.applyWindows(e.clients,e.active)}
    else if(e.type==='emptied')root.emptyAsked=0
    else if(e.type==='apps')root.recentApps=e.apps
    else if(e.type==='files' && e.folder===root.folder && (root.stackPending || root.stackOpen)){root.files=e.items;root.stackTotal=e.total;root.stackOpen=true;root.stackPending=false}
    else if(e.type==='preview'){if(JSON.stringify(root.folderPreviews[e.folder] || [])!==JSON.stringify(e.items)){const next=Object.assign({},root.folderPreviews);next[e.folder]=e.items;root.folderPreviews=next}}
    else if(e.type==='thumbnail')root.updateThumbnail(e.path,e.thumbnail)
    else if(e.type==='changed'){previewsDelay.restart();if(root.stackOpen && !root.stackMenuOnly && (e.folder===root.folder || root.folder==='recent' || root.folder==='trash'))stackRefresh.restart()}
    else if(e.type==='trash'){if(root.trashCount!==e.count){root.trashCount=e.count;previewsDelay.restart();if(root.stackOpen && root.folder==='trash')stackRefresh.restart()}}
    else if(e.type==='thumbnailRetry'){previewsDelay.restart();if(root.stackOpen)stackRefresh.restart()}
    else if(e.type==='error'){root.stackPending=false;console.warn('Dock:',e.message);Quickshell.execDetached(['notify-send','-a','Dock','--',I18n.tr('Operation failed'),I18n.problem(e.message)])}
   }catch(err){console.warn(err)}
  }}
  // Not onExited: a program that could not be started at all does not report an exit.
  onRunningChanged:{
   if(running){root.workerStarted=Date.now();return}
   root.workerReady=false;root.stackPending=false
   if(Date.now()-root.workerStarted>60000)root.workerFailures=0
   workerRestart.interval=1000*Math.pow(2,Math.min(6,root.workerFailures++))
   workerRestart.restart();controller.refreshWindows()
  }
 }
 property double workerStarted:0
 property int workerFailures:0
 // One second after the first failure, a minute when it keeps failing.
 Timer{id:workerRestart;interval:1000;onTriggered:if(!worker.running){root.workerStarted=Date.now();worker.running=true}}
 property string recentSignature:''
 function remember(){const apps=controller.groupedClients.filter(g=>!root.blocked(g.key)).map(g=>({key:g.key,name:g.displayName,icon:g.iconPath}));const signature=JSON.stringify(apps);if(signature===root.recentSignature)return;root.recentSignature=signature;send({action:'remember',apps:apps})}
 Connections {target:controller;function onGroupedClientsChanged(){root.remember()}function onPinnedFilesChanged(){root.refreshPreviews()}function onActiveAppIdChanged(){if(!root.blocked(root.controller.activeAppId))root.send({action:'focus',key:root.controller.activeAppId})}function onMenuVisibleChanged(){if(!root.controller.menuVisible && root.options.hoverToReveal)hideDelay.restart()}function onFullscreenActiveChanged(){if(root.controller.fullscreenActive)root.revealed=false}}
 Connections{target:QuickLookState;function onFilesChanged(paths,changes,operation){
  if(changes.length)root.send({action:'renameRecentFiles',changes:changes})
  if(['duplicate','paste'].includes(operation))for(const path of paths)root.send({action:'recent',path:path})
  if(operation==='rename' && root.stackOpen)sourceStack.selection=paths.slice()
  stackRefresh.restart();previewsDelay.restart();root.send({action:'refresh'})
 }}
 Connections{target:CaptureState;function onScreenshotSaved(path){root.send({action:'recent',path:path});previewsDelay.restart()}}
 Connections{target:DesktopFiles;function onDownloadsChanged(){root.refreshPreviews()}}
 Timer{id:previewsDelay;interval:120;onTriggered:root.refreshPreviews()}
 Timer{id:springDismiss;interval:1000;running:root.stackOpen && root.stackDropMode && root.dragHoveredPath==='' && !sourceStack.dropInside;onTriggered:{root.stackOpen=false;root.stackPending=false;root.stackDropMode=false}}
 Timer{id:stackRefresh;interval:120;onTriggered:root.send({action:'list',folder:root.folder,sort:root.preference(root.folder,'sort')})}
 // The worker watches the Trash; this finds what it cannot watch, such as a drive that came back.
 Timer {interval:120000;running:root.options.showTrash;repeat:true;onTriggered:root.send({action:'refresh'})}
 Timer {id:hideDelay;interval:Math.max(380,root.options.hideDelay);onTriggered:{if(dockSlideX.running || dockSlideY.running){hideDelay.restart();return}if(!root.lensHovered && !edgeHover.hovered && root.hoveredIndex<0 && !root.stackOpen && !root.stackPending && !root.controller.menuVisible)root.revealed=false;else if(root.options.hoverToReveal)hideDelay.restart()}}
 // Where the keyboard is, or after a click on the Dock while it has the keyboard.
 function openAt(index,modifiers){keyPress.entry=entries[index];keyPress.index=index;keyPress.modifiers=modifiers;leaveKeys();keyPress.restart()}
 // After the drag: Hyprland lets go of the button when the Dock gives the keyboard back, which dropped it at once.
 onDockDraggingChanged:if(!dockDragging)leaveKeys()
 Connections{target:root.controller;function onMenuVisibleChanged(){if(root.controller.menuVisible)root.leaveKeys()}}
 // Hyprland ends every grab when it gives a panel the keyboard: take ours after that, or it would end our keys.
 readonly property bool keysHere:keyIndex>=0 && keyArea.keyed
 property bool keysGrabbed:false
 onKeysHereChanged:keysGrabbed=keysHere
 onStackOpenChanged:if(stackOpen){leaveKeys();hideDelay.stop();revealed=true}else{root.hoveredIndex=-1;root.frozenZoomIndex=-1;if(options.hoverToReveal || controller.fullscreenActive)hideDelay.restart()}
 Connections {target:root.options;function onHoverToRevealChanged(){root.revealed=!root.options.hoverToReveal}function onPositionChanged(){root.controller.closeContextMenu();root.stackOpen=false;root.stackPending=false}function onStackSortChanged(){root.refreshPreviews()}function onStackDisplayChanged(){root.refreshPreviews()}}
 // The Dock stays on one display, as on macOS, and moves when the pointer rests at the Dock's edge
 // of another one. Following the focus made every tiled window on both displays resize each time.
 property string dockMonitor:''
 property string spareMonitor:'' // where it is while its own display is unplugged
 readonly property var dockScreen:Quickshell.screens.find(s=>s.name===dockMonitor) || Quickshell.screens.find(s=>s.name===spareMonitor) || Quickshell.screens[0] || null
 function settleMonitor(){
  const names=Quickshell.screens.map(s=>s.name),focused=Hyprland.focusedMonitor?.name || ''
  if(!names.includes(focused))return
  if(dockMonitor==='')dockMonitor=focused
  else if(!names.includes(dockMonitor) && !names.includes(spareMonitor))spareMonitor=focused
 }
 function moveDock(name){
  if(dockDragging || stackOpen || stackPending || controller.menuVisible)return
  dockMonitor=name;spareMonitor='';revealed=true;if(options.hoverToReveal)hideDelay.restart()
 }
 Component.onCompleted:{settleMonitor();RunningApps.dock=root}
 onDockScreenChanged:controller.refreshWindows()
 Connections{target:Quickshell;function onScreensChanged(){root.settleMonitor()}}
 Connections{target:Hyprland;function onFocusedMonitorChanged(){root.settleMonitor()}}
 Variants{
  model:Quickshell.screens.filter(s=>root.dockScreen && s.name!==root.dockScreen.name)
  PanelWindow{
   Binding on visible { when: Startup.Gate.pending; value: false }
   id:otherEdge
   required property var modelData
   screen:modelData
   // At the side it takes the whole edge: in a corner it would be one pixel.
   anchors{bottom:true;top:root.vertical;left:root.options.position!=='right';right:root.options.position!=='left'}
   implicitHeight:1;implicitWidth:1
   exclusionMode:ExclusionMode.Ignore
   color:'transparent'
   WlrLayershell.namespace:'quickintosh-dock-edge'
   WlrLayershell.layer:WlrLayer.Top
   WlrLayershell.keyboardFocus:WlrKeyboardFocus.None
   Item{anchors.fill:parent
    HoverHandler{onHoveredChanged:if(hovered)otherEdgeDelay.restart();else otherEdgeDelay.stop()}
    Timer{id:otherEdgeDelay;interval:400;onTriggered:root.moveDock(otherEdge.modelData.name)}
   }
  }
 }
 PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

  screen:dock.screen
  // Hyprland keeps no room free for what hangs in a corner.
  anchors{bottom:true;top:root.vertical;left:options.position!=='right';right:options.position!=='left'}
  implicitWidth:1;implicitHeight:1
  color:"transparent"
  mask:Region{}
  WlrLayershell.namespace:"quickintosh:dock-inset"
  exclusiveZone:options.hoverToReveal || controller.fullscreenActive ? 0 : root.thickness+root.metrics.edge
 }
 PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

  id:dock

PadUI.ControllerScope {
        area: "dock"
        scope: tiles
        priority: 10
        active: dock.visible && PadServices.Controllers.desktopArea==="dock"
        onDismissed: { PadServices.Controllers.desktopArea="" }
        wrap:true
    }
  readonly property bool inOverview:WorkspaceOverviewState.opened && screen?.name === WorkspaceOverviewState.output
  visible:!inOverview || WorkspaceOverviewState.raiseDock
  screen:root.dockScreen
  anchors{bottom:!root.vertical;top:root.vertical;left:options.position==='left' || !root.vertical;right:options.position==='right' || !root.vertical}
  implicitHeight:root.vertical ? screen.height : root.thickness+root.metrics.edge+Math.max(72,root.actualSize*options.magnification)+(root.activeCall ? 64:0)
  // Beside the plate there is room for the widest label (280) and the call pill.
  implicitWidth:root.vertical ? root.thickness+root.metrics.edge+Math.max(72,root.actualSize*options.magnification)+300 : screen.width
  exclusionMode:ExclusionMode.Ignore
  color:'transparent'
  // Only the plate is glass. Icons and labels retain their original alpha.
  BackgroundEffect.blurRegion:dockBlurRegion
  Region{
   id:dockBlurRegion
   x:Math.round(plate.x+dockSlide.x)
   y:Math.round(plate.y+dockSlide.y)
   width:plate.visible && root.requestDockGlass ? Math.ceil(plate.width):0
   height:plate.visible && root.requestDockGlass ? Math.ceil(plate.height):0
  }
  function republishGlassRegion(){dock.BackgroundEffect.blurRegion=null;Qt.callLater(()=>{dock.BackgroundEffect.blurRegion=dockBlurRegion})}
  onVisibleChanged:if(visible){republishGlassRegion();root.nativeProbeAttempts=0;dockNativeRetry.restart()}
  onScreenChanged:{republishGlassRegion();root.nativeProbeAttempts=0;dockNativeRetry.restart()}
  Connections{target:dockGlassPresence;function onPresentChanged(){if(dockGlassPresence.present){dock.republishGlassRegion();root.retryDockGlass()}}}
  Connections{target:Hyprland;function onRawEvent(event){if(event.name==='configreloaded')dock.republishGlassRegion()}}

  WlrLayershell.namespace:'quickshell:dock';WlrLayershell.layer:dock.inOverview || root.keyIndex>=0 ? WlrLayer.Overlay : WlrLayer.Top;WlrLayershell.keyboardFocus:root.keyIndex>=0 ? WlrKeyboardFocus.Exclusive:WlrKeyboardFocus.None
  HyprlandFocusGrab{active:root.keysGrabbed;windows:[dock];onCleared:root.leaveKeys()} // a click anywhere else
  Item{id:keyArea;readonly property bool keyed:Window.active;focus:true;Keys.onPressed:event=>{if(root.keyIndex>=0)event.accepted=root.pressed(event.key,event.modifiers,event.text,event.isAutoRepeat)}}
  readonly property bool shown:root.keyIndex>=0 || PadServices.Controllers.desktopArea==="dock" || (WindowManager.current && (WindowManager.targets[WindowManager.current.address]?.monitor===dock.screen?.name)) || dock.inOverview || resizeArea.resizing || root.dockDragging || root.activeCall || DockDrag.desktopDragging || DockDrag.stackDragging || root.stackOpen || root.stackPending || controller.menuVisible || root.revealed || (!options.hoverToReveal && !controller.fullscreenActive) || (options.hoverToReveal && !windowWatcher.item?.settledBlocked)
  mask:Region{Region{item:dock.shown ? inputRegion:edge;radius:dock.shown ? 24:0}Region{item:edge}Region{item:dock.shown && root.lensOverflow>0 ? overflowRegion:null}}
  Item{id:overflowRegion
   x:plate.x+(root.vertical ? (options.position==='right' ? -root.lensOverflow:plate.width/2):0);y:plate.y-(root.vertical ? 0:root.lensOverflow)
   width:root.vertical ? plate.width/2+root.lensOverflow:plate.width;height:root.vertical ? plate.height:plate.height/2+root.lensOverflow
  }
  // Down to the screen edge, so that a click there still reaches the icon.
  Item{id:inputRegion
   x:root.vertical && options.position!=='right' ? 0:plate.x;y:plate.y
   width:!root.vertical ? plate.width:options.position==='right' ? dock.width-plate.x:plate.x+plate.width
   height:root.vertical ? plate.height:dock.height-plate.y
   HoverHandler{id:lensHover;parent:plate;margin:root.lensOverflow
    onHoveredChanged:{root.lensHovered=hovered;if(hovered){root.revealed=true;hideDelay.stop()}else{if(!root.stackOpen && !root.stackPending)root.hoveredIndex=-1;root.hoverLabel='';if(options.hoverToReveal || controller.fullscreenActive)hideDelay.restart()}}
    onPointChanged:{if(root.stackPending || root.stackOpen || root.controller.menuVisible)return;const p=plate.mapToItem(dock.contentItem,point.position.x,point.position.y);root.lensPointer=root.vertical ? p.y:p.x}
   }
  }
  Item {
   id:edge
   readonly property real edgePad: Math.max(110, Math.round((root.vertical ? plate.height : plate.width) * 0.22))
   width: root.vertical ? 10 : Math.min(dock.width - 16, plate.width + edgePad * 2)
   height: root.vertical ? Math.min(dock.height - 16, plate.height + edgePad * 2) : 10
   x: root.vertical ? (options.position==='right' ? dock.width - 10 : 0) : Math.max(8, Math.min(dock.width - width - 8, (dock.width - width) / 2))
   y: root.vertical ? Math.max(8, Math.min(dock.height - height - 8, (dock.height - height) / 2)) : dock.height - 10
   HoverHandler{id:edgeHover;onHoveredChanged:{if(hovered){root.revealed=true;hideDelay.stop()}else if(!root.lensHovered && root.hoveredIndex<0 && (options.hoverToReveal || controller.fullscreenActive))hideDelay.restart()}}
   DropArea{anchors.fill:parent;onEntered:drag=>{if(drag.hasUrls){root.revealed=true;hideDelay.stop()}}onExited:hideDelay.restart();onDropped:hideDelay.restart()}
  }
  LiquidGlassBackdrop {
   id:dockGlass;wallpaperPath:GlassWallpaper.path;screenSize:Qt.size(dock.screen.width,dock.screen.height);windowPosition:root.origin
   captureRegion:Qt.rect(root.origin.x+plate.x+dockSlide.x,root.origin.y+plate.y+dockSlide.y,plate.width,plate.height)
   monitorName:dock.screen.name;element:'dock';captureWindows:ShellConfig.options.glass.captureWindows
   instantReveal:true;ready:!root.nativeDockGlass && !Theme.plainSurfaces && dockGlassPresence.present;windowOpacity:ShellConfig.options.glass.windowOpacity;windowOpacityByClass:ShellConfig.options.glass.windowOpacityByClass
  }
  Item {
   id:plate
   visible:dockGlassPresence.present
   DockResizeArea {
    id:resizeArea
    iconSize:root.options.iconSize
    windowTop:root.origin.y
    enabled:dock.shown && !root.dockDragging && !root.stackOpen && !root.stackPending && !controller.menuVisible
    onCommitted:newSize=>root.options.iconSize=newSize
   }
   width:root.vertical ? root.thickness : tiles.implicitWidth+2*root.metrics.padding+root.lensLayout.extra
   height:root.vertical ? tiles.implicitHeight+2*root.metrics.padding+root.lensLayout.extra : root.thickness
   x:root.vertical ? (options.position==='right' ? dock.width-width-root.metrics.edge : root.metrics.edge) : (dock.width-width)/2
   y:root.vertical ? (dock.height-height)/2 : dock.height-height-root.metrics.edge
   transform:Translate{id:dockSlide;x:!root.displayShown && root.vertical ? (options.position==='right' ? plate.width+root.metrics.edge+4 : -plate.width-root.metrics.edge-4) : 0;y:!root.displayShown && !root.vertical ? plate.height+root.metrics.edge+4 : 0;Behavior on x{NumberAnimation{id:dockSlideX;duration:RenderPolicy.ShellMotion.duration(150);easing.type:Easing.OutCubic}}Behavior on y{NumberAnimation{id:dockSlideY;duration:RenderPolicy.ShellMotion.duration(150);easing.type:Easing.OutCubic}}}
   PrismSurface{anchors.fill:parent;visible:!root.nativeDockGlass;backdrop:Theme.plainSurfaces || root.nativeDockGlass ? null : dockGlass;cornerRadius:24}
   Rectangle{anchors.fill:parent;radius:24;color:Theme.plainSurfaces ? Theme.surfaceFor('dock') : root.nativeDockGlass ? '#08000000':'transparent';border.width:Theme.plainSurfaces ? 1 : 0;border.color:'#38ffffff'}

   DropArea{id:lensDrop;anchors.fill:parent;onEntered:drag=>root.trackDrag(lensDrop,drag);onPositionChanged:drag=>root.trackDrag(lensDrop,drag);onExited:root.finishDragLens();onDropped:drop=>{root.finishDragLens();const files=drop.urls.map(String).filter(url=>url.startsWith('file:///'));if(files.length){for(const url of files)controller.pinDroppedPath(decodeURIComponent(url.slice(7)));drop.acceptProposedAction()}}}
   ListModel{id:entryModel;dynamicRoles:true}
   Connections{target:root;function onEntriesChanged(){plate.syncEntries();root.keepKeys()}}
   Component.onCompleted:syncEntries()
   function syncEntries(){
    const values=root.entries
    for(let i=0;i<values.length;i++){const e=values[i];const id=e.kind+':'+(e.key || e.path || '')+':'+(e.kind==='separator' ? String(i) : e.instances && e.instances.length && !e.running ? e.instances[0].address : '')
     let found=-1;for(let j=i;j<entryModel.count;j++)if(entryModel.get(j).identity===id){found=j;break}
     if(found<0)entryModel.insert(i,{identity:id,payload:e});else{if(found!==i)entryModel.move(found,i,1);entryModel.setProperty(i,'payload',e)}
    }
    while(entryModel.count>values.length)entryModel.remove(entryModel.count-1)
   }
   Grid {
    id:tiles;anchors.centerIn:parent;move:Transition{enabled:dock.shown && !dockSlideX.running && !dockSlideY.running && !resizeArea.resizing;NumberAnimation{properties:'x,y';duration:RenderPolicy.ShellMotion.duration(130);easing.type:Easing.OutCubic}}
    columns:root.vertical ? 1 : root.entries.length;spacing:root.metrics.gap
    Repeater {id:slots;model:entryModel
     Item {
      id:slot;readonly property DockTile dockTile:tile;readonly property bool keyed:root.keyIndex===slot.index;z:tile.dragging ? 100:keyed || root.hoveredIndex===slot.index ? 50:0;required property var payload;required property int index;property var modelData:payload
      // Effective visibility follows the plate. Hidden icons still occupy their full slots.
      readonly property bool separator:modelData.kind==='separator'
      width:!separator ? tile.width : root.vertical ? root.actualSize+16 : 12
      height:!separator ? tile.height : root.vertical ? 12 : root.actualSize+16
      transform:Translate{x:root.vertical ? 0:root.lensLayout.offsets[slot.index] || 0;y:root.vertical ? root.lensLayout.offsets[slot.index] || 0:0}
      Rectangle{visible:slot.separator;anchors.centerIn:parent;width:root.vertical ? root.actualSize*.7 : 1;height:root.vertical ? 1 : root.actualSize*.7;color:Theme.isLight ? Qt.rgba(0,0,0,0.22):'#50ffffff';radius:1
       Rectangle{visible:Theme.isLight && !Theme.plainSurfaces;x:root.vertical ? 0:1;y:root.vertical ? 1:0;width:parent.width;height:parent.height;radius:1;color:'#59ffffff'}
      }
      MouseArea{
       objectName:'dock-separator-target'
       anchors.fill:parent
       visible:slot.separator;enabled:slot.separator && !root.dockDragging && !resizeArea.resizing
       acceptedButtons:Qt.RightButton
       onClicked:root.menu(slot.modelData,slot.index)
      }
      DockTile {
       Component.onCompleted:targetDelay.restart()
       onWidthChanged:targetDelay.restart()
       onHeightChanged:targetDelay.restart()
       Timer{id:targetDelay;interval:90;onTriggered:{
        const p=tile.mapToItem(dock.contentItem,tile.width/2,tile.height/2)
        const rect={x:root.origin.x+p.x-root.actualSize/2,y:root.origin.y+p.y-root.actualSize/2,width:root.actualSize,height:root.actualSize}
        if(root.options.position==='bottom')rect.y=Math.min(rect.y,root.origin.y+dock.height-root.actualSize-root.metrics.edge)
        if(root.options.position==='left')rect.x=Math.max(rect.x,root.origin.x+root.metrics.edge)
        if(root.options.position==='right')rect.x=Math.min(rect.x,root.origin.x+dock.width-root.actualSize-root.metrics.edge)
        for(const w of slot.modelData.instances || [])WindowManager.registerTarget(w.address,rect,dock.screen?.name,root.options.position)
       }}
       Connections{target:root;function onEntriesChanged(){targetDelay.restart()}function onMetricsChanged(){targetDelay.restart()}}
       Connections{target:dock;function onShownChanged(){targetDelay.restart()}}
       id:tile;entry:slot.modelData;label:root.label(slot.modelData);keyed:slot.keyed
function padActivate() { activated(0) }
       function padContext() { contextRequested() }
gap:tiles.spacing/2;visible:!slot.separator;iconSize:root.actualSize;vertical:root.vertical;indicators:options.showIndicators;animateLaunch:options.animateOpening
       thumbnailMap:root.thumbnails;dropTarget:stackDrop.containsDrag || trashDrop.containsDrag
       zoom:root.lensLayout.zooms[slot.index] || 1
       onHovered:on=>{if(on){root.revealed=true;hideDelay.stop()}if(root.dockDragging || root.stackOpen || root.stackPending)return;if(on){root.hoveredIndex=slot.index;root.hoverLabel=entry.name}else{if(root.hoveredIndex===slot.index){root.hoveredIndex=-1;root.hoverLabel=''}if(!root.lensHovered && !edgeHover.hovered && (options.hoverToReveal || controller.fullscreenActive))hideDelay.restart()}}
       starting:!!root.starting[entry.key || entry.cmd]
       onActivated:modifiers=>{if(root.keyIndex>=0)root.openAt(slot.index,modifiers);else root.activate(entry,modifiers,tile)}
       onScrolled:root.scroll(entry,tile)
       onContextRequested:{root.leaveKeys();root.menu(entry,slot.index)}
       onDragMoved:(delta,outside)=>root.dragItem(entry,tile,delta,outside)
       onDragFinished:(delta,outside)=>root.finishDrag(tile,outside)
      }
DropArea{id:appDrop;anchors.fill:parent;enabled:slot.modelData.kind==='app'
       onEntered:drag=>{root.trackDrag(appDrop,drag);drag.accepted=drag.hasUrls;if(drag.accepted){root.revealed=true;hideDelay.stop();appSpring.restart()}}
       onPositionChanged:drag=>root.trackDrag(appDrop,drag)
       onExited:{appSpring.stop();root.finishDragLens()}
       // Hover only: never consume or launch a file on an application tile.
       onDropped:drop=>{appSpring.stop();root.finishDragLens();drop.accepted=false}
       Timer{id:appSpring;interval:900;onTriggered:if(appDrop.containsDrag && slot.modelData.instances?.length)root.bring(slot.modelData)}
      }
DropArea{id:stackDrop;anchors.fill:parent;enabled:slot.modelData.kind==='stack'
       onPositionChanged:drag=>root.trackDrag(stackDrop,drag)
       onEntered:drag=>{root.trackDrag(stackDrop,drag);drag.accepted=drag.hasUrls;if(drag.accepted){root.dragHoveredPath=slot.modelData.path;springOpen.restart();root.revealed=true;hideDelay.stop()}}
       onExited:{root.finishDragLens();if(root.dragHoveredPath===slot.modelData.path){root.dragHoveredPath='';springOpen.stop()}}
       onDropped:drop=>{root.finishDragLens();springOpen.stop();const operation=slot.modelData.path==='recent' ? 'copy':root.operationFor(drop);if(operation==='copy' && !(drop.supportedActions & Qt.CopyAction)){drop.accepted=false;return}root.dropFiles(drop.urls.map(String),operation,slot.modelData.path);drop.accept(operation==='copy' ? Qt.CopyAction:operation==='link' ? Qt.LinkAction:Qt.MoveAction);root.stackPending=false;root.stackOpen=false;root.stackDropMode=false}
       Timer{id:springOpen;interval:500;onTriggered:if(root.dragHoveredPath===slot.modelData.path){const p=tile.mapToItem(dock.contentItem,tile.width/2,tile.height/2);root.openStack(slot.modelData.path,slot.modelData.name,Qt.point(p.x+root.origin.x,p.y+root.origin.y),true)}}
      }
      Rectangle{anchors.centerIn:tile;width:root.actualSize+10;height:width;radius:12;color:'#26ffffff';border.color:'#28ffffff';border.width:1;visible:false}
      DropArea{id:trashDrop;anchors.fill:parent;enabled:slot.modelData.kind==='trash'
       onPositionChanged:drag=>root.trackDrag(trashDrop,drag)
       onExited:root.finishDragLens()
       onEntered:drag=>{root.trackDrag(trashDrop,drag);drag.accepted=drag.hasUrls && drag.urls.every(u=>String(u).startsWith('file://')) && (drag.supportedActions & Qt.MoveAction)!==0;if(drag.accepted){root.revealed=true;hideDelay.stop()}}
       onDropped:drop=>{root.finishDragLens();if(drop.hasUrls && drop.urls.every(u=>String(u).startsWith('file://')) && (drop.supportedActions & Qt.MoveAction)!==0){Quickshell.execDetached(['pw-play','--volume','0.55',Quickshell.env('HOME')+'/.local/share/quickintosh/sounds/move-to-trash.wav']);if(drop.formats.indexOf('application/x-quickintosh-desktop')!==-1)DesktopFiles.trashMany(drop.urls.map(String));else root.send({action:'trash',urls:drop.urls.map(u=>u.toString())});drop.accept(Qt.MoveAction)}else drop.accepted=false}
      }
      Rectangle{anchors.centerIn:tile;width:root.actualSize+10;height:width;radius:12;color:'#26ffffff';border.color:'#28ffffff';border.width:1;visible:false}
      DockTooltip{visible:!resizeArea.resizing && (root.keyIndex>=0 ? slot.keyed:root.hoverLabel!=='' && root.hoveredIndex===slot.index) && !root.dockDragging && !trashDrop.containsDrag && !tile.bouncing && tile.bounce<=0.5;text:root.label(slot.modelData);position:root.options.position;pointerX:width/2-shift
       // Keep long names on the screen; the pointer stays over the icon.
       readonly property real center:(dock.width-root.lensBase.length)/2+(root.lensBase.cells[slot.index]?.center || 0)+(root.lensLayout.offsets[slot.index] || 0)
       readonly property real shift:root.vertical ? 0:Math.max(8-(center-width/2),Math.min(0,dock.width-8-center-width/2))
       x:root.vertical ? (root.options.position==='right' ? Math.min(0,tile.width-8-root.actualSize*tile.zoom)-width-10:Math.max(tile.width,8+root.actualSize*tile.zoom)+10):(tile.width-width)/2+shift
       // Above the icon, and clear of the plate when the icon is not magnified.
       y:root.vertical ? (tile.height-height)/2:Math.min(tile.height-8-root.actualSize*tile.zoom,(tile.height-root.thickness)/2)-height-12
      }
     }
    }
   }

  }
  Item {
   id:callPill
   z:900
   width:236;height:50
   x:root.vertical ? (options.position==='right' ? plate.x-width-12:plate.x+plate.width+root.metrics.edge+4):(plate.x+(plate.width-width)/2)
   y:root.vertical ? plate.y+(plate.height-height)/2:plate.y-height-10
   opacity:root.activeCall ? 1:0
   visible:opacity>0.001
   scale:root.activeCall ? 1:0.96
   Behavior on opacity{NumberAnimation{duration:ShellMotion.fade();easing.type:Easing.OutCubic}}
   Behavior on scale{NumberAnimation{duration:ShellMotion.spatial();easing.type:Easing.OutCubic}}
   PrismSurface{anchors.fill:parent;visible:!root.nativeDockGlass;backdrop:Theme.plainSurfaces || root.nativeDockGlass ? null:dockGlass;cornerRadius:height/2}
   Rectangle{anchors.fill:parent;radius:height/2;color:Theme.isLight ? Qt.rgba(0.96, 0.96, 0.98, 0.86) : Qt.rgba(0.09, 0.10, 0.12, 0.72);border.width:1;border.color:Theme.isLight ? Qt.rgba(0, 0, 0, 0.12) : Qt.rgba(1, 1, 1, 0.24)}
   Row{
    anchors.fill:parent;anchors.leftMargin:10;anchors.rightMargin:12;spacing:10
    Rectangle{
     anchors.verticalCenter:parent.verticalCenter;width:30;height:30;radius:15;color:'#5e75f7'
     Text{anchors.centerIn:parent;text:([...MediaCaptureState.activeCallApp][0] || '').toUpperCase();color:'white';font.family:'SF Pro Display';font.pixelSize:14;font.weight:Font.DemiBold;renderType:Text.NativeRendering}
    }
    Column{
     anchors.verticalCenter:parent.verticalCenter;width:parent.width-64;spacing:2
     Text{width:parent.width;text:I18n.tr('En appel');color:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:12;font.weight:Font.DemiBold;elide:Text.ElideRight;renderType:Text.NativeRendering}
     Text{width:parent.width;text:MediaCaptureState.activeCallApp;color:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:11;elide:Text.ElideRight;renderType:Text.NativeRendering}
    }
    Image{anchors.verticalCenter:parent.verticalCenter;width:14;height:14;source:'file://'+Quickshell.shellDir+'/assets/icons/notch/phone-call.svg';smooth:true}
   }
  }
 }
 TrashConfirm{opened:root.clearRecentConfirm;iconSource:IconResolver.byName('document-open-recent') || root.themeIcon('folder');heading:I18n.tr('Clear Recent Files?');message:I18n.tr('Remove the recent file history?\nYour files will stay in their folders.');confirmText:I18n.tr('Clear History');onCancelled:root.clearRecentConfirm=false;onConfirmed:{root.send({action:'removeRecentFiles',clear:true});root.clearRecentConfirm=false;previewsDelay.restart()}}
 TrashConfirm{opened:root.trashConfirm;count:root.trashCount;onCancelled:root.trashConfirm=false;onConfirmed:{root.trashConfirm=false;root.emptyTrash()}}

 // Keep one surface alive when a manually opened stack becomes a drop target.
 DockStack {id:sourceStack;screen:root.dockScreen;opened:root.stackOpen;dropMode:root.stackDropMode;settingsOnly:root.stackMenuOnly;title:root.stackTitle;files:root.files;total:root.stackTotal;folder:root.folder;point:root.stackPoint;dockPosition:options.position;view:root.preference(root.folder,'view');sort:root.preference(root.folder,'sort');display:root.preference(root.folder,'display');thumbnailMap:root.thumbnails
  onCloseRequested:if(!DockDrag.stackDragging && !DockDrag.desktopDragging){root.stackOpen=false;root.stackPending=false;root.stackDropMode=false;root.dragHoveredPath=''}
  onRemoveRequested:{const path=root.stackRoot;root.stackOpen=false;if(path==='trash')options.showTrash=false;else if(path==='recent')options.showRecentFiles=false;else if(path===DesktopFiles.downloads)options.showDownloads=false;else controller.unpinFile(path)}
  onPreferenceRequested:(key,value)=>root.setPreference(root.folder,key,value)
  onFileActionRequested:(operation,entries,name,destination)=>root.fileAction(operation,entries,name,destination)
  onClearRecentRequested:{root.stackOpen=false;root.clearRecentConfirm=true}
  onRestoreRequested:uris=>root.send({action:'restore',uris:uris})
  onFilesDropped:(urls,operation,destination)=>root.dropFiles(urls,operation,destination)
  onEmptyRequested:{root.stackOpen=false;root.requestEmptyTrash()}
  onOpenRequested:paths=>{for(const path of paths)if(root.folder!=='trash')root.send({action:'recent',path:path});QuickLookState.show(paths,0,'stack')}
  onFileRequested:path=>{if(root.folder!=='trash')root.send({action:'recent',path:path});Quickshell.execDetached(['xdg-open',path]);root.stackOpen=false}
  onFolderRequested:path=>{const from=root.stackRoot;root.openStack(path,path.split('/').pop(),root.stackPoint,root.stackDropMode || DockDrag.stackDragging);root.stackRoot=from}
 }


}
