pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
Singleton {
 id:root
 property real value:0.5
 property bool available:false
 readonly property string outputName: backend==="backlight" ? (Quickshell.screens.find(s=>/^(eDP|LVDS|DSI)/.test(s.name))?.name || ""):""
 property string backend:""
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
 // The backlight the helper uses. Everything of ours that moves it also writes value.json; this
 // file tells about the rest (brightnessctl by hand, another tool), so nothing has to poll.
 property string device:''
 property int maximum:0
 property int raw:-1
 property int driftChecks:0
 readonly property bool busy:pending>=0 || request.running || debounce.running
 function drifted(){return maximum>0 && raw>=0 && Math.abs(raw*100/maximum-value*100)>1}
 function checkPanel(){if(!drifted()){driftChecks=0;driftCheck.stop()}else if(driftChecks<2)driftCheck.restart()}
 function find(){if(!probe.running)probe.running=true}
 function adoptFile(data){
  if(request.running)return
  const pressed=lastAt>0 && Number(data.at)>lastAt && !data.automatic
  if(adopt(data) && pressed)keyPressed()
 }
 Timer{id:debounce;interval:120;onTriggered:root.flush()}
 Process{id:request
  stdout:StdioCollector{onStreamFinished:{try{const data=JSON.parse(text);root.available=!!data.available;root.error=data.error || '';root.backend=data.backend || '';root.adopt(data);root.ready=true}catch(error){root.error='Invalid brightness response'}}}
  // A key press during the run was skipped by adoptFile; read it now.
  onExited:if(root.pending>=0)debounce.restart();else{stateFile.reload();panel.reload()}
 }
 // On a fresh login the directory does not exist until the first helper run, and a
 // watch on a missing directory is never retried, so start watching after that run.
 FileView{id:stateFile;path:Quickshell.env('XDG_RUNTIME_DIR')+'/quickintosh-brightness/value.json';watchChanges:root.ready;onFileChanged:reload();onLoaded:{try{const data=JSON.parse(text());root.available=!!data.available;root.adoptFile(data)}catch(error){}}}
 Process{id:probe;command:['python3',Quickshell.shellDir+'/tools/brightness.py','device']
  stdout:StdioCollector{onStreamFinished:{try{const data=JSON.parse(text);root.maximum=data.maximum || 0;root.device=data.device || ''}catch(error){}}}
 }
 FileView{id:panel;path:root.device ? '/sys/class/backlight/'+root.device+'/brightness':'';watchChanges:true;printErrors:false
  onFileChanged:reload()
  onLoaded:{const value=parseInt(text());root.raw=isNaN(value) ? -1:value;root.checkPanel()}
  onLoadFailed:root.raw=-1
 }
 // Late enough for a fade to end and its value to arrive. The helper answers from its cache for
 // four seconds after any change, so the second look waits longer than that.
 Timer{id:driftCheck;interval:root.driftChecks ? 4500:800
  onTriggered:{if(root.busy){restart();return}if(root.drifted()){root.driftChecks++;root.refresh()}else root.driftChecks=0}
 }
 // Another screen can bring or take the only brightness control (DDC, a closed lid).
 Connections{target:Quickshell;function onScreensChanged(){screensSettled.restart()}}
 Timer{id:screensSettled;interval:2000;onTriggered:{root.find();root.refresh()}}
 Component.onCompleted:{root.refresh();root.find()}
 // Only when the backlight is there but its file is not known.
 Timer{interval:30000;running:root.backend==='backlight' && !root.device && !GameMode.quickGaming;repeat:true;onTriggered:root.refresh()}
}
