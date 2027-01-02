import QtQuick.Dialogs as AccountDialogs
import QtQuick
import qs.rosa.services as Calls
import QtQuick.Dialogs as CallDialogs
import QtQuick.Dialogs as Dialogs
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components
import qs.settingsapp
ScrollView{
 id:root
 property string pageId:'general'
 // The device list refreshes only while this page is on screen.
 readonly property bool hotspotShown:pageId==='hotspot' && visible && !!QsWindow.window?.visible
 onHotspotShownChanged:Hotspot.watch(hotspotShown)
 Component.onDestruction:if(hotspotShown)Hotspot.watch(false)
 // The clock of Date & Time: it goes on, and a page that comes back is not from the last visit.
 SystemClock{id:pageClock;precision:SystemClock.Minutes;enabled:root.pageId==='datetime' && root.visible && !!root.QsWindow.window?.visible}
 readonly property string nowText:I18n.date(pageClock.date,I18n.tr('d MMMM yyyy')+', '+(/H/.test(String(ShellConfig.options.topbar.clockFormat)) ? 'HH:mm':'h:mm AP'))
 Connections{target:Hotspot;function onErrorChanged(){if(Hotspot.error)SettingsState.error=Hotspot.error}}
 readonly property var ethernetMonitor: pageId === 'network' ? NetworkManager : null
 onEthernetMonitorChanged: if (ethernetMonitor) Wired.refresh()
 // Connections change elsewhere too: in the editor this page opens, in the menu bar, or while Settings is closed.
 readonly property bool networkInFront:['network','vpn'].includes(pageId) && visible && Window.active
 onNetworkInFrontChanged:if(networkInFront)SettingsState.query('network',true)
 LiveSettingsAudio{id:liveAudio;active:root.pageId==='sound' && root.visible && !!QsWindow.window?.visible}
 AccountDialogs.FileDialog{
  id:accountPhotoPicker;title:I18n.tr('Choose Account Picture');fileMode:AccountDialogs.FileDialog.OpenFile
  nameFilters:['Images (*.png *.jpg *.jpeg *.webp *.avif)']
  onAccepted:{
   SettingsPreferences.profile.avatar=decodeURIComponent(selectedFile.toString().replace(/^file:\/\//,''))
   SettingsPreferences.profile.hideSystemAvatar=false
  }
 }

 Timer{interval:['checking','downloading','validating','applying'].includes(root.stateData.updates?.phase) ? 1500 : 10000;repeat:true;running:root.pageId==='updates' && root.visible && !!QsWindow.window?.visible && SettingsState.ready;onTriggered:SettingsState.query('updates',true)}
 Connections{target:SettingsState;function onCompleted(name,result){if(name==='game-mode')SettingsState.query('main',true);if(name==='quickintosh-update' || name==='quickintosh-update-auto')SettingsState.query('updates',true)}}
 property string selectedApp:''
 property string selectedPermissionApp:''
 property string serverName:''
 property string serverAddress:''
 property bool customClockFormat:false
 readonly property var clockFormats:['ddd d MMM HH:mm','ddd d MMM h:mm AP','HH:mm','h:mm AP']
 signal navigate(string page)
 Dialogs.FileDialog{
  id:notificationSoundPicker;title:I18n.tr('Choose Notification Sound')
  nameFilters:['Audio files (*.wav *.ogg *.oga *.mp3 *.flac *.aiff *.caf *.m4a)']
  property string before:''
  onAccepted:{SettingsPreferences.notifications.soundFile=selectedFile.toString();SettingsPreferences.notifications.sound='custom';before=''}
  onRejected:root.soundNotChosen('sound','soundFile',this)
 }

 CallDialogs.FileDialog{
  id:callRingtonePicker;title:I18n.tr('Choose Call Ringtone');nameFilters:['Audio (*.wav *.ogg *.mp3 *.m4r *.m4a *.flac *.aiff *.caf)']
  property string before:''
  onAccepted:{SettingsPreferences.notifications.callRingtoneFile=selectedFile.toString();SettingsPreferences.notifications.callRingtone='custom';before=''}
  onRejected:root.soundNotChosen('callRingtone','callRingtoneFile',this)
 }

 // A file of one's own that was never chosen is silence: ask for it, and go back to the sound from before without one.
 function chooseSound(key,sound,fileKey,picker){
  const notifications=SettingsPreferences.notifications,before=notifications[key]
  notifications[key]=sound
  if(sound==='custom' && !notifications[fileKey]){picker.before=before==='custom' ? '':before;picker.open()}
 }
 function soundNotChosen(key,fileKey,picker){
  const notifications=SettingsPreferences.notifications
  if(notifications[key]==='custom' && !notifications[fileKey] && picker.before)notifications[key]=picker.before
  picker.before=''
 }
 property bool shellLock:false
 Process{command:["test","-x","/usr/bin/hyprlock"];running:true;onExited:code=>root.shellLock=code!==0}
 readonly property var current:SettingsCatalog.page(pageId)
 readonly property var stateData:SettingsState.data
 function handlers(mime){return mime==='x-scheme-handler/http' ? apps.filter(a=>a.browser) : apps}
 readonly property var apps:stateData.apps?.apps || []
 readonly property var notificationApps:Array.from(new Set(SettingsPreferences.notifications.appNames.concat(apps.map(app=>app.name)))).sort((a,b)=>a.localeCompare(b))
 readonly property string notificationApp:selectedApp || notificationApps[0] || ''
 readonly property var sections:build()
 readonly property string helpText:sections.map(section=>section.footer).filter(Boolean).join('\n\n')
 clip:true;contentWidth:availableWidth;contentHeight:column.y+column.implicitHeight+24
 ScrollBar.horizontal.policy:ScrollBar.AlwaysOff
 ScrollBar.vertical:SettingsScrollBar{parent:root;x:root.width-width;y:0;height:root.height;z:20}

 function row(label,kind,extra){return Object.assign({id:label,label:label,kind:kind || 'info'},extra || {})}
 // The label is a name, not a text of ours.
 function named(row){row.literal=true;return row}
 function card(title,rows,footer){return {id:title || pageId,title:title,rows:rows || [],footer:I18n.tr(footer || '')}}
 function nav(id){const page=SettingsCatalog.rawPages.find(p=>p.id===id);return row(page?.title || id,'navigate',{action:'navigate',target:id})}
 function info(label,value){return row(label,'info',{value:value===undefined || value===null || value==='' ? I18n.tr('Not available'):String(value)})}
 function toggle(label,checked,action,extra){return row(label,'switch',Object.assign({checked:!!checked,action:action},extra || {}))}
 function choice(label,choices,index,action,extra){return row(label,'choice',Object.assign({choices:choices,selection:index,action:action},extra || {}))}
 // A switched off button says what is missing.
 function needs(program,present){return present ? {}:{available:false,description:I18n.tr('Requires %1, which is not installed.').arg(program)}}
 function button(label,caption,action,extra){return row(label,'button',Object.assign({buttonText:caption,action:action},extra || {}))}
 function pref(label,group,key,kind,extra){const value=SettingsPreferences[group][key];return row(label,kind,Object.assign({action:'pref',group:group,key:key,checked:value,value:value===undefined ? '':String(value),number:Number.isFinite(Number(value)) ? Number(value):0},extra || {}))}
 // A time of quickintosh-idled, in seconds, shown in minutes; all the way to the left is never.
 function idleTime(label,key,maximum,extra){const seconds=SettingsPreferences.session[key];return pref(label,'session',key,'slider',Object.assign({minimum:0,maximum:maximum,step:60,value:seconds>0 ? Math.round(seconds/60)+' min':I18n.tr('Never')},extra || {}))}
 readonly property var networkStates:({connected:'Connected',disconnected:'Not connected',unavailable:'Unavailable',unmanaged:'Not managed',connecting:'Connecting…'})
 readonly property var networkTypes:({'802-11-wireless':'Wi-Fi','802-3-ethernet':'Ethernet',bridge:'Bridge',vpn:'VPN',wireguard:'WireGuard'})
 // What PipeWire calls Stream/Output/Audio, in words, and each application once.
 function mediaUses(streams){
  const uses=[]
  for(const stream of streams){
   if(stream.name==='quickshell' || stream.name==='Quickintosh')continue // the desktop's own sounds
   const media=String(stream.media),what=/Input\/Audio/.test(media) ? 'Using the microphone':/Output\/Audio/.test(media) ? 'Playing audio':/Video/.test(media) ? 'Using video':media
   if(!uses.some(use=>use.name===stream.name && use.what===what))uses.push({name:stream.name,what:what})
  }
  return uses
 }
 function inputLabel(key,value){
  if(value===undefined || value===null)return ''
  if(key==='input:repeat_delay')return value+' ms'
  if(key==='input:repeat_rate')return value+' /s'
  if(key==='cursor:inactive_timeout')return Number(value)===0 ? I18n.tr('Never'):value+' s'
  return String(value)
 }
 function nextEvening(){const date=new Date();if(date.getHours()>=20)date.setDate(date.getDate()+1);date.setHours(20,0,0,0);return date.getTime()}
 function focusDurationSelection(){return SettingsPreferences.focus.endAt<=0 ? 0:Math.abs(SettingsPreferences.focus.endAt-nextEvening())<1000 ? 2:1}
 function input(label,key,kind,extra){const value=SettingsPreferences.inputOverrides[key]===undefined ? stateData.input?.values?.[key]:SettingsPreferences.inputOverrides[key];return row(label,kind,Object.assign({action:'input',key:key,number:Number.isFinite(Number(value)) ? Number(value):0,checked:!!value,value:inputLabel(key,value),available:value!==undefined},extra || {}))}
 function permissionSelection(){if(pageId!=='app-permissions')return;const id=selectedPermissionApp || stateData.privacy?.flatpaks?.[0]?.id;if(id && stateData.permissions?.app!==id)SettingsState.query('permissions',false,{app:id})}
 property var remote: ({})
 property var remoteRequest: ({})
 property bool remoteDetails: false
 function sendRemote(action,data){
  if(remoteWorker.running)return
  remoteRequest=Object.assign({action:action},data || {})
  remoteWorker.running=true
 }
 Process {
  id:remoteWorker
  command:['/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3',Quickshell.shellDir+'/tahoedock/game_tv.py']
  stdinEnabled:true
  onStarted:{write(JSON.stringify(root.remoteRequest)+'\n');root.remoteRequest={}}
  stdout:StdioCollector{
   onStreamFinished:{
    try{root.remote=JSON.parse(text)}
    catch(e){root.remote=Object.assign({},root.remote,{error:'host'})}
    if(root.remote.error)SettingsState.failed('remote',root.remote.error)
   }
  }
 }
 function sharingCards(){
  const r=remote, busy=remoteWorker.running
  const state=busy?'Updating…':r.error==='firewall'?'Firewall unchanged':r.error==='pin'?'Invalid PIN':r.error==='uhid'?'DualSense requires access to /dev/uhid.':r.error==='input'?'Remote input requires access to /dev/uinput.':r.error?'Service unavailable':r.active?r.address:'Off'
  const cards=[card('Screen Sharing',[
   toggle('Remote Server',r.enabled,'remotePower',{description:state,available:!busy}),
   button('Remote Control',remoteDetails?'Done':'Options…','remoteOptions',{description:I18n.tr('Moonlight · Starts after graphical login when enabled.')})
  ],'Share your screen and audio with paired Moonlight devices. Starts after graphical login.')]
  if(r.active){
   const devices=[info('Computer',r.address),row('Moonlight PIN','field',{action:'remotePin',maximumLength:4,description:I18n.tr('Enter the four digits and press Return.'),available:!busy})]
   for(const device of r.devices || [])devices.push(named(button(device.name || 'Moonlight','Remove','remoteRemove',{uuid:device.uuid,id:device.uuid,available:!busy})))
   cards.push(card('Paired Devices',devices,'In Moonlight, add this computer by address and choose Desktop or QuickGaming.'))
  }
  if(r.firewall && (r.active || r.lan)){
   cards.push(card('Local Network',[button('Moonlight Ports',r.lan?'Revoke…':'Allow…','remoteLAN',{description:I18n.tr('Private IPv4 networks until reboot. Requires administrator approval.'),available:!busy})]))
  }
  if(remoteDetails){
   const setting=(label,key,values)=>choice(label,values,r.options?.[key] || 0,'remoteOption',{key:key,available:!busy})
   cards.push(card('Allow Remote Input',[
    setting('Access','mode',['Full Control','View Only','Keyboard Only','Mouse Only','Gamepads Only','Keyboard and Mouse']),
    setting('Virtual Gamepads','gamepad',['Xbox One','DualSense','Switch Pro','Automatic'])
   ],'Connect multiple gamepads to a supported Moonlight client. Changes restart the stream for all devices.'))
   cards.push(card('Streaming',[
    setting('Video Encoder','encoder',['Automatic','VA-API','NVIDIA NVENC','Software']),
    setting('Maximum Bitrate','max_bitrate',['Automatic','10 Mbps','20 Mbps','40 Mbps','80 Mbps']),
    toggle('Share Audio',!r.options?.stream_audio,'remoteAudio',{available:!busy})
   ],'Choose resolution and frame rate in Moonlight.'))
  }
  return cards
 }
 function refresh(){if(pageId==='sharing')sendRemote('status');const name=current?.query;if(name)SettingsState.query(name);if(['account','about'].includes(pageId))SettingsState.query('system');if(['notifications','focus'].includes(pageId))SettingsState.query('apps');if(pageId==='games')SettingsState.query('main');if(pageId==='shortcuts')SettingsState.query('shortcuts');permissionSelection()}
 Component.onCompleted:refresh()
 onPageIdChanged:{if(pageId==='focus')FocusState.editedId='';if(contentItem)contentItem.contentY=0;selectedApp='';selectedPermissionApp='';pageRefresh.restart()}
 Timer{id:pageRefresh;interval:0;onTriggered:root.refresh()}
 Connections{target:SettingsState;function onReadyChanged(){root.refresh()}function onDataChanged(){root.permissionSelection()}function onCompleted(name,result){if(name==='game-mode')SettingsState.query('main',true);if(['audio-volume','audio-mute','audio-default'].includes(name))SettingsState.query('audio',true);if(name==='default-app'){const next=Object.assign({},SettingsPreferences.defaultApps);next[result.mime]=result.app;SettingsPreferences.defaultApps=next;SettingsState.query('apps',true);}if(name==='login-toggle')SettingsState.query('login',true);if(name.startsWith('network-'))SettingsState.query('network',true);if(name.startsWith('printer-'))SettingsState.query('printers',true);if(name==='scanner-search')root.scanners=result;if(name==='flatpak-permission'){const id=root.selectedPermissionApp || root.stateData.privacy?.flatpaks?.[0]?.id;if(id)SettingsState.query('permissions',true,{app:id})}if(name==='usage-clear')SettingsState.query('usage',true);if(name==='shortcut-save' || name==='keyboard-profile')SettingsState.query('shortcuts',true)}}
 function build(){
  const sys=stateData.system || {},cap=sys.capabilities || {},result=[]
  if(pageId==='general'){
   result.push(card('System',[nav('about'),nav('updates'),nav('storage')]))
   result.push(card('Language & Time',[nav('language'),nav('datetime')]))
   result.push(card('Applications',[nav('defaults'),nav('login'),nav('games')]))
   result.push(card('Services',[nav('sharing'),nav('backups')]))
  }else if(pageId==='account'){
   result.push(card('Profile',[
    pref('Display Name','profile','displayName','field',{value:SettingsPreferences.profile.displayName || sys.fullName || '',maximumLength:SettingsPreferences.displayNameLimit}),
    button('Account Picture','Choose Photo…','account-photo'),info('User Name',sys.user),info('Home Folder',sys.home)
   ]))
   result.push(card('Sign-In & Security',[button('Login Password','Change Password…','password'),nav('users'),nav('passwords')],'Your local Linux account is used here. Apple Account and iCloud sign-in require macOS.'))
  }else if(pageId==='about'){
   result.push(card('Quickintosh',[
    info('Desktop','Quickintosh'),
    button('Configuration folder','Open…','folder',{target:Quickshell.env('HOME')+'/.config/quickintosh'})
   ]))
   result.push(card('Hardware',[info('Model',sys.model || sys.vendor),info('Processor',sys.cpu),info('Memory',SettingsState.bytes(sys.memory)),info('Architecture',sys.architecture)]))
   result.push(card('System',[info('Operating System',sys.os),info('Kernel',sys.kernel),info('Computer Name',sys.hostname),nav('updates'),nav('storage')]))
  }else if(pageId==='updates'){
   const update=stateData.updates || {}
   const busy=['checking','downloading','validating','applying'].includes(update.phase) || !!SettingsState.loading['update-check']
   const pending=!!update.pending?.bundle
   if(pending){
    const reasons=update.pendingPolicy?.reasons || update.pending.reasons || []
    const requiresLogin=!!reasons.length
    result.push(card(update.pending.partiallyApplied ? 'Update partially applied':requiresLogin ? 'Sign out to finish updating':'Update downloaded',[
     info('Status',I18n.tr(update.pending.rebootRequired ? 'Restart required':update.pending.systemSetup ? 'System preparation required':requiresLogin ? 'New login required':'Ready to apply now')),
     info('Prepared Version',update.pending.revision.slice(0,12)),
     ...(update.pending.partiallyApplied ? [info('Applied Now',I18n.tr('Shell and compatible components'))]:[]),
     ...reasons.map(reason=>info(reason,I18n.tr('Will apply at next login'))),
     ...(update.canApplyPrepared && requiresLogin ? [button('Apply Compatible Components','Apply Now','quickintosh-update-apply',{available:!busy})]:[]),
     ...(update.pending.systemSetup ? [button('System Integration',update.pending.rebootRequired?'Restart Required':'Prepare System…','quickintosh-update-setup',{available:!busy && !update.pending.rebootRequired})]:requiresLogin ? [button('Finish Updating','Open Session Menu','quickintosh-update-session',{available:!busy})]:[button('Apply Prepared Update','Apply Now','quickintosh-update-apply',{available:!busy})])
    ],update.pending.partiallyApplied ? 'The shell and compatible components are already updated. Sign out and back in to finish the desktop update.':requiresLogin ? 'The download is complete. Sign out and back in to finish. Checking again will not apply this pending update. Save your work before signing out.':'The download is complete. Apply now without signing out.'))
   }
   const steps={metadata:'Checking available packages…',binary:'Downloading prebuilt packages…',source:'Synchronizing source files…',build:'Preparing and building packages…'}
   const labels={checking:'Checking for Quickintosh updates…',downloading:steps[update.step] || 'Downloading Quickintosh…',validating:'Verifying Quickintosh…',applying:'Applying Quickintosh…',ready:pending && update.pending.reasons?.length ? 'Ready for next login':'Ready to apply now',installed:'Quickintosh is up to date',error:'Update failed',unavailable:'Updater unavailable'}
   result.push(card('Quickintosh Update',[
    info('Installed Version',update.installed ? update.installed.slice(0,12):I18n.tr('Local build')),
    info('Last Checked',update.checkedAt || I18n.tr('Not checked')),
    info('Status',I18n.tr(((update.available && !busy && update.phase!=='error' && !pending) ? 'Update available':labels[update.phase]) || (update.available ? 'Update available':'Check for updates to see available versions'))),
    ...(update.available ? [info('Available Version',update.available.slice(0,12))]:[]),
    ...(pending ? [info('Prepared Version',update.pending.revision.slice(0,12))]:[]),
    ...(update.error ? [info('Details',I18n.tr(update.error))]:[]),
    ...(update.supported===false ? []:[button('Check for Updates',busy?'Working…':'Check Now','check-updates',{available:!busy && update.supported})]),
    ...(!pending && update.supported!==false ? [button('Update Quickintosh','Update Now','quickintosh-update-install',{available:!busy && !!update.available})]:[]),
    ...(!pending && update.supported!==false ? [button('Prepare for Next Login','Download in Background','quickintosh-update-download',{available:!busy && !!update.available})]:[]),
    ...((update.localBuild || update.pending?.localBuild) ? [info('Local build',I18n.tr('Choose an update manually to return to public releases.'))]:[]),
    ...(update.supported===false ? []:[toggle('Download Updates Automatically',!!update.autoDownload,'quickintosh-update-auto',{available:update.supported})])
   ],pending && update.pending.rebootRequired ? 'System integration prepared. Restart the computer to apply Quickintosh.':pending && update.pending.systemSetup ? 'The download is complete. Prepare the required system integration, then restart when convenient.':pending?'Update prepared. Sign out and back in when convenient. Applications can stay open while the download runs.':'Updates the complete Quickintosh desktop and its bundled components. Compatible updates restart the shell automatically. Compositor changes are applied at the next login.'))
   if(pending && update.pending.reasons?.length)result.push(card('Next Login',update.pending.reasons.map(reason=>info(reason,I18n.tr('Update prepared')))))
  }else if(pageId==='storage'){
   // StoragePanel owns a cancellable worker independent of SettingsState.
  }else if(pageId==='defaults'){
   const labels={'x-scheme-handler/http':'Web browser','x-scheme-handler/mailto':'Email','text/plain':'Text documents','application/pdf':'PDF documents','image/png':'PNG images','video/mp4':'MP4 videos','audio/mpeg':'MP3 audio'}
   result.push(card('Default Applications',Object.keys(labels).map(mime=>choice(labels[mime],handlers(mime).map(a=>a.name),handlers(mime).findIndex(a=>a.id===stateData.apps?.defaults?.[mime]),'default-app',{mime:mime,available:handlers(mime).length>0})), 'These application associations belong to the Quickintosh desktop profile.'))
  }else if(pageId==='login'){
   result.push(card('Open at Login',(stateData.login?.items || []).map(item=>named(toggle(item.name,item.enabled,'login-toggle',{target:item.id,description:item.description}))), 'Choose which applications open automatically when you log in.'))
   if(!stateData.login?.items?.length)result.push(card('Login Items',[info('Applications',I18n.tr('None','applications'))]))
  }else if(pageId==='datetime'){
   result.push(card('Date & Time',[row('Current Date','info',{clock:true}),info('Time Zone',stateData.datetime?.Timezone),info('Automatic Time',stateData.datetime?.NTP===undefined ? undefined:stateData.datetime.NTP==='yes' ? I18n.tr('On'):I18n.tr('Off')),info('Clock Synchronization',stateData.datetime?.NTPSynchronized===undefined ? undefined:stateData.datetime.NTPSynchronized==='yes' ? I18n.tr('Synchronized'):I18n.tr('Not synchronized'))],'The clock itself is managed by the operating system. How the menu bar shows it is set below.'))
   result.push(card('Clock Display',[choice('Date & Time Format',['Date and 24-hour time','Date and 12-hour time','24-hour time','12-hour time','Custom'],customClockFormat || !clockFormats.includes(ShellConfig.options.topbar.clockFormat) ? 4:clockFormats.indexOf(ShellConfig.options.topbar.clockFormat),'clock-format-preset'),...(customClockFormat || !clockFormats.includes(ShellConfig.options.topbar.clockFormat) ? [row('Custom Format','field',{value:ShellConfig.options.topbar.clockFormat,action:'clock-format',description:I18n.tr('Example: ddd d MMM HH:mm')})]:[]),nav('menubar')]))
  }else if(pageId==='language'){
   result.push(card('Calendar',[choice('Holiday region',['Automatic','Brasil','United States','España','Portugal','México','United Kingdom','Canada'],['auto','BR','US','ES','PT','MX','GB','CA'].indexOf(SettingsPreferences.holidayRegion),'holiday-region')]))
   result.push(card('Preferred Language',[choice('Shell Language',['Automatic','English','Español','Português (Brasil)'],['auto','en','es','pt_BR'].indexOf(ShellConfig.options.general.language==='fr' ? 'en':ShellConfig.options.general.language),'language'),info('System Locale',stateData.datetime?.locale)],'The shell language is separate from the languages used by your applications.'))
   result.push(card('Weather',[choice('Temperature',['Celsius (°C)','Fahrenheit (°F)'],Calls.Prefs.weatherFahrenheit ? 1:0,'temperature')]))
  }else if(['network','vpn','sharing'].includes(pageId)){
   const network=stateData.network || {},profiles=network.profiles || [],vpn=profiles.filter(p=>['vpn','wireguard'].includes(p.type))
   if(pageId==='network') {
    for(const d of Wired.links) result.push(card('Ethernet · '+d.device,[
     info('Ethernet',Wired.status(d)),info('MAC',d.mac),info('IPv4',d.ip),info('IPv6',d.ipv6),
     info('Gateway',d.gateway),info('DNS',d.dns),info(Wired.tr('Velocidade','Speed','Velocidad'),d.speed)
    ]))
   }
   if(pageId==='sharing')result.push(...sharingCards(),card('Sharing',[info('Computer Name',network.hostname),button('Network Folders','Open Finder…','folder',{target:'network:///'})]))
   else if(pageId==='network')result.push(card('Network Services',(network.devices || []).filter(d=>d.type!=='loopback').map(d=>info(d.device,[I18n.tr(networkStates[d.state.replace(/ \(.*/,'')] || d.state),d.connection==='--' ? '':d.connection].filter(Boolean).join(' · ')))))
   if(pageId!=='sharing')result.push(card(pageId==='vpn' ? 'VPN Configurations':'Saved Connections',(pageId==='vpn' ? vpn:profiles.filter(p=>!['vpn','wireguard','loopback'].includes(p.type))).map(p=>named(toggle(p.name,!!p.device && p.device!=='--','network-profile',{target:p.uuid,description:networkTypes[p.type] || p.type}))), 'Network connections are shared by this computer.'))
   if(pageId==='vpn' && !vpn.length)result.push(card('VPN',[info('Configurations',I18n.tr('No VPN profile configured'))]))
   if(pageId!=='sharing')result.push(card(pageId==='vpn' ? 'VPN':'Configuration',[button('Connections','Edit Connections…','network-editor',needs('nm-connection-editor',cap.networkEditor))]))
  }else if(pageId==='hotspot'){
   const h=Hotspot.state,bands=h.bands || {},on=Hotspot.active || Hotspot.starting,idle=!Hotspot.busy
   result.push(card('',[toggle('Mobile Hotspot',on,'hotspot',{description:Hotspot.summary,available:idle && (Hotspot.available || Hotspot.active)})]))
   if(h.reason==='dnsmasq' && !Hotspot.active)result.push(card('Required Component',[button('dnsmasq','Install…','hotspot-install',{available:(h.installCommand || []).length>0})],'Install the package in the terminal that opens, then come back to this page.'))
   const pinned=!!h.sourceChoice
   result.push(card('Sharing',[
    choice('Share my internet connection from',Hotspot.sourceOptionLabels,Math.max(0,Hotspot.sourceOptions.indexOf(h.sourceChoice || '')),'hotspot-source',
     {description:pinned ? I18n.tr("If this connection drops, devices on the hotspot have no internet until it's back.")
      :h.source ? I18n.tr('Currently %1').arg(Hotspot.sourceLabel):'',available:idle}),
    info('Share over',Hotspot.adapterLabel)],
    pinned ? "If this connection drops, devices on the hotspot have no internet until it's back." : "Automatic follows this computer's internet connection. Sharing over Bluetooth isn't available."))
   result.push(card('Properties',[
    row('Network name','field',{value:h.ssid || '',action:'hotspot-ssid',maximumLength:32}),
    row('Network password','field',{value:h.password || '',action:'hotspot-password',maximumLength:63}),
    choice('Network band',['Any available','2.4 GHz','5 GHz'].map(b=>I18n.tr(b)),['any','2.4','5'].indexOf(h.band || 'any'),'hotspot-band',
     {description:bands['5']===false && bands['2.4'] ? I18n.tr("5 GHz isn't available on this adapter here."):''})
   ].map(r=>Object.assign(r,{available:idle && !!h.ssid})),'Other devices join with this name and password. Changes apply at once; connected devices need to reconnect.'))
   if(Hotspot.active)result.push(card('Devices connected',Hotspot.clients.length ? Hotspot.clients.map(c=>Object.assign(info(c.name || I18n.tr('Unknown device'),[c.ip,c.mac].filter(Boolean).join(' · ')),{id:c.mac})):[info('Devices connected',I18n.tr('No devices connected'))]))
   result.push(card('Power Saving',[toggle('Turn off when no devices are connected',h.autoOff!==false,'hotspot-auto-off',{description:I18n.tr('The hotspot turns off after 5 minutes without connected devices.'),available:idle && !!h.ssid})]))
  }else if(pageId==='sound'){
   const audio=liveAudio.snapshot,out=audio.output || {},source=audio.input || {},outputs=audio.outputs || [],inputs=audio.inputs || []
   result.push(card('Incoming Calls',[
    pref('Play Call Ringtone','notifications','callRingtoneEnabled','switch'),
    choice('Ringtone',['Opening (FaceTime)','Reflection','Custom File'],['opening','reflection','custom'].indexOf(SettingsPreferences.notifications.callRingtone),'call-ringtone'),
    pref('Ringtone Volume','notifications','callRingtoneVolume','slider',{minimum:0,maximum:1,step:0.01,value:Math.round(SettingsPreferences.notifications.callRingtoneVolume*100)+'%'}),
    button('Custom Ringtone','Choose File…','call-ringtone-file')
   ]))
   result.push(card('Notification Sound',[
    pref('Play Notification Sounds','notifications','sounds','switch'),
    choice('Sound',NotificationAudio.names,NotificationAudio.keys.indexOf(SettingsPreferences.notifications.sound),'notification-sound'),
    pref('Notification Volume','notifications','soundVolume','slider',{minimum:0,maximum:1,step:0.01,value:Math.round(SettingsPreferences.notifications.soundVolume*100)+'%'}),
    button('Custom Sound','Choose File…','notification-file'),
    button('Preview','Play','notification-preview',{available:!ShellConfig.options.session.focus})
   ]))
   result.push(card('Output',[
    choice('Select a device for sound output',outputs.map(n=>n.name),outputs.findIndex(n=>n.id===out.id),'audio-output',{available:outputs.length>0}),
    row('Output volume','slider',{number:out.volume || 0,minimum:0,maximum:1,step:.01,action:'audio-volume',target:'output',available:!!out.available}),
    toggle('Mute',out.muted,'audio-mute',{target:'output',available:!!out.available})
   ]))
   result.push(card('Input',[
    choice('Select a device for sound input',inputs.map(n=>n.name),inputs.findIndex(n=>n.id===source.id),'audio-input',{available:inputs.length>0}),
    row('Input volume','slider',{number:source.volume || 0,value:Math.round((source.volume || 0)*100)+'%',minimum:0,maximum:1,step:.01,action:'audio-volume',target:'input',available:!!source.available}),
    toggle('Mute microphone',source.muted,'audio-mute',{target:'input',available:!!source.available})
   ]))
   result.push(card('',[nav('audio-share'),nav('sound-advanced')]))
   // The notification and ringtone adapters prepend their own sections.
   result.unshift(...result.splice(-3))
  }else if(pageId==='notifications'){
   result.push(card('',[
    button('Notification Sound','Sound Settings…','navigate',{target:'sound'}),
    pref('Allow Notification Banners','notifications','banners','switch'),
    choice('Banner Location',['Dynamic Island','Upper Right'],SettingsPreferences.notifications.placement==='corner' ? 1:0,'notification-placement'),
    // hyprlock, which locks the screen where it is installed, shows none.
    ...(shellLock ? [toggle('Show Notifications on Lock Screen',ShellConfig.options.lockscreen.showNotifications,'lock-notifications')]:[]),
    choice('Show Previews',['Always','When Unlocked','Never'],['always','unlocked','never'].indexOf(SettingsPreferences.notifications.previews),'preview'),
    pref('Banner Duration','notifications','duration','slider',{minimum:2000,maximum:15000,step:1000,value:Math.round(SettingsPreferences.notifications.duration/1000)+' s'})
   ]))
   result.push(card('Application Notifications',[
    choice('Application',notificationApps,notificationApps.indexOf(notificationApp),'notification-app',{available:notificationApps.length>0}),
    toggle('Allow Notifications',SettingsPreferences.appRule(notificationApp).allowed!==false,'app-rule',{key:'allowed',available:!!notificationApp}),
    toggle('Show Banners',SettingsPreferences.appRule(notificationApp).banners!==false,'app-rule',{key:'banners',available:!!notificationApp && SettingsPreferences.notifications.banners && SettingsPreferences.appRule(notificationApp).allowed!==false}),
    toggle('Play Sound',SettingsPreferences.appRule(notificationApp).sounds!==false,'app-rule',{key:'sounds',available:!!notificationApp})
   ]))
  }else if(pageId==='focus'){
   const p=FocusState.edited
   const presetNames={dnd:'Do Not Disturb',work:'Work',personal:'Personal',sleep:'Sleep'}
   const profileName=profile=>presetNames[profile.id]===profile.name ? I18n.tr(profile.name,'focus'):profile.name
   result.push(card('Focus',[
    choice('Profile',FocusState.profiles.map(profileName),FocusState.profiles.findIndex(item=>item.id===p.id),'focus-profile'),
    row('Name','field',{value:profileName(p),action:'focus-edit',key:'name'}),
    toggle('Enable Focus',ShellConfig.options.session.focus,'dnd'),
    choice('Turn Off',['Manually','In 1 Hour','This Evening'],focusDurationSelection(),'focus-duration',{available:ShellConfig.options.session.focus}),
    button('New Profile','Add…','focus-add'),button('Delete Profile','Remove','focus-remove',{available:FocusState.profiles.length>1})
   ]))
   result.push(card('Notifications',[
    choice('Applications',['Allow Selected','Silence Selected'],p.appMode==='silence' ? 1:0,'focus-mode',{key:'appMode'}),
    choice('Application',notificationApps,notificationApps.indexOf(notificationApp),'notification-app',{available:notificationApps.length>0}),
    toggle('Include This App',!!notificationApp && String(p.apps || '').split(',').map(s=>s.trim()).includes(notificationApp),'focus-app',{available:!!notificationApp}),
    choice('People',['Allow Selected','Silence Selected'],p.peopleMode==='silence' ? 1:0,'focus-mode',{key:'peopleMode'}),
    row('Names','field',{value:p.people || '',action:'focus-edit',key:'people',description:I18n.tr('For apps that provide sender information.')}),
    toggle('Critical Alerts',p.allowCritical!==false,'focus-edit',{key:'allowCritical'}),
    toggle('Time-Sensitive Notifications',!!p.timeSensitive,'focus-edit',{key:'timeSensitive'})
   ]))
   result.push(card('Schedule & Automation',[
    toggle('Scheduled',!!p.schedule,'focus-edit',{key:'schedule'}),
    row('From','time',{value:p.start,action:'focus-edit',key:'start',available:!!p.schedule}),row('To','time',{value:p.end,action:'focus-edit',key:'end',available:!!p.schedule}),
    row('When Using Apps','apps',{value:p.triggerApps || '',action:'focus-edit',key:'triggerApps'}),
    pref('Do Not Disturb While Screen Sharing','focus','autoDndSharing','switch')
   ]))
   result.push(card('Repeat',['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'].map((day,index)=>toggle(day,(p.days || []).includes(index),'focus-profile-day',{target:index,available:!!p.schedule}))))
  }else if(pageId==='accessibility'){
   result.push(card('Vision & Display',[
    pref('Reduce Motion','accessibility','reduceMotion','switch'),pref('Reduce Transparency','accessibility','reduceTransparency','switch'),
    pref('Increase Contrast','accessibility','increaseContrast','switch'),
    pref('Interface Size','accessibility','textScale','slider',{minimum:.85,maximum:1.5,step:.05,value:Math.round(SettingsPreferences.accessibility.textScale*100)+'%',description:I18n.tr('Scale the Settings interface and its text.')}),
    nav('mouse'),nav('keyboard'),nav('displays')
   ],'These accessibility preferences apply to this shell.'))
  }else if(pageId==='activity'){
   result.push(card('App Activity',[
    pref('App Activity','activity','enabled','switch',{description:I18n.tr('Count time spent in the foreground app while Quickintosh is active.')}),
    button('Activity History','Clear History…','usage-clear',{available:SettingsPreferences.activity.enabled || Object.keys(stateData.usage || {}).length>0})
   ],'Only application identifiers and durations are stored locally. Window titles and browsing history are not recorded.'))
   const today=I18n.date(new Date(),'yyyy-MM-dd'),usage=stateData.usage?.[today] || {}
   result.push(card('Today',Object.keys(usage).sort((a,b)=>usage[b]-usage[a]).map(app=>named(info(app,Math.round(usage[app]/60)+' min')))))
   if(!Object.keys(usage).length)result.push(card('Activity',[info('Today',SettingsPreferences.activity.enabled ? I18n.tr('No activity recorded yet'):I18n.tr('App Activity is turned off'))]))
  }else if(pageId==='users'){
   result.push(card('Users',(stateData.users?.users || []).map(user=>named(row(user.fullName || user.name,'info',{value:user.current ? I18n.tr('Current User'):user.name,description:user.name+' · '+user.home}))), 'User accounts and administrator rights are managed by the operating system.'))
   result.push(card('Your Account',[nav('account'),button('Login Password','Change Password…','password')]))
  }else if(pageId==='privacy'){
   result.push(card('Privacy',[nav('privacy-indicators'),nav('app-permissions'),nav('passwords'),info('Camera Devices',(stateData.privacy?.cameras || []).join(', ') || I18n.tr('No camera detected'))]))
   result.push(card('Active Media Access',mediaUses(stateData.privacy?.streams || []).map(use=>named(info(use.name,I18n.tr(use.what)))), 'Audio and screen permissions are provided by PipeWire, portals and each application.'))
   result.push(card('Security',[nav('auto-lock'),nav('updates')]))
  }else if(pageId==='app-permissions'){
   const flatpaks=stateData.privacy?.flatpaks || [],id=selectedPermissionApp || flatpaks[0]?.id || '',permissions=stateData.permissions?.app===id ? stateData.permissions.context || {}:{}
   const shares=String(permissions.shared || '').split(';'),files=String(permissions.filesystems || '').split(';')
   if(id)result.push(card('Sandboxed Applications',[choice('Application',flatpaks.map(a=>a.name),flatpaks.findIndex(a=>a.id===id),'permission-app')], 'Changes apply to your user account only.'))
   if(id)result.push(card('Access',[
    toggle('Network',!!stateData.permissions?.grants?.network,'permission',{permission:'network',target:id}),
    toggle('Home Folder',!!stateData.permissions?.grants?.home,'permission',{permission:'home',target:id}),
    toggle('Downloads Folder',!!stateData.permissions?.grants?.downloads,'permission',{permission:'downloads',target:id})
   ],'Restart the application after changing sandbox permissions.'))
   else result.push(card('Sandboxed Applications',[info('Flatpak',I18n.tr('No sandboxed application is installed'))]))
  }else if(pageId==='passwords'){
   result.push(card('Passwords',[button('Your Keyring','Open Passwords…','passwords',needs('Seahorse',cap.passwords)),button('Login Password','Change Password…','password')], 'Credentials remain in the system keyring. Quickintosh does not copy or display saved passwords.'))
  }else if(pageId==='accounts'){
   result.push(card('Connected Servers',Array.from(SettingsPreferences.servers).reduce((rows,server,index)=>rows.concat([named(row(server.name,'navigate',{action:'server-open',target:server.url,value:server.url})),button(I18n.tr('Remove %1').arg(server.name),'Remove','server-remove',{target:index})]),[]), 'Connect to SFTP, SMB or WebDAV servers through Finder. Authentication is handled by the file manager.'))
   result.push(card('Add a Server',[
    row('Name','field',{value:serverName,action:'server-name'}),row('Server Address','field',{value:serverAddress,action:'server-address',description:I18n.tr('sftp://host, smb://host/share or davs://host/folder')}),
    button('Connect','Connect…','server-add',{available:!!serverAddress})
   ],'Apple Account, iCloud and Exchange sign-in depend on their respective account providers and are not emulated.'))
  }else if(pageId==='games'){
   result.push(card('QuickGaming',[button('Game library','Open','gaming'),nav('controllers')]))
   result.push(card('Game Mode',[toggle('Game Mode',stateData.main?.gameMode,'game-mode'),button('Steam','Open','steam',needs('Steam',cap.steam))], 'Game Mode uses the shell’s existing performance controls.'))
  }else if(['keyboard','mouse','trackpad'].includes(pageId)){
   if(pageId==='keyboard'){
    const layout=SettingsPreferences.inputOverrides['input:kb_layout'] || stateData.input?.values?.['input:kb_layout'] || 'us'
    const layouts=(stateData.input?.layouts || []).slice()
    if(!layouts.some(v=>v.id===layout))layouts.unshift({id:layout,label:layout})
    const variants=(stateData.input?.layouts?.find(v=>v.id===layout)?.variants || [{id:'',label:I18n.tr('Default')}]).slice()
    const variant=SettingsPreferences.inputOverrides['input:kb_variant'] ?? stateData.input?.values?.['input:kb_variant'] ?? ''
    if(!variants.some(v=>v.id===variant))variants.push({id:variant,label:variant || 'Default'})
    result.push(card('Keyboard',[
     input('Key Repeat Rate','input:repeat_rate','slider',{minimum:10,maximum:100,step:1}),
     input('Delay Until Repeat','input:repeat_delay','slider',{minimum:100,maximum:1000,step:25}),
     choice('Input Source',layouts.map(v=>v.label),layouts.findIndex(v=>v.id===layout),'input-layout'),
     choice('Input Source Variant',variants.map(v=>v.label),variants.findIndex(v=>v.id===variant),'input-variant',{available:!layout.includes(',')}),nav('shortcuts')
    ]))
   }else if(pageId==='mouse'){
    const cursor=SettingsPreferences.inputOverrides
    const cv=(key,fallback)=>cursor['qi-cursor:'+key] ?? fallback
    result.push(card('Pointer',[
     row('Pointer Size','slider',{action:'input',key:'qi-cursor:size',number:cv('size',31),minimum:16,maximum:96,step:1,value:String(cv('size',31))}),
     choice('Cursor Theme',['MacTahoe','MacTahoe Dark','Bibata'],['MacTahoe-cursors','MacTahoe-dark-cursors','Bibata-Modern-Classic'].indexOf(cv('theme','MacTahoe-cursors')),'cursor-theme'),
     choice('Pointer Color',['Original','White','Blue','Pink','Green','Yellow','Red','Custom'],['original','#ffffff','#007aff','#ff2d82','#34c759','#ffcc00','#ff3b30'].indexOf(cv('color','original'))<0 ? 7:['original','#ffffff','#007aff','#ff2d82','#34c759','#ffcc00','#ff3b30'].indexOf(cv('color','original')),'cursor-color'),
     ...(cv('color','original')==='original' ? []:[row('Custom Color','color',{action:'input',key:'qi-cursor:color',value:cv('color','#007aff')})])
    ]))
    result.push(card('Locate Pointer',[
     toggle('Shake Mouse Pointer to Locate',cv('shake',true),'input',{key:'qi-cursor:shake'}),
     row('Maximum Enlargement','slider',{action:'input',key:'qi-cursor:scale',number:cv('scale',4),minimum:1.5,maximum:8,step:.1,value:Number(cv('scale',4)).toFixed(1)+'×'}),
     row('Growth Speed','slider',{action:'input',key:'qi-cursor:speed',number:cv('speed',1.7),minimum:.3,maximum:5,step:.1,value:Number(cv('speed',1.7)).toFixed(1)}),
     row('Hold Duration','slider',{action:'input',key:'qi-cursor:timeout',number:cv('timeout',900),minimum:200,maximum:3000,step:50,value:cv('timeout',900)+' ms'}),
     row('Shake Sensitivity','slider',{action:'input',key:'qi-cursor:sensitivity',number:cv('sensitivity',1),minimum:.5,maximum:2,step:.1,value:Number(cv('sensitivity',1)).toFixed(1)})
    ]))

    const accel=SettingsPreferences.inputOverrides['input:accel_profile'] || stateData.input?.values?.['input:accel_profile'] || 'flat'
    result.push(card('Point & Click',[
     input('Tracking Speed','input:sensitivity','slider',{minimum:-1,maximum:1,step:.05}),
     choice('Pointer Acceleration',['Off','Adaptive'],accel==='adaptive' ? 1:0,'input-accel'),
     input('Natural Scrolling','input:natural_scroll','switch'),input('Scrolling Speed','input:scroll_factor','slider',{minimum:.1,maximum:3,step:.1}),
     input('Hide Pointer After Inactivity','cursor:inactive_timeout','slider',{minimum:0,maximum:30,step:1})
    ]))
   }else{
    result.push(card('Trackpad',[
     input('Tap to Click','input:touchpad:tap-to-click','switch'),input('Natural Scrolling','input:touchpad:natural_scroll','switch'),
     input('Disable While Typing','input:touchpad:disable_while_typing','switch'),input('Two-Finger Secondary Click','input:touchpad:clickfinger_behavior','switch'),
     input('Scrolling Speed','input:touchpad:scroll_factor','slider',{minimum:.1,maximum:3,step:.1})
    ]))
   }
   if(Object.keys(SettingsPreferences.inputOverrides).some(key=>pageId==='trackpad' ? key.startsWith('input:touchpad:'):pageId==='keyboard' ? key.startsWith('input:kb_') || key.startsWith('input:repeat_'):(key.startsWith('cursor:') || key.startsWith('qi-cursor:')) || ['input:sensitivity','input:accel_profile','input:natural_scroll','input:scroll_factor'].includes(key)))
    result.push(card('',[button(pageId==='keyboard' ? 'Restore Keyboard Settings':pageId==='trackpad' ? 'Restore Trackpad Settings':'Restore Mouse Settings','Restore','input-reset')],'These settings apply only while Quickintosh is running.'))
  }else if(pageId==='shortcuts'){
   // A dedicated viewport owns the search field and recycled delegates.
  }else if(pageId==='printers'){
   const devices=stateData.printers
   if(!devices)return result
   const running=devices.available, local=devices.mode==='private', ready=!SettingsState.changing
   const controls=[]
   if(!running)controls.push(button(local ? 'Local printing':'Printing service','Start Printing','printer-start',devices.canStart ? {available:ready}:needs('CUPS',false)))
   else {
    if(local)controls.push(button('Local printing','Stop Printing','printer-stop',{available:ready && !devices.jobs.length}))
    else controls.push(button('Manage Printers','Open Printing…','printing'))
    controls.push(button('IPP Everywhere','Add Printer…','add-queue',{available:ready}))
   }
   result.push(card('Printing',controls,local ? 'Local printing stops after 10 minutes without jobs. Print a PDF here using an IPP printer.' : ''))
   if(running){
    for(const queue of devices.printers){
     const current=queue.name===devices.default
     result.push(card(queue.name,[
      button('Default Printer',current ? 'Default':'Make Default','printer-default',{available:ready && !current,target:queue.name,description:queue.status}),
      button('Print a PDF','Choose PDF…','choose-pdf',{target:queue.name,available:ready})
     ]))
    }
    if(devices.jobs.length)result.push(card('Print Queue',devices.jobs.map((job,index)=>info(I18n.tr('Job %1').arg(index+1),job))))
   }
   const scanRows=[button('Find Scanners','Search','scanner-search',ready ? needs('SANE',devices.canScan):{available:false})]
   if(scanners!==null){
    if(!scanners.length)scanRows.push(info('Scanners',I18n.tr('No scanners found')))
    scanners.forEach((device,i)=>scanRows.push(info(I18n.tr('Scanner %1').arg(i+1),device)))
   }
   scanRows.push(button('Scan Documents','Open Scanner…','scanner',needs('Simple Scan',devices.scanner)))
   result.push(card('Scanners',scanRows))
  }else if(pageId==='backups'){
   result.push(card('Backups',[button('File Backups','Set Up Backup…','backups',needs('Pika Backup',cap.backups))], 'Use the backup manager to choose folders, an archive location and a backup schedule.'))
   result.push(card('System Generations',(stateData.updates?.generations || []).map(generation=>named(info(generation.name,generation.date))), 'Generations bring back an earlier system configuration. They are not backups of your personal files.'))
  }else if(pageId==='auto-lock'){
   result.push(card('On Battery',[
    idleTime('Dim the display','batteryDim',1800),
    idleTime('Lock and turn the display off','batteryLock',3600,{description:'A call or a playing video holds this back, and so does Keep Awake.'}),
    idleTime('Sleep','batterySleep',7200)
   ]))
   result.push(card('On Power Adapter',[
    pref('Lock Automatically When Idle','session','autoLock','switch'),
    idleTime('Lock and turn the display off','lockAfter',3600,{minimum:60,available:SettingsPreferences.session.autoLock,description:'A call or a playing video holds this back, and so does Keep Awake.'}),
    idleTime('Sleep','powerSleep',7200)
   ]))
  }else if(pageId==='appearance'){
   result.push(card('Appearance',[
    choice('Appearance',['Light','Dark','Automatic'],SettingsPreferences.profile.autoAppearance ? 2:Theme.isLight ? 0:1,'appearance'),
    choice('Liquid Glass',[I18n.tr('Clear','material'),'Tinted'],Theme.glassValue('*','tintAlpha')>.56 ? 1:0,'glass-look'),
    choice('Accent Color',['Wallpaper','Custom'],ShellConfig.options.appearance.accentMode==='auto' ? 0:1,'accent-source'),
    choice('Icon & Widget Style',['Automatic','Full Color',I18n.tr('Clear','style'),'Tinted','Transparent'],['auto','color','clear','tinted','transparent'].indexOf(WidgetState.widgetStyle),'widget-style'),
    pref('Show Network on Lock Screen','profile','showLockNetwork','switch'),
    choice('Tint Color',['Wallpaper','Custom'],ShellConfig.options.appearance.iconTintMode==='auto' ? 0:1,'icon-source'),nav('glass')
   ]))
  }
  if(pageId==='appearance')result.push(card('Interface Scale',[
   choice('Shell Scale',['75%','90%','100%','110%','125%','150%','175%','200%'],[.75,.9,1,1.1,1.25,1.5,1.75,2].indexOf(ShellConfig.options.general.shellScale),'shell-scale'),
   button('Apply Shell Scale','Apply & Reload','apply-shell-scale')
  ],'Reloads only the shell. Application and monitor scaling are unchanged.'))
  return result
 }
 function apply(row,value){
  const name=row.action
  if(name==='shell-scale'){ShellConfig.options.general.shellScale=[.75,.9,1,1.1,1.25,1.5,1.75,2][value];return}
  if(name==='apply-shell-scale'){
   if(SettingsPreferences.locked){return}
   Quickshell.execDetached(['systemd-run','--user','--scope','--slice=session.slice','--collect','--quiet','--','sh','-c','sleep 0.7; rice-shell restart']);return
  }
  if(name==='remotePower'){sendRemote(value?'enable':'disable');return}
  if(name==='remoteOptions'){remoteDetails=!remoteDetails;sendRemote('status');return}
  if(name==='remoteOption'){sendRemote('configure',{key:row.key,index:value});return}
  if(name==='remoteAudio'){sendRemote('configure',{key:'stream_audio',index:value?0:1});return}
  if(name==='remotePin'){if(value)sendRemote('pair',{pin:value});return}
  if(name==='remoteLAN'){sendRemote(remote.lan?'revoke':'allow');return}
  if(name==='remoteRemove'){sendRemote('remove',{uuid:row.uuid});return}
  if(name==='account-photo'){accountPhotoPicker.open();return}
  if(name==='navigate'){navigate(row.target);return}
  if(name==='pref'){
   if(['start','end'].includes(row.key) && !/^([01]\d|2[0-3]):[0-5]\d$/.test(value)){SettingsState.error='Enter a valid time in 24-hour format.';return}
   if(row.group==='profile' && row.key==='displayName')value=String(value).slice(0,SettingsPreferences.displayNameLimit)
   SettingsPreferences[row.group][row.key]=value;return
  }
  if(name==='stream-hide-scope'){SettingsPreferences.session.streamHideScope=value===1 ? 'all':'active';return}
  if(name==='shortcut-save'){SettingsState.change(name,{label:row.target,value:value});return}
  if(name==='shortcut-reset'){SettingsState.change('shortcut-save',{reset:true,label:row.target || ''});return}
  if(name==='cursor-theme'){SettingsPreferences.input('qi-cursor:theme',['MacTahoe-cursors','MacTahoe-dark-cursors','Bibata-Modern-Classic'][value]);return}
  if(name==='cursor-color'){SettingsPreferences.input('qi-cursor:color',['original','#ffffff','#007aff','#ff2d82','#34c759','#ffcc00','#ff3b30','#9b59b6'][value]);return}
  if(name==='input'){SettingsPreferences.input(row.key,value);return}
  if(name==='input-reset'){
   const next=Object.assign({},SettingsPreferences.inputOverrides)
   for(const key of Object.keys(next)){
    const owner=key.startsWith('input:touchpad:') ? 'trackpad':key.startsWith('input:kb_') || key.startsWith('input:repeat_') ? 'keyboard':(key.startsWith('cursor:') || key.startsWith('qi-cursor:')) || ['input:sensitivity','input:accel_profile','input:natural_scroll','input:scroll_factor'].includes(key) ? 'mouse':''
    if(owner===pageId)delete next[key]
   }
   SettingsPreferences.inputOverrides=next;return
  }
  if(name==='input-layout'){const next=Object.assign({},SettingsPreferences.inputOverrides);const layouts=(stateData.input?.layouts || []).slice();const current=SettingsPreferences.inputOverrides['input:kb_layout'] || stateData.input?.values?.['input:kb_layout'] || 'us';if(!layouts.some(v=>v.id===current))layouts.unshift({id:current,label:current});if(!layouts[value])return;next['input:kb_layout']=layouts[value].id;next['input:kb_variant']='';SettingsPreferences.inputOverrides=next;return}
  if(name==='input-variant'){const layout=SettingsPreferences.inputOverrides['input:kb_layout'] || stateData.input?.values?.['input:kb_layout'] || 'us';const variants=(stateData.input?.layouts?.find(v=>v.id===layout)?.variants || [{id:'',label:I18n.tr('Default')}]).slice();if(variants[value])SettingsPreferences.input('input:kb_variant',variants[value].id);return}
  if(name==='input-accel'){SettingsPreferences.input('input:accel_profile',value===1 ? 'adaptive':'flat');return}
  if(name==='folder'){SettingsState.open(['quickintosh-finder',row.target]);return}
  if(name==='clock-format-preset'){customClockFormat=value===4;if(value<4)ShellConfig.options.topbar.clockFormat=clockFormats[value];return}
  if(name==='clock-format'){ShellConfig.options.topbar.clockFormat=value;return}
  if(name==='holiday-region'){SettingsPreferences.holidayRegion=['auto','BR','US','ES','PT','MX','GB','CA'][value];return}
  if(name==='temperature'){Calls.Prefs.set('weatherFahrenheit',value===1);return}
  if(name==='language'){ShellConfig.options.general.language=['auto','en','es','pt_BR'][value];return}
  if(name==='call-ringtone'){chooseSound('callRingtone',['opening','reflection','custom'][value],'callRingtoneFile',callRingtonePicker);return}
  if(name==='call-ringtone-file'){callRingtonePicker.open();return}
  if(name==='notification-sound'){chooseSound('sound',NotificationAudio.keys[value],'soundFile',notificationSoundPicker);return}
  if(name==='notification-file'){notificationSoundPicker.open();return}
  if(name==='notification-preview'){NotificationAudio.play(true,null,null);return}
  if(name==='notification-placement'){SettingsPreferences.notifications.placement=value===1 ? 'corner':'island';return}
  if(name==='notification-app'){selectedApp=notificationApps[value];return}
  if(name==='app-rule'){SettingsPreferences.rule(notificationApp,row.key,value);return}
  if(name==='lock-notifications'){ShellConfig.options.lockscreen.showNotifications=value;return}
  if(name==='preview'){SettingsPreferences.notifications.previews=['always','unlocked','never'][value];return}
  if(name==='focus-profile'){FocusState.select(FocusState.profiles[value].id);return}
  if(name==='focus-app'){const names=String(FocusState.edited.apps || '').split(',').map(s=>s.trim()).filter(s=>s && s!==notificationApp);if(value)names.push(notificationApp);FocusState.edit('apps',names.join(', '));return}
  if(name==='focus-edit'){
   if(['start','end'].includes(row.key) && !/^([01]\d|2[0-3]):[0-5]\d$/.test(value)){SettingsState.error=I18n.tr('Enter a valid time in 24-hour format.');return}
   if(row.key==='name' && !String(value).trim()){SettingsState.error=I18n.tr('Enter a profile name.');return}
   FocusState.edit(row.key,value);return
  }
  if(name==='focus-mode'){FocusState.edit(row.key,value===1 ? 'silence':'allow');return}
  if(name==='focus-add'){FocusState.add();return}
  if(name==='focus-remove'){FocusState.remove();return}
  if(name==='focus-profile-day'){const days=(FocusState.edited.days || []).filter(day=>day!==row.target);if(value)days.push(row.target);FocusState.edit('days',days.sort());return}
  if(name==='focus-day'){const days=SettingsPreferences.focus.days.filter(day=>day!==row.target);if(value)days.push(row.target);SettingsPreferences.focus.days=days.sort();return}
  if(name==='dnd'){ShellConfig.options.session.focus=value;if(!value)SettingsPreferences.focus.endAt=0;return}
  if(name==='focus-duration'){SettingsPreferences.focus.endAt=value===0 ? 0:value===1 ? Date.now()+3600000:nextEvening();return}
  if(name==='usage-clear'){confirmAction='usage-clear';confirmText='Clear the locally recorded app activity?';confirmation.present();return}
  if(name==='default-app'){const app=handlers(row.mime)[value];if(app)SettingsState.change('default-app',{mime:row.mime,app:app.id});return}
  if(name==='keyboard-profile'){SettingsState.change('keyboard-profile',{profile:value===1 ? 'legacy':'macos'});return}
  if(name==='check-updates'){SettingsState.error='';SettingsState.query('update-check',true);return}
  if(name==='quickintosh-update-auto'){SettingsState.change('quickintosh-update-auto',{enabled:value});return}
  if(name==='quickintosh-update-session'){SettingsState.open(['rice-shell','action','session']);return}
  if(name==='quickintosh-update-setup'){SettingsState.open(['kitty','--hold','--title','Quickintosh Update','-e','/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3','-I','/nix/store/vka5gw48njkn264rx3f106g5c4s4dsv4-update.py','setup']);return}
  if(name.startsWith('quickintosh-update-')){SettingsState.change('quickintosh-update',{action:name.slice('quickintosh-update-'.length)});return}
  if(name==='login-toggle'){SettingsState.change(name,{id:row.target,enabled:value});return}
  if(name==='network-profile'){SettingsState.change(value ? 'network-up':'network-down',{uuid:row.target});return}
  if(name==='audio-output' || name==='audio-input'){const list=name==='audio-output' ? liveAudio.snapshot.outputs:liveAudio.snapshot.inputs;if(list?.[value])SettingsState.change('audio-default',{id:list[value].id});return}
  if(name==='audio-volume' || name==='audio-mute'){
   const node=row.target==='output' ? liveAudio.sink : liveAudio.source
   if(node?.audio){
    if(name==='audio-volume')node.audio.volume=value
    else node.audio.muted=value
   }
   return
  }
  if(name==='permission-app'){const app=stateData.privacy?.flatpaks?.[value];if(!app)return;selectedPermissionApp=app.id;SettingsState.query('permissions',true,{app:selectedPermissionApp});return}
  if(name==='permission'){SettingsState.change('flatpak-permission',{app:row.target,permission:row.permission,enabled:value});return}
  if(name==='add-queue'){addQueue.present();return}
  if(name==='choose-pdf'){pdfPicker.queue=row.target;pdfPicker.open();return}
  if(name==='printer-default' || name==='printer-start' || name==='printer-stop' || name==='scanner-search'){
   SettingsState.change(name,{name:row.target || ''});return
  }
  if(name==='server-name'){serverName=value;return}
  if(name==='server-address'){serverAddress=value;return}
  if(name==='server-remove'){SettingsPreferences.servers=SettingsPreferences.servers.filter((item,index)=>index!==row.target);return}
  if(name==='server-open'){SettingsState.change('open-server',{url:row.target});return}
  if(name==='server-add'){const authority=serverAddress.split('://')[1]?.split('/')[0] || '';if(authority.includes('@') && authority.split('@')[0].includes(':')){SettingsState.error='Enter a server address without a password.';return}if(!/^(sftp|smb|davs?|ftp):\/\/[^\s]+$/.test(serverAddress)){SettingsState.error='Enter a supported server address.';return}if(!SettingsPreferences.servers.some(server=>server.url===serverAddress))SettingsPreferences.servers=SettingsPreferences.servers.concat([{name:serverName || serverAddress,url:serverAddress}]);SettingsState.change('open-server',{url:serverAddress});return}
  if(name==='gaming'){SettingsState.open(['quickintosh','ipc','call','rice',name]);return}
  if(name==='game-mode'){SettingsState.change('game-mode',{enabled:!!value});return}
  if(name==='appearance'){AppearanceState.chooseAppearance(['light','dark','auto'][value]);return}
  if(name==='glass-look'){Theme.setGlassParam('*','tintAlpha',value===0 ? .12:.62);return}
  if(name==='accent-source'){ShellConfig.options.appearance.accentMode=value===0 ? 'auto':'manual';return}
  if(name==='icon-style'){ShellConfig.options.appearance.iconStyle=value===1 ? 'tinted':'color';return}
  if(name==='icon-source'){ShellConfig.options.appearance.iconTintMode=value===0 ? 'auto':'manual';return}
  if(name==='accent'){if(/^#[0-9a-fA-F]{6}$/.test(value))Theme.setAccent(value);else SettingsState.error='Enter a valid hexadecimal color.';return}
  if(name==='widget-style'){WidgetState.widgetStyle=['auto','color','clear','tinted','transparent'][value];ShellConfig.options.appearance.iconStyle=value===3 ? 'tinted':'color';return}
  if(name==='dock-tint'){ShellConfig.options.dockAppearance.iconTint=value;return}
  if(name==='hotspot'){Hotspot.setEnabled(!!value);return}
  if(name==='hotspot-ssid'){Hotspot.configure({ssid:String(value)});return}
  if(name==='hotspot-password'){Hotspot.configure({password:String(value)});return}
  if(name==='hotspot-source'){const device=Hotspot.sourceOptions[value];if(device!==undefined)Hotspot.configure({source:device});return}
  if(name==='hotspot-band'){const band=['any','2.4','5'][value];if(band)Hotspot.configure({band:band});return}
  if(name==='hotspot-auto-off'){Hotspot.configure({autoOff:!!value});return}
  if(name==='hotspot-install'){const command=Hotspot.state.installCommand || [];if(command.length)SettingsState.open(['kitty','--hold','--title',I18n.tr('Install dnsmasq'),'-e'].concat(command));return}
  const commands={password:['kitty','--hold','--title','Change Password','-e','passwd'],passwords:['seahorse'],backups:['pika-backup'],scanner:['simple-scan'],'network-editor':['nm-connection-editor'],steam:['steam']}
  if(commands[name]){SettingsState.open(commands[name]);return}
  if(name==='printing')Qt.openUrlExternally('http://localhost:631/printers/')
 }
 property var scanners:null
 Timer{
  interval:15000
  repeat:true
  running:root.pageId==='printers' && root.visible && !!root.stateData.printers?.available
  onTriggered:SettingsState.query('printers',true)
 }
 AccountDialogs.FileDialog{
  id:pdfPicker
  property string queue:''
  title:I18n.tr('Print a PDF')+' · '+queue
  nameFilters:['PDF (*.pdf *.PDF)']
  onAccepted:SettingsState.change('printer-pdf',{name:queue,file:decodeURIComponent(selectedFile.toString().replace(/^file:../,''))})
 }
 SettingsTaskDialog{
  id:addQueue
  owner:root;
  width:Math.min(400,parent.width-32)
  modal:true
  focus:true
  padding:20
  header:null
  footer:null
  background:Rectangle{radius:16;color:Theme.isLight ? '#f2f2f4':'#28282a'}
  contentItem:ColumnLayout{
   spacing:12
   Text{text:I18n.tr('Add Printer');font.pixelSize:16;font.weight:Font.DemiBold;color:Theme.textPrimary}
   TahoeField{id:queueName;Layout.fillWidth:true;maximumLength:63;placeholderText:I18n.tr('Printer name');Accessible.name:placeholderText}
   TahoeField{id:queueUri;Layout.fillWidth:true;placeholderText:I18n.tr('ipp://printer.local/ipp/print');Accessible.name:I18n.tr('Printer address')}
   RowLayout{
    Layout.alignment:Qt.AlignRight
    TahoeButton { settingsAction:true;text:I18n.tr('Cancel');onClicked:addQueue.close()}
    TahoeButton { settingsAction:true;
     text:I18n.tr('Add Printer')
     highlighted:true
     enabled:queueName.text.trim().length>0 && queueUri.text.trim().length>0
     onClicked:{SettingsState.change('printer-add',{name:queueName.text,uri:queueUri.text});addQueue.close()}
    }
   }
  }
 }
 property string confirmAction:''
 property string confirmText:''
 SettingsTaskDialog{
  id:confirmation
  owner:root;
  width:Math.min(400,parent.width-32)
  modal:true
  focus:true
  padding:20
  header:null
  footer:null
  background:Rectangle{
   radius:18
   color:Theme.isLight ? '#f2f2f4':'#28282a'
   border.width:SettingsPreferences.accessibility.increaseContrast ? 2:1
   border.color:SettingsPreferences.accessibility.increaseContrast ? Theme.textSecondary:Theme.isLight ? '#12000000':'#10ffffff'
  }
  contentItem:ColumnLayout{
   spacing:8
   Text{
    visible:root.confirmAction==='upgrade' || root.confirmAction==='resume'
    Layout.fillWidth:true
    text:I18n.tr('Software Update')
    color:Theme.textPrimary
    font.pixelSize:16
    font.weight:Font.DemiBold
    wrapMode:Text.WordWrap
   }
   Text{
    Layout.fillWidth:true
    text:I18n.tr(root.confirmText)
    color:Theme.textPrimary
    font.pixelSize:13
    wrapMode:Text.WordWrap
   }
   RowLayout{
    Layout.fillWidth:true
    Layout.topMargin:12
    spacing:10
    TahoeButton { settingsAction:true;
     Layout.fillWidth:true
     Layout.preferredWidth:1
     Layout.preferredHeight:36
     id:cancelConfirmation
     text:I18n.tr('Cancel')
     background:Rectangle{
      radius:9
      color:Theme.isLight ? (cancelConfirmation.down ? '#dedede':cancelConfirmation.hovered ? '#e8e8e8':'#f1f1f1')
                          : (cancelConfirmation.down ? '#555557':cancelConfirmation.hovered ? '#48484a':'#3a3a3c')
      border.width:cancelConfirmation.visualFocus || SettingsPreferences.accessibility.increaseContrast ? 2:1
      border.color:cancelConfirmation.visualFocus ? Theme.accent:SettingsPreferences.accessibility.increaseContrast ? Theme.textSecondary:Theme.isLight ? '#12000000':'#10ffffff'
     }
     onClicked:confirmation.close()
    }
    TahoeButton { settingsAction:true;
     Layout.fillWidth:true
     Layout.preferredWidth:1
     Layout.preferredHeight:36
     text:I18n.tr('Continue')
     highlighted:true
     onClicked:{
      confirmation.close()
      SettingsState.change('usage-clear',{})
     }
    }
   }
  }
 }
 ColumnLayout{
  id:column;width:root.availableWidth-48;x:24;y:16;spacing:18
  Loader{
   Layout.fillWidth:true
   active:root.pageId==='general'
   visible:active
   sourceComponent:SettingsCard{
    ColumnLayout{
     Layout.fillWidth:true;Layout.topMargin:12;Layout.bottomMargin:12;spacing:7
     SettingsSidebarIcon{
      Layout.alignment:Qt.AlignHCenter
      Layout.preferredWidth:52;Layout.preferredHeight:52
      source:Quickshell.shellDir+'/assets/icons/settings-png/general-header.png'
     }
     Text{
      Layout.fillWidth:true;text:I18n.tr('General');horizontalAlignment:Text.AlignHCenter
      font.family:'SF Pro Display';font.pixelSize:21;font.weight:Font.DemiBold;color:Theme.textPrimary
     }
     Text{
      Layout.fillWidth:true;horizontalAlignment:Text.AlignHCenter;wrapMode:Text.Wrap
      text:I18n.tr('Manage system updates, storage, language and startup settings.')
      font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary
     }
    }
   }
  }
  Loader{
   Layout.fillWidth:true
   visible:active
   active:root.pageId==='storage'
   sourceComponent:StoragePanel{}
  }
  Loader{
   Layout.fillWidth:true;Layout.preferredHeight:active ? 142:0;active:root.pageId==='appearance';visible:active
   sourceComponent:RowLayout{
    spacing:16
    Repeater{model:['Light','Dark','Automatic'];delegate:ColumnLayout{
     required property string modelData;required property int index;Layout.fillWidth:true;spacing:9
     readonly property bool selected:SettingsPreferences.profile.autoAppearance ? index===2:index===(Theme.isLight ? 0:1)
     Rectangle{
      Layout.fillWidth:true;Layout.preferredHeight:96;radius:11;color:index===1 ? '#232428':'#e5e6ed';border.width:selected ? 3:1;border.color:selected ? Theme.accent:'#50696a72'
      Rectangle{x:12;y:12;width:parent.width-24;height:parent.height-24;radius:7;color:index===1 ? '#3d3d43':'#fafafa';border.width:1;border.color:'#30505050'
       Rectangle{anchors{left:parent.left;top:parent.top;bottom:parent.bottom}width:parent.width*.28;radius:7;color:index===1 ? '#55555d':'#d0d3df'}
       Text{anchors.centerIn:parent;text:I18n.tr('Aa');font.family:'SF Pro Display';font.pixelSize:23;color:index===1 ? 'white':'#30313b'}
       Rectangle{visible:index===2;anchors{right:parent.right;top:parent.top;bottom:parent.bottom}width:parent.width*.4;radius:7;color:'#34343c';Text{anchors.centerIn:parent;text:I18n.tr('Aa');font.pixelSize:19;color:'white'}}
      }
      MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:root.apply({action:'appearance'},index)}
     }
     Text{Layout.alignment:Qt.AlignHCenter;text:I18n.tr(modelData);color:Theme.textPrimary;font.pixelSize:12}
    }}
   }
  }
  Loader{
   Layout.fillWidth:true;Layout.preferredHeight:active ? (root.pageId==='about' ? 144:160):0;active:['account','about'].includes(root.pageId);visible:active
   sourceComponent:Item{
    ColumnLayout{anchors.centerIn:parent;spacing:9
     AccountAvatar{
      visible:root.pageId==='account'
      Layout.alignment:Qt.AlignHCenter
      Layout.preferredWidth:72
      Layout.preferredHeight:72
     }
     Image{visible:root.pageId!=='account';Layout.alignment:Qt.AlignHCenter;Layout.preferredWidth:72;Layout.preferredHeight:72;source:visible ? IconResolver.byName('computer'):'';sourceSize:Qt.size(144,144);fillMode:Image.PreserveAspectFit;asynchronous:true}
     Text{Layout.alignment:Qt.AlignHCenter;text:root.pageId==='storage' ? SettingsState.bytes((root.stateData['storage-details'] || root.stateData.storage)?.total):root.pageId==='account' ? ProfileState.displayName || I18n.tr('Your Account'):root.stateData.system?.hostname || I18n.tr('This Computer');font.family:'SF Pro Display';font.pixelSize:22;font.weight:Font.DemiBold;color:Theme.textPrimary}
     Text{Layout.alignment:Qt.AlignHCenter;text:root.pageId==='storage' ? SettingsState.bytes((root.stateData['storage-details'] || root.stateData.storage)?.free)+' '+I18n.tr('available'):root.pageId==='account' ? I18n.tr('Local Account'):root.stateData.system?.os || '';font.pixelSize:12;color:Theme.textSecondary}
    }
   }
  }
  Loader{
   active:root.pageId==='shortcuts';visible:active
   Layout.fillWidth:true;Layout.preferredHeight:active ? Math.max(280,root.availableHeight-40):0
   sourceComponent:ShortcutList{}
  }

  AudioShare{visible:root.pageId==='audio-share';active:visible && !!QsWindow.window?.visible}
  Loader{Layout.fillWidth:true;active:root.pageId==='sound-advanced';visible:active;source:'ApplicationMixer.qml'}
  Repeater{
   model:ScriptModel{values:root.sections;objectProp:'id'}
   delegate:SettingsCard{
    id:section;required property var modelData;visible:modelData.rows.length>0;title:I18n.tr(modelData.title)===I18n.tr(SettingsCatalog.page(root.pageId)?.title || '') ? '':modelData.title;footer:modelData.footer
    Repeater{
     model:ScriptModel{values:section.modelData.rows;objectProp:'id'}
     delegate:SettingsRow{
      required property var modelData;required property int index
      routeIcon:root.pageId==='general' && modelData.action==='navigate' ? SettingsCatalog.page(modelData.target)?.icon || '' : ''
      objectName:'settings-row-'+modelData.id
      liveVolume:modelData.action==='audio-volume'
      livePercentage:liveVolume || (modelData.action==='pref' && modelData.group==='notifications' && modelData.key==='soundVolume')
      valueIdentity:modelData.action==='audio-volume' ? String(modelData.target==='output' ? liveAudio.snapshot.output.id:liveAudio.snapshot.input.id):modelData.id
      label:modelData.label;literal:!!modelData.literal;description:modelData.description || '';kind:modelData.kind;value:modelData.clock ? root.nowText:modelData.value || '';checked:!!modelData.checked
      maximumLength:modelData.maximumLength===undefined ? 32767:modelData.maximumLength
      choices:modelData.choices || [];selection:modelData.selection===undefined ? -1:modelData.selection;number:modelData.number || 0;minimum:modelData.minimum || 0;maximum:modelData.maximum===undefined ? 1:modelData.maximum;step:modelData.step || .01
      secondaryButtonText:modelData.action==='account-photo' && ProfileState.avatarPath ? I18n.tr('Remove Photo') : ''
      onSecondaryActivated:{
       SettingsPreferences.profile.hideSystemAvatar=true
       SettingsPreferences.profile.avatar=''
      }
      buttonText:modelData.buttonText || 'Open…';available:modelData.available!==false;separator:index<section.modelData.rows.length-1
      resetVisible:!!modelData.resetVisible;resetEnabled:!!modelData.resetEnabled
      onResetRequested:root.apply({action:'shortcut-reset',target:modelData.target},null)
      onActivated:root.apply(modelData,null);onToggled:value=>root.apply(modelData,value);onPicked:index=>root.apply(modelData,index);onEdited:value=>root.apply(modelData,value);onCommitted:value=>root.apply(modelData,value)
     }
    }
   }
  }
  ColorSetting{visible:root.pageId==='appearance' && ShellConfig.options.appearance.accentMode==='manual';label:I18n.tr('Accent color');value:Theme.accent;onPicked:value=>Theme.setAccent(String(value))}
  ColorSetting{visible:root.pageId==='appearance' && ShellConfig.options.appearance.iconStyle==='tinted' && ShellConfig.options.appearance.iconTintMode==='manual';label:I18n.tr('Icon tint');value:AppearanceState.iconColor;onPicked:value=>{ShellConfig.options.appearance.iconDarkColor=String(value);ShellConfig.options.appearance.iconLightColor=String(value)}}
  BusyIndicator{Layout.alignment:Qt.AlignHCenter;visible:!!SettingsState.loading[root.current?.query || ''] && !(root.current?.query==='network' && root.stateData.network);running:visible;implicitWidth:24;implicitHeight:24}
 }
}
