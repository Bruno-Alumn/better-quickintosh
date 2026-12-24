pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.services
Singleton {
 id:root
 property var focused:({})
 property int epoch:0
 property bool again:false
 property bool initialized:false
 // The Island has no surfaces to hide while QuickGaming owns the display.
 readonly property bool observing: !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") && !GameMode.quickGaming
 onObservingChanged:if(observing)refresh();else{again=false;focused=({});initialized=false}
 // A focus change arrives as several events; ask once for all of them.
 function refresh(){if(observing && !settle.running)settle.start()}
 Timer{id:settle;interval:16;onTriggered:root.ask()}
 property int failures:0
 property string reply:''
 property bool waiting:false
 property bool answered:false
 property bool socketBroken:false
 // Ask Hyprland over its socket: this happens on every focus change, too often to start
 // hyprctl for it. hyprctl stays for the isolated session and as the second try.
 readonly property bool direct:Quickshell.env('QUICKINTOSH_ISOLATED')!=='1' && Hyprland.requestSocketPath!=='' && !socketBroken
 function ask(){
  if(!observing)return
  if(waiting || channel.connected){again=true;return}
  waiting=true;answered=false;reply=''
  if(!direct || failures>0){query.running=true;return}
  patience.restart();channel.connected=true
 }
 function finish(ok){
  if(!waiting)return
  waiting=false;patience.stop();failures=ok ? 0:failures+1
  if(failures>0 && failures<4)retry.restart()
  if(again){again=false;refresh()}
 }
 function parse(text){
  // Between the replies are line breaks; inside a window title there never is one.
  const parts=JSON.parse('['+text.trim().replace(/}\s*\n\s*\[/,'},[')+']')
  if(parts.length!==2)throw new Error('incomplete reply')
  if(!observing)return
  const w=parts[0],monitors=parts[1],next={}
  if(w.address && w.address!=='0x0' && Number(w.fullscreen)===2){
   const mon=monitors.find(m=>m.id===w.monitor)
   if(mon && (w.workspace?.id===mon.activeWorkspace?.id || w.workspace?.id===mon.specialWorkspace?.id))next[mon.name]=true
  }
  if(JSON.stringify(next)!==JSON.stringify(root.focused))root.focused=next
  root.initialized=true;root.epoch++
 }
 Timer{id:retry;interval:1000;onTriggered:root.refresh()}
 Timer{id:patience;interval:1500;onTriggered:{root.finish(false);channel.connected=false}}
 Socket{
  id:channel;path:Hyprland.requestSocketPath
  parser:SplitParser{splitMarker:'';onRead:data=>{
   if(!root.waiting || root.answered)return
   root.reply+=data
   // The reply has no end mark. Until all of it is here it does not parse.
   try{root.parse(root.reply)}catch(error){return}
   root.answered=true;channel.connected=false
  }}
  onConnectedChanged:{
   if(connected){write('[[BATCH]]j/activewindow;j/monitors');flush()}
   else Qt.callLater(root.finish,root.answered)
  }
  // Quickshell never retries a socket that could not connect. The other error is Hyprland
  // hanging up after its reply.
  onError:if(!connected && !root.answered){root.socketBroken=true;Qt.callLater(root.finish,false)}
 }
 function fullscreen(name){
  const mon=Hyprland.monitors.values.find(m=>m.name===name)
  const active=Hyprland.activeToplevel
  const foreign=ToplevelManager.activeToplevel
  // The focused foreign handle is immediate. Match its workspace so a stale
  // handle during a switch can never hide the island on the next workspace.
  if(active && foreign && active.wayland===foreign && active.monitor?.name===name &&
     active.workspace?.id===mon?.activeWorkspace?.id)return foreign.fullscreen
  return !!root.focused[name]
 }
 function setCorner(screenName,show){}
 CompositorQuery {
  id:query
  queries:['activewindow','monitors']
  command:[(Quickshell.env("QUICKINTOSH_ISOLATED")==="1" ? "/nix/store/3wb1qkzr90r0hwcss26kgl8ncp11pfnk-quickintosh-query/bin/quickintosh-query" : "hyprctl"),'-j','--batch','activewindow;monitors']
  onFinished:text=>{let ok=false;try{root.parse(text);ok=true}catch(error){if(root.failures>=3)console.warn('Fullscreen focus:',error)}root.finish(ok)}
 }
 Connections{target:Hyprland;enabled:root.observing
  function onRawEvent(event){
   if(['fullscreen','activewindowv2','workspace','workspacev2','focusedmon','activespecial','activespecialv2','openwindow','closewindow','movewindowv2','moveworkspacev2','monitoraddedv2','monitorremoved','configreloaded'].includes(event.name))root.refresh()
  }
  function onActiveToplevelChanged(){root.refresh()}
 }
 Connections{target:SettingsPreferences;function onLockedChanged(){root.refresh()}}
 Component.onCompleted:refresh()
}
