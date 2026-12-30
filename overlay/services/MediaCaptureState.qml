pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "capture-classifier.js" as Capture
Singleton {
 id:root
 property bool locationInUse:false
 readonly property bool locationShown:locationInUse && PrivacyPreferences.enabled && PrivacyPreferences.controlCenter
 Process {
  id:locationCheck
  command:["busctl","--system","--auto-start=no","--timeout=1s","get-property","org.freedesktop.GeoClue2","/org/freedesktop/GeoClue2/Manager","org.freedesktop.GeoClue2.Manager","InUse"]
  stdout:StdioCollector{onStreamFinished:root.locationInUse=text.trim()==="b true"}
  onExited:code=>{if(code!==0)root.locationInUse=false;else if(root.watchLocation)root.locationService=true}
 }
 // Ask only while the location service runs: it starts for the first app that wants it, and ends by itself.
 // The bus tells when: watching the service itself (`--dest org.freedesktop.GeoClue2`) would start it.
 readonly property bool watchLocation:PrivacyPreferences.enabled && PrivacyPreferences.controlCenter
 property bool locationService:false
 onLocationServiceChanged:if(!locationService)locationInUse=false
 onWatchLocationChanged:if(!watchLocation){locationService=false;locationInUse=false}
 function checkLocation(){if(!locationCheck.running)locationCheck.running=true}
 Process{
  id:locationWatch;running:root.watchLocation
  environment:({LC_ALL:"C"})
  // setpriv: a killed shell must not leave it behind.
  command:["setpriv","--pdeathsig","TERM","gdbus","monitor","--system","--dest","org.freedesktop.DBus","--object-path","/org/freedesktop/DBus"]
  stdout:SplitParser{onRead:line=>{
   if(line.startsWith("The name "))root.checkLocation()
   else if(line.includes("NameOwnerChanged ('org.freedesktop.GeoClue2',"))root.locationService=!line.endsWith(", '')")
  }}
  // Not onExited: that says nothing about a program that is missing.
  onRunningChanged:if(!running && root.watchLocation)locationAgain.start()
 }
 // Without gdbus: now and then.
 Timer{id:locationAgain;interval:30000;onTriggered:{if(!root.watchLocation)return;locationWatch.running=Qt.binding(()=>root.watchLocation);root.checkLocation()}}
 Timer{running:root.watchLocation && root.locationService;repeat:true;triggeredOnStart:true;interval:2500;onTriggered:root.checkLocation()}
 property var cameraApps:[]
 property var micApps:[]
 property var screenApps:[]
 property var audioApps:[]
 property var detected:[]
 readonly property var visibleDetails:PrivacyPreferences.enabled ? detected.filter(entry=>PrivacyPreferences.allowed(entry)):[]
 readonly property bool cameraActive:visibleDetails.some(entry=>entry.kind==='camera')
 readonly property bool micActive:visibleDetails.some(entry=>entry.kind==='mic')
 readonly property bool screenActive:visibleDetails.some(entry=>entry.kind==='screen')
 readonly property bool audioActive:visibleDetails.some(entry=>entry.kind==='audio')
 readonly property string activeCallApp:{
  const cameras=new Set(visibleDetails.filter(entry=>entry.kind==='camera').map(entry=>String(entry.app).toLocaleLowerCase()))
  const match=visibleDetails.find(entry=>entry.kind==='mic' && cameras.has(String(entry.app).toLocaleLowerCase()))
  return match ? String(match.app):''
 }
 readonly property bool callActive:activeCallApp!==''
 readonly property var entries:PrivacyPreferences.kinds.map(kind=>({kind:kind,label:PrivacyPreferences.titles[kind],apps:Array.from(new Set(visibleDetails.filter(e=>e.kind===kind).map(e=>e.app))),color:PrivacyPreferences.category(kind).color,priority:PrivacyPreferences.category(kind).priority})).filter(entry=>entry.apps.length>0).sort((a,b)=>a.priority-b.priority)
 readonly property bool active:entries.length>0
 readonly property bool islandActive:active && PrivacyPreferences.island
 readonly property bool controlCenterActive:active && PrivacyPreferences.controlCenter
 readonly property color indicatorColor:entries.length ? entries[0].color:'#ff9f0a'
 readonly property string summary:entries.map(entry=>entry.label+' · '+entry.apps.join(', ')).join('   •   ')
 property string captureSignature:""
 function _parse(text){
  let data=[];try{data=Array.isArray(text) ? text:JSON.parse(text)}catch(error){}
  AudioActivity.observe(data)
  const result=Capture.classify(data)
  const signature=JSON.stringify(result)
  if(signature===root.captureSignature)return
  root.captureSignature=signature
  detected=result.details;cameraApps=result.camera;micApps=result.mic;screenApps=result.screen;audioApps=result.audio
 }
 Process{
  id:monitor;running:true;command:['/nix/store/b5bpi6zfajzzrwwpgba2q6li3nnya4bs-python3-3.14.7/bin/python3',Quickshell.shellDir+'/tools/pipewire-watch.py']
  stdout:SplitParser{onRead:line=>{try{
   const event=JSON.parse(line)
   if(event.type==='state')root._parse(event.data)
   else if(event.type==='heartbeat')AudioActivity.fresh()
   else if(event.type==='unavailable'){root._parse('[]');AudioActivity.checked=false}
  }catch(error){console.warn('PipeWire metadata:',error)}}}
  onExited:{root._parse('[]');AudioActivity.checked=false;retry.restart()}
 }
 Timer{id:retry;interval:2000;onTriggered:{interval=Math.min(60000,interval*2);monitor.running=true}}
 Timer{interval:60000;running:monitor.running;onTriggered:retry.interval=2000}
}
