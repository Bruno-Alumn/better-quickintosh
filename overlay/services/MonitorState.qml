pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.services
import "DisplayLayout.js" as DisplayLayout
Singleton{
 id:root
 property var monitors:[]
 property var drafts:[]
 property var profiles:({})
 property var pending:null
 property bool loading:false
 property bool dirty:false
 property string error:''
 property int secondsLeft:0
 readonly property int activeCount:drafts.filter(s=>!s.disabled && !s.mirror).length
 readonly property bool editable:!loading && !pending
 property bool started:false
 property var baseline:[]
 function setDrafts(next){
  drafts=next
  dirty=next.some((draft,i)=>{
   const original=baseline[i]
   return !original || Object.keys(draft).some(key=>{
    if(draft[key]===original[key])return false
    if(key==="scale")return Math.abs(draft.scale-original.scale)>=.006 // Hyprland tells two decimals
    if(key!=="mode")return true
    const a=draft.mode.split("@"),b=original.mode.split("@")
    return a[0]!==b[0] || !(Math.abs(Number(a[1])-Number(b[1]))<.01)
   })
  })
 }
 function spec(m){return {output:m.name,mode:m.width ? m.width+'x'+m.height+'@'+Number(m.refreshRate || 60).toFixed(3):'preferred',position:(m.x || 0)+'x'+(m.y || 0),scale:m.scale || 1,transform:m.transform || 0,disabled:!!m.disabled,mirror:m.mirrorOf && m.mirrorOf!=='none' ? m.mirrorOf:'',vrr:m.vrr ? 1:0,bitdepth:(m.currentFormat || '').includes('2101010') ? 10:8,cm:m.colorManagementPreset || 'auto'}}
 function send(data){if(loading || !started)return;loading=true;error='';worker.write(JSON.stringify(data)+'\n')}
 function refresh(){if(!started){worker.running=true;return}send({action:'refresh'})}
 function reset(){if(!pending){drafts=baseline.slice();dirty=false;error=''}}
 function update(output,patch){
  if(!editable)return
  error=""
  setDrafts(arrange(output,patch,drafts.map(s=>{
   if(s.output===output)return Object.assign({},s,patch)
   if(s.disabled && s.mirror===output && (patch.disabled || patch.mirror))return Object.assign({},s,{mirror:""})
   return s
  })))
 }
 function box(s){return Object.assign({id:s.output},position(s),dimensions(s))}
 function extended(list){return list.filter(s=>!s.disabled && !s.mirror)}
 // Keep extended displays from covering each other after any geometry change.
 function arrange(output,patch,next){
  if(!["position","mode","scale","transform","disabled","mirror"].some(key=>key in patch))return next
  const changed=extended(next).find(s=>s.output===output)
  if(!changed)return next
  const before=extended(drafts),target=box(changed)
  let boxes
  if("position" in patch || !before.some(s=>s.output===output)){
   const others=extended(next).filter(s=>s.output!==output).map(box)
   boxes=[Object.assign({},target,DisplayLayout.separate(target,others))]
  }else boxes=DisplayLayout.resize(before.map(box),output,target.w,target.h)
  return next.map(s=>{
   const placed=boxes.find(b=>b.id===s.output)
   if(!placed)return s
   const was=position(s)
   return placed.x===was.x && placed.y===was.y ? s:Object.assign({},s,{position:Math.round(placed.x)+"x"+Math.round(placed.y)})
  })
 }
 function magnet(output,x,y,reach){
  const list=extended(drafts),moving=list.find(s=>s.output===output)
  return DisplayLayout.magnet(Object.assign(box(moving),{x:x,y:y}),list.filter(s=>s!==moving).map(box),reach)
 }
 function apply(){if(editable && dirty)send({action:'preview',specs:drafts})}
 function confirm(){if(pending)send({action:'confirm',token:pending.token})}
 function revert(){if(pending)send({action:'revert',token:pending.token})}
 function saveProfile(name){send({action:'save-profile',name:name,specs:drafts})}
 function deleteProfile(name){send({action:'delete-profile',name:name})}
 function loadProfile(name){if(!editable || !profiles[name])return
  const saved=profiles[name]
  if(saved.length!==baseline.length || !baseline.every(s=>saved.some(p=>p.output===s.output))){
   error=I18n.tr('Connect the displays in this profile first.')
   return
  }
  error=''
  setDrafts(baseline.map(s=>Object.assign({},s,saved.find(p=>p.output===s.output))))}
 function pixels(s){const m=String(s.mode || "preferred").match(/^(\d+)x(\d+)/),raw=monitors.find(m=>m.name===s.output);return {w:m ? Number(m[1]):(raw?.width || 1920),h:m ? Number(m[2]):(raw?.height || 1080)}}
 function effectiveScale(s,scale){const p=pixels(s);return DisplayLayout.effectiveScale(p.w,p.h,scale)}
 function nextScale(s,direction){const p=pixels(s);return DisplayLayout.nextScale(p.w,p.h,s.scale,direction)}
 function chosenScale(s,offered){const p=pixels(s);return DisplayLayout.chosenScale(p.w,p.h,s.scale,offered)}
 function dimensions(s){let {w,h}=pixels(s);const scale=DisplayLayout.effectiveScale(w,h,s.scale);if(s.transform%2){const swap=w;w=h;h=swap}return {w:Math.round(w/scale),h:Math.round(h/scale)}}
 function position(s){const m=String(s.position || "0x0").match(/^(-?\d+)x(-?\d+)$/);return {x:m ? Number(m[1]):0,y:m ? Number(m[2]):0}}
 function beside(output,other,direction){const a=drafts.find(s=>s.output===output),b=drafts.find(s=>s.output===other);if(!a || !b)return;const p=position(b),ad=dimensions(a),bd=dimensions(b);update(output,{position:Math.round(p.x+(direction==='right' ? bd.w:direction==='left' ? -ad.w:0))+'x'+Math.round(p.y+(direction==='below' ? bd.h:direction==='above' ? -ad.h:0))})}
 Process{
  id:worker;running:true;stdinEnabled:true;command:['python3',Quickshell.shellDir+'/tools/display-manager.py']
  stdout:SplitParser{onRead:line=>{
   try {
    const e=JSON.parse(line)
    if(e.ready){root.started=true;again.interval=2000;root.send({action:'restore'});return}
    root.loading=false
    if(!e.ok){root.error=e.error;return}
    if(e.profiles)root.profiles=e.profiles
    if(e.monitors){
     root.monitors=e.monitors
     root.pending=e.pending || null
     root.baseline=e.pending?.before || e.monitors.map(root.spec)
     if(root.pending)root.setDrafts(root.pending.after)
     // Changes that were not applied stay when a display was only gone for a moment.
     else if(hotplug.asked && root.dirty && e.monitors.length===root.drafts.length && root.drafts.every(s=>e.monitors.some(m=>m.name===s.output)))root.setDrafts(root.drafts)
     else root.reset()
     hotplug.asked=false
     tick.triggered()
    }
   } catch(err){root.loading=false;root.error=String(err)}
  }}
  onExited:code=>{root.started=false;root.loading=false;root.error=I18n.tr('Display service stopped');again.start()}
 }
 Timer{id:tick;interval:500;running:root.pending!==null;repeat:true;onTriggered:{if(!root.pending){root.secondsLeft=0;return}root.secondsLeft=Math.max(0,Math.ceil(root.pending.deadline-Date.now()/1000));if(root.secondsLeft===0 && !root.loading)root.refresh()}}
 // Without it a display that is plugged in later does not get its place.
 Timer{id:again;interval:2000;onTriggered:{interval=Math.min(interval*2,60000);worker.running=true}}
 Timer{id:hotplug;property bool arrived:false;property bool asked:false;interval:700;onTriggered:{
  if(root.pending)return
  // The arrangement saved for these displays: a rule of Hyprland does not know where the others are.
  if(root.loading){restart();return}
  asked=true
  if(arrived)root.send({action:'restore'});else root.refresh()
  arrived=false
 }}
 Connections{target:Hyprland;function onRawEvent(event){if(event.name==='configreloaded' && !root.dirty && !root.pending && !root.loading){root.send({action:'restore'});return}if(['monitoradded','monitorremoved','monitoraddedv2'].includes(event.name)){if(event.name!=='monitorremoved')hotplug.arrived=true;hotplug.restart()}}}
}
