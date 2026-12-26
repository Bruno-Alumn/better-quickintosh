pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "SavedJson.js" as Saved
Singleton{
 id:root
 readonly property int displayNameLimit:32
 // On a first start: ~/.config/quickintosh/core is there now and can be watched.
 signal folderMade()
 property bool ready:false
 property bool locked:false
 property alias spaceOrder:adapter.spaceOrder
 property alias spaceAssignments:adapter.spaceAssignments
 property alias stageManager:adapter.stageManager
 property alias accessibility:adapter.accessibility
 property alias notifications:adapter.notifications
 property alias focus:adapter.focus
 property alias activity:adapter.activity
 property alias session:adapter.session
 property alias profile:adapter.profile
 property alias inputOverrides:adapter.inputOverrides
 property alias defaultApps:adapter.defaultApps
 property alias servers:adapter.servers
 property alias holidayRegion:adapter.holidayRegion
 property alias lastPage:adapter.lastPage
 function input(key,value){const next=Object.assign({},root.inputOverrides);if(value===null)delete next[key];else next[key]=value;root.inputOverrides=next}
 // Hyprland moved an option: keep what was chosen for it.
 function renamed(old,now){const value=root.inputOverrides[old];if(value===undefined)return;const next=Object.assign({},root.inputOverrides);delete next[old];if(next[now]===undefined)next[now]=value;root.inputOverrides=next}
 function canPreview(){return root.notifications.previews!=='never' && (root.notifications.previews!=='unlocked' || !root.locked)}
 function appRule(name){return root.notifications.rules.find(rule=>rule.app===name) || {app:name,allowed:true,banners:true}}
 function rule(name,key,value){const list=root.notifications.rules.slice(),index=list.findIndex(rule=>rule.app===name);const entry=Object.assign({},root.appRule(name));entry[key]=value;if(index<0)list.push(entry);else list[index]=entry;root.notifications.rules=list}
 // Use the existing compositor connection. A separate qs process per click
 // delays the switch and can deliver consecutive requests out of order.
 function requestStageManager(value) {
  if (!Hyprland.requestSocketPath) { stageManager.enabled = value; return }
  const action = "quickintosh:stage-manager-" + (value ? "enable" : "disable")
  Hyprland.dispatch(Hyprland.usingLua ? 'hl.dsp.global("' + action + '")' : "global " + action)
 }
 Timer{id:save;interval:150;onTriggered:root.store()}
 Component.onDestruction:if(save.running)root.store()
 property bool written:false
 readonly property var side:Saved.side(adapter,value=>value instanceof QtObject)
 function parsed(view){const raw=view.text();return raw && raw.trim() && !Saved.damaged(raw) ? JSON.parse(raw):null}
 function store(){
  // The other process may have saved a change of its own since; do not put its old value back.
  onDisk.reload();onDisk.waitForJob()
  const disk=root.parsed(onDisk)
  if(!disk)DamagedFile.keep(onDisk)
  root.side.merge(disk)
  root.written=true
  file.writeAdapter() // written when it returns (blockWrites), or the next one would take the old value for the other's change
  if(root.written)root.side.agree(disk)
 }
 FileView{id:onDisk;path:file.path;blockLoading:true;printErrors:false}
 // A notification from the previous write can arrive during a rapid
 // on/off sequence. Never reload that older value over a pending edit.
 Timer{id:reload;interval:100;onTriggered:{if(save.running)restart();else{file.reload();file.waitForJob()}}}
 FileView{
  id:file;path:Quickshell.env('HOME')+'/.config/quickintosh/core/settings-preferences.json';watchChanges:true;blockWrites:true
  onFileChanged:reload.restart()
  onSaveFailed:root.written=false
  onLoaded:{DamagedFile.keep(file);root.side.loaded(root.parsed(file));root.ready=true;root.renamed('misc:vfr','debug:vfr')}
  onLoadFailed:error=>{if(error===FileViewError.FileNotFound){root.ready=true;created=true;file.writeAdapter()}}
  // There was no folder to watch either: start again, or the other process is not heard until a restart.
  property bool created:false
  onSaved:if(created){created=false;watchChanges=false;watchChanges=true;root.folderMade()}
  onAdapterUpdated:if(root.ready)save.restart()
  JsonAdapter{
   id:adapter
   property string holidayRegion:'auto'
   property string lastPage:'general'
   property var inputOverrides:({})
   property var spaceOrder:[]
   property var spaceAssignments:({})
   property var defaultApps:({})
   property list<var> servers:[]
   property JsonObject profile:JsonObject{property string displayName:'';property string avatar:'';property bool hideSystemAvatar:false;property bool autoAppearance:false;property bool showLockNetwork:true}
   property JsonObject stageManager:JsonObject {
    property bool enabled:false
    property bool recents:true
    property bool together:false
    property bool desktopItems:true
   }
   property JsonObject accessibility:JsonObject{
    property bool reduceMotion:false
    property bool controllerNavigation:false
    property bool controllerCursor:false
    property bool controllerDelete:true
    property bool gamingAlerts:false
    property string gamingShortcuts:""
    property bool gamingBackdrop:true
    property string gamingHub:""
    property string gamingHubPhoto:""
    property bool gamingLogo:true
    property bool gamingOnline:false
    property bool gamingVideos:false
    property bool gamingOpening:true
    property bool gamingGuide:true
    property bool gamingLoop:false
    property int gamingPreviewDelay:1500
    property int gamingDensity:1
    property bool gamingPosters:true
    property bool gamingGallery:true
    property bool gameActivities:false
    property int gamingReplaySeconds:30
    property int gamingCaptureHeight:1080
    property int gamingCaptureFps:30
    property bool gamingCaptureAudio:false
    property string gamingPromptFamily:"auto"
    property string gamingKeyLang:"auto"
    property string gamingKeyLayout:"QWERTY"
    property bool gamingKeyLower:false
    property bool gamingAutoShift:false
    property bool gamingClock12:false
    property int gamingSafePercent:100
    property int gamingNoticeDuration:2800
    property int gamingNoticePosition:0
    property bool gamingNoticeDesktop:true
    property bool gamingNoticeContacts:true
    property bool gamingNoticeAwards:true
    property bool gamingNoticeTransfers:true
    property bool gamingCaptureTimer:false
    property bool gamingCaptureQuiet:true
    property string gamingCaptureDirectory:""
    property string gamingCaptureFolderId:""
    property string gamingMonitor:""
    property bool reduceTransparency:false
    property bool increaseContrast:false
    property real textScale:1
   }
   property JsonObject notifications:JsonObject{
    property string placement:'corner'
    property bool sounds:true
    property string sound:'rebound'
    property string soundFile:''
    property real soundVolume:0.6
    property bool callRingtoneEnabled:true
    property string callRingtone:'opening'
    property string callRingtoneFile:''
    property real callRingtoneVolume:0.6
    property bool banners:true
    property string previews:'always'
    property int duration:5000
    property list<var> rules:[]
    property list<var> appNames:[]
   }
   property JsonObject focus:JsonObject{
    property int profileVersion:0
    property bool autoDndSharing:false
    property string activeId:'dnd'
    property list<var> profiles:[
     {id:'dnd',name:'Do Not Disturb',appMode:'allow',apps:'',peopleMode:'allow',people:'',allowCritical:true,timeSensitive:false,schedule:false,start:'22:00',end:'07:00',days:[0,1,2,3,4,5,6],triggerApps:''},
     {id:'work',name:'Work',appMode:'allow',apps:'',peopleMode:'allow',people:'',allowCritical:true,timeSensitive:false,schedule:false,start:'09:00',end:'17:00',days:[1,2,3,4,5],triggerApps:''},
     {id:'personal',name:'Personal',appMode:'silence',apps:'',peopleMode:'allow',people:'',allowCritical:true,timeSensitive:false,schedule:false,start:'18:00',end:'22:00',days:[0,1,2,3,4,5,6],triggerApps:''},
     {id:'sleep',name:'Sleep',appMode:'allow',apps:'',peopleMode:'allow',people:'',allowCritical:true,timeSensitive:false,schedule:false,start:'22:00',end:'07:00',days:[0,1,2,3,4,5,6],triggerApps:''}
    ]
    property double endAt:0
    property bool schedule:false
    property string start:'22:00'
    property string end:'07:00'
    property list<var> days:[0,1,2,3,4,5,6]
    property bool allowCritical:true
   }
   property JsonObject activity:JsonObject{
    property bool enabled:false
    property bool paused:false
    property bool recordTitles:false
    property int retentionDays:90
    property int idleSeconds:120
    property var excludedApps:[]
    property var categories:({})
   }
   property JsonObject session:JsonObject{
    property string streamHideScope:"active"
    property real specialBackdropOpacity:0.2
    property bool specialBackdropBlur:true
    property bool autoLock:false
    property int lockAfter:600
    // Read by quickintosh-idled (seconds, 0 is never). autoLock and lockAfter are for mains power.
    property int batteryDim:180
    property int batteryLock:300
    property int batterySleep:900
    property int powerSleep:0
    property string savedAppearance:''
   }
  }
 }
}
