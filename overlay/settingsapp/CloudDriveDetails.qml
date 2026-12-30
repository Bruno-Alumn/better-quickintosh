import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import qs.components
import qs.services
import "CloudStrings.js" as Strings
SettingsTaskDialog {
 id:root
 required property var account
 property string error:''
 property bool saving:false
 property string driveName:''
 property bool readOnly:false
 property int cacheMiB:512
 readonly property bool changed:!!account && (driveName!==account.name || readOnly!==account.readOnly || cacheMiB!==account.cacheMiB)
 readonly property bool valid:driveName.trim().length>0 && driveName.trim().length<=100
 signal saveRequested(string name,bool readOnly,int cacheMiB)
 signal reauthenticateRequested()
 signal retryRequested()
 signal disconnectRequested()
 
 width:Math.min(460,parent ? parent.width-40:460)
 height:Math.min(parent ? parent.height-40:640,body.implicitHeight+44)
 modal:true;focus:true;padding:22;header:null
 closePolicy:saving ? Popup.NoAutoClose:Popup.CloseOnEscape
 onOpened:{driveName=account?.name || '';readOnly=!!account?.readOnly;cacheMiB=account?.cacheMiB || 512}
 background:Rectangle {radius:18;color:Theme.isLight ? '#f2f2f4':'#28282a';border.width:1;border.color:Theme.isLight ? '#12000000':'#10ffffff'}
 contentItem:ColumnLayout {
  id:body;spacing:16
  RowLayout {Layout.fillWidth:true;spacing:12
   CloudProviderIcon {icon:root.account?.icon || 'folder-cloud';Layout.preferredWidth:40;Layout.preferredHeight:40}
   Text {Layout.fillWidth:true;text:I18n.tr(root.account?.providerName || 'Drive');textFormat:Text.PlainText;font.family:'SF Pro Display';font.pixelSize:20;font.weight:Font.DemiBold;color:Theme.textPrimary;wrapMode:Text.WordWrap}
  }
  ScrollView {
   id:scroll;Layout.fillWidth:true;Layout.fillHeight:true
   Layout.preferredHeight:fields.implicitHeight
   clip:true;contentWidth:availableWidth;contentHeight:fields.implicitHeight
   rightPadding:16;ScrollBar.vertical:SettingsScrollBar {parent:scroll;x:parent.width-width;y:0;height:parent.height;z:20}
   ScrollBar.horizontal.policy:ScrollBar.AlwaysOff
   ColumnLayout {
    id:fields;width:scroll.availableWidth;spacing:12
    Text {Layout.fillWidth:true;visible:!!root.error;text:root.error;wrapMode:Text.WordWrap;font.family:'SF Pro Text';font.pixelSize:12;color:Theme.isLight ? '#b42318':'#ff9b92';Accessible.role:Accessible.AlertMessage}
    CloudFormField {field:({name:'name',label:I18n.tr('Drive Name'),required:true,type:'string'});value:root.driveName;onEdited:value=>root.driveName=value}
    SettingsRow {label:I18n.tr('Status');value:I18n.tr(Strings.status(root.account?.status || ''))}
    SettingsRow {label:I18n.tr('Location');value:root.account?.mount || ''}
    SettingsRow {label:I18n.tr('Read Only');kind:'switch';checked:root.readOnly;onToggled:value=>root.readOnly=value}
    SettingsRow {label:I18n.tr('Local Cache');kind:'choice';choices:['256 MB','512 MB','1 GB','2 GB','4 GB'];selection:[256,512,1024,2048,4096].indexOf(root.cacheMiB);onPicked:index=>root.cacheMiB=[256,512,1024,2048,4096][index]}
    Text {Layout.fillWidth:true;visible:root.account?.pendingUploads>0;text:I18n.tr('Uploads are waiting to finish. Keep this drive connected.');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap}
    TahoeButton { settingsAction:true;text:I18n.tr('Reconnect');visible:root.account?.status!=='connected';enabled:!root.saving;onClicked:root.retryRequested()}
    TahoeButton { settingsAction:true;text:I18n.tr('Sign In Again…');enabled:!root.saving;onClicked:root.reauthenticateRequested()}
   }
  }
  RowLayout {Layout.fillWidth:true;spacing:10
   TahoeButton { settingsAction:true;text:I18n.tr('Disconnect…');enabled:!root.saving;onClicked:root.disconnectRequested()}
   Item{Layout.fillWidth:true}
   TahoeButton { settingsAction:true;visible:root.changed;text:I18n.tr('Cancel');enabled:!root.saving;onClicked:root.close()}
   TahoeButton { settingsAction:true;highlighted:true;text:I18n.tr(root.saving ? 'Saving…':root.changed ? 'Save':'Done');enabled:!root.saving && root.valid;onClicked:{if(root.changed)root.saveRequested(root.driveName.trim(),root.readOnly,root.cacheMiB);else root.close()}}
  }
 }
}
