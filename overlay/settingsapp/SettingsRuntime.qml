import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.services
Scope{
 id:root
 required property bool enabled
 property bool locked:false
 readonly property var focusController:FocusState
 property bool workerReady:false
 property bool workerNeeded:false
 property bool workerRestartReady:true
 property int inFlight:0
 property int workerFailures:0
 property var pending:[]
 readonly property bool keepWorkerAlive:root.enabled && SettingsPreferences.ready && SettingsPreferences.activity.enabled
 property bool scheduleWasActive:false
 property bool savedFocus:false
 property bool clockStarted:false
 property double lastUsage:Date.now()
 signal lockRequested()
 function send(name,args){if(!enabled)return;const payload={kind:'action',name:name,args:args || {}};idleStop.stop();if(workerReady){inFlight++;worker.write(JSON.stringify(payload)+'\n');return}pending=pending.concat([payload]);workerNeeded=true}
 function applyInput(){if(enabled && SettingsPreferences.ready)send('runtime',{values:SettingsPreferences.inputOverrides})}
 onKeepWorkerAliveChanged:if(!keepWorkerAlive && workerReady && inFlight===0 && pending.length===0)idleStop.restart()
 onEnabledChanged:if(enabled){if(SettingsPreferences.ready)applyDelay.restart()}else{idleStop.stop();workerRetry.stop();workerRestartReady=true;workerNeeded=false;pending=[];inFlight=0}
 Component.onCompleted:{focusController.primary=true;if(enabled && SettingsPreferences.ready)applyDelay.restart()}
 function minutes(value){const parts=String(value).split(':');return Number(parts[0])*60+Number(parts[1])}
 Binding{target:NightShift;property:'runtimeOwner';value:root.enabled}
 property string appliedRule:''
 function updateEnergy(){
  if(!enabled || !ShellConfig.ready || ShellConfig.profileBusy || !ShellConfig.profileAvailable)return
  const rule=ShellConfig.options.battery.lowPowerRule
  if(!rule){appliedRule='';return}
  const key=rule+':'+BatteryHealthState.onBattery
  if(appliedRule===key)return
  appliedRule=key
  if(ShellConfig.powerProfile!==BatteryHealthState.profileFor(rule,BatteryHealthState.onBattery))
   BatteryHealthState.setLowPowerRule(rule)
 }
 function updateNight(time){
  if(!enabled || !ShellConfig.ready)return
  const session=ShellConfig.options.session
  // Sunset to sunrise is NightShift's own schedule.
  if(!session.nightSchedule || session.nightShiftSchedule==='sun'){session.nightHoursApplied='';return}
  const start=minutes(session.nightFrom),end=minutes(session.nightTo)
  const active=NightShift.scheduledAt(time,start,end)
  const key=[start,end,active].join(':')
  // Kept over a restart, or that would undo what was switched by hand since.
  // Before the daemon has told its state, that would undo the switch.
  if(session.nightHoursApplied===key || !NightShift.available || !AmbientDisplay.ready)return
  session.nightHoursApplied=key
  NightShift.enabled=active
 }
 Connections{target:BatteryHealthState;function onOnBatteryChanged(){Qt.callLater(root.updateEnergy)}}
 Connections{target:ShellConfig.options.session
  function onNightScheduleChanged(){root.tick()}
  function onNightFromChanged(){root.tick()}
  function onNightToChanged(){root.tick()}
 }
 function tick(){
  if(!enabled || !SettingsPreferences.ready)return
  const now=new Date(),time=now.getHours()*60+now.getMinutes(),focus=SettingsPreferences.focus
  updateEnergy()
  updateNight(time)
  if(focus.endAt>0 && Date.now()>=focus.endAt){ShellConfig.options.session.focus=false;focus.endAt=0}
  if(SettingsPreferences.profile.autoAppearance){
   AppearanceState.followSun(time,false)
  }
  if(SettingsPreferences.accessibility.reduceTransparency){
   if(!SettingsPreferences.session.savedAppearance){SettingsPreferences.session.savedAppearance=ShellConfig.options.appearance.mode;Theme.setMode(Theme.isLight ? 'light':'dark')}
  }else if(SettingsPreferences.session.savedAppearance){const mode=SettingsPreferences.session.savedAppearance;SettingsPreferences.session.savedAppearance='';Theme.setMode(mode)}
 }
 onLockedChanged:SettingsPreferences.locked=locked
 // Or an hour set earlier would end a Focus that was turned on again meanwhile.
 Connections{target:ShellConfig.options.session;enabled:root.enabled && SettingsPreferences.ready;function onFocusChanged(){if(!ShellConfig.options.session.focus)SettingsPreferences.focus.endAt=0}}
 Connections{
  target:SettingsPreferences
  function onInputOverridesChanged(){applyDelay.restart()}
  function onReadyChanged(){if(SettingsPreferences.ready){applyDelay.restart();root.tick()}}
 }
 Connections{target:SettingsPreferences.focus;function onScheduleChanged(){root.tick()}function onStartChanged(){root.tick()}function onEndChanged(){root.tick()}function onDaysChanged(){root.tick()}}
 Connections{target:SettingsPreferences.profile;function onAutoAppearanceChanged(){root.tick()}}
 Connections{target:SettingsPreferences.accessibility;function onReduceTransparencyChanged(){root.tick()}}
 Connections{target:Hyprland;function onRawEvent(event){if(event.name==='configreloaded')applyDelay.restart()}}
 Timer{id:applyDelay;interval:300;onTriggered:root.applyInput()}
 Timer{interval:1000;running:root.enabled;onTriggered:root.tick()}
 Timer{interval:15000;running:root.enabled;repeat:true;onTriggered:root.tick()}
 ActivityRuntime{
  enabled:root.enabled;locked:root.locked;workerReady:root.workerReady
  onSample:value=>root.send('activity-sample',value)
 }

 // Locking when idle is quickintosh-idled's job, on battery and on mains power: it goes on without
 // the shell, knows about calls and turns the display off. It reads SettingsPreferences.session.
 Timer{id:idleStop;interval:3000;onTriggered:if(!root.keepWorkerAlive && root.inFlight===0 && root.pending.length===0){root.workerReady=false;root.workerNeeded=false}}
 Timer{id:workerRetry;interval:Math.min(60000,250*Math.pow(2,Math.min(8,root.workerFailures)));onTriggered:root.workerRestartReady=true}
 Process{
  id:worker;running:root.enabled && (root.workerNeeded || root.keepWorkerAlive) && root.workerRestartReady;stdinEnabled:true;command:['/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3',Quickshell.shellDir+'/settingsapp/backend.py','--worker']
  stdout:SplitParser{onRead:line=>{try{
   const event=JSON.parse(line)
   if(event.type==='ready'){
    root.workerReady=true
    const queued=root.pending;root.pending=[]
    for(const payload of queued){root.inFlight++;worker.write(JSON.stringify(payload)+'\n')}
    if(!root.keepWorkerAlive && root.inFlight===0)idleStop.restart()
   }else if(event.type==='result' || event.type==='error'){
    if(event.type==='error')console.warn('Settings runtime:',event.message)
    root.workerFailures=0
    root.inFlight=Math.max(0,root.inFlight-1)
    if(!root.keepWorkerAlive && root.inFlight===0 && root.pending.length===0)idleStop.restart()
   }
  }catch(error){console.warn('Settings runtime response:',error)}}}
  onExited:{root.workerReady=false;root.inFlight=0;idleStop.stop();if(root.enabled && (root.workerNeeded || root.keepWorkerAlive)){root.workerRestartReady=false;root.workerFailures++;workerRetry.restart()}}
 }
}
