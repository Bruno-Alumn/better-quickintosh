import QtQuick
import Quickshell
import QtQuick.Layouts
import qs.components
import qs.services
import qs.settingsapp
import qs.ui.settings.widgets
import qs.rosa.services as Rosa
ContentPage {
 id:root
 property bool revealed:false
 readonly property var host:QsWindow.window
 Connections{target:root.host;function onVisibleChanged(){if(!root.host.visible)root.revealed=false}}
 SettingsCard{
  SettingsRow{label:I18n.tr('Location');kind:'button';buttonText:root.revealed ? I18n.tr('Hide location'):I18n.tr('Edit location…');onActivated:root.revealed=!root.revealed}
  TahoeField{visible:root.revealed;Layout.fillWidth:true;text:root.revealed ? Rosa.Prefs.weatherPlace:'';placeholderText:I18n.tr('City or city,country');onEditingFinished:if(root.revealed)Rosa.Prefs.set('weatherPlace',text.trim())}
  SettingsRow{label:I18n.tr('Temperature');kind:'choice';choices:['Celsius (°C)','Fahrenheit (°F)'];selection:Rosa.Prefs.weatherFahrenheit ? 1:0;onPicked:index=>Rosa.Prefs.set('weatherFahrenheit',index===1)}
  SettingsRow{label:I18n.tr('Weather alerts');kind:'switch';checked:Rosa.Prefs.weatherEnabled;separator:false;onToggled:value=>Rosa.Prefs.set('weatherEnabled',value)}
 }
}
