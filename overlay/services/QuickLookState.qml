pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.components.glass
import qs.services
Singleton {
 id:root
 property bool active:false
 property bool enabled:false
 property int ownerPid:0
 property bool focusPending:false
 property bool focusSent:false
 property double focusDeadline:0
 property var thumbnailMap:({})
 property var thumbnailRequests:({})
 signal activated()
 property bool opened:false
 property real presentationProgress:0
 property bool windowPresented:false
 readonly property bool presenting:opened || windowPresented
 onWindowPresentedChanged:if(!windowPresented)root.finishDesktopReturn()
 property bool desktopReturnPending:false
 function finishDesktopReturn(){if(!windowPresented && desktopReturnPending){desktopReturnPending=false;returnToDesktop=true;desktopReturn.restart()}}
 property bool workerWanted:false
 property bool restartReady:true
 property bool returnToDesktop:false
 property bool mediaPlaying:false
 property bool ready:false
 property bool bridgeReady:false
 property var pending:[]
 property bool saving:false
 property string notice:''
 property bool loading:false
 property var paths:[]
 property int index:0
 property int requestId:0
 property string context:''
 readonly property bool finderPreview:context==='finder'
 property var data:({})
 property string error:''
 property int openedSnapshot:0
 function addressOf(value){return String(value || '').replace(/^0x/i,'').toLowerCase()}
 readonly property var previewClient:presenting && GlassTracker.snapshotSerial>=openedSnapshot ? GlassTracker.clientsSnapshot.find(c=>c.pid===root.ownerPid && c.mapped!==false && !c.hidden && /^(?:Quickintosh|Quickintosh) Quick Look/.test(String(c.title || ''))) || null:null
 // Closed Quickshell toplevels can retain their last IPC object. Match the
 // current compositor client first, so reopening never selects the old surface.
 readonly property var previewToplevel:previewClient ? Hyprland.toplevels.values.find(t=>root.addressOf(t.address)===root.addressOf(previewClient.address)) || null:null
 readonly property var previewIpc:previewToplevel && previewToplevel.lastIpcObject ? previewToplevel.lastIpcObject:previewClient
 readonly property var geometry:{
  const w=previewIpc;if(!presenting || !w || !w.at)return ({})
  const m=GlassTracker.monitorSnapshots.find(m=>m.id===w.monitor);if(!m)return ({})
  const factor=1/Number(Quickshell.env("QT_SCALE_FACTOR") || 1)
  return {address:w.address,x:(w.at[0]-m.x)*factor,y:(w.at[1]-m.y)*factor,width:w.size ? w.size[0]*factor:0,height:w.size ? w.size[1]*factor:0,monitor:m.name}
 }
 property int transferSerial:0
 signal transferred(var paths,int token)
 signal transferFailed(int token)
 signal filesChanged(var paths,var changes,string operation)
 function urlFor(path){return String(path).startsWith('file:') ? String(path):'file://'+String(path).split('/').map(encodeURIComponent).join('/')}
 function send(value){if(ready){worker.write(JSON.stringify(value)+'\n');return}if(!enabled || (value && value.action==='visible' && !value.value))return;workerWanted=true;pending=pending.concat([value])}
 function ensureNautilusBridge(){if(workerWanted || !active)return;const list=Hyprland.toplevels ? Hyprland.toplevels.values:[];if(list.some(t=>String(t?.wayland?.appId || t?.lastIpcObject?.class || '').includes('org.gnome.Nautilus')))workerWanted=true}
 onActiveChanged:if(active)ensureNautilusBridge()
 Component.onCompleted:ensureNautilusBridge()
 Connections{target:Hyprland;function onRawEvent(event){if(!root.workerWanted && root.active && (event.name==='openwindow' || event.name==='activewindow') && String(event.data || '').includes('org.gnome.Nautilus'))root.workerWanted=true}}
 function requestFocus(){if(!opened || !focusPending || focusSent || CaptureState.busy || CaptureState.opened)return;if(Date.now()>focusDeadline){focusPending=false;return}if(geometry.address){focusSent=true;send({action:'focus',address:geometry.address})}}
 onGeometryChanged: requestFocus()
 function thumbnail(path,version){
  if(enabled)Qt.callLater(()=>root.requestThumbnail(path,version))
  return thumbnailMap[path] || ''
 }
 function requestThumbnail(path,version){
  if(!enabled)return
  const token=version===undefined ? '':String(version)
  if(thumbnailRequests[path]===undefined || (token!=='' && thumbnailRequests[path]!==token)){
   const next=Object.assign({},thumbnailRequests);next[path]=token;thumbnailRequests=next;send({action:'thumbnail',path:path,version:token})
  }
 }
 function immediateKind(ext){
  if(['png','jpg','jpeg','webp','bmp','gif','svg','avif'].includes(ext))return 'image'
  if(['mp4','mkv','webm','mov','m4v','avi','ogv'].includes(ext))return 'video'
  if(['mp3','flac','ogg','wav','m4a','aac','opus'].includes(ext))return 'audio'
  return ''
 }
 function show(files,position,source){if(!enabled || !files.length)return;desktopReturnPending=false;returnToDesktop=false;desktopReturn.stop();paths=files.slice();index=Math.max(0,Math.min(paths.length-1,position));context=source;if(!opened){openedSnapshot=GlassTracker.snapshotSerial+1;backgroundRefresh.restart();focusPending=true;focusSent=false;focusDeadline=Date.now()+1800}if(data.path!==paths[index]){const path=paths[index],name=path.slice(path.lastIndexOf('/')+1),ext=name.split('.').pop().toLowerCase();data={path:path,name:name,url:urlFor(path),kind:root.immediateKind(ext),preview:root.immediateKind(ext)==='image' ? urlFor(path):'',mime:ext==='gif' ? 'image/gif':''}}opened=true;backgroundRefresh.restart();send({action:'visible',value:finderPreview});inspect(1);requestFocus()}
 function inspect(page){loading=true;error='';notice='';send({action:'inspect',path:paths[index],page:page || 1,id:++requestId})}
 function close(){++requestId;if(opened && enabled && context==='desktop'){desktopReturnPending=true}opened=false;root.finishDesktopReturn();focusPending=false;focusSent=false;data=({});loading=false;send({action:'visible',value:false})}
 function navigate(direction){if(context==='finder'){send({action:'navigate',direction:direction});return}const step=direction===2 || direction===4 ? -1:1;show(paths,index+step,context)}
 function fileAction(operation,paths,name,destination){send({action:'fileOperation',operation:operation,paths:paths || [],name:name || '',destination:destination || ''})}
 function transfer(urls,destination,operation){const token=++transferSerial;send({action:'transfer',id:token,paths:urls.map(String),destination:destination,operation:operation});return token}
 function openDefault(choose=false){
  if(!data.path || error || loading || opening)return
  notice=''
  opening=true
  send({action:!choose && data.application ? 'openExternal':'chooseApp',path:data.path,id:requestId})
 }
 property bool opening:false
 onRequestIdChanged:opening=false
 Process {
  id:worker;running:root.active && root.workerWanted && root.restartReady;stdinEnabled:true
  command:['/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3',Quickshell.shellDir+'/quicklook/backend.py']
  stdout:SplitParser{onRead:line=>{try{
   const e=JSON.parse(line)
   if(e.type==='ready'){root.ownerPid=e.ownerPid || 0;root.ready=true;const queued=root.pending;root.pending=[];for(const value of queued)root.send(value)}
   else if(e.type==='focused'){root.focusPending=false;root.focusSent=false;if(!CaptureState.busy && !CaptureState.opened)root.activated()}
   else if(e.type==='thumbnail'){if(root.thumbnailRequests[e.path]===String(e.version || '')){const next=Object.assign({},root.thumbnailMap);next[e.path]=e.url;root.thumbnailMap=next}}
   else if(e.type==='bridge')root.bridgeReady=e.ready
   else if(e.type==='request'){
    const current=root.data.url || root.paths[root.index]
    if(root.finderPreview && e.toggle && root.opened && current===e.uri)root.close();else root.show([e.uri],0,'finder')
   }else if(e.type==='close' && root.finderPreview)root.close()
   else if(e.type==='preview' && e.id===root.requestId){root.data=e.data;root.loading=false}
   else if(e.type==='launched' && e.id===root.requestId && root.opened && root.data.path===e.path)root.close()
   else if(e.type==='chooser' && e.id===root.requestId)root.opening=false
   else if(e.type==='error' && ['chooseApp','openExternal'].includes(e.operation)){
    if(e.id===root.requestId){root.opening=false;root.notice=e.message}
   }
   else if(e.type==='fileOperation')root.filesChanged(e.paths,e.changes,e.operation)
   else if(e.type==='transferred')root.transferred(e.paths,e.id)
   else if(e.type==='saved'){root.saving=false;root.notice=I18n.tr('Saved %1').arg(e.path.split('/').pop());Quickshell.execDetached(['notify-send','-a','Quick Look','--',I18n.tr('Saved copy'),e.path])}
   else if(e.type==='error'){if(e.operation==='focus'){root.focusSent=false}else if(e.operation==='thumbnail'){}else if(e.operation==='transfer'){root.transferFailed(e.id);Quickshell.execDetached(['notify-send','-a','Quick Look','--',I18n.tr('File transfer failed'),I18n.problem(e.message)])}if(e.operation==='fileOperation')Quickshell.execDetached(['notify-send','-a','Files','--',I18n.tr('Unable to complete file operation'),I18n.problem(e.message)]);if(['trim','rotate'].includes(e.operation)){root.saving=false;root.notice=I18n.problem(e.message)}else if(e.operation==='inspect' && e.id===root.requestId){root.error=I18n.problem(e.message);root.loading=false}else if(!['focus','thumbnail'].includes(e.operation))console.warn('Quick Look:',e.message)}
  }catch(e){console.warn('Quick Look protocol:',e)}}}
  onExited:{root.ready=false;root.saving=false;root.thumbnailRequests=({});root.bridgeReady=false;root.opened=false;if(root.active && root.workerWanted){root.restartReady=false;retry.restart()}}
 }
 Timer{id:backgroundRefresh;interval:120;onTriggered:if(root.opened){GlassTracker.refreshInventory()}}
 Timer{id:retry;interval:1000;onTriggered:root.restartReady=true}
 Timer{id:desktopReturn;interval:180;onTriggered:root.returnToDesktop=false}
 Timer{interval:120;running:root.opened && (!root.geometry.address || root.focusPending);repeat:true;triggeredOnStart:true;onTriggered:{GlassTracker.refreshInventory();root.requestFocus()}}
 onEnabledChanged:if(!enabled){pending=[];returnToDesktop=false;close()}
}
