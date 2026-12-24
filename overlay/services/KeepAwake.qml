pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.services
Singleton {
 id:root
 reloadableId:'keepAwake'
 QtObject{id:ownership;property var tokens:({})}
 readonly property bool ownsInhibition:Object.keys(ownership.tokens).length>0
 function claimOwner(owner){if(!owner)return;const key=String(owner);if(ownership.tokens[key])return;const next=Object.assign({},ownership.tokens);next[key]=true;ownership.tokens=next;sync()}
 function releaseOwner(owner){const key=String(owner);if(!ownership.tokens[key])return;const next=Object.assign({},ownership.tokens);delete next[key];ownership.tokens=next}
 property bool enabled:false
 // Awake by itself while the screen is shared or recorded: whoever watches must not see it dim
 // and lock because nobody here touches the keyboard. `enabled` stays what the user chose.
 readonly property string wantedReason:!ownsInhibition || (UPower.onBattery && UPower.displayDevice?.isLaptopBattery && UPower.displayDevice.percentage<=0.1) ? '':
  CaptureState.recording ? 'recording':MediaCaptureState.detected.some(entry=>entry.kind==='screen') ? 'sharing':''
 property string automaticReason:''
 readonly property bool active:enabled || automaticReason!==''
 // Switching the shared window ends one stream and starts another.
 onWantedReasonChanged:if(wantedReason){release.stop();automaticReason=wantedReason}else release.restart()
 onActiveChanged:sync()
 Timer{id:release;interval:10000;onTriggered:root.automaticReason=''}
 property double until:0
 property double now:Date.now()
 property bool restoring:false
 property bool workerReady:false
 property bool workerRestartReady:true
 property bool systemInhibited:false
 property int _caffeineSynced:-1
 property string error:''
 readonly property int remainingMinutes:enabled && until>0 ? Math.max(0,Math.ceil((until-now)/60000)):0
 function persist(){if(!restoring && ShellConfig.ready){restoring=true;ShellConfig.options.session.keepAwakeUntil=until;ShellConfig.options.session.keepAwake=enabled;restoring=false}}
 function _syncCaffeineFlag(){
  if(!ownsInhibition)return
  const want=enabled ? 1 : 0
  if(_caffeineSynced===want)return
  _caffeineSynced=want
  const rt=Quickshell.env('XDG_RUNTIME_DIR')
  if(!rt)return
  const flag=rt+'/quickintosh-caffeine'
  if(enabled)Quickshell.execDetached(['sh','-c',': > "$1"','_',flag])
  else Quickshell.execDetached(['rm','-f',flag])
 }
 function sync(){_syncCaffeineFlag();if(workerReady && ownsInhibition)worker.write(JSON.stringify({action:active ? 'enable':'disable'})+'\n')}
 function start(minutes){
  if(!Number.isFinite(minutes) || !Number.isInteger(minutes) || minutes < -1 || minutes>480)return
  if(minutes===0){stop();return}
  restoring=true;now=Date.now();until=minutes<0 ? 0:now+minutes*60000;enabled=true;restoring=false;persist();sync()
 }
 function stop(){restoring=true;enabled=false;until=0;error='';restoring=false;persist();sync()}
 function toggle(){if(enabled)stop();else start(-1)}
 function _restore(){
  if(!ShellConfig.ready)return
  restoring=true;now=Date.now();const saved=Number(ShellConfig.options.session.keepAwakeUntil);const deadline=Number.isFinite(saved) && saved>0 ? saved:0
  enabled=ShellConfig.options.session.keepAwake && (deadline<=0 || deadline>now);until=enabled ? Math.max(0,deadline):0
  restoring=false;persist();sync()
 }
 onEnabledChanged:{if(!restoring){if(!enabled)until=0;persist();sync()}}
 Component.onCompleted:root._restore()
 Connections{target:ShellConfig;function onReadyChanged(){root._restore()}}
 Connections{target:ShellConfig.options.session;function onKeepAwakeChanged(){if(!root.restoring)restoreSoon.restart()}function onKeepAwakeUntilChanged(){if(!root.restoring)restoreSoon.restart()}}
 Timer{id:restoreSoon;interval:0;onTriggered:root._restore()}
 Timer{interval:1000;repeat:true;running:root.enabled && root.until>0;onTriggered:{root.now=Date.now();if(root.ownsInhibition && root.now>=root.until)root.stop()}}
 Timer{interval:30000;repeat:true;running:root.ownsInhibition && root.active && !root.systemInhibited;onTriggered:if(worker.running)root.sync()}
 Timer{id:workerRestart;interval:5000;onTriggered:root.workerRestartReady=true}
 Process {
  id:worker;running:root.ownsInhibition && ShellConfig.ready && root.active && root.workerRestartReady;stdinEnabled:true
  command:['/nix/store/2xls1fgrdvrdvg33swl8vv0q3nmk3cri-python3-3.14.7-env/bin/python3',Quickshell.shellPath('island-shelf/awake_inhibit.py')]
  stdout:SplitParser{onRead:line=>{try{const data=JSON.parse(line);if(data.type==='ready'){root.workerReady=true;root.sync()}else if(data.type==='inhibit'){root.systemInhibited=data.active===true;root.error=data.error ? I18n.tr('System sleep inhibition is unavailable. Display idle prevention remains active.'):''}}catch(_){root.error=I18n.tr('System sleep inhibition returned an invalid response.')}}}
  onExited:{root.workerReady=false;root.systemInhibited=false;if(root.active && root.ownsInhibition){if(root.enabled)root.error=I18n.tr('System sleep inhibition is unavailable. Display idle prevention remains active.');root.workerRestartReady=false;workerRestart.restart()}}
 }
}
