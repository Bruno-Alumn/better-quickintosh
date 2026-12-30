import QtQuick
import QtQuick.Dialogs
import QtQuick.Controls
import QtQuick.Layouts
import qs.components
import qs.services
import qs.settingsapp
import qs.ui.settings.widgets
import qs.ui.topbar.statusarea.ai
ContentPage {
 id:root
 property bool showKey:false
 readonly property var providers:['chatgpt','anthropic','openai','google','ollama']
 Component.onCompleted:IntelligenceState.refresh()
 SettingsCard{title:I18n.tr('ChatGPT Account')
  SettingsRow{label:I18n.tr('ChatGPT');value:IntelligenceState.session.status==='authenticated' ? I18n.tr('Connected') : I18n.tr('Not signed in');kind:'button';buttonText:IntelligenceState.session.status==='authenticated' ? I18n.tr('Sign Out'):I18n.tr('Sign In…');onActivated:IntelligenceState.session.status==='authenticated' ? IntelligenceState.signOut():IntelligenceState.signIn()}
  SettingsRow{visible:IntelligenceState.session.status==='authenticated';label:I18n.tr('Voice');kind:'choice';choices:IntelligenceState.voiceLabels;selection:Math.max(0,IntelligenceState.voices.indexOf(IntelligenceState.voice));onPicked:index=>IntelligenceState.selectVoice(IntelligenceState.voices[index])}
  Text{Layout.fillWidth:true;Layout.bottomMargin:12;wrapMode:Text.WordWrap;text:I18n.tr('Your ChatGPT account is shared by voice, typing and project tools.');color:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:12}
  SettingsRow{visible:IntelligenceState.session.status==='pending';label:I18n.tr('Complete sign-in in the ChatGPT window');kind:'button';buttonText:I18n.tr('Sign In…');onActivated:IntelligenceState.signIn()}
  Text{visible:!!IntelligenceState.error;Layout.fillWidth:true;Layout.bottomMargin:12;wrapMode:Text.WordWrap;text:IntelligenceState.error;color:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:12}
 }
 SettingsCard{title:I18n.tr('Voice and typing')
  SettingsRow{label:I18n.tr('Voice volume');kind:'slider';number:IntelligenceState.features.voiceVolume;minimum:0;maximum:200;step:5;onCommitted:value=>IntelligenceState.updateFeatures({voiceVolume:Math.round(value)})}
  SettingsRow{label:I18n.tr('Share voice in calls');description:I18n.tr('Mix Inteligence voice into calls using your microphone, without changing the default input.');kind:'switch';checked:IntelligenceState.features.shareVoice===true;onToggled:value=>IntelligenceState.updateFeatures({shareVoice:value})}
  SettingsRow{label:I18n.tr('Listen to computer audio');description:I18n.tr('Send application audio to Inteligence while listening, excluding its own voice.');kind:'switch';checked:IntelligenceState.features.listenComputer===true;onToggled:value=>IntelligenceState.updateFeatures({listenComputer:value})}
  SettingsRow{label:I18n.tr('Response display');kind:'choice';choices:[I18n.tr('Speech captions and text'),I18n.tr('Speech captions only'),I18n.tr('Text response only')];selection:Math.max(0,['both','captions','text'].indexOf(IntelligenceState.features.responseDisplay));onPicked:index=>IntelligenceState.updateFeatures({responseDisplay:['both','captions','text'][index]})}
  SettingsRow{label:I18n.tr('Microphone');kind:'choice';choices:[I18n.tr('System default')].concat(IntelligenceState.microphoneDevices.map(item=>item.label));selection:Math.max(0,IntelligenceState.microphoneDevices.findIndex(item=>item.name===IntelligenceState.features.microphoneDevice)+1);onPicked:index=>IntelligenceState.updateFeatures({microphoneDevice:index>0?IntelligenceState.microphoneDevices[index-1].name:''})}
  SettingsRow{label:I18n.tr('Microphone when opening');kind:'switch';checked:IntelligenceState.features.microphone;onToggled:value=>IntelligenceState.updateFeatures({microphone:value})}
  SettingsRow{label:I18n.tr('Speak approval requests');kind:'switch';checked:IntelligenceState.features.speakApprovals;onToggled:value=>IntelligenceState.updateFeatures({speakApprovals:value})}
  SettingsRow{label:I18n.tr('Speak responses');kind:'switch';checked:IntelligenceState.features.replySpeech;onToggled:value=>IntelligenceState.updateFeatures({replySpeech:value})}
 }
 SettingsCard{title:I18n.tr('Project tools')
  SettingsRow{label:I18n.tr('Enable project tools');description:I18n.tr('Create projects and run tasks on this computer.');kind:'switch';checked:IntelligenceState.features.agentEnabled;onToggled:value=>IntelligenceState.updateFeatures({agentEnabled:value})}
  SettingsRow{visible:IntelligenceState.features.agentEnabled;label:I18n.tr('Project folder');value:IntelligenceState.features.workspace || I18n.tr('Not selected');kind:'button';buttonText:I18n.tr('Choose…');onActivated:intelligenceFolder.open()}
  SettingsRow{visible:IntelligenceState.features.agentEnabled;label:I18n.tr('Project connection');value:IntelligenceState.harness.configured?I18n.tr('Connection saved'):I18n.tr('Not connected');kind:'button';buttonText:I18n.tr('Set Up…');onActivated:intelligenceHarnessSetup.present()}
  SettingsRow{visible:IntelligenceState.features.agentEnabled && IntelligenceState.harness.configured;label:I18n.tr('MCP tunnel');value:I18n.tr(({connecting:'Connecting…',ready:'Ready',error:'Not connected'})[IntelligenceState.harness.tunnel] || 'Not connected');kind:'button';buttonText:I18n.tr(IntelligenceState.harness.tunnel==='ready'?'Connect ChatGPT…':'Connect');enabled:IntelligenceState.harness.tunnel!=='connecting';onActivated:{intelligenceTunnelGuide.present();IntelligenceState.run('harness-connect',{})}}
  SettingsRow{visible:IntelligenceState.features.agentEnabled;label:I18n.tr('Available models');value:IntelligenceState.catalog.state==='loading'?I18n.tr('Loading…'):IntelligenceState.catalog.state==='needs-login'?I18n.tr('Connect your browser session'):IntelligenceState.catalog.models.length+' '+I18n.tr('models');kind:'button';buttonText:I18n.tr('Refresh');enabled:IntelligenceState.catalog.state!=='loading';onActivated:IntelligenceState.refreshModels()}
  SettingsRow{visible:IntelligenceState.catalog.models.length>0;label:I18n.tr('Project model');kind:'choice';choices:[I18n.tr('Choose a model')].concat(IntelligenceState.catalog.models.map(model=>model.name));selection:Math.max(0,IntelligenceState.catalog.models.findIndex(model=>model.id===IntelligenceState.features.agentModel)+1);onPicked:index=>{if(index>0)IntelligenceState.selectModel(index-1)}}
  SettingsRow{visible:IntelligenceState.currentEfforts.length>1;label:I18n.tr('Reasoning effort');kind:'choice';choices:IntelligenceState.currentEfforts.map(value=>I18n.tr(({low:'Low',medium:'Medium',high:'High',xhigh:'Extra High',max:'Maximum',ultra:'Ultra'})[value] || value));selection:Math.max(0,IntelligenceState.currentEfforts.indexOf(IntelligenceState.features.agentEffort || IntelligenceState.currentModel?.defaultEffort));onPicked:index=>IntelligenceState.updateFeatures({agentEffort:IntelligenceState.currentEfforts[index]})}

  SettingsRow{label:I18n.tr('Access mode');description:I18n.tr('You can also change this by voice or typing.');kind:'choice';choices:[I18n.tr('Ask for approval'),I18n.tr('Automatic in project folder'),I18n.tr('Full control')];selection:Math.max(0,['ask','auto','full'].indexOf(IntelligenceState.features.accessMode));onPicked:index=>IntelligenceState.selectAccess(['ask','auto','full'][index])}
  SettingsRow{visible:IntelligenceState.features.accessMode==='ask';label:I18n.tr('Command approvals');kind:'choice';choices:[I18n.tr('Ask when needed'),I18n.tr('Review untrusted commands')];selection:IntelligenceState.features.approval==='untrusted'?1:0;onPicked:index=>IntelligenceState.updateFeatures({approval:index===1?'untrusted':'on-request'})}
  SettingsRow{visible:IntelligenceState.harness.active;label:I18n.tr('Current task');kind:'button';buttonText:I18n.tr('Stop');onActivated:IntelligenceState.run('harness-cancel',{})}
 }
 SettingsCard{title:I18n.tr('Screen, input and audio')
  SettingsRow{label:I18n.tr('Allow screen observation');description:I18n.tr('Only during a requested task while Inteligence is visible.');kind:'switch';checked:IntelligenceState.features.screen;onToggled:value=>IntelligenceState.updateFeatures({screen:value})}
  SettingsRow{label:I18n.tr('Allow mouse and keyboard control');kind:'switch';checked:IntelligenceState.features.control;onToggled:value=>IntelligenceState.updateFeatures({control:value})}
  SettingsRow{label:I18n.tr('Allow desktop access while closed');description:I18n.tr('Only while a task is running; no idle capture.');kind:'switch';checked:IntelligenceState.features.backgroundDesktop;onToggled:value=>IntelligenceState.updateFeatures({backgroundDesktop:value})}
  SettingsRow{label:I18n.tr('Listen to computer audio');description:I18n.tr('Include system output during a visible voice call or requested audio observation.');kind:'switch';checked:IntelligenceState.features.systemAudio;onToggled:value=>IntelligenceState.updateFeatures({systemAudio:value})}
  SettingsRow{visible:IntelligenceState.features.screen;label:I18n.tr('Screen update rate');kind:'choice';choices:['0.5 fps','1 fps','2 fps','5 fps'];selection:Math.max(0,[0.5,1,2,5].indexOf(IntelligenceState.features.screenFps));onPicked:index=>IntelligenceState.updateFeatures({screenFps:[0.5,1,2,5][index]})}
  SettingsRow{visible:IntelligenceState.features.screen;label:I18n.tr('Screen detail');kind:'choice';choices:['1280 px','1920 px','2560 px'];selection:Math.max(0,[1280,1920,2560].indexOf(IntelligenceState.features.screenWidth));onPicked:index=>IntelligenceState.updateFeatures({screenWidth:[1280,1920,2560][index]})}
  SettingsRow{visible:IntelligenceState.features.systemAudio;label:I18n.tr('Audio observation length');kind:'slider';number:IntelligenceState.features.audioSeconds;minimum:1;maximum:30;step:1;onCommitted:value=>IntelligenceState.updateFeatures({audioSeconds:Math.round(value)})}
 }
 SettingsCard{title:I18n.tr('Screen glow')
  SettingsRow{label:I18n.tr('Show glow when opening');kind:'switch';checked:IntelligenceState.features.edgeGlow;onToggled:value=>IntelligenceState.updateFeatures({edgeGlow:value})}
  SettingsRow{label:I18n.tr('Duration');kind:'choice';choices:['0.8 s','1.6 s','2.4 s','4 s'];selection:Math.max(0,[800,1600,2400,4000].indexOf(IntelligenceState.features.edgeDuration));onPicked:index=>IntelligenceState.updateFeatures({edgeDuration:[800,1600,2400,4000][index]})}
  SettingsRow{label:I18n.tr('Intensity');kind:'slider';number:IntelligenceState.features.edgeIntensity;minimum:0.1;maximum:1;step:0.05;onCommitted:value=>IntelligenceState.updateFeatures({edgeIntensity:value})}
 }
 SettingsCard{visible:IntelligenceState.features.agentEnabled;title:I18n.tr('MCP servers')
  Repeater{model:IntelligenceState.features.mcp || [];delegate:SettingsRow{required property var modelData;label:modelData.name;kind:'button';buttonText:I18n.tr('Edit…');onActivated:{intelligenceMcpSetup.item=modelData;intelligenceMcpSetup.present()}}}
  SettingsRow{label:I18n.tr('Add MCP server');kind:'button';buttonText:I18n.tr('Add…');onActivated:{intelligenceMcpSetup.item=null;intelligenceMcpSetup.present()}}
 }
 SettingsCard{title:I18n.tr('ChatGPT apps and plugins')
  Text{Layout.fillWidth:true;Layout.topMargin:8;Layout.bottomMargin:8;text:I18n.tr('Connect apps in the same ChatGPT account. Availability follows your plan and workspace policy.');wrapMode:Text.WordWrap;color:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:12}
  SettingsRow{label:I18n.tr('Manage connected apps and plugins');kind:'button';buttonText:I18n.tr('Open…');onActivated:Qt.openUrlExternally('https://chatgpt.com/#settings/Connectors')}
 }
 SettingsCard{title:I18n.tr('Conversation history')
  SettingsRow{label:I18n.tr('Save local conversation history');kind:'switch';checked:IntelligenceState.features.history;onToggled:value=>IntelligenceState.updateFeatures({history:value})}
  TahoeField{Layout.fillWidth:true;Layout.topMargin:8;Layout.bottomMargin:8;placeholderText:I18n.tr('Search conversations');onTextEdited:{intelligenceHistorySearch.query=text;intelligenceHistorySearch.restart()}}
  SettingsRow{label:I18n.tr('New conversation');kind:'button';buttonText:I18n.tr('New…');onActivated:IntelligenceState.newChat()}
  SettingsRow{label:I18n.tr('Show archived conversations');kind:'switch';checked:IntelligenceState.historyArchived;onToggled:value=>{IntelligenceState.historyArchived=value;IntelligenceState.refreshHistory(IntelligenceState.historyQuery)}}
  Repeater{model:IntelligenceState.chats;delegate:SettingsRow{required property var modelData;label:modelData.title || I18n.tr('New conversation');kind:'button';buttonText:I18n.tr('Open…');onActivated:{intelligenceHistoryDetails.chat=modelData;IntelligenceState.loadMessages(modelData.id);intelligenceHistoryDetails.present()}}}
  RowLayout{
   visible:IntelligenceState.historyOffset>0 || IntelligenceState.historyHasNext
   Layout.fillWidth:true
   Layout.bottomMargin:8
   Item{Layout.fillWidth:true}
   TahoeButton { settingsAction:true;text:I18n.tr('Previous');enabled:IntelligenceState.historyOffset>0;onClicked:IntelligenceState.historyPage(-1)}
   TahoeButton { settingsAction:true;text:I18n.tr('Next');enabled:IntelligenceState.historyHasNext;onClicked:IntelligenceState.historyPage(1)}
  }
  SettingsRow{label:I18n.tr('Context budget');kind:'choice';choices:['32,000','64,000','90,000','120,000'];selection:Math.max(0,[32000,64000,90000,120000].indexOf(IntelligenceState.features.contextBudget));onPicked:index=>IntelligenceState.updateFeatures({contextBudget:[32000,64000,90000,120000][index]})}
  SettingsRow{label:I18n.tr('Delete all local conversations');kind:'button';buttonText:I18n.tr('Delete…');onActivated:intelligenceClearHistory.present()}
  Text{visible:!!IntelligenceState.exportedPath;Layout.fillWidth:true;text:I18n.tr('Export saved to')+': '+IntelligenceState.exportedPath;wrapMode:Text.Wrap;color:Theme.textSecondary;font.pixelSize:12}
 }
 Timer{id:intelligenceHistorySearch;property string query:'';interval:350;onTriggered:IntelligenceState.refreshHistory(query)}
 FolderDialog{id:intelligenceFolder;title:I18n.tr('Choose a project folder');onAccepted:IntelligenceState.updateFeatures({workspace:decodeURIComponent(selectedFolder.toString().replace(/^file:\/\//,''))})}
 IntelligenceSheet{id:intelligenceClearHistory;owner:root;modal:true;title:I18n.tr('Delete all local conversations?');standardButtons:Dialog.Cancel|Dialog.Ok;onAccepted:IntelligenceState.clearHistory()}
 IntelligenceSheet{
  id:intelligenceHarnessSetup;owner:root;modal:true;width:Math.min(560,parent.width-48);title:I18n.tr('Connect project tools');standardButtons:Dialog.Cancel|Dialog.Save
  onOpened:standardButton(Dialog.Save).enabled=Qt.binding(()=>/^tunnel_[a-f0-9]{32}$/.test(intelligenceTunnel.text.trim()) && intelligenceRuntimeKey.text.trim().length>=16)
  onRejected:intelligenceRuntimeKey.text=''
  onAccepted:{IntelligenceState.configureHarness(intelligenceTunnel.text.trim(),intelligenceRuntimeKey.text.trim());intelligenceRuntimeKey.text='';Qt.callLater(()=>intelligenceTunnelGuide.present())}
  contentItem:ColumnLayout{spacing:12
   Label{Layout.fillWidth:true;wrapMode:Text.WordWrap;text:I18n.tr('You are already signed in with your ChatGPT account. Project tools need a separate connection to this computer; no second ChatGPT login is required.');color:Theme.textSecondary}
   RowLayout{TahoeButton { settingsAction:true;text:I18n.tr('Tunnels');onClicked:Qt.openUrlExternally('https://platform.openai.com/settings/organization/tunnels')}TahoeButton { settingsAction:true;text:I18n.tr('Runtime keys');onClicked:Qt.openUrlExternally('https://platform.openai.com/settings/organization/api-keys')}}
   Label{text:I18n.tr('Tunnel ID');color:Theme.textPrimary}TahoeField{id:intelligenceTunnel;Layout.fillWidth:true;placeholderText:I18n.tr('Tunnel ID')}
   Label{text:I18n.tr('Runtime key');color:Theme.textPrimary}TahoeField{id:intelligenceRuntimeKey;Layout.fillWidth:true;echoMode:TextInput.Password;placeholderText:I18n.tr('Stored encrypted on this computer')}
   Label{Layout.fillWidth:true;wrapMode:Text.WordWrap;text:I18n.tr('Create a tunnel and a runtime key with Tunnels Read + Use. Save to connect the tunnel first. Then choose Connect ChatGPT to create the connector.');color:Theme.textSecondary}
  }
 }
 IntelligenceSheet{
  id:intelligenceMcpSetup;property var item:null;property bool localServer:false;owner:root;modal:true;width:Math.min(520,parent.width-48);title:I18n.tr('MCP server');standardButtons:Dialog.Cancel|Dialog.Save
  onOpened:{localServer=!!item?.command;intelligenceMcpName.text=item?.name || '';intelligenceMcpTarget.text=item?.command || item?.url || '';intelligenceMcpArgs.text=(item?.args || []).join('\n');intelligenceMcpEnabled.checked=item?.enabled || false;standardButton(Dialog.Save).enabled=Qt.binding(()=>!!intelligenceMcpName.text.trim() && (localServer ? /^\/[^\n\r]+$/.test(intelligenceMcpTarget.text.trim()):/^https:\/\/[^\s/]+(?:\/[^\s]*)?$/.test(intelligenceMcpTarget.text.trim())))}
  onAccepted:{const value={id:item?.id || 'mcp-'+Date.now(),name:intelligenceMcpName.text.trim(),enabled:intelligenceMcpEnabled.checked};if(intelligenceMcpTarget.text.startsWith('https://'))value.url=intelligenceMcpTarget.text.trim();else{value.command=intelligenceMcpTarget.text.trim();value.args=intelligenceMcpArgs.text.split('\n').filter(text=>text.length>0)}IntelligenceState.saveMcp(value)}
  contentItem:ColumnLayout{spacing:10
   Label{text:I18n.tr('Name');color:Theme.textPrimary}TahoeField{id:intelligenceMcpName;Layout.fillWidth:true}
   Label{text:I18n.tr('Connection type');color:Theme.textPrimary}TahoeCombo{Layout.fillWidth:true;model:[I18n.tr('Web server'),I18n.tr('Local program')];currentIndex:intelligenceMcpSetup.localServer?1:0;onActivated:index=>{intelligenceMcpSetup.localServer=index===1;intelligenceMcpTarget.text=''}}
   Label{text:I18n.tr(intelligenceMcpSetup.localServer?'Program path':'Server URL');color:Theme.textPrimary}TahoeField{id:intelligenceMcpTarget;Layout.fillWidth:true;placeholderText:intelligenceMcpSetup.localServer?'/path/to/server':'https://example.com/mcp'}
   Label{visible:intelligenceMcpSetup.localServer;text:I18n.tr('Arguments — one per line');color:Theme.textPrimary}TextArea{id:intelligenceMcpArgs;visible:intelligenceMcpSetup.localServer;padding:10;color:Theme.textPrimary;selectByMouse:true;background:Rectangle{radius:9;color:Theme.isLight?'#ffffff':'#202024';border.width:1;border.color:Theme.isLight?'#d0d0d3':'#55555b'}Layout.fillWidth:true;Layout.preferredHeight:90;wrapMode:TextEdit.Wrap;font.family:'SF Pro Text';font.pixelSize:13}
   SettingsRow{id:intelligenceMcpEnabled;Layout.fillWidth:true;label:I18n.tr('Enabled');kind:'switch';onToggled:value=>checked=value}
   TahoeButton { settingsAction:true;visible:!!intelligenceMcpSetup.item;text:I18n.tr('Remove server');onClicked:{IntelligenceState.removeMcp(intelligenceMcpSetup.item.id);intelligenceMcpSetup.close()}}
  }
 }
 IntelligenceSheet{
  id:intelligenceHistoryDetails;property var chat:null;owner:root;modal:true;width:Math.min(680,parent.width-48);height:Math.min(620,parent.height-48);title:chat?.title || I18n.tr('Conversation');standardButtons:Dialog.Close
  contentItem:ColumnLayout{spacing:10
   RowLayout{TahoeButton { settingsAction:true;text:I18n.tr('Continue');onClicked:{IntelligenceState.selectChat(intelligenceHistoryDetails.chat.id);intelligenceHistoryDetails.close()}}TahoeButton { settingsAction:true;text:I18n.tr('Export');onClicked:IntelligenceState.exportChat(intelligenceHistoryDetails.chat.id)}TahoeButton { settingsAction:true;text:I18n.tr(intelligenceHistoryDetails.chat?.archived?'Unarchive':'Archive');onClicked:{IntelligenceState.archiveChat(intelligenceHistoryDetails.chat.id,!intelligenceHistoryDetails.chat.archived);intelligenceHistoryDetails.close()}}TahoeButton { settingsAction:true;text:I18n.tr('Delete');onClicked:intelligenceDeleteChat.present()}}
   TahoeField{id:intelligenceRenameChat;Layout.fillWidth:true;placeholderText:I18n.tr('Conversation title');text:intelligenceHistoryDetails.chat?.title || '';onEditingFinished:if(text.trim())IntelligenceState.renameChat(intelligenceHistoryDetails.chat.id,text.trim())}
   TahoeButton { settingsAction:true;text:I18n.tr('Load older messages');visible:IntelligenceState.messages.length>=100 && IntelligenceState.messages.length<500;onClicked:IntelligenceState.olderMessages(intelligenceHistoryDetails.chat.id)}
   ListView{Layout.fillWidth:true;Layout.fillHeight:true;clip:true;spacing:14;ScrollBar.vertical:SettingsScrollBar{sidebar:true}model:IntelligenceState.messages;delegate:Column{required property var modelData;width:ListView.view.width-12;spacing:5
    Text{text:I18n.tr(modelData.role==='user'?'You':modelData.role==='assistant'?'Inteligence':'Tool');font.weight:Font.DemiBold;color:Theme.textSecondary;font.pixelSize:12}
    Text{width:parent.width;text:modelData.text;textFormat:Text.PlainText;wrapMode:Text.Wrap;color:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:13}
   }}
  }
 }
 IntelligenceSheet{id:intelligenceDeleteChat;owner:intelligenceHistoryDetails.host.contentItem;modal:true;title:I18n.tr('Delete this conversation?');standardButtons:Dialog.Cancel|Dialog.Ok;onAccepted:{IntelligenceState.deleteChat(intelligenceHistoryDetails.chat.id);intelligenceHistoryDetails.close()}}

 IntelligenceSheet{
  id:intelligenceTunnelGuide;owner:root;modal:true;width:Math.min(520,parent.width-48);title:I18n.tr('Connect ChatGPT');standardButtons:Dialog.Close
  contentItem:ColumnLayout{spacing:14
   Label{visible:IntelligenceState.harness.tunnel==='ready';Layout.fillWidth:true;wrapMode:Text.Wrap;color:Theme.textPrimary;text:I18n.tr('The tunnel is running. In ChatGPT, create a connector named Codex Quickintosh, choose your tunnel and set Authentication to None.')}
   Label{visible:IntelligenceState.harness.tunnel==='ready';Layout.fillWidth:true;wrapMode:Text.Wrap;color:Theme.textSecondary;text:I18n.tr('Keep this connection open while creating the connector. If ChatGPT reports a rate limit, wait before trying again.')}
   Label{visible:IntelligenceState.harness.tunnel!=='ready';Layout.fillWidth:true;wrapMode:Text.Wrap;color:Theme.textSecondary;text:IntelligenceState.harness.tunnel==='connecting'?I18n.tr('Connecting…'):I18n.tr(IntelligenceState.harness.tunnelError || 'Not connected')}
   Label{Layout.fillWidth:true;wrapMode:Text.Wrap;color:Theme.textSecondary;text:I18n.tr('The setup connection stays available for 15 minutes. Project tasks reconnect automatically.')}
   TahoeButton { settingsAction:true;enabled:IntelligenceState.harness.tunnel!=='connecting';text:I18n.tr(IntelligenceState.harness.tunnel==='ready'?'Open ChatGPT…':'Connect');onClicked:IntelligenceState.harness.tunnel==='ready'?Qt.openUrlExternally('https://chatgpt.com/#settings/Connectors'):IntelligenceState.run('harness-connect',{})}
  }
 }
 component IntelligenceSheet:SettingsTaskDialog {
  id:sheet
  padding:22;focus:true;closePolicy:Popup.CloseOnEscape
  font.family:'SF Pro Text';font.pixelSize:13
  palette.text:Theme.textPrimary;palette.windowText:Theme.textPrimary
  background:Rectangle{radius:18;color:Theme.isLight?'#f2f2f4':'#28282a';border.width:1;border.color:Theme.isLight?'#d0d0d3':'#55555b'}
  header:Text{text:sheet.title;leftPadding:22;rightPadding:22;topPadding:22;bottomPadding:4;color:Theme.textPrimary;font.family:'SF Pro Display';font.pixelSize:20;font.weight:Font.DemiBold;wrapMode:Text.Wrap}
  footer:DialogButtonBox{
   padding:22;spacing:8;standardButtons:sheet.standardButtons
   background:Item{}
   delegate:TahoeButton { settingsAction:true;}
   onAccepted:sheet.accept();onRejected:sheet.reject()
  }
  enter:Transition{NumberAnimation{property:'opacity';from:0;to:1;duration:150;easing.type:Easing.OutCubic}}
  exit:Transition{NumberAnimation{property:'opacity';from:1;to:0;duration:100;easing.type:Easing.OutCubic}}
 }

 SettingsCard{title:I18n.tr('Provider')
  SettingsRow{label:I18n.tr('AI Provider');kind:'choice';choices:['ChatGPT','Anthropic (Claude)','OpenAI','Google (Gemini)','Ollama'];selection:Math.max(0,root.providers.indexOf(AiConfig.provider));onPicked:index=>AiConfig.set('provider',root.providers[index])}
  SettingsRow{visible:AiConfig.provider!=='ollama' && AiConfig.provider!=='chatgpt';label:I18n.tr('Model');kind:'field';value:AiConfig.cloudModel;separator:false;onEdited:value=>AiConfig.set('cloudModel',value)}
  SettingsRow{visible:AiConfig.provider==='ollama';label:I18n.tr('Server');kind:'field';value:AiConfig.ollamaHost;onEdited:value=>AiConfig.set('ollamaHost',value)}
  SettingsRow{visible:AiConfig.provider==='ollama';label:I18n.tr('Model');kind:'choice';choices:AiConfig.ollamaModels;selection:Math.max(0,AiConfig.ollamaModels.indexOf(AiConfig.ollamaModel));onPicked:index=>AiConfig.set('ollamaModel',AiConfig.ollamaModels[index])}
  SettingsRow{visible:AiConfig.provider==='ollama';label:I18n.tr('Available models');kind:'button';buttonText:I18n.tr('Refresh');separator:false;onActivated:AiConfig.refreshOllamaModels()}
 }
 SettingsCard{title:I18n.tr('API Key');visible:AiConfig.provider!=='ollama' && AiConfig.provider!=='chatgpt'
  SettingsFormRow{Layout.fillWidth:true;Layout.topMargin:10;Layout.bottomMargin:10;spacing:10
   TahoeField{Layout.fillWidth:true;text:AiConfig.getKey(AiConfig.provider);echoMode:root.showKey ? TextInput.Normal:TextInput.Password;selectByMouse:true;onEditingFinished:AiConfig.setKey(AiConfig.provider,text)}
   TahoeButton { settingsAction:true;text:root.showKey ? I18n.tr('Hide'):I18n.tr('Show');onClicked:root.showKey=!root.showKey}
   TahoeButton { settingsAction:true;text:I18n.tr('Remove');onClicked:AiConfig.removeKey(AiConfig.provider)}
  }
  Text{font.family:'SF Pro Text';visible:!AiConfig.keyringAvailable;Layout.fillWidth:true;Layout.bottomMargin:10;text:I18n.tr('System keyring unavailable. The key is stored in the local configuration.');color:Theme.textSecondary;font.pixelSize:11;wrapMode:Text.WordWrap}
 }
 SettingsCard{visible:AiConfig.provider!=='chatgpt';title:I18n.tr('Speech Recognition')
  SettingsRow{label:I18n.tr('Whisper model');kind:'field';value:AiConfig.whisperModel;onEdited:value=>AiConfig.set('whisperModel',value)}
  SettingsRow{label:I18n.tr('Language');kind:'choice';choices:['Automatic','English','Português','Français','Español'];selection:Math.max(0,['auto','en','pt','fr','es'].indexOf(AiConfig.whisperLang));separator:false;onPicked:index=>AiConfig.set('whisperLang',['auto','en','pt','fr','es'][index])}
 }
 SettingsCard{visible:AiConfig.provider!=='chatgpt';title:I18n.tr('Conversation History')
  SettingsRow{label:I18n.tr('Saved conversations');kind:'button';buttonText:I18n.tr('Clear History…');separator:false;onActivated:clearHistory.present()}
 }
 SettingsCard{visible:AiConfig.provider!=='chatgpt';title:I18n.tr('Custom Instructions')
  TextArea{Layout.fillWidth:true;Layout.preferredHeight:140;Layout.topMargin:10;Layout.bottomMargin:10;text:AiConfig.systemPrompt;placeholderText:I18n.tr('Instructions for your assistant');placeholderTextColor:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textPrimary;wrapMode:TextEdit.Wrap;padding:12;selectByMouse:true;background:Rectangle{radius:9;color:Theme.isLight ? '#ffffff':'#272727';border.width:1;border.color:parent.activeFocus ? Theme.accent:Theme.isLight ? '#20000000':'#28ffffff'} onActiveFocusChanged:if(!activeFocus)AiConfig.set('systemPrompt',text)}
 }
 SettingsTaskDialog{id:clearHistory;owner:root;modal:true;title:I18n.tr('Clear conversation history?');standardButtons:Dialog.Cancel|Dialog.Ok;onAccepted:AiChats.clearAllChats()}
}
