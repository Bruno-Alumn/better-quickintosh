import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell
import qs.components
import qs.services
import "CloudStrings.js" as Strings
SettingsTaskDialog {
 id:root
 objectName:'cloud-connection-sheet'
 required property var providers
 property var existing:null
 property string stage:'providers'
 property var provider:null
 property var values:({})
 property string driveName:''
 property bool readOnly:false
 property int cacheMiB:512
 property bool advanced:false
 property string wizardId:''
 property var question:null
 property var lastAuthPayload:null
 property string answer:''
 property string error:''
 property bool requested:false
 property bool commitTried:false
 property bool instructions:false
 signal finished()
 signal saved()
 
 width:Math.min(520,parent ? parent.width-40:520)
 height:Math.min(parent ? parent.height-40:680,stage==='providers' ? 620:144+(pageLoader.item?.desiredHeight || 180)+(error ? errorLabel.implicitHeight+16:0))
 Behavior on height {enabled:root.visible && !SettingsPreferences.accessibility.reduceMotion;NumberAnimation{duration:150;easing.type:Easing.OutCubic}}
 padding:22;modal:true;focus:true;header:null
 closePolicy:stage==='finishing' ? Popup.NoAutoClose:Popup.CloseOnEscape
 readonly property bool working:['working','browser','verifying','finishing'].includes(stage)
 readonly property bool valid:provider && driveName.trim().length>0 && driveName.length<=100 && (!values.url || /^https?:\/\/[^\s/]+/.test(values.url)) && (!values.port || /^\d+$/.test(values.port) && Number(values.port)>0 && Number(values.port)<=65535) && provider.fields.every(field=>!field.required || String(values[field.name] ?? field.default ?? '').trim().length>0 || (existing?.savedSecrets || []).includes(field.name))
 readonly property bool answerValid:question && (!question.required || answer.trim().length>0) && (!question.exclusive || question.examples.some(v=>v.value===answer))
 function choose(value) {
  provider=value;driveName=existing?.name || value.name;readOnly=!!existing?.readOnly;cacheMiB=existing?.cacheMiB || 512
  const initial={};for(const field of value.fields)initial[field.name]=existing?.formDefaults?.[field.name] ?? field.default ?? '';values=initial;error='';stage='form'
 }
 function cancel() {if(stage!=='complete')SettingsState.change('cloud-cancel',{id:wizardId});root.close()}
 function submit() {
  if(!valid || requested)return
  requested=true;error='';stage='working';commitTried=false
  SettingsState.change('cloud-begin',{provider:provider.id,name:driveName.trim(),values:values,readOnly:readOnly,cacheMiB:cacheMiB,accountId:existing?.id || ''})
  // Credentials go only through the worker pipe; the form retains no submitted secret.
  const cleared=Object.assign({},values);for(const field of provider.fields)if(field.secret)cleared[field.name]='';values=cleared
 }
 function continueAnswer(value) {
  error='';stage='working';SettingsState.change('cloud-answer',{id:wizardId,value:value});answer=''
 }
 function finishConnection() {stage='finishing';error='';commitTried=true;SettingsState.change('cloud-commit',{id:wizardId})}
 function snapshot(data) {
  if(data.id!==wizardId)return
  requested=false
  if(data.error)error=I18n.tr(Strings.error(data.error))
  question=data.question || null
  stage=data.phase
  if(stage==='question'){answer=question.secret ? '':question.default;instructions=false}
  if(stage==='ready' && !commitTried)finishConnection()
 }
 function back() {
  if(wizardId || requested)SettingsState.change('cloud-cancel',{id:wizardId})
  wizardId='';requested=false;question=null;answer='';error='';stage=provider ? 'form':'providers'
 }
 Component.onCompleted:{root.present();if(existing){const value=providers.find(v=>v.id===existing.provider);if(value)choose(value)}}
 Component.onDestruction:if(stage!=='complete' && (wizardId || requested))SettingsState.change('cloud-cancel',{id:wizardId})
 onRejected:if(stage!=='complete')SettingsState.change('cloud-cancel',{id:wizardId})
 onClosed:finished()
 Connections {
  target:SettingsState
  function onCompleted(name,data) {
   if(!root.visible)return
   if(name==='cloud-begin'){root.wizardId=data.id;root.snapshot(data)}
   else if(name==='cloud-answer')root.snapshot(data)
   else if(name==='cloud-commit'){root.stage='complete';root.wizardId='';root.requested=false;root.saved()}
  }
  function onDataChanged() {const value=SettingsState.data['cloud-auth'];if(value!==root.lastAuthPayload){root.lastAuthPayload=value;if(value?.id===root.wizardId && root.working && root.stage!=='finishing')root.snapshot(value)}}
  function onFailed(name,message) {
   if(!root.visible || !['cloud-begin','cloud-answer','cloud-commit','cloud-browser','cloud-auth'].includes(name))return
   root.requested=false;root.error=I18n.tr(Strings.error(message))
   if(name==='cloud-commit')root.stage='ready'
   else if(name!=='cloud-browser')root.stage='error'
  }
 }
 Timer {interval:600;repeat:true;running:root.visible && !!root.wizardId && ['working','browser','verifying'].includes(root.stage);onTriggered:SettingsState.query('cloud-auth',true,{wizard:root.wizardId})}
 background:Rectangle {radius:18;color:Theme.isLight ? '#f2f2f4':'#28282a';border.width:1;border.color:Theme.isLight ? '#12000000':'#10ffffff'}
 enter:Transition {ParallelAnimation{NumberAnimation{property:'opacity';from:0;to:1;duration:SettingsPreferences.accessibility.reduceMotion ? 0:140}NumberAnimation{property:'scale';from:.97;to:1;duration:SettingsPreferences.accessibility.reduceMotion ? 0:180;easing.type:Easing.OutCubic}}}
 exit:Transition {NumberAnimation{property:'opacity';to:0;duration:SettingsPreferences.accessibility.reduceMotion ? 0:100}}
 contentItem:ColumnLayout {
  spacing:16
  RowLayout {Layout.fillWidth:true;spacing:12
   CloudProviderIcon {visible:!!root.provider;icon:root.provider?.icon || 'folder-cloud';Layout.preferredWidth:36;Layout.preferredHeight:36}
   Text {Layout.fillWidth:true;text:I18n.tr(root.stage==='providers' ? 'Add a Cloud Drive':root.stage==='complete' ? 'Drive Added':root.provider?.name || 'Connect a Drive');textFormat:Text.PlainText;font.family:'SF Pro Display';font.pixelSize:20;font.weight:Font.DemiBold;color:Theme.textPrimary;wrapMode:Text.WordWrap}
  }
  Text {id:errorLabel;Layout.fillWidth:true;visible:!!root.error;text:root.error;textFormat:Text.PlainText;font.family:'SF Pro Text';font.pixelSize:13;wrapMode:Text.WordWrap;color:Theme.isLight ? '#b42318':'#ff9b92';Accessible.role:Accessible.AlertMessage}
  Loader {
   id:pageLoader
   Layout.fillWidth:true;Layout.fillHeight:true
   sourceComponent:root.stage==='providers' ? providerPage:root.stage==='form' ? formPage:root.stage==='question' ? questionPage:messagePage
  }
  RowLayout {Layout.fillWidth:true;spacing:10
   TahoeButton { settingsAction:true;visible:root.stage==='form' && !root.existing;text:I18n.tr('Back');onClicked:{root.provider=null;root.stage='providers';root.error='';root.values=({})}}
   TahoeButton { settingsAction:true;visible:['error','ready'].includes(root.stage);text:I18n.tr('Back');onClicked:root.back()}
   Item{Layout.fillWidth:true}
   TahoeButton { settingsAction:true;objectName:'cloud-cancel';visible:root.stage!=='complete';enabled:root.stage!=='finishing';text:I18n.tr('Cancel');onClicked:root.cancel()}
   TahoeButton { settingsAction:true;objectName:'cloud-connect';visible:root.stage==='form';enabled:root.valid;highlighted:true;text:I18n.tr('Connect');onClicked:root.submit()}
   TahoeButton { settingsAction:true;objectName:'cloud-continue';visible:root.stage==='question';enabled:root.answerValid;highlighted:true;text:I18n.tr('Continue');onClicked:root.continueAnswer(root.answer)}
   TahoeButton { settingsAction:true;visible:root.stage==='ready';highlighted:true;text:I18n.tr('Finish Connection');onClicked:root.finishConnection()}
   TahoeButton { settingsAction:true;objectName:'cloud-done';visible:root.stage==='complete';highlighted:true;text:I18n.tr('Done');onClicked:root.close()}
  }
 }
 Component {id:providerPage;ColumnLayout {spacing:12
  Text {Layout.fillWidth:true;text:I18n.tr('Choose the service you want to use as a drive.');font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textSecondary;wrapMode:Text.WordWrap}
  TahoeField {id:search;objectName:'cloud-provider-search';Layout.fillWidth:true;placeholderText:I18n.tr('Search Services');Accessible.name:placeholderText}
  ListView {
   id:services;objectName:'cloud-provider-list';onModelChanged:positionViewAtBeginning()
   Layout.fillWidth:true;Layout.fillHeight:true;clip:true
   readonly property var catalog:root.providers.filter(v=>v.primary).concat(
    root.providers.filter(v=>!v.primary).sort((a,b)=>a.name.localeCompare(b.name)))
   model:{
    const query=search.text.trim().toLowerCase()
    return query ? catalog.filter(v=>(I18n.tr(v.name)+' '+v.name+' '+v.type).toLowerCase().includes(query)):catalog
   }
   delegate:ItemDelegate {
    id:entry;required property var modelData;objectName:'cloud-provider-'+modelData.id
    width:ListView.view.width-16;height:54;padding:10
    onClicked:root.choose(modelData)
    Accessible.name:I18n.tr(modelData.name)
    contentItem:RowLayout {spacing:12
     CloudProviderIcon {icon:entry.modelData.icon;Layout.preferredWidth:32;Layout.preferredHeight:32}
     ColumnLayout {Layout.fillWidth:true;spacing:3
      Text {Layout.fillWidth:true;text:I18n.tr(entry.modelData.name);textFormat:Text.PlainText;color:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:13;elide:Text.ElideRight}
      Text {Layout.fillWidth:true;text:I18n.tr(entry.modelData.browser ? 'Sign in with your browser':'Connect with account details');color:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:11;elide:Text.ElideRight}
     }
    }
    background:Rectangle {radius:9;color:entry.down || entry.hovered ? Theme.fillHover:'transparent'}
   }
   ScrollBar.vertical:SettingsScrollBar {parent:services;x:parent.width-width;y:0;height:parent.height;z:20}
  }
 }}
 Component {id:formPage;ScrollView {
  id:form;rightPadding:16;contentHeight:formFields.implicitHeight;ScrollBar.vertical:SettingsScrollBar {parent:form;x:parent.width-width;y:0;height:parent.height;z:20}
  readonly property real desiredHeight:Math.min(500,formFields.implicitHeight);clip:true;contentWidth:availableWidth;ScrollBar.horizontal.policy:ScrollBar.AlwaysOff
  ColumnLayout {id:formFields;width:form.availableWidth;spacing:16
   CloudFormField {field:({name:'name',label:I18n.tr('Drive Name'),required:true,type:'string'});value:root.driveName;onEdited:value=>root.driveName=value;onAccepted:if(root.valid)root.submit()}
   Repeater {model:root.provider?.fields || [];delegate:CloudFormField {
    required property var modelData;visible:!modelData.advanced || root.advanced;field:Object.assign({},modelData,{required:modelData.required && !(root.existing?.savedSecrets || []).includes(modelData.name),hasSavedCredentials:(root.existing?.savedSecrets || []).includes(modelData.name)});value:root.values[modelData.name] || ''
    onEdited:value=>{const next=Object.assign({},root.values);next[modelData.name]=value;root.values=next}
    onAccepted:if(root.valid)root.submit()
   }}
   Text {Layout.fillWidth:true;visible:root.provider?.browser || root.provider?.type==='iclouddrive';text:I18n.tr(root.provider?.type==='iclouddrive' ? 'Use your Apple Account password and approve verification on a trusted device.':'You will sign in securely in your browser. Quickintosh does not receive your account password.');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap}
   Text {Layout.fillWidth:true;visible:root.provider?.type==='sftp' || root.provider?.type==='iclouddrive';text:I18n.tr(root.provider?.type==='sftp' ? 'For SFTP, first verify the server in your SSH known hosts file. You can choose a different file in Options.':'For iCloud, allow access to iCloud data on the web in your Apple Account settings.');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap}
   TahoeButton { settingsAction:true;text:I18n.tr(root.advanced ? 'Hide Options':'Options…');onClicked:root.advanced=!root.advanced}
   Text {Layout.fillWidth:true;visible:root.advanced && root.provider?.type==='drive';text:I18n.tr('Use your own Google OAuth application to keep this connection working as rclone retires its shared client.');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap}
   TahoeButton { settingsAction:true;visible:root.advanced && root.provider?.type==='drive';text:I18n.tr('Google OAuth Setup…');onClicked:Qt.openUrlExternally('https://rclone.org/drive/#making-your-own-client-id')}
   SettingsRow {visible:root.advanced;label:I18n.tr('Read Only');kind:'switch';checked:root.readOnly;onToggled:value=>root.readOnly=value}
   SettingsRow {visible:root.advanced;label:I18n.tr('Local Cache');kind:'choice';choices:['256 MB','512 MB','1 GB','2 GB','4 GB'];selection:[256,512,1024,2048,4096].indexOf(root.cacheMiB);onPicked:index=>root.cacheMiB=[256,512,1024,2048,4096][index]}
   Text {Layout.fillWidth:true;visible:root.advanced;text:I18n.tr('The cache improves previews and keeps uploads safe until they reach the cloud.');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap}
  }
 }}
 Component {id:questionPage;ColumnLayout {readonly property real desiredHeight:Math.min(500,implicitHeight);spacing:16
  Text {Layout.fillWidth:true;text:I18n.tr(root.question?.label || Strings.question(root.question?.name || ''));font.family:'SF Pro Display';font.pixelSize:17;font.weight:Font.DemiBold;color:Theme.textPrimary;wrapMode:Text.WordWrap}
  Text {Layout.fillWidth:true;text:I18n.tr(/2fa|verification/.test(root.question?.name || '') ? 'Enter the verification code shown on your trusted device.':root.question?.name==='config_shared_client_id' ? 'The shared Google connection is being retired. Use your own OAuth application for a lasting connection.':'Your service needs a little more information to finish connecting.');font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textSecondary;wrapMode:Text.WordWrap}
  CloudFormField {showLabel:false;field:root.question || ({});value:root.answer;onEdited:value=>root.answer=value;onAccepted:if(root.answerValid)root.continueAnswer(root.answer)}
  TahoeButton { settingsAction:true;visible:root.provider?.type==='iclouddrive' && root.question?.name==='config_2fa';text:I18n.tr('Send Code by SMS');onClicked:root.continueAnswer('sms')}
  TahoeButton { settingsAction:true;visible:!!root.question?.help;text:I18n.tr('Provider Instructions');onClicked:root.instructions=!root.instructions}
  ScrollView {id:helpScroll;rightPadding:16;ScrollBar.vertical:SettingsScrollBar {parent:helpScroll;x:parent.width-width;y:0;height:parent.height;z:20}
   Layout.fillWidth:true;Layout.preferredHeight:140;visible:root.instructions;clip:true;contentWidth:availableWidth;Text {width:helpScroll.availableWidth;text:root.question?.help || '';textFormat:Text.PlainText;wrapMode:Text.WordWrap;color:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:12}}
  Item{Layout.fillHeight:true;visible:!root.instructions}
 }}
 Component {id:messagePage;ColumnLayout {readonly property real desiredHeight:Math.max(160,implicitHeight);spacing:18
  Item {Layout.fillHeight:true}
  BusyIndicator {Layout.alignment:Qt.AlignHCenter;visible:root.working;running:visible;implicitWidth:36;implicitHeight:36}
  CloudProviderIcon {Layout.alignment:Qt.AlignHCenter;visible:root.stage==='complete';icon:root.provider?.icon || 'folder-cloud';Layout.preferredWidth:72;Layout.preferredHeight:72}
  Text {Layout.fillWidth:true;horizontalAlignment:Text.AlignHCenter;text:I18n.tr(root.stage==='complete' ? 'Your drive is saved and will reconnect automatically at login.':root.stage==='browser' ? 'Continue signing in with your browser.':root.stage==='verifying' ? 'Checking the connection…':root.stage==='finishing' ? 'Adding your drive…':root.stage==='error' ? 'The drive has not been added.':root.stage==='ready' ? 'Sign-in is complete. Finish adding your drive.':'Preparing the connection…');font.family:'SF Pro Text';font.pixelSize:14;color:Theme.textPrimary;wrapMode:Text.WordWrap}
  TahoeButton { settingsAction:true;Layout.alignment:Qt.AlignHCenter;visible:root.stage==='browser';highlighted:true;text:I18n.tr('Open Sign-in Page');onClicked:SettingsState.change('cloud-browser',{id:root.wizardId})}
  Text {Layout.fillWidth:true;visible:root.stage==='complete';horizontalAlignment:Text.AlignHCenter;text:I18n.tr('Find it in the Finder sidebar. Files stay in the cloud until you use them.');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap}
  Item{Layout.fillHeight:true}
 }}
}
