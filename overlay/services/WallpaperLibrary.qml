pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
Singleton {
 id:root
 property bool ready:false
 property bool loaded:false
 property bool workerWanted:false
 property bool scanPending:false
 property bool restartReady:true
 property int workerExits:0
 readonly property bool shuffleEnabled:ShellConfig.ready && ShellConfig.options.wallpaper.shuffleEnabled
 property var shipped:[]
 property var personal:[]
 property var thumbnails:({})
 property var versions:({})
 property var queued:({})
 property var pending:({})
 property var incoming:({})
 property double refreshed:0
 property string refreshedDirectory:''
 readonly property string userDir:ShellConfig.options.spotlight.indexing.wallpaperDir
 // Everything a scan reads, so changing the folder list is never throttled away.
 readonly property string source:userDir+'\n'+JSON.stringify(ShellConfig.options.wallpaper.folders)
 readonly property string cache:(Quickshell.env('XDG_CACHE_HOME') || Quickshell.env('HOME')+'/.cache')+'/quickintosh/wallpapers'
 function send(data){if(ready)worker.write(JSON.stringify(data)+'\n')}
 function refresh(){workerWanted=true;scanPending=true;if(!ready || !ShellConfig.ready)return;if(root.loaded && root.refreshedDirectory===root.source && Date.now()-root.refreshed<1500){scanPending=false;return}scanPending=false;root.refreshed=Date.now();root.refreshedDirectory=root.source;send({action:'scan',group:'shipped',directory:Quickshell.shellDir+'/assets/wallpapers'});send({action:'scan',group:'personal',directory:userDir,directories:ShellConfig.options.wallpaper.folders})}
 function request(path){if(!path || thumbnails[path]!==undefined || pending[path])return;workerWanted=true;pending[path]=true;queued[path]=true;queueTimer.restart()}
 function queueVisible(){if(!ready)return;const paths=Object.keys(queued);queued=({});if(paths.length)send({action:'thumbnails',paths:paths})}
 onUserDirChanged:if(loaded || workerWanted)refresh()
 onShuffleEnabledChanged:if(shuffleEnabled)refresh()
 Component.onCompleted:if(shuffleEnabled)refresh()
 Connections{target:ShellConfig.options.wallpaper;function onFoldersChanged(){if(root.loaded || root.workerWanted || root.shuffleEnabled)root.refresh()}}
 Connections{target:ShellConfig;function onReadyChanged(){if(ShellConfig.ready && (root.scanPending || root.shuffleEnabled))root.refresh()}}
 Timer{id:queueTimer;interval:24;onTriggered:root.queueVisible()}
 Timer{id:commit;interval:80;onTriggered:{root.thumbnails=Object.assign({},root.thumbnails,root.incoming);root.incoming=({})}}
 Timer{id:workerRestart;interval:Math.min(60000,2000*Math.pow(2,Math.max(0,root.workerExits-1)));onTriggered:root.restartReady=true}
 Timer{interval:60000;running:root.ready && root.workerExits>0;onTriggered:root.workerExits=0}
 // The running binding cannot re-evaluate by itself after a crash, so restartReady
 // toggles it. In-flight thumbnails are asked for again, except after repeated
 // exits, when one of those files is probably what kills the worker.
 function workerExited(){
  ready=false
  if(!workerWanted && !shuffleEnabled)return
  workerExits++
  if(workerExits<3)for(const path of Object.keys(pending))queued[path]=true
  else pending=({})
  scanPending=true;refreshed=0;restartReady=false;workerRestart.restart()
 }
 Process{
  id:worker;running:(root.workerWanted || root.shuffleEnabled) && root.restartReady;stdinEnabled:true;command:['/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3',Quickshell.shellDir+'/tools/wallpaper-library.py','--worker',root.cache]
  stdout:SplitParser{onRead:line=>{try{
   const event=JSON.parse(line)
   if(event.type==='ready'){root.ready=true;if(root.scanPending || root.shuffleEnabled)root.refresh();root.queueVisible()}
   else if(event.type==='inventory'){
    const map=Object.assign({},root.thumbnails)
    for(const item of event.items){
     if(root.versions[item.path]!==item.version){delete map[item.path];delete root.incoming[item.path];delete root.pending[item.path]}
     root.versions[item.path]=item.version
     if(item.thumb)map[item.path]=item.thumb
    }
    root.thumbnails=map
    if(event.group==='shipped')root.shipped=event.items;else{root.personal=event.items;root.loaded=true}
   }else if(event.type==='asset'){root.versions[event.item.path]=event.item.version;if(event.item.thumb)root.thumbnails=Object.assign({},root.thumbnails,{[event.item.path]:event.item.thumb})}else if(event.type==='thumbnail' && root.versions[event.path]===event.version){delete root.pending[event.path];root.incoming[event.path]=event.url;if(!commit.running)commit.start()}
   else if(event.type==='deferred'){delete root.pending[event.path]}
   else if(event.type==='error')console.warn('Wallpapers:',event.message)
  }catch(error){console.warn('Wallpaper library:',error)}}}
  onExited:root.workerExited()
 }
}
