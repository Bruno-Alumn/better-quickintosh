pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.services as Native
import qs.rosa.services
import qs.components.glass
import "../island-shelf/ActivityPriority.js" as ActivityPriority
import "../island-shelf/StatsAlerts.js" as StatsAlerts
Singleton {
 id:root
 // Interactive Island work wins over speculative preparation of hidden panels.
 readonly property bool presentationBusy:Object.keys(IslandBus.expandedScreens).length>0 || basketOpen || ringOpen || selectionOpen || interactionCount>0 || menuCount>0
 property bool preparationHeld:false
 function syncPreparationPriority(){
  if(preparationHeld===presentationBusy)return
  preparationHeld=presentationBusy
  GlassPrewarm.activePanels=Math.max(0,GlassPrewarm.activePanels+(preparationHeld ? 1:-1))
 }
 onPresentationBusyChanged:syncPreparationPriority()
 Component.onCompleted:{
  syncPreparationPriority()
  workerReady=true
  syncWorker()
 }
 Component.onDestruction:if(preparationHeld)GlassPrewarm.activePanels=Math.max(0,GlassPrewarm.activePanels-1)

 readonly property string pythonExecutable:'/nix/store/2xls1fgrdvrdvg33swl8vv0q3nmk3cri-python3-3.14.7-env/bin/python3'
 // Settings loads this service too, to read and save preferences. Only the shell
 // claims the desktop duties: watching, polling, reminders and cleanup.
 property bool desktop:false
 property var statisticsOwners:({})
 property var statisticsReadouts:({})
 readonly property bool statisticsReadoutMonitoring:Object.keys(statisticsReadouts).length>0 && !IslandBus.locked && !Native.GameMode.enabled
 readonly property bool statisticsSampling:statisticsMonitoring || statisticsReadoutMonitoring
 readonly property bool statisticsNeedsGpu:statisticsMonitoring || Object.values(statisticsReadouts).some(value=>value===true)
 function watchStatisticsReadout(owner,on,needsGpu){const next=Object.assign({},statisticsReadouts);if(on)next[String(owner)]=needsGpu===true;else delete next[String(owner)];statisticsReadouts=next}
 property var statisticsAlertState:({})
 property bool statisticsWatchHeld:false
 property var statisticsGpu:({available:false,percent:null})
 readonly property bool statisticsMonitoring:Object.keys(statisticsOwners).length>0 && utilityPreferences.statsAlerts===true && !IslandBus.locked && !Native.GameMode.enabled && !Dnd.active
 function claimStatistics(owner){const next=Object.assign({},statisticsOwners);next[String(owner)]=true;statisticsOwners=next}
 function releaseStatistics(owner){const next=Object.assign({},statisticsOwners);delete next[String(owner)];statisticsOwners=next}
 function syncStatistics(){
  if(statisticsWatchHeld!==statisticsSampling){statisticsWatchHeld=statisticsSampling;Native.ResourcesState.watch(statisticsWatchHeld)}
 }
 onStatisticsMonitoringChanged:{statisticsAlertState={};syncStatistics()}
 onStatisticsSamplingChanged:syncStatistics()
 function statisticsTick(){
  const resources=Native.ResourcesState
  const result=StatsAlerts.step(statisticsAlertState,{cpu:resources.cpuHistory.length ? resources.cpuPercent:null,memory:resources.memoryTotalGb>0 ? resources.memoryPercent:null,gpu:statisticsGpu.available ? statisticsGpu.percent:null,disk:resources.storageTotalGb>0 ? resources.storagePercent:null,temperature:resources.cpuTempAvailable ? resources.cpuTempC:null},Date.now(),statisticsMonitoring)
  statisticsAlertState=result.state
  const titles={cpu:I18n.tr('CPU is busy'),memory:I18n.tr('Memory usage is high'),gpu:I18n.tr('GPU is busy'),disk:I18n.tr('Disk is nearly full'),temperature:I18n.tr('CPU temperature is high')}
  for(const event of result.events)send({action:'activity',activity:{id:'stats-alert-'+event.key,kind:'systemStats',title:titles[event.key],subtitle:I18n.tr('Above %1 for two minutes').arg(event.threshold+(event.key==='temperature' ? '°C':'%')),value:Math.round(event.value)+(event.key==='temperature' ? '°C':'%'),color:'#9d9aff',ttl:15}})
 }
 Timer{interval:2000;repeat:true;running:root.statisticsSampling;onTriggered:{if(root.statisticsMonitoring)root.statisticsTick();if(root.statisticsNeedsGpu && !statisticsProbe.running)statisticsProbe.running=true}}
 Process{id:statisticsProbe;command:[root.pythonExecutable,Quickshell.shellPath('island-shelf/gpu_stats.py')];stdout:StdioCollector{onStreamFinished:{try{root.statisticsGpu=JSON.parse(text)}catch(_){root.statisticsGpu={available:false,percent:null}}}}}

 // Desktop ownership is shared across outputs, so monitoring has one process.
 readonly property bool batteryMonitoring:Object.keys(statisticsOwners).length>0 && utilityPreferences.batteryAlerts===true && !IslandBus.locked && !Native.GameMode.enabled && !Dnd.active
 function pollBatteries(){if(batteryMonitoring && !batteryProbe.running)batteryProbe.running=true}
 onBatteryMonitoringChanged:pollBatteries()
 Timer{interval:30000;repeat:true;running:root.batteryMonitoring;onTriggered:root.pollBatteries()}
 Process{id:batteryProbe;stdinEnabled:true;command:[root.pythonExecutable,Quickshell.shellPath('island-shelf/battery_backend.py'),'--monitor']
  stdout:SplitParser{onRead:line=>{try{const result=JSON.parse(line);if(!root.batteryMonitoring){batteryProbe.write('reject\n');return}for(const event of result.alerts || [])root.send({action:'activity',activity:{id:event.id,kind:'deviceBattery',title:I18n.tr('%1 battery is low').arg(event.name),subtitle:I18n.tr('Below %1%').arg(event.threshold),value:event.percent+'%',color:'#ff9f0a',ttl:15}});batteryProbe.write('accept\n')}catch(_){batteryProbe.write('reject\n')}}}
 }

 readonly property bool lowBatteryMaterial:IslandConfig.s('shelfLowBatteryBlack') && Power.low && !Power.plugged
 readonly property double awakeUntil:Native.KeepAwake.until
 readonly property bool awakeActive:Native.KeepAwake.enabled
 readonly property string awakeError:Native.KeepAwake.error
 function keepAwake(minutes){Native.KeepAwake.start(minutes)}
 property string selectionText:''
 property string selectionError:''
 property point selectionPosition:Qt.point(0,0)
 property bool selectionOpen:false
 property bool selectionHovered:false
 function clearSelection(){selectionOpen=false;selectionText=''}
 Process{id:selectionWatch;onStarted:root.selectionError='';command:['wl-paste','--primary','--type','text','--watch',root.pythonExecutable,Quickshell.shellPath('island-shelf/selection_bridge.py')];running:root.desktop && root.utilityPreferences.selectionActionsEnabled===true && !IslandBus.locked && !Native.GameMode.quickGaming
  stdout:SplitParser{onRead:line=>{try{const e=JSON.parse(line);root.selectionText=e.text;if(!e.text.trim())root.clearSelection();else selectionQuiet.restart()}catch(_){}}}
  onExited:code=>{if(code!==0 && root.desktopTasks && root.utilityPreferences.selectionActionsEnabled)root.selectionError=I18n.tr('Primary selection is unavailable on this session.')}
 }
 Timer{id:selectionQuiet;interval:160;onTriggered:{if(root.selectionText && !selectionLocate.running)selectionLocate.running=true}}
 Process{id:selectionLocate;command:['hyprctl','cursorpos','-j'];stdout:StdioCollector{onStreamFinished:{try{const p=JSON.parse(text);root.selectionPosition=Qt.point(p.x,p.y);root.selectionOpen=!!root.selectionText && !IslandBus.locked}catch(_){}}}}
 property double ringPressedAt:0
 property bool ringArmed:false
 property bool ringRequested:false
 property bool ringOpen:false
 property point ringPosition:Qt.point(960,540)
 property int ringSelected:-1
 readonly property var ringCatalogue:[
  {key:'shotArea',title:I18n.tr('Area'),capture:'region',vector:'island-shelf/icons/ring/area.svg'},
  {key:'shotWindow',title:I18n.tr('Window'),capture:'window',vector:'island-shelf/icons/ring/app-window.svg'},
  {key:'shotFull',title:I18n.tr('Fullscreen'),capture:'fullscreen',vector:'island-shelf/icons/ring/fullscreen.svg'},
  {key:'shotScroll',title:I18n.tr('Scrolling'),capture:'scroll',vector:'island-shelf/icons/ring/scroll.svg'},
  {key:'shotElement',title:I18n.tr('Element'),capture:'element',vector:'island-shelf/icons/ring/scan.svg'},
  {key:'shotColor',title:I18n.tr('Color picker'),capture:'color',vector:'island-shelf/icons/ring/pipette.svg'},
  {key:'spotlight',title:I18n.tr('Spotlight'),icon:'search',ipc:'spotlight'},
  {key:'files',title:I18n.tr('Files'),icon:'inbox',page:6},
  {key:'clipboard',title:I18n.tr('Clipboard'),icon:'clipboard',page:7},
  {key:'media',title:I18n.tr('Now Playing'),icon:'music',page:3},
  {key:'transcribe',title:I18n.tr('Voice Transcription'),icon:'mic',widget:'transcribe'},
  {key:'calculator',title:I18n.tr('Calculator'),icon:'calculator',widget:'calculator'},
  {key:'emoji',title:I18n.tr('Emoji Picker'),icon:'emoji-face',ipc:'emoji'},
  {key:'settings',title:I18n.tr('Settings'),icon:'settings',ipc:'settings'},
  {key:'terminal',title:I18n.tr('Terminal'),icon:'terminal',widget:'terminal'},
  {key:'focus',title:I18n.tr('Focus'),icon:'clock',widget:'focus'},
  {key:'notes',title:I18n.tr('Notes'),icon:'edit-3',widget:'notes'},
  {key:'weather',title:I18n.tr('Weather'),icon:'cloud',page:1},
  {key:'audio',title:I18n.tr('Audio Control'),icon:'volume-2',page:10},
  {key:'storage',title:I18n.tr('Storage'),icon:'hard-drive',page:14},
  {key:'calendar',title:I18n.tr('Calendar'),icon:'calender',widget:'calendar'},
  {key:'notifications',title:I18n.tr('Notifications'),icon:'bell',page:4},
  {key:'awake',title:I18n.tr('Stay Awake'),icon:'coffee',page:12},
  {key:'camera',title:I18n.tr('Camera'),icon:'camera',page:5},
  {key:'queue',title:I18n.tr('Playing Next'),icon:'list',widget:'queue'},
  {key:'selection',title:I18n.tr('Selection Actions'),icon:'copy',widget:'selection'},
  {key:'developer',title:I18n.tr('Developer Tools'),icon:'developer-code',widget:'developer'},
  {key:'teleprompter',title:I18n.tr('Teleprompter'),icon:'teleprompter-display',widget:'teleprompter'},
  {key:'vault',title:I18n.tr('Obsidian Vault'),icon:'notes-vault',widget:'vault'},
  {key:'breather',title:I18n.tr('Break Reminders'),icon:'breather-wind',widget:'breather'},
  {key:'magnify',title:I18n.tr('Magnify'),icon:'search',capture:'magnify'},
  {key:'textCapture',title:I18n.tr('Text Capture'),icon:'file-text',capture:'ocrReview'}]
 readonly property var ringKeys:{const saved=utilityPreferences.ringActions || [];return ringCatalogue.slice(0,18).map((a,i)=>ringCatalogue.some(v=>v.key===saved[i]) ? saved[i]:a.key)}
 signal detailRequested(string key)
 function openDetail(key){detailRequested(key);reveal(13)}
 function ringAction(index){return ringCatalogue.find(a=>a.key===ringKeys[index]) || ringCatalogue[0]}
 function dismissRing(){ringRequested=false;ringOpen=false;ringArmed=false;ringSelected=-1}
 function showRing(){
  if(IslandBus.locked)return
  if(ringRequested){dismissRing();return}
  ringPressedAt=Date.now()
  ringRequested=true;ringArmed=false;ringSelected=-1
  if(!ringLocate.running)ringLocate.running=true
 }
 function releaseRing(){
  if(!ringRequested)return
  if(!ringArmed && Date.now()-ringPressedAt<320)return
  activateRing(ringSelected)
 }
 function activateRing(index){
  const valid=ringOpen && !IslandBus.locked && index>=0 && index<(utilityPreferences.ringCount || 1)*6
  dismissRing()
  if(!valid)return
  const action=ringAction(index)
  if(action.capture)Qt.callLater(()=>{
   if(!IslandBus.locked && !root.ringRequested && !Native.CaptureState.opened)Native.CaptureState.open(action.capture)
  })
  else if(action.ipc)Quickshell.execDetached(['quickintosh','ipc','call','rice',action.ipc])
  else if(action.command)Quickshell.execDetached([action.command])
  else if(action.widget)openDetail(action.widget)
  else reveal(action.page)
 }
 Process{id:ringLocate;command:['hyprctl','cursorpos','-j'];stdout:StdioCollector{onStreamFinished:{try{const p=JSON.parse(text);root.ringPosition=Qt.point(p.x,p.y)}catch(_){root.ringPosition=Qt.point(960,540)}root.ringOpen=root.ringRequested}}}
 IpcHandler{target:'actionRing';function show():void{root.showRing()}function release():void{root.releaseRing()}function close():void{root.dismissRing()}function settings():void{root.openDetail('ring')}function status():string{return JSON.stringify({open:root.ringOpen,rings:root.utilityPreferences.ringCount || 1,selected:root.ringSelected})}}
 property point basketPosition:Qt.point(0,0)
 property bool basketOpen:false
 readonly property bool trayShakeEnabled:IslandConfig.s('trayShakeEnabled')!==false
 Connections{target:Hyprland;enabled:root.desktop;function onRawEvent(event){if(event.name==='configreloaded'){Quickshell.execDetached([root.pythonExecutable,Quickshell.shellPath('island-shelf/ensure_ring_shortcut.py')]);return}if(event.name==="quickintosh-drag-end"){basketDismiss.restart();return}if(event.name!=="quickintosh-drag-shake" || !root.trayShakeEnabled || IslandBus.locked)return;const point=event.data.split(",");root.basketPosition=Qt.point(Number(point[0]),Number(point[1]));root.basketOpen=true}}
 Timer{id:basketDismiss;interval:300;onTriggered:root.basketOpen=false}
 property bool transformOpen:false
 property var transformPaths:[]
 property string transformOperation:'compress'
 property var vaultInfo:({})
 property var vaultDraft:null
 signal failed()
 signal vaultNote(string name,string text,string modified)
 signal vaultUpdate(string name,string text,string modified)
 property var breakState:({counts:{},goals:{},remaining:{},pending:''})
 property string shownBreak:''
 readonly property bool breakCapture:desktop && !Native.GameMode.quickGaming && (VoiceCalls.active || Native.MediaCaptureState.detected.some(entry=>['mic','camera'].includes(entry.kind)))
 function updateBreaks(operation,kind){if(!root.desktop || Native.GameMode.quickGaming || !root.ready)return;root.send({action:'breather',operation:operation || 'tick',kind:kind || '',locked:IslandBus.locked,capturing:root.breakCapture,idle:breakIdle.isIdle,quiet:Dnd.active})}
 IdleMonitor{id:breakIdle;enabled:root.desktop && !Native.GameMode.quickGaming && root.utilityPreferences.breaksEnabled===true;timeout:20;respectInhibitors:false;onIsIdleChanged:root.updateBreaks()}
 readonly property bool breakQuiet:Dnd.active
 onBreakQuietChanged:root.updateBreaks()
 onBreakCaptureChanged:root.updateBreaks()
 Timer{interval:1000;repeat:true;running:root.desktop && !Native.GameMode.quickGaming && root.ready && root.breakState.pending==='eyes';onTriggered:root.updateBreaks()}
 Timer{interval:15000;repeat:true;running:root.desktop && !Native.GameMode.quickGaming && root.ready && root.utilityPreferences.breaksEnabled===true && root.breakState.pending!=='eyes';onTriggered:root.updateBreaks()}
 function consumeBreaks(value){
  root.breakState=value
  const next=value.pending || ''
  if(!next){if(root.shownBreak)root.send({action:'activity',activity:{id:'break-reminder',remove:true}});root.shownBreak='';return}
  if(root.shownBreak===next)return
  root.shownBreak=next
  const titles={eyes:I18n.tr('Rest your eyes'),stretch:I18n.tr('Time for a stretch'),water:I18n.tr('A glass of water')}
  const descriptions={eyes:I18n.tr('Look twenty feet away for twenty seconds.'),stretch:I18n.tr('Stand up and move gently.'),water:I18n.tr('Keep water nearby and take a sip.')}
  root.send({action:'activity',activity:{id:'break-reminder',kind:'breather',title:titles[next],subtitle:descriptions[next],value:I18n.tr('Take a break'),color:'#64d2ff',ttl:90}})
 }
 readonly property var widgetPriority:['media','weather','calendar','focus','notes','files','clipboard','audio','notifications','performance','queue','camera','storage','awake','calculator','emoji','spotlight','applications','transcribe','terminal','vault','developer','breather','teleprompter','ring','selection','jobs','activities','settings',"keys","openrouter","aiStats","plane","stocks","sales"]
 function orderWidgets(items){const recent=utilityPreferences.widgetRecent || [];return items.slice().sort((a,b)=>{const x=recent.indexOf(a.key),y=recent.indexOf(b.key);if(x>=0 || y>=0)return x<0 ? 1:y<0 ? -1:x-y;return widgetPriority.indexOf(a.key)-widgetPriority.indexOf(b.key)})}
 function useWidget(key){const recent=[key].concat((utilityPreferences.widgetRecent || []).filter(k=>k!==key)).slice(0,40);utilityPreferences=Object.assign({},utilityPreferences,{widgetRecent:recent});send({action:'utilityPreferences',values:{widgetRecent:recent}})}
 function beginEditing(){reveal(0);editing=true}
 property var utilityPreferences:({})
 property string translationText:""
 property var capabilities:({})
 property var installedApps:[]
 property var queueObservers:({})
 function watchQueue(id,player,enabled) {
  const next=Object.assign({},queueObservers)
  if(enabled)next[id]=player
  else delete next[id]
  queueObservers=next
  // A new worker will subscribe once its ready event arrives.
  if(ready) subscribeQueue(player)
 }
 function subscribeQueue(player) {
  const players=Object.values(queueObservers)
  const selected=players.find(p=>p===player) || players[0] || ''
  send({action:'queueWatch',player:selected,enabled:!!selected})
 }
 property bool queueReordering:false
 property string queueMoveError:""
 function moveQueue(player,id,anchor,position,revision){if(queueReordering)return;queueMoveError="";queueReordering=true;send({action:'queueAction',operation:'move',player:player,id:id,anchor:anchor,position:position,revision:revision})}
 property var queueData:({player:'',items:[],supported:false})
 property var appJobEvent:({})
 property var appPendingEvent:null
 readonly property bool appBusy:(appJob.running && appJobEvent.action==='uninstall') || appPendingEvent?.action==='uninstall'
 property var appDataReview:({})
 property var cleanupReview:({items:[]})
 property var cleanupEvent:({})
 property string cleanupError:''
 property var cleanupSchedule:({enabled:false,paths:[],next:0})
 readonly property bool cleanupBusy:cleanupJob.running
 signal cleanupFinished(var result)
 function reviewCleanup(projects=[]){if(cleanupBusy)return;cleanupReview=({items:[]});cleanupError='';cleanupEvent={action:'cleanupReview',projects:projects};cleanupJob.running=true}
 function applyCleanup(paths){if(cleanupBusy || !paths.length)return;cleanupError='';cleanupEvent={action:'cleanupApply',confirmed:true,token:cleanupReview.token,paths:paths};cleanupJob.running=true}
 function scheduleCleanup(enabled,paths){if(cleanupBusy)return;cleanupError='';cleanupEvent={action:'cleanupSchedule',enabled:enabled,confirmed:true,token:cleanupReview.token,paths:paths};cleanupJob.running=true}
 function pollCleanup(){if(cleanupBusy || !desktopTasks)return;cleanupEvent={action:'cleanupTick'};cleanupJob.running=true}
 Timer{interval:60000;repeat:true;running:root.ready && root.desktopTasks && root.cleanupSchedule.enabled;onTriggered:root.pollCleanup()}
 Timer{interval:1500;running:root.desktopTasks;onTriggered:root.pollCleanup()}
 signal applicationSuggested(string id)
 property var storageInfo:({total:0,used:0,free:0,cache:0})
 property bool fileBusy:false
 readonly property bool busy:fileBusy || transformJob.running
 property var transformPresets:[]
 property var jobEvent:({})
 property bool jobCancelled:false
 property var lastTransform:({})
 property bool trayOpen:false
 property bool editing:false
 property var editorOwners:({})
 property int interactionCount:0
 property int menuCount:0
 readonly property bool holdOpen:editing || Object.keys(editorOwners).length>0 || interactionCount>0
 function setEditor(owner,on){const next=Object.assign({},editorOwners);if(on)next[owner]=true;else delete next[owner];editorOwners=next}
 function interaction(on){interactionCount=Math.max(0,interactionCount+(on ? 1:-1))}
 property var playerSurfaces:({})
 property var playerAnchor:null
 function publishPlayerSurface(screen,geometry){
  if(JSON.stringify(playerSurfaces[screen] || null)===JSON.stringify(geometry))return
  const next=Object.assign({},playerSurfaces);if(geometry)next[screen]=geometry;else delete next[screen];playerSurfaces=next
  if(playerOpen && playerAnchor?.screen===screen && geometry)playerAnchor=geometry
 }
 function preparePlayer(screen){
  playerAnchor=playerSurfaces[screen] || Object.values(playerSurfaces)[0] || null
 }
 function togglePlayer(screen){if(!playerOpen)preparePlayer(screen);playerOpen=!playerOpen}
 property bool playerOpen:false
 property var filePreviews:({})
 property var items:[]
 property var clips:[]
 FileView {
  path:Quickshell.env("HOME")+"/.local/state/quickintosh/island-shelf/clipboard-meta.json"
  watchChanges:root.desktop && root.clips.length>0
  onFileChanged:if(root.desktop && root.clips.length)root.send({action:"clipboard"})
 }
 property var activities:[]
 readonly property var primaryActivity:ActivityPriority.choose(activities)
 // Opening the music queue may wake the shared worker during a game.
 // Keep unrelated desktop polling suspended until the desktop returns.
 readonly property bool desktopTasks: desktop && !Native.GameMode.quickGaming && !IslandBus.locked
 property bool marketMonitoring:false
 property int marketPollSeconds:300
 property string marketJobAction:'configuration'
 property bool marketConfigPending:false
 property bool marketQueryAfterConfig:false
 property var marketData:({})
 signal marketUpdated(var data)
 function consumeMarketData(data){
  marketMonitoring=data.monitoring===true;marketData=data;marketUpdated(data)
  if(IslandBus.locked)return
  for(const activity of data.activities || [])send({action:'activity',activity:activity})
 }
 function reloadMarketMonitoring(){
  if(marketWorker.running){marketConfigPending=true;return}
  marketJobAction='configuration';marketWorker.running=true
 }
 function pollMarket(){if(marketMonitoring && desktopTasks && !marketWorker.running){marketJobAction='query';marketWorker.running=true}}
 Timer{id:marketStart;interval:3000;onTriggered:root.pollMarket()}
 Timer{interval:1;running:root.desktopTasks;onTriggered:root.reloadMarketMonitoring()}
 Timer{interval:root.marketPollSeconds*1000;repeat:true;running:root.marketMonitoring && root.desktopTasks;onTriggered:root.pollMarket()}
 Process{
  id:marketWorker;stdinEnabled:true;command:[root.pythonExecutable,Quickshell.shellPath('island-shelf/dashboard_tools.py')]
  onStarted:write(JSON.stringify({tool:'stocks',action:root.marketJobAction})+'\n')
  stdout:StdioCollector{onStreamFinished:{try{
   const data=JSON.parse(text)
   if(data.configuration!==undefined){root.marketMonitoring=data.monitoring===true;root.marketPollSeconds=Math.max(60,data.configuration.refreshSeconds || 300);root.marketQueryAfterConfig=root.marketMonitoring;if(!root.marketMonitoring)root.send({action:'activity',activity:{id:'stock-ticker',remove:true}})}
   else if(!data.error){root.marketMonitoring=data.monitoring===true;root.consumeMarketData(data)}
  }catch(_){}}}
  onExited:{if(root.marketConfigPending){root.marketConfigPending=false;Qt.callLater(root.reloadMarketMonitoring)}else if(root.marketQueryAfterConfig){root.marketQueryAfterConfig=false;marketStart.restart()}}
 }

 property bool salesMonitoring:false
 property int salesPollSeconds:300
 property string salesJobAction:'configuration'
 property bool salesConfigPending:false
 property bool salesQueryAfterConfig:false
 property var salesData:({})
 readonly property bool salesScreenSharing:desktop && (MediaCaptureState.detected || []).some(entry=>entry.kind==='screen')
 signal salesUpdated(var data)
 function consumeSalesData(data){
  salesMonitoring=data.monitoring===true;salesData=data;salesUpdated(data)
  const hidden=IslandBus.locked || data.hideAmounts===true || (data.hideWhileSharing!==false && salesScreenSharing)
  if(hidden){send({action:'activity',activity:{id:'sales-ticker',remove:true}});return}
  for(const activity of data.activities || [])send({action:'activity',activity:activity})
 }
 onSalesScreenSharingChanged:{
  if(salesScreenSharing && salesData.hideWhileSharing!==false){
   for(const activity of activities.filter(a=>a.id==='sales-ticker' || String(a.id).startsWith('sale-event-')))send({action:'activity',activity:{id:activity.id,remove:true}})
  }else if(!salesScreenSharing && salesMonitoring)Qt.callLater(root.pollSales)
 }
 function reloadSalesMonitoring(){
  if(salesWorker.running){salesConfigPending=true;return}
  salesJobAction='configuration';salesWorker.running=true
 }
 function pollSales(){if(salesMonitoring && desktopTasks && !salesWorker.running){salesJobAction='query';salesWorker.running=true}}
 Timer{id:salesStart;interval:3500;onTriggered:root.pollSales()}
 Timer{interval:1;running:root.desktopTasks;onTriggered:root.reloadSalesMonitoring()}
 Timer{interval:root.salesPollSeconds*1000;repeat:true;running:root.salesMonitoring && root.desktopTasks;onTriggered:root.pollSales()}
 Process{
  id:salesWorker;stdinEnabled:true;command:[root.pythonExecutable,Quickshell.shellPath('island-shelf/dashboard_tools.py')]
  onStarted:write(JSON.stringify({tool:'sales',action:root.salesJobAction})+'\n')
  stdout:StdioCollector{onStreamFinished:{try{
   const data=JSON.parse(text)
   if(data.configuration!==undefined){root.salesMonitoring=data.monitoring===true;root.salesPollSeconds=Math.max(60,data.configuration.refreshSeconds || 300);root.salesQueryAfterConfig=root.salesMonitoring;if(!root.salesMonitoring)root.send({action:'activity',activity:{id:'sales-ticker',remove:true}})}
   else if(!data.error)root.consumeSalesData(data)
  }catch(_){}}}
  onExited:{if(root.salesConfigPending){root.salesConfigPending=false;Qt.callLater(root.reloadSalesMonitoring)}else if(root.salesQueryAfterConfig){root.salesQueryAfterConfig=false;salesStart.restart()}}
 }
 readonly property bool aiReceiptBusy:aiReceiptWorker.running
 property bool aiReceiptEnabled:false
 property string aiReceiptAction:'configuration'
 property bool aiReceiptReloadPending:false
 property string aiReceiptError:''
 function reloadAiReceipts(){if(aiReceiptWorker.running){aiReceiptReloadPending=true;return}aiReceiptAction='configuration';aiReceiptWorker.running=true}
 function pollAiReceipt(){if(aiReceiptEnabled && desktopTasks && !aiReceiptWorker.running){aiReceiptAction='dueReceipt';aiReceiptWorker.running=true}}
 Timer{interval:1;running:root.desktopTasks;onTriggered:root.reloadAiReceipts()}
 Timer{interval:60000;repeat:true;running:root.aiReceiptEnabled && root.desktopTasks;onTriggered:root.pollAiReceipt()}
 Process{id:aiReceiptWorker;stdinEnabled:true;command:[root.pythonExecutable,Quickshell.shellPath('island-shelf/dashboard_tools.py')]
  onStarted:write(JSON.stringify({tool:'aiStats',action:root.aiReceiptAction})+'\n')
  stdout:StdioCollector{onStreamFinished:{try{const data=JSON.parse(text);root.aiReceiptError=data.error || '';if(data.configuration!==undefined)root.aiReceiptEnabled=data.configuration.notifyReceipt===true;else if(data.receiptReady && data.activity && !IslandBus.locked)root.send({action:'activity',activity:data.activity})}catch(_){root.aiReceiptError=I18n.tr('The daily receipt returned an invalid response.')}}}
  onExited:if(root.aiReceiptReloadPending){root.aiReceiptReloadPending=false;Qt.callLater(root.reloadAiReceipts)}
 }
 property double now:Date.now()
 property bool noticeError:false
 property string notice:''
 property bool ready:false
 property var pending:[]
 property int openPage:0
 Connections{target:IslandBus;function onLockedChanged(){root.updateBreaks();if(IslandBus.locked){root.clearSelection();root.playerOpen=false;root.dismissRing();root.trayOpen=false;root.basketOpen=false;root.editing=false;root.editorOwners=({});root.interactionCount=0;root.menuCount=0}}}
 signal jobHistory(var data)
 signal developerResult(string text,string error)
 signal closeRequested()
 signal reveal(int page)
 function send(event){if(['applicationData','uninstall'].includes(event.action)){if(appJob.running){if(appPendingEvent?.action!=='uninstall')appPendingEvent=event}else{appJobEvent=event;appJob.running=true}return}if(event.action==='archive' || event.action==='unzip')event=Object.assign({},event,{action:'transform',operation:event.action==='archive' ? 'zip':'unzip'});if(event.action==='transform'){if(transformJob.running)return;jobEvent=event;jobCancelled=false;notice='';noticeError=false;transformJob.running=true;return}if(ready)worker.write(JSON.stringify(event)+'\n');else pending=pending.concat([event])}
 function add(urls){send({action:'add',paths:Array.from(urls).map(String)})}
 // The music sheet and the Island share a single provider. Allow the
 // previous view to release its subscription before retiring the process.
 readonly property bool needsWorker: (!Native.GameMode.quickGaming && IslandConfig.s('enabled')) ||
     Object.keys(queueObservers).length>0 || fileBusy || queueReordering
 property bool workerReady:false
 onNeedsWorkerChanged: if (workerReady) syncWorker()
 function syncWorker() {
  if (needsWorker) {
   retireWorker.stop()
   retry.stop()
   if (!worker.running) worker.running=true
  } else retireWorker.restart()
 }
 Timer {
  id:retireWorker
  interval:600
  onTriggered:if (!root.needsWorker) worker.running=false
 }
 Process {
  id:worker;command:['/nix/store/2xls1fgrdvrdvg33swl8vv0q3nmk3cri-python3-3.14.7-env/bin/python3',Quickshell.shellPath('island-shelf/backend.py')];stdinEnabled:true
  stdout:SplitParser {onRead:data=>{try{
   const e=JSON.parse(data)
   if(e.type==='ready'){root.ready=true;root.capabilities=e.capabilities || ({});root.items=e.items;for(const p of root.pending)worker.write(JSON.stringify(p)+'\n');root.pending=[];if(Object.keys(root.queueObservers).length)root.subscribeQueue('');root.send({action:'utilityPreferences'})}
   else if(e.type==='tray'){if(JSON.stringify(root.items)!==JSON.stringify(e.items))root.items=e.items}
   else if(e.type==='clipboard'){if(JSON.stringify(root.clips)!==JSON.stringify(e.items))root.clips=e.items}
   else if(e.type==='preview'){const next=Object.assign({},root.filePreviews);next[e.path]=e.preview;root.filePreviews=next}
   else if(e.type==='renamed'){root.items=e.items;root.transformPaths=root.transformPaths.map(p=>{const i=e.before.indexOf(p);return i>=0 ? e.after[i]:p})}
   else if(e.type==='vault')root.vaultInfo=e
   else if(e.type==='vaultNote'){
    const draft=root.vaultDraft // saved while its editor was closed
    if(draft && draft.name===e.name && draft.sent===e.text)root.vaultDraft=draft.text===e.text ? null:Object.assign({},draft,{modified:e.modified})
    root.vaultNote(e.name,e.text,e.modified)
   }
   else if(e.type==='vaultUpdate')root.vaultUpdate(e.name,e.text,e.modified)
   else if(e.type==='utilityPreferences'){root.utilityPreferences=e.values;if(!e.values.selectionActionsEnabled)root.clearSelection();root.updateBreaks()}
   else if(e.type==='breather')root.consumeBreaks(e)
   else if(e.type==='developerResult')root.developerResult(e.text,e.error)
   else if(e.type==='activities')root.activities=e.items
   else if(e.type==='storage')root.storageInfo=e
   else if(e.type==='applications'){root.installedApps=e.items;if(e.suggested)root.applicationSuggested(e.suggested)}
   else if(e.type==='jobHistory')root.jobHistory(e)
   else if(e.type==='queue')root.queueData=e
   else if(e.type==='queueMovePending')root.queueReordering=true
   else if(e.type==='queueMoveDone'){root.queueMoveError=e.error || '';root.queueReordering=false;if(e.error){root.noticeError=true;root.notice=e.error}}
   else if(e.type==='applicationData')root.appDataReview=e
   else if(e.type==='busy')root.fileBusy=e.value
   else if(e.type==='presets')root.transformPresets=e.items
   else if(e.type==='error'){root.noticeError=true;root.notice=e.message;root.failed()}
  }catch(_) {}}}
  onExited:{
   root.ready=false
   root.failed()
   root.queueReordering=false
   root.fileBusy=false
   root.queueData=({player:'',items:[],supported:false})
   if(root.needsWorker) retry.restart()
  }
 }
 function cancelTransform(){if(transformJob.running){jobCancelled=true;transformJob.running=false;notice=I18n.tr('Transformation cancelled')}}
 Process{id:cleanupJob;command:[root.pythonExecutable,Quickshell.shellPath('island-shelf/backend.py'),'--application-job'];stdinEnabled:true
  onStarted:write(JSON.stringify(root.cleanupEvent)+'\n')
  stdout:SplitParser{onRead:line=>{try{const e=JSON.parse(line);if(e.type==='cleanupReview')root.cleanupReview=e;else if(e.type==='cleanupSchedule')root.cleanupSchedule=e;else if(e.type==='cleanupDone'){root.cleanupReview=({items:[]});root.cleanupFinished(e);root.send({action:'storage'})}else if(e.type==='error')root.cleanupError=e.message}catch(_){root.cleanupError=I18n.tr('Cleanup could not finish')}}}
  onExited:code=>{if(code!==0 && !root.cleanupError)root.cleanupError=I18n.tr('Cleanup could not finish')}
 }
 Process{id:appJob;command:[root.pythonExecutable,Quickshell.shellPath('island-shelf/backend.py'),'--application-job'];stdinEnabled:true
  onStarted:write(JSON.stringify(root.appJobEvent)+'\n')
  stdout:SplitParser{onRead:line=>{try{const e=JSON.parse(line);if(e.type==='applications'){root.installedApps=e.items;root.noticeError=false;root.notice=I18n.tr('Application removed')}else if(e.type==='applicationData')root.appDataReview=e;else if(e.type==='error'){root.noticeError=true;root.notice=e.message}}catch(_){}}}
  onExited:{if(root.appPendingEvent){root.appJobEvent=root.appPendingEvent;root.appPendingEvent=null;Qt.callLater(()=>appJob.running=true)}}
 }
 Process{
  id:transformJob;command:['/nix/store/2xls1fgrdvrdvg33swl8vv0q3nmk3cri-python3-3.14.7-env/bin/python3',Quickshell.shellPath('island-shelf/backend.py'),'--transform-job'];stdinEnabled:true
  onStarted:write(JSON.stringify(root.jobEvent)+'\n')
  stdout:SplitParser{onRead:data=>{try{const e=JSON.parse(data);if(e.type==='transformDone'){root.lastTransform=e;root.noticeError=false;root.send({action:'add',paths:e.paths});root.notice=I18n.plural('%1 file ready','%1 files ready',e.paths.length).arg(e.paths.length)}else if(e.type==='error' && !root.jobCancelled){root.noticeError=true;root.notice=e.message}}catch(_){}}}
  onExited:code=>{if(code!==0 && !root.jobCancelled && !root.notice)root.notice=I18n.tr('Transformation could not finish')}
 }
 IpcHandler{target:'shelf'
  function addFiles(encoded:string):string{try{root.add(JSON.parse(Qt.atob(encoded)));root.reveal(6);return 'queued'}catch(_){return 'invalid'}}
  function addFloatingFiles(encoded:string):string{try{root.add(JSON.parse(Qt.atob(encoded)));root.trayOpen=true;return 'queued'}catch(_){return 'invalid'}}
  function close():void{root.closeRequested()}
  function open(page:int):void{if(IslandBus.locked)return;root.reveal(Math.max(0,Math.min(14,page)))}
  function activity(encoded:string):string{try{root.send({action:'activity',activity:JSON.parse(encoded)});return 'queued'}catch(_){return 'invalid'}}
  function queueStatus():string{return JSON.stringify({player:root.queueData.player || '',supported:root.queueData.supported===true,provider:root.queueData.provider || 'mpris',tracks:(root.queueData.items || []).length,reorderable:root.queueData.reorderable===true,reordering:root.queueReordering,error:root.queueMoveError,revision:root.queueData.revision || '',head:(root.queueData.items || []).slice(0,5).map(row=>row.id)})}
  function refreshQueue(player:string):void{root.send({action:'queueWatch',player:player,enabled:true})}
  function reorderQueue(from:int,to:int):string{
   const rows=root.queueData.items || []
   if(IslandBus.locked || root.queueReordering || !root.queueData.reorderable)return 'unavailable'
   if(from<0 || to<0 || from>=rows.length || to>=rows.length || from===to)return 'invalid'
   root.moveQueue(root.queueData.player,rows[from].id,rows[to].id,from<to ? 'after':'before',String(root.queueData.revision || ''));return 'queued'
  }
  function status():string{return JSON.stringify({ready:root.ready,files:root.items.length,activities:root.activities.length})}
 }
 function tickActivities(timestamp) {
  now = timestamp
  // Keep the list identity while every activity is still valid. The clock
  // remains live for Stay Awake even with an empty activity list.
  for (const activity of activities) {
   if (!(activity.expires * 1000 > timestamp)) {
    activities = activities.filter(item => item.expires * 1000 > timestamp)
    return
   }
  }
 }
 Timer {
  interval: 1000
  running: root.activities.length > 0 || root.awakeUntil > 0
  repeat: true
  onTriggered: root.tickActivities(Date.now())
 }
 Timer{interval:3000;repeat:true;running:root.desktop && root.ready && !Native.GameMode.quickGaming && !IslandBus.locked && root.items.some(item=>item.tracked);onTriggered:root.send({action:'scanTracked'})}
 Timer{id:retry;interval:1500;onTriggered:if(root.needsWorker)worker.running=true}
 Timer {interval:5000;running:root.notice!=='';onTriggered:root.notice=''}
}
