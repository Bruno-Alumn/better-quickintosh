pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
Singleton{
 id:root
 property bool ready:false
 property int ownerPid:0
 property var data:({})
 property var loading:({})
 property var updated:({})
 property int pageEpoch:0
 function beginPage(){pageEpoch++;error=''}
 property string error:''
 property string failedQuery:''
 onErrorChanged:if(!error)failedQuery=''
 function failureLabel(){
  const labels={
   network:'Network information is unavailable. Check NetworkManager.',
   audio:'Audio devices are unavailable. Check PipeWire.',
   privacy:'Device access information is unavailable. Check the audio and video services.',
   input:'Input settings are unavailable. Check the Hyprland session.',
   shortcuts:'Shortcuts are unavailable. Check the Hyprland session.',
   compositor:'Window settings are unavailable. Check the Hyprland session.',
   main:'The Quickintosh session is unavailable.'
  }
  return I18n.tr(labels[failedQuery] || 'Unable to load these settings. Check the service and try again.')
 }
 function reportFailure(request,message){
  failedQuery=request?.kind==='query' ? request.name : ''
  error=failedQuery ? failureLabel() : (request?.name==='keyboard-profile' || request?.name==='shortcut-save' || request?.name==='scanner-search' || request?.name?.startsWith('printer-')) ? I18n.tr(message) : message
 }
 function retry(){
  const name=failedQuery
  if(!name || !ready || loading[name])return
  error=''
  query(name,true)
 }
 property bool changing:false
 property int serial:0
 property var requests:({})
 property var queryArguments:({})
 signal completed(string name,var result)
 signal failed(string name,string message)
 function send(kind,name,args){
  if(!ready)return 0
  const token=++serial;requests[token]={kind:kind,name:name,epoch:pageEpoch};worker.write(JSON.stringify({kind:kind,name:name,args:args || {},token:token})+'\n');return token
 }
 function query(name,force,args){if(args){queryArguments[name]=args;force=true}else args=queryArguments[name];if(!ready || loading[name] || (!force && updated[name] && Date.now()-updated[name]<15000))return;const next=Object.assign({},loading);next[name]=true;loading=next;send('query',name,args)}
 function change(name,args){if(!ready){error=I18n.tr('The settings service is not ready. Try again shortly.');failed(name,error);return}error='';send('action',name,args);changing=waiting()}
 // A network can take 45 s to answer; nothing else waits for it.
 function waiting(){return Object.values(requests).some(request=>request.kind==='action' && !request.name.startsWith('network-'))}
 function refresh(){for(const name of Object.keys(data))if(name!=='update-check')root.query(name,true)}
 function bytes(value){if(value===null || value===undefined)return 'Not available';const units=['B','KB','MB','GB','TB'];let number=Number(value),index=0;while(number>=1024 && index<4){number/=1024;index++}return number.toFixed(index>1 ? 1:0)+' '+units[index]}
 function open(command){Quickshell.execDetached(command)}
 property string runtimeError:''
 FileView{
  id:runtimeStatus;path:Quickshell.env('HOME')+'/.local/state/quickintosh/settings/runtime-status.json';watchChanges:true
  onFileChanged:reload()
  onLoaded:{try{const status=JSON.parse(text());if(status.error)root.error=status.error;else if(root.runtimeError && root.error===root.runtimeError)root.error='';root.runtimeError=status.error || ''}catch(error){}}
 }
 Process{
  id:worker;running:true;stdinEnabled:true;command:['/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3',Quickshell.shellDir+'/settingsapp/backend.py','--worker']
  stdout:SplitParser{onRead:line=>{try{
   const event=JSON.parse(line)
   if(event.type==='ready'){root.ownerPid=event.ownerPid || 0;root.ready=true;if(root.stops){if(root.error===root.stopped)root.error='';root.refresh()}settled.restart();root.query('system',true);return}
   const request=root.requests[event.token];delete root.requests[event.token]
   if(request?.kind==='query'){const flags=Object.assign({},root.loading);delete flags[request.name];root.loading=flags}
   if(request?.kind==='action')root.changing=root.waiting()
   if(event.type==='error'){if(!request || request.kind==='action' || request.epoch===root.pageEpoch){root.failed(request?.name || event.name || '',event.message);if(!String(request?.name || event.name || '').startsWith('cloud'))root.reportFailure(request,event.message);}return}
   if(event.kind==='query'){const next=Object.assign({},root.data);if(event.name==='update-check')next.updates=event.data;next[event.name]=event.data;root.data=next;root.updated[event.name]=Date.now()}
   else root.completed(event.name,event.data)
  }catch(error){console.warn('Settings response:',error)}}}
  // Not onExited: that says nothing about a program that is missing.
  onRunningChanged:{
   if(running)return
   const lost=Object.values(root.requests).filter(request=>request.kind==='action')
   root.ready=false;root.loading=({});root.changing=false;root.requests=({});settled.stop()
   // Settings stays open in the background for days: start it again, soon at first.
   root.stops++
   if(root.stops>2)root.error=root.stopped
   again.interval=Math.min(30000,500*Math.pow(2,root.stops));again.start()
   // Pages wait for the answer, and nobody knows whether the change was made.
   for(const request of lost){
    const message=I18n.tr('The settings service is not ready. Try again shortly.')
    if(!request.name.startsWith('cloud'))root.error=message
    root.failed(request.name,message)
   }
  }
 }
 readonly property string stopped:'The settings service stopped. Reopen Settings to reconnect.'
 property int stops:0
 Timer{id:again;onTriggered:worker.running=true}
 Timer{id:settled;interval:20000;onTriggered:root.stops=0}
}
