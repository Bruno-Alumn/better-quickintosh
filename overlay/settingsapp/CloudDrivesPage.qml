import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell
import qs.components
import qs.services
import "CloudStrings.js" as Strings
ScrollView {
 id:root
 objectName:'cloud-drives-page'
 signal navigate(string page)
 property bool sheetActive:false
 property var connectingAccount:null
 property var selected:null
 property string error:''
 readonly property var data:SettingsState.data.cloud || ({accounts:[],providers:[]})
 readonly property var drives:data.accounts || []
 property bool removing:false
 property bool savingDetails:false
 clip:true;contentWidth:availableWidth;contentHeight:body.implicitHeight+40
 ScrollBar.vertical:SettingsScrollBar {parent:root;x:parent.width-width;y:0;height:parent.height;z:20}
   ScrollBar.horizontal.policy:ScrollBar.AlwaysOff
 function refresh(){if(SettingsState.ready)SettingsState.query('cloud',true)}
 function connectDrive(item){connectingAccount=item || null;sheetActive=true;error=''}
 Component.onCompleted:refresh()
 Component.onDestruction:if(sheetActive)SettingsState.change('cloud-cancel',{})
 Connections {
  target:SettingsState
  function onReadyChanged(){root.refresh()}
  function onDataChanged(){if(root.selected){const updated=root.drives.find(v=>v.id===root.selected.id);if(updated)root.selected=updated}}
  function onCompleted(name,result){if(name.startsWith('cloud-') && !['cloud-begin','cloud-answer','cloud-browser'].includes(name)){root.removing=false;if(name==='cloud-settings'){root.savingDetails=false;details.close()}root.refresh();if(name==='cloud-disconnect'){root.selected=null;disconnectDialog.close()}}}
  function onFailed(name,message){if((name==='cloud' || name.startsWith('cloud-')) && !root.sheetActive){root.error=I18n.tr(Strings.error(message));root.removing=false;root.savingDetails=false}}
 }
 Timer {interval:2500;repeat:true;running:root.visible && !!QsWindow.window?.visible && root.drives.length>0;onTriggered:root.refresh()}
 ColumnLayout {
  id:body
  width:root.availableWidth-48;x:24;y:12;spacing:22
  Text {Layout.fillWidth:true;text:I18n.tr('Connect cloud storage and file servers as drives in Finder. Connections stay here until you disconnect them.');font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textSecondary;wrapMode:Text.WordWrap}
  Text {Layout.fillWidth:true;visible:!!root.error;text:root.error;textFormat:Text.PlainText;font.family:'SF Pro Text';font.pixelSize:13;color:Theme.isLight ? '#b42318':'#ff9b92';wrapMode:Text.WordWrap;Accessible.role:Accessible.AlertMessage}
  SettingsCard {
   title:I18n.tr('Cloud Drives')
   Text {Layout.fillWidth:true;visible:!root.drives.length && !SettingsState.loading.cloud;text:I18n.tr('No cloud drives connected.');font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textSecondary;wrapMode:Text.WordWrap;Layout.topMargin:10;Layout.bottomMargin:10}
   Repeater {model:root.drives;delegate:ColumnLayout {
    id:drive;required property var modelData
    Layout.fillWidth:true;spacing:8
    ItemDelegate {
     id:driveEntry;objectName:'cloud-drive-'+drive.modelData.id
     Layout.fillWidth:true;implicitHeight:66;padding:0
     Accessible.name:drive.modelData.name+' '+I18n.tr(Strings.status(drive.modelData.status))
     onClicked:{root.selected=drive.modelData;root.error='';details.present()}
     background:Rectangle {anchors.fill:parent;anchors.leftMargin:-12;anchors.rightMargin:-12;radius:9;color:driveEntry.hovered || driveEntry.down ? Theme.fillHover:'transparent'}
     contentItem:RowLayout {spacing:12
     CloudProviderIcon {icon:drive.modelData.icon;Layout.preferredWidth:40;Layout.preferredHeight:40}
     ColumnLayout {Layout.fillWidth:true;spacing:4
      Text {id:driveLabel;Layout.fillWidth:true;text:drive.modelData.name;textFormat:Text.PlainText;font.family:'SF Pro Text';font.pixelSize:13;font.weight:Font.DemiBold;color:Theme.textPrimary;elide:Text.ElideRight}
      Text {Layout.fillWidth:true;text:I18n.tr(drive.modelData.providerName)+' · '+I18n.tr(Strings.status(drive.modelData.status));textFormat:Text.PlainText;font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap}
     }
     TahoeButton { settingsAction:true;text:I18n.tr('Open in Finder');enabled:drive.modelData.status==='connected';onClicked:SettingsState.change('cloud-open',{id:drive.modelData.id})}
     Text {text:I18n.tr('›');font.pixelSize:23;color:Theme.textSecondary;Accessible.ignored:true}
     }
     SettingsTip {visible:driveEntry.hovered && driveLabel.truncated;text:drive.modelData.name}
    }
    Text {Layout.fillWidth:true;visible:!!drive.modelData.error;text:I18n.tr(Strings.error(drive.modelData.error));font.family:'SF Pro Text';font.pixelSize:12;color:Theme.isLight ? '#b42318':'#ff9b92';wrapMode:Text.WordWrap}
    Text {Layout.fillWidth:true;visible:drive.modelData.pendingUploads>0;text:I18n.tr('Uploads are waiting to finish. Keep this drive connected.');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap}
   }}
   SettingsRow {objectName:'cloud-add-drive';label:I18n.tr('Add a Drive');kind:'button';buttonText:I18n.tr('Add…');available:!!root.data.available && root.data.fuse!==false;onActivated:root.connectDrive(null)}
  }
  Text {Layout.fillWidth:true;visible:root.data.available===false;text:I18n.tr('Cloud drive support is not installed. Update Quickintosh to install the required components.');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap}
  Text {Layout.fillWidth:true;visible:root.data.fuse===false;text:I18n.tr(Strings.error('cloud_fuse_unavailable'));font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap}
  SettingsCard {
   visible:SettingsPreferences.servers.length>0
   title:I18n.tr('Saved Network Locations')
   Repeater {model:Array.from(SettingsPreferences.servers);delegate:SettingsRow {
    required property var modelData
    label:modelData.name;value:modelData.url;kind:'navigate';onActivated:SettingsState.change('open-server',{url:modelData.url})
   }}
  }
  Text {Layout.fillWidth:true;text:I18n.tr('Disconnecting removes the drive from this computer. It does not delete files from your cloud account.');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap}
 }
 Loader {
  id:connectionLoader
  active:root.sheetActive
  sourceComponent:CloudConnectionSheet { owner:root;
   providers:root.data.providers || [];existing:root.connectingAccount
   onFinished:{root.sheetActive=false;root.refresh()}
   onSaved:root.refresh()
  }
 }
 CloudDriveDetails { owner:root;
  id:details;objectName:'cloud-details';account:root.selected;error:root.error;saving:root.savingDetails
  onSaveRequested:(name,readOnly,cacheMiB)=>{root.error='';root.savingDetails=true;SettingsState.change('cloud-settings',{id:root.selected.id,name:name,readOnly:readOnly,cacheMiB:cacheMiB})}
  onRetryRequested:{const item=root.selected;details.close();SettingsState.change('cloud-retry',{id:item.id})}
  onReauthenticateRequested:{const item=root.selected;details.close();root.connectDrive(item)}
  onDisconnectRequested:{details.close();root.error='';disconnectDialog.present()}
 }
 SettingsTaskDialog {
  id:disconnectDialog;objectName:'cloud-disconnect-dialog'
  owner:root;width:Math.min(420,parent ? parent.width-40:420);padding:22;modal:true;focus:true;header:null
  closePolicy:root.removing ? Popup.NoAutoClose:Popup.CloseOnEscape
  background:Rectangle {radius:18;color:Theme.isLight ? '#f2f2f4':'#28282a';border.width:1;border.color:Theme.isLight ? '#12000000':'#10ffffff'}
  contentItem:ColumnLayout {spacing:16
   Text {Layout.fillWidth:true;text:I18n.tr('Disconnect this drive?');font.family:'SF Pro Display';font.pixelSize:18;font.weight:Font.DemiBold;color:Theme.textPrimary;wrapMode:Text.WordWrap}
   Text {Layout.fillWidth:true;text:root.selected?.name || '';textFormat:Text.PlainText;font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textPrimary;wrapMode:Text.WordWrap}
   Text {Layout.fillWidth:true;text:I18n.tr('Files in the cloud will not be deleted. Pending uploads must finish before this drive can disconnect.');font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textSecondary;wrapMode:Text.WordWrap}
   Text {Layout.fillWidth:true;visible:!!root.error;text:root.error;font.family:'SF Pro Text';font.pixelSize:12;color:Theme.isLight ? '#b42318':'#ff9b92';wrapMode:Text.WordWrap}
   RowLayout {Layout.alignment:Qt.AlignRight
    TahoeButton { settingsAction:true;text:I18n.tr('Cancel');enabled:!root.removing;onClicked:disconnectDialog.close()}
    TahoeButton { settingsAction:true;text:I18n.tr(root.removing ? 'Disconnecting…':'Disconnect');enabled:!root.removing;onClicked:{root.removing=true;root.error='';SettingsState.change('cloud-disconnect',{id:root.selected.id})}}
   }
  }
 }
}
