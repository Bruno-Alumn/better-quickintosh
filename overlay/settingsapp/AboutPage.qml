import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.settingsapp
import qs.ui.settings.widgets
ContentPage {
 id:root
 signal navigate(string page)
 property bool details:true
 readonly property var system:SettingsState.data.system || ({})
 // Written by tools/deploy.sh: target, release and commit, separated by tabs; `all` comes first.
 property string release:''
 // The kernel counts what the firmware left over; this is what is built in, as in About This Mac.
 function installed(bytes){
  if(!bytes)return I18n.tr('Not available')
  const size=Number(bytes)/1073741824
  return ([2,4,6,8,12,16,24,32,40,48,64,96,128,192,256,512].find(whole=>whole>=size-.001 && whole-size<=whole*.07) || Math.ceil(size-.001))+' GB'
 }
 FileView{path:Quickshell.env('HOME')+'/.local/state/better-quickintosh/installed';printErrors:false
  onLoaded:{const f=text().split('\n')[0].split('\t');root.release=f.length>2 ? f[1]+' ('+f[2]+')':''}
 }
 Component.onCompleted:SettingsState.query('system')
 SettingsCard{
  Item{
   Layout.fillWidth:true;implicitHeight:220
   ColumnLayout{
    anchors.centerIn:parent;spacing:8
    Image{Layout.alignment:Qt.AlignHCenter;Layout.preferredWidth:204;Layout.preferredHeight:116;source:Quickshell.shellDir+'/assets/branding/computer.png';layer.enabled:false;layer.effect:MultiEffect{brightness:1} fillMode:Image.PreserveAspectFit;smooth:true;mipmap:true}
    Text{Layout.alignment:Qt.AlignHCenter;text:root.system.model || 'Quickintosh';Layout.maximumWidth:root.width-60;elide:Text.ElideRight;font.family:'SF Pro Text';font.pixelSize:22;font.weight:Font.DemiBold;color:Theme.textPrimary}
    Text{Layout.alignment:Qt.AlignHCenter;text:root.system.os || 'Linux';font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary}
   }
  }
 }
 SettingsCard{
  SettingsRow{label:I18n.tr('Informações do computador');kind:'button';buttonText:root.details ? I18n.tr('Hide'):I18n.tr('Show');onActivated:root.details=!root.details}
  SettingsRow{visible:root.details;label:I18n.tr('Modelo');value:root.system.model || root.system.vendor || '—'}
  SettingsRow{visible:root.details;label:I18n.tr('Processador');value:root.system.cpu || '—'}
  SettingsRow{visible:root.details;label:I18n.tr('Memória');value:root.installed(root.system.memory)}
  SettingsRow{visible:root.details;label:I18n.tr('Arquitetura');value:root.system.architecture || '—'}
  SettingsRow{visible:root.details;label:I18n.tr('Kernel');value:root.system.kernel || '—'}
  SettingsRow{visible:root.details;label:I18n.tr('Nome do computador');value:root.system.hostname || '—'}
  SettingsRow{visible:root.details;label:I18n.tr('Armazenamento');kind:'navigate';onActivated:root.navigate('storage')}
 }
 SettingsCard{
  SettingsRow{visible:root.release!=='';label:'Better Quickintosh';value:root.release}
  SettingsRow{label:I18n.tr('Configuração');value:'~/.config/quickintosh'}
  SettingsRow{label:I18n.tr('Abrir pasta de configuração');kind:'button';buttonText:I18n.tr('Abrir');onActivated:Qt.openUrlExternally('file://'+Quickshell.env('HOME')+'/.config/quickintosh')}
 }
 SettingsCard{
  SettingsRow{label:I18n.tr('Atualização de software');description:I18n.tr('Consulte as atualizações pelo fluxo existente do sistema.');kind:'button';buttonText:I18n.tr('Abrir…');onActivated:root.navigate('updates')}
 }
 SettingsCard{
  SettingsRow{label:I18n.tr('Janelas e efeitos');description:I18n.tr('Ajuste os efeitos ou restaure os padrões dessa página.');kind:'button';buttonText:I18n.tr('Configurar…');onActivated:root.navigate('compositor')}
 }

 Text{Layout.fillWidth:true;text:I18n.tr('Adaptado para Linux, preservando suas preferências.');horizontalAlignment:Text.AlignHCenter;font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textSecondary;wrapMode:Text.WordWrap}

}
