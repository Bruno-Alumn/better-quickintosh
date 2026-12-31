pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.services
import "FocusPolicy.js" as Policy
Singleton {
 id:root
 readonly property var prefs:SettingsPreferences.focus
 readonly property var profiles:prefs.profiles
 readonly property var profile:profiles.find(p=>p.id===prefs.activeId) || profiles[0] || ({})
 // The profile open in Settings. While a schedule or an app has chosen one, that is not the one in force.
 property string editedId:''
 readonly property var edited:profiles.find(p=>p.id===editedId) || profile
 readonly property bool chosen:!!automation && automation!=='sharing' && !suppressed && ShellConfig.options.session.focus
 readonly property bool sharing:MediaCaptureState.visibleDetails.some(e=>e.kind==='screen') || CaptureState.recording
 property string automation:''
 property bool owned:false
 // Only the shell process remembers, across a restart, that it turned Focus on itself.
 property bool primary:false
 property bool restored:false
 onPrimaryChanged:{automation='';tick()}
 onOwnedChanged:if(primary && restored)ShellConfig.options.session.focusOwned=owned
 property bool changing:false
 property bool suppressed:false
 property string lastWanted:''
 readonly property string activeApp:Hyprland.activeToplevel?.wayland?.appId || ''
 // Its entry among the applications, where that has another name than the window.
 readonly property string activeEntry:activeApp ? DesktopEntries.heuristicLookup(activeApp)?.id || '':''
 function edit(key,value){const next=profiles.map(p=>{if(p.id!==edited.id)return p;const item=Object.assign({},p);item[key]=value;return item});prefs.profiles=next}
 function select(id){editedId=id;if(!chosen)prefs.activeId=id}
 function add(){const id='custom-'+Date.now();prefs.profiles=profiles.concat([{id:id,name:'Custom Focus',appMode:'allow',apps:'',peopleMode:'allow',people:'',allowCritical:true,timeSensitive:false,schedule:false,start:'09:00',end:'17:00',days:[1,2,3,4,5],triggerApps:''}]);select(id)}
 function remove(){if(profiles.length<2)return;const gone=edited.id;prefs.profiles=profiles.filter(p=>p.id!==gone);editedId='';if(prefs.activeId===gone)prefs.activeId=profiles[0].id}
 function permits(notification){
  const hints=notification.hints || {}
  const sender=hints['sender'] || hints['x-quickintosh-sender'] || ''
  const critical=Number(notification.urgency)===2
  return Policy.permits(profile,notification.appName,sender,critical,!!hints['x-quickintosh-time-sensitive'])
 }
 function tick(){
  if(!SettingsPreferences.ready || SettingsPreferences.locked)return
  if(primary && !restored){
   if(!ShellConfig.ready)return
   owned=ShellConfig.options.session.focus && ShellConfig.options.session.focusOwned
   restored=true
   ShellConfig.options.session.focusOwned=owned
  }
  if(prefs.profileVersion===0){
   prefs.profileVersion=1
   prefs.profiles=profiles.map((p,i)=>i===0 ? Object.assign({},p,{allowCritical:prefs.allowCritical,schedule:prefs.schedule,start:prefs.start,end:prefs.end,days:prefs.days}):p)
  }
  const now=new Date()
  const scheduled=profiles.find(p=>Policy.scheduled(p,now) || Policy.runs(p.triggerApps,[activeApp,activeEntry]))
  const wanted=prefs.autoDndSharing && sharing ? 'sharing':scheduled ? scheduled.id:''
  if(!primary){
   // Settings only looks: it does not know that a schedule was turned off by hand, for one.
   if(automation && !wanted && editedId)prefs.activeId=editedId
   automation=wanted
   return
  }
  if(wanted!==lastWanted){suppressed=false;lastWanted=wanted}
  if(wanted && !suppressed){
   if(!automation && !ShellConfig.options.session.focus){owned=true;changing=true;ShellConfig.options.session.focus=true;changing=false}
   automation=wanted
   if(scheduled && wanted!=='sharing' && prefs.activeId!==scheduled.id)prefs.activeId=scheduled.id
  }else if(!wanted){
   if(owned && ShellConfig.options.session.focus){changing=true;ShellConfig.options.session.focus=false;changing=false}
   owned=false;automation=''
  }
 }
 Connections{target:ShellConfig.options.session;function onFocusChanged(){if(!root.changing){root.owned=false;if(root.automation)root.suppressed=true}}}
 Connections{target:root.prefs;function onAutoDndSharingChanged(){root.tick()}function onProfilesChanged(){root.tick()}}
 onSharingChanged:tick()
 onActiveAppChanged:tick()
 onActiveEntryChanged:tick()
 // Everything but the clock arrives as a signal, so tick only while a schedule exists.
 readonly property bool scheduling:SettingsPreferences.ready && (profiles.some(p=>p.schedule) || (primary && !restored))
 Connections{target:SettingsPreferences;function onReadyChanged(){root.tick()}function onLockedChanged(){root.tick()}}
 Component.onCompleted:tick()
 Timer{interval:15000;running:root.scheduling;repeat:true;triggeredOnStart:true;onTriggered:root.tick()}
 IpcHandler{
  target:'nightShift'
  function schedule(mode:string):string{
   const session=ShellConfig.options.session
   session.nightShiftSchedule=mode==='toggle' ? (session.nightShiftSchedule==='sun' ? 'off':'sun'):mode==='sun' ? 'sun':'off'
   return session.nightShiftSchedule
  }
 }
}
