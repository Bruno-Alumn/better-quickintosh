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
 readonly property var ethernetMonitor: pageId === 'network' ? NetworkManager : null
 onEthernetMonitorChanged: if (ethernetMonitor) Wired.refresh()
 LiveSettingsAudio{id:liveAudio;active:root.pageId==='sound' && root.visible && !!QsWindow.window?.visible}
 AccountDialogs.FileDialog{
  id:accountPhotoPicker;title:I18n.tr('Choose Account Picture');fileMode:AccountDialogs.FileDialog.OpenFile
  nameFilters:['Images (*.png *.jpg *.jpeg *.webp *.avif)']
  onAccepted:{
   SettingsPreferences.profile.avatar=decodeURIComponent(selectedFile.toString().replace(/^file:\/\//,''))
   SettingsPreferences.profile.hideSystemAvatar=false
  }
 }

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
  onAccepted:{SettingsPreferences.notifications.soundFile=selectedFile.toString();SettingsPreferences.notifications.sound='custom'}
 }

 CallDialogs.FileDialog{
  id:callRingtonePicker;title:I18n.tr('Choose Call Ringtone');nameFilters:['Audio (*.wav *.ogg *.mp3 *.m4r *.m4a *.flac *.aiff *.caf)']
  onAccepted:{SettingsPreferences.notifications.callRingtoneFile=selectedFile.toString();SettingsPreferences.notifications.callRingtone='custom'}
 }

 readonly property var current:SettingsCatalog.page(pageId)
 readonly property var stateData:SettingsState.data
 readonly property var apps:stateData.apps?.apps || []
 readonly property var notificationApps:Array.from(new Set(SettingsPreferences.notifications.appNames.concat(apps.map(app=>app.name)))).sort((a,b)=>a.localeCompare(b))
 readonly property string notificationApp:selectedApp || notificationApps[0] || ''
 readonly property var sections:build()
 readonly property string helpText:sections.map(section=>section.footer).filter(Boolean).join('\n\n')
 clip:true;contentWidth:availableWidth;contentHeight:column.y+column.implicitHeight+24
 ScrollBar.horizontal.policy:ScrollBar.AlwaysOff
 ScrollBar.vertical:SettingsScrollBar{parent:root;x:root.width-width;y:0;height:root.height;z:20}

 function row(label,kind,extra){return Object.assign({id:label,label:label,kind:kind || 'info'},extra || {})}
 function card(title,rows,footer){return {id:title || pageId,title:title,rows:rows || [],footer:I18n.tr(footer || '')}}
 function nav(id){const page=SettingsCatalog.rawPages.find(p=>p.id===id);return row(page.title,'navigate',{action:'navigate',target:id})}
 function info(label,value){return row(label,'info',{value:value===undefined || value===null || value==='' ? I18n.tr('Not available'):String(value)})}
 function toggle(label,checked,action,extra){return row(label,'switch',Object.assign({checked:!!checked,action:action},extra || {}))}
 function choice(label,choices,index,action,extra){return row(label,'choice',Object.assign({choices:choices,selection:index,action:action},extra || {}))}
 function button(label,caption,action,extra){return row(label,'button',Object.assign({buttonText:caption,action:action},extra || {}))}
 function pref(label,group,key,kind,extra){const value=SettingsPreferences[group][key];return row(label,kind,Object.assign({action:'pref',group:group,key:key,checked:value,value:value===undefined ? '':String(value),number:Number.isFinite(Number(value)) ? Number(value):0},extra || {}))}
 // A time of quickintosh-idled, in seconds, shown in minutes (there is room for five characters); all the way to the left is never.
 function idleTime(label,key,maximum,extra){const seconds=SettingsPreferences.session[key];return pref(label,'session',key,'slider',Object.assign({minimum:0,maximum:maximum,step:60,value:seconds>0 ? Math.round(seconds/60)+' m':I18n.tr('Never')},extra || {}))}
 function inputLabel(key,value){
  if(value===undefined || value===null)return ''
  if(key==='input:repeat_delay')return value+' ms'
  if(key==='input:repeat_rate')return value+' /s'
  if(key==='cursor:inactive_timeout')return Number(value)===0 ? I18n.tr('Never'):value+' s'
  return String(value)
 }
 function focusDurationSelection(){const date=new Date();date.setHours(20,0,0,0);return SettingsPreferences.focus.endAt<=0 ? 0:Math.abs(SettingsPreferences.focus.endAt-date.getTime())<1000 ? 2:1}
 function input(label,key,kind,extra){const value=SettingsPreferences.inputOverrides[key]===undefined ? stateData.input?.values?.[key]:SettingsPreferences.inputOverrides[key];return row(label,kind,Object.assign({action:'input',key:key,number:Number.isFinite(Number(value)) ? Number(value):0,checked:!!value,value:inputLabel(key,value),available:value!==undefined},extra || {}))}
 function permissionSelection(){if(pageId!=='app-permissions')return;const id=selectedPermissionApp || stateData.privacy?.flatpaks?.[0]?.id;if(id && stateData.permissions?.app!==id)SettingsState.query('permissions',false,{app:id})}
 function refresh(){const name=current?.query;if(name)SettingsState.query(name);if(['account','about'].includes(pageId))SettingsState.query('system');if(['notifications','focus'].includes(pageId))SettingsState.query('apps');if(pageId==='sound')SettingsState.query('audio');if(pageId==='games')SettingsState.query('main');if(pageId==='shortcuts')SettingsState.query('shortcuts');permissionSelection()}
 Component.onCompleted:refresh()
 onPageIdChanged:{if(contentItem)contentItem.contentY=0;selectedApp='';selectedPermissionApp='';pageRefresh.restart()}
 Timer{id:pageRefresh;interval:0;onTriggered:root.refresh()}
 Connections{target:SettingsState;function onReadyChanged(){root.refresh()}function onDataChanged(){root.permissionSelection()}function onCompleted(name,result){if(name==='game-mode')SettingsState.query('main',true);if(['audio-volume','audio-mute','audio-default'].includes(name))SettingsState.query('audio',true);if(name==='default-app'){const next=Object.assign({},SettingsPreferences.defaultApps);next[result.mime]=result.app;SettingsPreferences.defaultApps=next;SettingsState.query('apps',true);}if(name==='login-toggle')SettingsState.query('login',true);if(name.startsWith('network-'))SettingsState.query('network',true);if(name==='printer-default')SettingsState.query('printers',true);if(name==='flatpak-permission'){const id=root.selectedPermissionApp || root.stateData.privacy?.flatpaks?.[0]?.id;if(id)SettingsState.query('permissions',true,{app:id})}if(name==='usage-clear')SettingsState.query('usage',true);if(name==='shortcut-save')SettingsState.query('shortcuts',true)}}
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
   const checked=stateData['update-check'] || stateData.updates?.check || {}
   const arch=stateData.updates?.provider==='arch'
   const pending=checked.pending ?? stateData.updates?.pending ?? false
   const resume=pending && !checked.changes?.length
   result.push(card('Software Update',[
    info('Installed Version',stateData.updates?.system || sys.os),
    info('Last Checked',checked.checkedAt || I18n.tr('Not checked')),
    info('Available Updates',checked.changes ? String(checked.changes.length)+(arch?' packages':' updated inputs'):'Check for updates to see available versions'),
    button('Check for Updates',stateData && SettingsState.loading['update-check'] ? 'Checking…':'Check Now','check-updates',{available:!SettingsState.loading['update-check']}),
    button(resume?'Prepare Current Configuration':'Install System Updates',resume?'Review Build…':'Review Update…',resume?'resume':'upgrade',{available:(resume || !!checked.changes?.length) && !SettingsState.loading['update-check']})
   ],arch?'Review the full Arch system upgrade in the terminal.':resume?'The lock file is newer than the last system generation. Prepare it for the next boot without changing versions.':'Checks remote NixOS inputs. Updates take effect after restart.'))
   if(checked.changes?.length)result.push(card('Available',checked.changes.map(item=>info(item.input,String(item.after ?? 'Removed').slice(0,12)))))
  }else if(pageId==='storage'){
   const disk=stateData['storage-details'] || stateData.storage || {}
   result.push(card('Storage',[info('Used',SettingsState.bytes(disk.used)),info('Available',SettingsState.bytes(disk.free)),info('Capacity',SettingsState.bytes(disk.total)),button('Storage Categories',SettingsState.loading['storage-details'] ? 'Calculating…':'Calculate Sizes','storage-details',{available:!SettingsState.loading['storage-details']})]))
   if(disk.folders?.length)result.push(card('Documents & Files',disk.folders.map(item=>row(item.name,'navigate',{value:SettingsState.bytes(item.size),action:'folder',target:item.path})),'Select a category to open it in Finder.'))
  }else if(pageId==='defaults'){
   const labels={'x-scheme-handler/http':'Default web browser','x-scheme-handler/mailto':'Email','text/plain':'Text documents','application/pdf':'PDF documents','image/png':'PNG images','video/mp4':'MP4 videos','audio/mpeg':'MP3 audio'}
   result.push(card('Default Applications',Object.keys(labels).map(mime=>choice(labels[mime],apps.map(a=>a.name),apps.findIndex(a=>a.id===stateData.apps?.defaults?.[mime]),'default-app',{mime:mime,available:apps.length>0})), 'These application associations belong to the Quickintosh desktop profile.'))
  }else if(pageId==='login'){
   result.push(card('Open at Login',(stateData.login?.items || []).map(item=>toggle(item.name,item.enabled,'login-toggle',{target:item.id,description:item.description})), 'Choose which applications start when you sign in. The original login-item preferences are restored when leaving this rice.'))
   if(!stateData.login?.items?.length)result.push(card('Login Items',[info('Applications','No desktop autostart entries found')]))
  }else if(pageId==='datetime'){
   result.push(card('Date & Time',[info('Current Date',stateData.datetime?.date),info('Time Zone',stateData.datetime?.Timezone),info('Automatic Time',stateData.datetime?.NTP===undefined ? undefined:stateData.datetime.NTP==='yes' ? 'On':'Off'),info('Clock Synchronization',stateData.datetime?.NTPSynchronized===undefined ? undefined:stateData.datetime.NTPSynchronized==='yes' ? 'Synchronized':'Not synchronized')],'The system clock is managed by NixOS. Display formatting is configured separately for this shell.'))
   result.push(card('Clock Display',[choice('Date & Time Format',['Date and 24-hour time','Date and 12-hour time','24-hour time','12-hour time','Custom'],customClockFormat || !clockFormats.includes(ShellConfig.options.topbar.clockFormat) ? 4:clockFormats.indexOf(ShellConfig.options.topbar.clockFormat),'clock-format-preset'),...(customClockFormat || !clockFormats.includes(ShellConfig.options.topbar.clockFormat) ? [row('Custom Format','field',{value:ShellConfig.options.topbar.clockFormat,action:'clock-format',description:I18n.tr('Example: ddd d MMM HH:mm')})]:[]),nav('menubar')]))
  }else if(pageId==='language'){
   result.push(card('Preferred Language',[choice('Shell Language',['Automatic','English','Español','Português (Brasil)'],['auto','en','es','pt_BR'].indexOf(ShellConfig.options.general.language==='fr' ? 'en':ShellConfig.options.general.language),'language'),info('System Locale',stateData.datetime?.locale)],'The shell language is separate from the languages used by your applications.'))
  }else if(['network','vpn','sharing'].includes(pageId)){
   const network=stateData.network || {},profiles=network.profiles || [],vpn=profiles.filter(p=>['vpn','wireguard'].includes(p.type))
   if(pageId==='network') {
    for(const d of Wired.links) result.push(card('Ethernet · '+d.device,[
     info('Ethernet',Wired.status(d)),info('MAC',d.mac),info('IPv4',d.ip),info('IPv6',d.ipv6),
     info('Gateway',d.gateway),info('DNS',d.dns),info(Wired.tr('Velocidade','Speed','Velocidad'),d.speed)
    ]))
   }
   if(pageId==='sharing')result.push(card('Sharing',[info('Computer Name',network.hostname),button('Network Folders','Open Finder…','folder',{target:'network:///'})],'Sharing services and the computer name are managed by your NixOS configuration.'))
   else if(pageId==='network')result.push(card('Network Services',(network.devices || []).filter(d=>d.type!=='loopback').map(d=>info(d.device,d.state+' · '+d.connection))))
   if(pageId!=='sharing')result.push(card(pageId==='vpn' ? 'VPN Configurations':'Saved Connections',(pageId==='vpn' ? vpn:profiles.filter(p=>!['vpn','wireguard'].includes(p.type))).map(p=>toggle(p.name,!!p.device && p.device!=='--','network-profile',{target:p.uuid,description:p.type})), 'Network connections are shared by this computer.'))
   if(pageId==='vpn' && !vpn.length)result.push(card('VPN',[info('Configurations','No VPN profile configured')]))
   if(pageId!=='sharing')result.push(card('Configuration',[button('Connections','Edit Connections…','network-editor',{available:cap.networkEditor})]))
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
    row('Output volume','slider',{number:out.volume || 0,value:Math.round((out.volume || 0)*100)+'%',minimum:0,maximum:1,step:.01,action:'audio-volume',target:'output',available:!!out.available}),
    toggle('Mute',out.muted,'audio-mute',{target:'output',available:!!out.available})
   ]))
   result.push(card('Input',[
    choice('Select a device for sound input',inputs.map(n=>n.name),inputs.findIndex(n=>n.id===source.id),'audio-input',{available:inputs.length>0}),
    row('Input volume','slider',{number:source.volume || 0,value:Math.round((source.volume || 0)*100)+'%',minimum:0,maximum:1,step:.01,action:'audio-volume',target:'input',available:!!source.available}),
    toggle('Mute microphone',source.muted,'audio-mute',{target:'input',available:!!source.available})
   ]))
  }else if(pageId==='notifications'){
   result.push(card('Notification Settings',[
    button('Notification Sound','Sound Settings…','navigate',{target:'sound'}),
    pref('Allow Notification Banners','notifications','banners','switch'),
    choice('Banner Location',['Dynamic Island','Upper Right'],SettingsPreferences.notifications.placement==='corner' ? 1:0,'notification-placement'),
    toggle('Show Notifications on Lock Screen',ShellConfig.options.lockscreen.showNotifications,'lock-notifications'),
    choice('Show Previews',['Always','When Unlocked','Never'],['always','unlocked','never'].indexOf(SettingsPreferences.notifications.previews),'preview'),
    pref('Banner Duration','notifications','duration','slider',{minimum:2000,maximum:15000,step:1000})
   ]))
   result.push(card('Application Notifications',[
    choice('Application',notificationApps,notificationApps.indexOf(notificationApp),'notification-app',{available:notificationApps.length>0}),
    toggle('Allow Notifications',SettingsPreferences.appRule(notificationApp).allowed!==false,'app-rule',{key:'allowed',available:!!notificationApp}),
    toggle('Show Banners',SettingsPreferences.appRule(notificationApp).banners!==false,'app-rule',{key:'banners',available:!!notificationApp && SettingsPreferences.notifications.banners && SettingsPreferences.appRule(notificationApp).allowed!==false}),
    toggle('Play Sound',SettingsPreferences.appRule(notificationApp).sounds!==false,'app-rule',{key:'sounds',available:!!notificationApp})
   ]))
  }else if(pageId==='focus'){
   const p=FocusState.profile
   result.push(card('Focus',[
    choice('Profile',FocusState.profiles.map(p=>p.name),FocusState.profiles.findIndex(item=>item.id===p.id),'focus-profile'),
    row('Name','field',{value:p.name,action:'focus-edit',key:'name'}),
    toggle('Enable Focus',ShellConfig.options.session.focus,'dnd'),
    choice('Turn Off',['Manually','In 1 Hour','This Evening'],focusDurationSelection(),'focus-duration',{available:ShellConfig.options.session.focus}),
    button('New Profile','Add…','focus-add'),button('Delete Profile','Remove','focus-remove',{available:FocusState.profiles.length>1})
   ]))
   result.push(card('Notifications',[
    choice('Applications',['Allow Selected','Silence Selected'],p.appMode==='silence' ? 1:0,'focus-mode',{key:'appMode'}),
    choice('Application',notificationApps,notificationApps.indexOf(notificationApp),'notification-app',{available:notificationApps.length>0}),
    toggle('Selected',!!notificationApp && String(p.apps || '').split(',').map(s=>s.trim()).includes(notificationApp),'focus-app',{available:!!notificationApp}),
    choice('People',['Allow Selected','Silence Selected'],p.peopleMode==='silence' ? 1:0,'focus-mode',{key:'peopleMode'}),
    row('People','field',{value:p.people || '',action:'focus-edit',key:'people',description:I18n.tr('For apps that provide sender information.')}),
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
   result.push(card('Today',Object.keys(usage).sort((a,b)=>usage[b]-usage[a]).map(app=>info(app,Math.round(usage[app]/60)+' min'))))
   if(!Object.keys(usage).length)result.push(card('Activity',[info('Today',SettingsPreferences.activity.enabled ? 'No activity recorded yet':'App Activity is turned off')]))
  }else if(pageId==='users'){
   result.push(card('Users',(stateData.users?.users || []).map(user=>row(user.fullName || user.name,'info',{value:user.current ? 'Current User':user.name,description:user.name+' · '+user.home})), 'System accounts and administrator membership are managed by NixOS.'))
   result.push(card('Your Account',[nav('account'),button('Login Password','Change Password…','password')]))
  }else if(pageId==='privacy'){
   result.push(card('Privacy',[nav('privacy-indicators'),nav('app-permissions'),nav('passwords'),info('Camera Devices',(stateData.privacy?.cameras || []).join(', ') || 'No camera detected')]))
   result.push(card('Active Media Access',(stateData.privacy?.streams || []).map(stream=>info(stream.name,stream.media)), 'Audio and screen permissions are provided by PipeWire, portals and each application.'))
   result.push(card('Security',[nav('auto-lock'),nav('updates')]))
  }else if(pageId==='app-permissions'){
   const flatpaks=stateData.privacy?.flatpaks || [],id=selectedPermissionApp || flatpaks[0]?.id || '',permissions=stateData.permissions?.app===id ? stateData.permissions.context || {}:{}
   const shares=String(permissions.shared || '').split(';'),files=String(permissions.filesystems || '').split(';')
   result.push(card('Sandboxed Applications',[choice('Application',flatpaks.map(a=>a.name),flatpaks.findIndex(a=>a.id===id),'permission-app',{available:flatpaks.length>0})], 'User overrides are isolated to the Quickintosh rice and restored when leaving it.'))
   if(id)result.push(card('Access',[
    toggle('Network',!!stateData.permissions?.grants?.network,'permission',{permission:'network',target:id}),
    toggle('Home Folder',!!stateData.permissions?.grants?.home,'permission',{permission:'home',target:id}),
    toggle('Downloads Folder',!!stateData.permissions?.grants?.downloads,'permission',{permission:'downloads',target:id})
   ],'Restart the application after changing sandbox permissions.'))
   else result.push(card('Applications',[info('Flatpak','No sandboxed application is installed')]))
  }else if(pageId==='passwords'){
   result.push(card('Passwords & Keys',[button('Your Keyring','Open Passwords…','passwords',{available:cap.passwords}),button('Login Password','Change Password…','password')], 'Credentials remain in the system keyring. Quickintosh does not copy or display saved passwords.'))
  }else if(pageId==='accounts'){
   result.push(card('Connected Servers',Array.from(SettingsPreferences.servers).reduce((rows,server,index)=>rows.concat([row(server.name,'navigate',{action:'server-open',target:server.url,value:server.url}),button('Remove '+server.name,'Remove','server-remove',{target:index})]),[]), 'Connect to SFTP, SMB or WebDAV servers through Finder. Authentication is handled by the file manager.'))
   result.push(card('Add a Server',[
    row('Name','field',{value:serverName,action:'server-name'}),row('Server Address','field',{value:serverAddress,action:'server-address',description:I18n.tr('sftp://host, smb://host/share or davs://host/folder')}),
    button('Connect','Connect…','server-add',{available:!!serverAddress})
   ],'Apple Account, iCloud and Exchange sign-in depend on their respective account providers and are not emulated.'))
  }else if(pageId==='games'){
   result.push(card('Game Mode',[toggle('Game Mode',stateData.main?.gameMode,'game-mode'),button('Game Library','Open Steam','steam',{available:cap.steam})], 'Game Mode uses the shell’s existing performance controls.'))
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
   result.push(card('Profile',[button(pageId==='keyboard' ? 'Restore Keyboard Settings':pageId==='trackpad' ? 'Restore Trackpad Settings':'Restore Mouse Settings',I18n.tr('Restore Original Settings'),'input-reset',{available:Object.keys(SettingsPreferences.inputOverrides).some(key=>pageId==='trackpad' ? key.startsWith('input:touchpad:'):pageId==='keyboard' ? key.startsWith('input:kb_') || key.startsWith('input:repeat_'):(key.startsWith('cursor:') || key.startsWith('qi-cursor:')) || ['input:sensitivity','input:accel_profile','input:natural_scroll','input:scroll_factor'].includes(key))})],'Input overrides are active only in Quickintosh and are restored when switching to another rice.'))
  }else if(pageId==='shortcuts'){
   const shortcuts=stateData.shortcuts?.items || []
   result.push(card('Screen sharing',[choice('Hide special workspaces',['Only the active workspace','All special workspaces'],SettingsPreferences.session.streamHideScope==='all' ? 1:0,'stream-hide-scope')]))
   result.push(card('Quickintosh',shortcuts.filter(item=>item.editable).map(item=>
    row(I18n.tr(item.name),'shortcut',{value:item.key,action:'shortcut-save',target:item.name,resetVisible:true,resetEnabled:!!item.customized}))
    .concat([button('Restore shortcuts','↶ Restore Defaults','shortcut-reset',{available:!!stateData.shortcuts?.customized})])))
   result.push(card('Hyprland',shortcuts.filter(item=>!item.editable).map(item=>info(I18n.tr(item.name),item.key))))
  }else if(pageId==='printers'){
   result.push(card('Printers',(stateData.printers?.printers || []).map(printer=>button(printer.name,printer.name===stateData.printers.default ? 'Default':'Make Default','printer-default',{target:printer.name,description:printer.status,available:printer.name!==stateData.printers.default}))))
   if(!stateData.printers?.printers?.length)result.push(card('Printers',[info('Printers',stateData.printers?.available ? 'No printer has been added':'The printing service is not running')]))
   result.push(card('Print & Scan',[button('Manage Printers','Open Printing…','printing',{available:!!stateData.printers?.available}),button('Scan Documents','Open Scanner…','scanner',{available:cap.scanner})]))
   if(stateData.printers?.jobs?.length)result.push(card('Print Queue',stateData.printers.jobs.map((job,index)=>info('Job '+(index+1),job))))
  }else if(pageId==='backups'){
   result.push(card('Back Up Files',[button('File Backups','Set Up Backup…','backups',{available:cap.backups})], 'Use the backup manager to choose folders, an archive location and a backup schedule.'))
   result.push(card('System Generations',(stateData.updates?.generations || []).map(generation=>info(generation.name,generation.date)), 'NixOS generations restore system configuration. They are separate from backups of your personal files.'))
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
    choice('Liquid Glass',[I18n.tr('Clear','material'),'Tinted','Transparent'],Theme.glassValue('*','tintAlpha')>.45 ? 1:0,'glass-look'),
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
   Quickshell.execDetached(['systemd-run','--user','--collect','--unit=quickintosh-scale-'+Date.now(),'--','sh','-c','sleep 0.7; rice-shell restart']);return
  }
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
  if(name==='language'){ShellConfig.options.general.language=['auto','en','es','pt_BR'][value];return}
  if(name==='call-ringtone'){SettingsPreferences.notifications.callRingtone=['opening','reflection','custom'][value];return}
  if(name==='call-ringtone-file'){callRingtonePicker.open();return}
  if(name==='notification-sound'){SettingsPreferences.notifications.sound=NotificationAudio.keys[value];return}
  if(name==='notification-file'){notificationSoundPicker.open();return}
  if(name==='notification-preview'){NotificationAudio.play(true,null,null);return}
  if(name==='notification-placement'){SettingsPreferences.notifications.placement=value===1 ? 'corner':'island';return}
  if(name==='notification-app'){selectedApp=notificationApps[value];return}
  if(name==='app-rule'){SettingsPreferences.rule(notificationApp,row.key,value);return}
  if(name==='lock-notifications'){ShellConfig.options.lockscreen.showNotifications=value;return}
  if(name==='preview'){SettingsPreferences.notifications.previews=['always','unlocked','never'][value];return}
  if(name==='focus-profile'){FocusState.select(FocusState.profiles[value].id);return}
  if(name==='focus-app'){const names=String(FocusState.profile.apps || '').split(',').map(s=>s.trim()).filter(s=>s && s!==notificationApp);if(value)names.push(notificationApp);FocusState.edit('apps',names.join(', '));return}
  if(name==='focus-edit'){
   if(['start','end'].includes(row.key) && !/^([01]\d|2[0-3]):[0-5]\d$/.test(value)){SettingsState.error=I18n.tr('Enter a valid time in 24-hour format.');return}
   if(row.key==='name' && !String(value).trim()){SettingsState.error=I18n.tr('Enter a profile name.');return}
   FocusState.edit(row.key,value);return
  }
  if(name==='focus-mode'){FocusState.edit(row.key,value===1 ? 'silence':'allow');return}
  if(name==='focus-add'){FocusState.add();return}
  if(name==='focus-remove'){FocusState.remove();return}
  if(name==='focus-profile-day'){const days=(FocusState.profile.days || []).filter(day=>day!==row.target);if(value)days.push(row.target);FocusState.edit('days',days.sort());return}
  if(name==='focus-day'){const days=SettingsPreferences.focus.days.filter(day=>day!==row.target);if(value)days.push(row.target);SettingsPreferences.focus.days=days.sort();return}
  if(name==='dnd'){ShellConfig.options.session.focus=value;if(!value)SettingsPreferences.focus.endAt=0;return}
  if(name==='focus-duration'){const date=new Date();if(value===2)date.setHours(20,0,0,0);SettingsPreferences.focus.endAt=value===0 ? 0:value===1 ? Date.now()+3600000:Math.max(Date.now()+60000,date.getTime());return}
  if(name==='usage-clear'){confirmAction='usage-clear';confirmText='Clear the locally recorded app activity?';confirmation.open();return}
  if(name==='default-app'){const app=apps[value];if(app)SettingsState.change('default-app',{mime:row.mime,app:app.id});return}
  if(name==='storage-details'){SettingsState.query('storage-details',true);return}
  if(name==='check-updates'){SettingsState.error='';SettingsState.query('update-check',true);return}
  if(name==='resume'){confirmAction='resume';confirmText='Build your current NixOS configuration for the next boot? This includes local changes. Downloaded packages will be reused.';confirmation.open();return}
  if(name==='upgrade'){confirmAction='upgrade';confirmText=stateData.updates?.provider==='arch'?'Review and install a full Arch system upgrade?':'Review and install updates for this NixOS system? All desktop profiles use the resulting system configuration.';confirmation.open();return}
  if(name==='login-toggle'){SettingsState.change(name,{id:row.target,enabled:value});return}
  if(name==='network-profile'){SettingsState.change(value ? 'network-up':'network-down',{uuid:row.target});return}
  if(name==='audio-output' || name==='audio-input'){const list=name==='audio-output' ? liveAudio.snapshot.outputs:liveAudio.snapshot.inputs;if(list?.[value])SettingsState.change('audio-default',{id:list[value].id});return}
  if(name==='audio-volume' || name==='audio-mute'){SettingsState.change(name,{target:row.target,value:value});return}
  if(name==='permission-app'){const app=stateData.privacy?.flatpaks?.[value];if(!app)return;selectedPermissionApp=app.id;SettingsState.query('permissions',true,{app:selectedPermissionApp});return}
  if(name==='permission'){SettingsState.change('flatpak-permission',{app:row.target,permission:row.permission,enabled:value});return}
  if(name==='printer-default'){SettingsState.change(name,{name:row.target});return}
  if(name==='server-name'){serverName=value;return}
  if(name==='server-address'){serverAddress=value;return}
  if(name==='server-remove'){SettingsPreferences.servers=SettingsPreferences.servers.filter((item,index)=>index!==row.target);return}
  if(name==='server-open'){SettingsState.change('open-server',{url:row.target});return}
  if(name==='server-add'){const authority=serverAddress.split('://')[1]?.split('/')[0] || '';if(authority.includes('@') && authority.split('@')[0].includes(':')){SettingsState.error='Enter a server address without a password.';return}if(!/^(sftp|smb|davs?|ftp):\/\/[^\s]+$/.test(serverAddress)){SettingsState.error='Enter a supported server address.';return}SettingsPreferences.servers=SettingsPreferences.servers.concat([{name:serverName || serverAddress,url:serverAddress}]);SettingsState.change('open-server',{url:serverAddress});return}
  if(name==='game-mode'){SettingsState.change('game-mode',{enabled:!!value});return}
  if(name==='appearance'){SettingsPreferences.profile.autoAppearance=value===2;if(value<2)Theme.setMode(value===0 ? 'light':'dark');return}
  if(name==='glass-look'){Theme.setGlassParam('*','tintAlpha',value===0 ? .12:.62);return}
  if(name==='accent-source'){ShellConfig.options.appearance.accentMode=value===0 ? 'auto':'manual';return}
  if(name==='icon-style'){ShellConfig.options.appearance.iconStyle=value===1 ? 'tinted':'color';return}
  if(name==='icon-source'){ShellConfig.options.appearance.iconTintMode=value===0 ? 'auto':'manual';return}
  if(name==='accent'){if(/^#[0-9a-fA-F]{6}$/.test(value))Theme.setAccent(value);else SettingsState.error='Enter a valid hexadecimal color.';return}
  if(name==='widget-style'){WidgetState.widgetStyle=['auto','color','clear','tinted','transparent'][value];ShellConfig.options.appearance.iconStyle=value===3 ? 'tinted':'color';return}
  if(name==='dock-tint'){ShellConfig.options.dockAppearance.iconTint=value;return}
  const commands={password:['kitty','--title','Change Password','-e','passwd'],passwords:['seahorse'],backups:['pika-backup'],scanner:['simple-scan'],'network-editor':['nm-connection-editor'],steam:['steam']}
  if(commands[name]){SettingsState.open(commands[name]);return}
  if(name==='printing')Qt.openUrlExternally('http://localhost:631/printers/')
 }
 property string confirmAction:''
 property string confirmText:''
 Dialog{
  id:confirmation;parent:Overlay.overlay;anchors.centerIn:parent;width:420;height:Math.max(180,confirmLabel.implicitHeight+120);modal:true;focus:true;padding:22;header:null
  background:Rectangle{radius:18;color:Theme.isLight ? '#fafafa':'#292a30';border.width:1;border.color:Theme.panelRim}
  ColumnLayout{anchors.fill:parent;spacing:18
   Text{id:confirmLabel;Layout.fillWidth:true;text:root.confirmText;color:Theme.textPrimary;font.pixelSize:13;wrapMode:Text.WordWrap}
   RowLayout{Layout.alignment:Qt.AlignRight;TahoeButton{text:I18n.tr('Cancel');onClicked:confirmation.close()}TahoeButton{text:I18n.tr('Continue');highlighted:true;onClicked:{confirmation.close();if(root.confirmAction==='upgrade' || root.confirmAction==='resume')SettingsState.open(['kitty','--hold','--title','Software Update','-e','/private/tmp/claude-501/-Users-hotpe--t3-worktrees-horizon-ports-t3-01722e5e-6b2e0a896917f21a/ad2158c5-e486-44c8-8bfd-20c8071d46d4/scratchpad/up/fake/quickLookPython/bin/python3','-I',Quickshell.shellDir+'/settingsapp/system_updates.py',root.confirmAction==='resume'?'--resume':'--install']);else SettingsState.change('usage-clear',{})}}}
  }
 }
 ColumnLayout{
  id:column;width:root.availableWidth-48;x:24;y:16;spacing:18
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
     Text{Layout.alignment:Qt.AlignHCenter;text:modelData;color:Theme.textPrimary;font.pixelSize:12}
    }}
   }
  }
  Loader{
   readonly property bool compactAccount:root.pageId==='account' && !item?.hasPhoto
   Layout.maximumHeight:compactAccount ? 108:Infinity
   Layout.fillWidth:true;Layout.preferredHeight:active ? (root.pageId==='about' ? 144:160):0;active:['account','about','storage'].includes(root.pageId);visible:active
   sourceComponent:Item{
    readonly property bool hasPhoto:accountPortrait.status===Image.Ready
    ColumnLayout{anchors.centerIn:parent;spacing:9
     ProfileAvatar{id:accountPortrait;visible:root.pageId==='account' && status===Image.Ready;Layout.alignment:Qt.AlignHCenter;Layout.preferredWidth:72;Layout.preferredHeight:72;source:ProfileState.avatarUrl}
     Image{visible:root.pageId!=='account';Layout.alignment:Qt.AlignHCenter;Layout.preferredWidth:72;Layout.preferredHeight:72;source:root.pageId==='account' && (SettingsPreferences.profile.avatar || root.stateData.system?.avatar) ? QuickLookState.urlFor(SettingsPreferences.profile.avatar || root.stateData.system.avatar):IconResolver.byName(root.pageId==='storage' ? 'drive-harddisk':root.pageId==='account' ? 'avatar-default':'computer');sourceSize:Qt.size(144,144);fillMode:Image.PreserveAspectFit;asynchronous:true}
     Text{Layout.alignment:Qt.AlignHCenter;text:root.pageId==='storage' ? SettingsState.bytes((root.stateData['storage-details'] || root.stateData.storage)?.total):root.pageId==='account' ? ProfileState.displayName || 'Your Account':root.stateData.system?.hostname || 'This Computer';font.family:'SF Pro Display';font.pixelSize:22;font.weight:Font.DemiBold;color:Theme.textPrimary}
     Text{Layout.alignment:Qt.AlignHCenter;text:root.pageId==='storage' ? SettingsState.bytes((root.stateData['storage-details'] || root.stateData.storage)?.free)+' '+I18n.tr('available'):root.pageId==='account' ? I18n.tr('Local Account'):root.stateData.system?.os || '';font.pixelSize:12;color:Theme.textSecondary}
    }
   }
  }
  Repeater{
   model:ScriptModel{values:root.sections;objectProp:'id'}
   delegate:SettingsCard{
    id:section;required property var modelData;visible:modelData.rows.length>0;title:modelData.title;footer:modelData.footer
    Repeater{
     model:ScriptModel{values:section.modelData.rows;objectProp:'id'}
     delegate:SettingsRow{
      required property var modelData;required property int index
      objectName:'settings-row-'+modelData.id
      livePercentage:modelData.action==='audio-volume' || (modelData.action==='pref' && modelData.group==='notifications' && modelData.key==='soundVolume')
      valueIdentity:modelData.action==='audio-volume' ? String(modelData.target==='output' ? liveAudio.snapshot.output.id:liveAudio.snapshot.input.id):modelData.id
      label:modelData.label;description:modelData.description || '';kind:modelData.kind;value:modelData.value || '';checked:!!modelData.checked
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
  ColorSetting{visible:root.pageId==='appearance' && ShellConfig.options.appearance.iconStyle==='tinted' && ShellConfig.options.appearance.iconTintMode==='manual';label:I18n.tr('Icon tint');value:ShellConfig.options.appearance.iconTintColor;onPicked:value=>ShellConfig.options.appearance.iconTintColor=String(value)}
  BusyIndicator{Layout.alignment:Qt.AlignHCenter;visible:!!SettingsState.loading[root.current?.query || ''];running:visible;implicitWidth:24;implicitHeight:24}
  ApplicationMixer{Layout.fillWidth:true;visible:root.pageId==='sound';active:visible && root.visible && !!QsWindow.window?.visible}

 }
}
