pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
Singleton {
 id:root
 property real value:0.5
 property bool available:false
 property bool ready:false
 property bool lastChangeAutomatic:false
 property real pending:-1
 property string error:''
 // `at` of the newest state already shown. A newer one without `automatic` is a key press.
 property double lastAt:0
 signal keyPressed()
 // Whole percents, as the helper applies them, so its reply is not a second change.
 function set(fraction){lastChangeAutomatic=false;pending=Math.round(Math.max(0,Math.min(1,fraction))*100)/100;value=pending;if(!debounce.running)debounce.start()}
 function change(delta){set(value+delta)}
 function refresh(){if(!request.running && pending<0){request.command=['python3',Quickshell.shellDir+'/tools/brightness.py','get'];request.running=true}}
 function flush(){if(request.running)return;const wanted=pending;pending=-1;request.command=['python3',Quickshell.shellDir+'/tools/brightness.py','set',String(Math.round(wanted*100))];request.running=true}
 function adopt(data){
  if(!data.available || pending>=0)return false
  lastChangeAutomatic=!!data.automatic;lastAt=Math.max(lastAt,Number(data.at) || 0);value=data.value/100
  return true
 }
 function adoptFile(data){
  if(request.running)return
  const pressed=lastAt>0 && Number(data.at)>lastAt && !data.automatic
  if(adopt(data) && pressed)keyPressed()
 }
 Timer{id:debounce;interval:120;onTriggered:root.flush()}
 Process{id:request
  stdout:StdioCollector{onStreamFinished:{try{const data=JSON.parse(text);root.available=!!data.available;root.error=data.error || '';root.adopt(data);root.ready=true}catch(error){root.error='Invalid brightness response'}}}
  // A key press during the run was skipped by adoptFile; read it now.
  onExited:if(root.pending>=0)debounce.restart();else stateFile.reload()
 }
 // On a fresh login the directory does not exist until the first helper run, and a
 // watch on a missing directory is never retried, so start watching after that run.
 FileView{id:stateFile;path:Quickshell.env('XDG_RUNTIME_DIR')+'/quickintosh-brightness/value.json';watchChanges:root.ready;onFileChanged:reload();onLoaded:{try{const data=JSON.parse(text());root.available=!!data.available;root.adoptFile(data)}catch(error){}}}
 Timer{interval:30000;running:true;repeat:true;triggeredOnStart:true;onTriggered:root.refresh()}
}
