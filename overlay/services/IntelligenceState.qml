pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.ui.topbar.statusarea.ai
Singleton {
 id:root
 property var session:({status:'unauthenticated'})
 property var features:({voiceVolume:150,shareVoice:false,listenComputer:false,microphoneDevice:'',responseDisplay:'both',agentEnabled:false,backgroundDesktop:false,accessMode:'ask',workspace:'',approval:'on-request',microphone:true,replySpeech:true,speakApprovals:true,screen:false,control:false,systemAudio:false,screenFps:1,screenWidth:1280,audioSeconds:8,edgeGlow:true,edgeDuration:1600,edgeIntensity:0.7,history:true,contextBudget:90000,mcp:[]})
 property var microphoneDevices:[]
 Process{id:microphoneList;command:['pactl','--format=json','list','sources'];stdout:StdioCollector{onStreamFinished:{try{root.microphoneDevices=JSON.parse(text).filter(item=>!item.name.endsWith('.monitor') && !item.name.startsWith('quickintosh_voice_')).map(item=>({name:item.name,label:item.description || item.name}))}catch(e){root.microphoneDevices=[]}}}}
 function refreshMicrophones(){if(!microphoneList.running)microphoneList.running=true}
 property var catalog:({state:'idle',models:[]})
 readonly property var currentModel:(catalog.models || []).find(model=>model.id===features.agentModel) || null
 readonly property var currentEfforts:currentModel?.efforts || []
 property var harness:({configured:false,active:false})
 property int historyOffset:0
 readonly property int historyPageSize:50
 property bool historyHasNext:false
 property bool historyArchived:false
 property string historyQuery:''
 property var chats:[]
 property var messages:[]
 property string exportedPath:''
 property string voice:'vale'
 readonly property var voices:['arbor','breeze','cove','ember','juniper','maple','sol','spruce','vale']
 readonly property var voiceLabels:['Arbor','Breeze','Cove','Ember','Juniper','Maple','Sol','Spruce','Vale']
 property string error:''
 property bool busy:false
 property bool loginPending:false
 property double loginDeadline:0
 property var tasks:[]
 property var current:null
 function run(action,data,value){tasks.push({action:action,data:data,value:value});if(!worker.running && !current)next()}
 function next(){if(!tasks.length){busy=false;return}current=tasks.shift();error='';busy=true;const command=["/nix/store/gj57xmbkgg5m3af4lczg2v41g1ycr119-python3-3.14.7-env/bin/python3",'-S',Quickshell.shellDir+'/intelligence/control.py',current.action];if(current.data!==undefined)command.push('--stdin');if(current.value!==undefined)command.push('--value',String(current.value));worker.command=command;worker.running=true}
 function refresh(){refreshMicrophones();run('web-status')}
 function signIn(){loginPending=true;loginDeadline=Date.now()+300000;run('web-login')}
 function signOut(){loginPending=false;catalog={state:'needs-login',models:[]};IntelligencePopupState.dismiss();run('web-logout')}
 function selectVoice(value){if(voices.includes(value))run('preferences',{voice:value})}
 function updateFeatures(patch){run('features',patch)}
 function selectAccess(mode){const patch={accessMode:mode};if(mode==='full')Object.assign(patch,{screen:true,control:true,backgroundDesktop:true});updateFeatures(patch)}
 function refreshModels(){run('web-catalog',undefined,'refresh')}
 function selectModel(index){const model=catalog.models[index];if(model)updateFeatures({agentModel:model.id,agentEffort:model.defaultEffort})}
 function configureHarness(tunnel,key){run('harness-configure',{tunnelId:tunnel,key:key});run('harness-connect',{})}
 function refreshHistory(search){if(search!==undefined)historyOffset=0;historyQuery=search===undefined?historyQuery:search;run('history-list',{search:historyQuery,archived:historyArchived,limit:historyPageSize+1,offset:historyOffset})}
 function historyPage(direction){historyOffset=Math.max(0,historyOffset+direction*historyPageSize);refreshHistory()}
 function newChat(){run('history-create',{});refreshHistory(historyQuery)}
 function selectChat(id){run('history-select',undefined,id)}
 function loadMessages(id,before){run('history-messages',{id:id,before:before});}
 function olderMessages(id){if(messages.length)run('history-messages',{id:id,before:messages[0].created,older:true})}
 function renameChat(id,title){run('history-update',{id:id,title:title});refreshHistory()}
 function archiveChat(id,value){run('history-update',{id:id,archived:value});refreshHistory()}
 function deleteChat(id){run('history-delete',{id:id});refreshHistory()}
 function exportChat(id){run('history-export',undefined,id)}
 function clearHistory(){run('history-clear',{});refreshHistory(historyQuery)}
 function saveMcp(value){const list=features.mcp.filter(item=>item.id!==value.id);list.push(value);updateFeatures({mcp:list})}
 function removeMcp(id){updateFeatures({mcp:features.mcp.filter(item=>item.id!==id)})}
 Process {
  id:worker;stdinEnabled:true
  onStarted:if(root.current.data!==undefined)write(JSON.stringify(root.current.data)+'\n')
  stdout:StdioCollector{onStreamFinished:{try{
   const data=JSON.parse(text),action=root.current?.action
   if(action==='web-catalog'){root.catalog=data;if(data.state==='ready' && data.models?.length && !data.models.some(model=>model.id===root.features.agentModel))root.selectModel(0);return}
   if(data.error){root.error=I18n.tr(data.message || 'Unable to connect to ChatGPT. Please try again.');return}
   if(action==='web-login')root.session={status:'pending'}
   else if(action==='web-status' || action==='web-logout'){
    root.session=data;root.run('harness-status')
    if(data.status==='authenticated'){
     // Only a sign-in chooses ChatGPT. This also answers whenever the AI page opens.
     if(root.loginPending)AiConfig.set('provider','chatgpt')
     root.loginPending=false;root.run('preferences');root.run('features');root.run('web-catalog');root.refreshHistory()}
    else if(root.loginPending && Date.now()<root.loginDeadline)root.session={status:'pending'}
    else {root.loginPending=false;root.catalog={state:'needs-login',models:[]}}
   }
   else if(action==='preferences')root.voice=data.voice || 'vale'
   else if(action==='web-catalog')root.catalog=data
   else if(action==='features')root.features=data
   else if(action==='harness-status' || action==='harness-cancel' || action==='harness-connect')root.harness=data
   else if(action==='history-list'){
    const rows=data.chats || []
    const request=root.current.data
    if(request.offset===root.historyOffset && request.search===root.historyQuery && request.archived===root.historyArchived){
     root.historyHasNext=rows.length>root.historyPageSize
     root.chats=rows.slice(0,root.historyPageSize)
     if(!rows.length && root.historyOffset>0)root.historyPage(-1)
    }
   }
   else if(action==='history-messages')root.messages=root.current.data?.older?(data.messages || []).concat(root.messages).slice(0,500):data.messages || []
   else if(action==='history-export')root.exportedPath=data.path || ''
  }catch(error){root.error=I18n.tr('Unable to connect to ChatGPT. Please try again.')}}}
  onExited:{root.current=null;Qt.callLater(()=>root.next())}
 }
 FileView {
  path:(Quickshell.env('XDG_STATE_HOME') || Quickshell.env('HOME')+'/.local/state')+'/quickintosh/intelligence/features.json'
  watchChanges:true;onFileChanged:reload()
  onLoaded:{try{root.features=Object.assign({},root.features,JSON.parse(text()))}catch(error){}}
 }
 Timer{interval:1000;repeat:true;running:root.harness.tunnel==='connecting' && !root.busy;onTriggered:root.run('harness-status')}
 Timer{interval:1500;repeat:true;running:root.catalog.state==='loading' && !root.busy;onTriggered:root.run('web-catalog')}
 Timer{interval:5000;repeat:true;running:root.loginPending && !root.busy;onTriggered:root.refresh()}
}
