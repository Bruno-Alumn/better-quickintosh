pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
Singleton {
 id:root
 property bool opened:false
 property bool centered:false
 property bool pending:false
 property bool workerReady:false
 property bool workerWanted:false
 property bool workerRestartReady:true
 property int requestSerial:0
 property double requestedAt:0
 property real placementMs:0
 IpcHandler{target:"emoji";function openFromIsland():void{root.toggle(true)} function status():string{return JSON.stringify({opened:root.opened,letters:root.query.length,found:root.filtered.length,pending:root.pending,items:root.items.length,caret:root.caretAnchor,placementMs:root.placementMs})}}
 property bool caretAnchor:false
 property string screenName:''
 property point pointer:Qt.point(0,0)
 property string target:''
 property var pendingPaste:null
 property var pasteCommand:[]
 Process{id:pasteProcess;command:root.pasteCommand;stderr:StdioCollector{onStreamFinished:if(text.trim())console.warn('Emoji insertion:',text.trim())}}
 function finishPaste(){if(!pendingPaste)return;const data=pendingPaste;pendingPaste=null;pasteCommand=['/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3',Quickshell.shellDir+'/emoji/paste.py',data.value,data.target];pasteProcess.running=true}
 property string query:''
 property int category:-1
 property int tone:0
 property int columns:8
 property var aliases:({})
 function setAlias(item,value) {
  const next=Object.assign({},aliases)
  const label=value.trim().slice(0,80)
  if(label) next[item.emoji]=label
  else delete next[item.emoji]
  aliases=next
  save.restart()
  refresh()
 }
 property var items:[]
 property var filtered:[]
 property var recent:[]
 readonly property var groups:['Smileys & People','Animals & Nature','Food & Drink','Activities','Travel & Places','Objects','Symbols','Flags']
 readonly property var categories:[
  {name:'Frequently used',icon:'recent',group:-1},
  {name:'Smileys & Emotion',icon:'faces',group:0},{name:'People & Body',icon:'people',group:1},
  {name:'Animals & Nature',icon:'nature',group:2},{name:'Food & Drink',icon:'food',group:3},
  {name:'Travel & Places',icon:'travel',group:4},{name:'Activities',icon:'activities',group:5},
  {name:'Objects',icon:'objects',group:6},{name:'Symbols',icon:'symbols',group:7},{name:'Flags',icon:'flags',group:8}]
 function normalize(value){return String(value || '').normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase()}
 function label(item){return I18n.lang.startsWith('pt') ? item.pt:item.name}
 function glyph(item){return item.tones[String(root.tone)] || item.emoji}
 // "star" is the star, before the face with stars in its eyes.
 function rank(item,query){
  let best=5
  for(const name of [aliases[item.emoji],label(item),item.name].filter(Boolean).map(normalize)){
   const words=name.split(/[^a-z0-9]+/),at=words.indexOf(query)
   best=Math.min(best,name===query ? 0:at===0 ? 1:at>0 || (' '+name+' ').includes(' '+query+' ') ? 2:words.some(word=>word.startsWith(query)) ? 3:name.includes(query) ? 4:5)
  }
  return best
 }
 function refresh(){
  const words=normalize(query).trim().split(/\s+/).filter(Boolean)
  if(words.length)filtered=items.filter(item=>words.every(word=>item.search.includes(word) || item.emoji===word || normalize(aliases[item.emoji]).includes(word))).map((item,index)=>({item:item,index:index,rank:rank(item,words.join(' '))})).sort((a,b)=>a.rank-b.rank || a.index-b.index).map(found=>found.item)
  else if(category<0){
   const defaults=['✅','❤️‍🔥','💻','❤️','😂','😍','😒','👌','☺️','😊','😘','😭','😩','💕','😔','😄','😁','😳','👍','✌️','😉','😌','🤷','🙈','😎','🎶','👀','😑','😴','😀']
   const list=recent.length ? recent:defaults
   const preferred=list.map(emoji=>items.find(item=>item.emoji===emoji)).filter(Boolean)
   filtered=preferred.concat(items.filter(item=>item.group===0 && !list.includes(item.emoji)))
  }else filtered=items.filter(item=>item.group===category)
 }
 onQueryChanged:filterDelay.restart()
 onCategoryChanged:refresh()
 Timer{id:filterDelay;interval:25;onTriggered:root.refresh()}
 // Return right after the last letter means what was typed, not the list from before it.
 function settle(){if(filterDelay.running){filterDelay.stop();refresh()}}
 function toggle(fromIsland){if(opened || pending){close();return}centered=fromIsland===true;pending=true;requestedAt=Date.now();requestSerial++;if(workerReady)placement.write(JSON.stringify({serial:requestSerial})+'\n');else workerWanted=true}
 function present(data){if(!pending || data.serial!==requestSerial)return;placementMs=Date.now()-requestedAt;target=data.target;screenName=data.screen;pointer=Qt.point(data.x,data.y);caretAnchor=data.caret;query='';category=-1;refresh();pending=false;opened=true}
 function close(){pending=false;opened=false}
 function choose(item){
  const value=glyph(item),destination=target
  recent=[item.emoji].concat(recent.filter(e=>e!==item.emoji)).slice(0,80)
  save.restart();pendingPaste={value:value,target:destination};close()
 }
 FileView {path:Quickshell.shellDir+'/emoji/catalog.json';onLoaded:{try{root.items=JSON.parse(text()).items;root.refresh()}catch(e){console.warn('Emoji catalog:',e)}}}
 FileView {id:history;path:Quickshell.env('HOME')+'/.local/state/quickintosh/emoji/recent.json'
  onLoaded:{try{const data=JSON.parse(text());root.recent=Array.isArray(data.recent) ? data.recent.filter(e=>typeof e==='string').slice(0,80):[];root.columns=Math.max(6,Math.min(10,Math.round(Number(data.columns)||8)));root.aliases=data.aliases && typeof data.aliases==="object" && !Array.isArray(data.aliases) ? data.aliases:{};root.tone=Math.max(0,Math.min(5,Number(data.tone)||0));root.refresh()}catch(_){}}
 }
 Timer{id:save;interval:100;onTriggered:history.setText(JSON.stringify({recent:root.recent,tone:root.tone,columns:root.columns,aliases:root.aliases}))}
 onToneChanged:save.restart()
 onColumnsChanged:save.restart()
 Process {
  id:placement;running:root.workerWanted && root.workerRestartReady;stdinEnabled:true
  command:['/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3',Quickshell.shellDir+'/emoji/placement.py']
  stdout:SplitParser{onRead:line=>{try{const data=JSON.parse(line);if(data.type==='ready'){root.workerReady=true;if(root.pending)placement.write(JSON.stringify({serial:root.requestSerial})+'\n')}else root.present(data)}catch(error){console.warn('Emoji placement:',error)}}}
  onExited:{root.workerReady=false;if(root.pending)root.present({serial:root.requestSerial,target:'',screen:'',x:200,y:100,caret:false});if(root.workerWanted){root.workerRestartReady=false;workerRestart.restart()}}
 }
 Timer{id:workerRestart;interval:1000;onTriggered:root.workerRestartReady=true}
 Connections{target:SettingsPreferences;function onLockedChanged(){if(SettingsPreferences.locked)root.close()}}
}
