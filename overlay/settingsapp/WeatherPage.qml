import QtQuick
import Quickshell
import QtQuick.Layouts
import qs.components
import qs.services
import qs.settingsapp
import qs.ui.settings.widgets
import qs.rosa.services as Rosa
import "../services/WeatherPlace.js" as WeatherPlace
ContentPage {
 id:root
 property bool revealed:false
 readonly property string place:Rosa.Prefs.weatherPlace.trim()
 // Without a place there is nothing to hide, and nothing else to do here. With a wrong one, neither.
 readonly property bool editing:revealed || !place || wrong
 // What the weather service makes of the name: the widgets only tell that there is no weather.
 property string verdict:''
 property bool wrong:false
 property int asked:0
 readonly property var host:QsWindow.window
 Connections{target:root.host;function onVisibleChanged(){if(!root.host.visible){root.asked++;root.revealed=false;root.wrong=false;root.verdict=''}}}
 function choose(text){
  if(text!==root.place)Rosa.Prefs.set('weatherPlace',text)
  root.verdict='';root.wrong=false
  const ask=++root.asked,query=WeatherPlace.parse(text)
  if(!text || query.coordinates)return
  const tell=found=>{
   if(ask!==root.asked)return
   root.wrong=!found
   root.verdict=found ? [found.name,found.admin1,found.country].filter((part,i,all)=>part && all.indexOf(part)===i).join(', '):I18n.tr('No place with this name was found.')
  }
  if(query.error || !query.name){tell(null);return}
  const request=new XMLHttpRequest()
  request.onreadystatechange=()=>{
   if(request.readyState!==XMLHttpRequest.DONE || request.status!==200)return
   let answer=null;try{answer=JSON.parse(request.responseText)}catch(error){return}
   tell(WeatherPlace.pick(answer.results || [],query))
  }
  request.open('GET',WeatherPlace.search(query));request.send()
 }
 SettingsCard{
  SettingsRow{label:I18n.tr('Location');kind:root.place && !root.wrong ? 'button':'info';buttonText:root.revealed ? I18n.tr('Hide location'):I18n.tr('Edit location…');onActivated:{root.asked++;root.revealed=!root.revealed;root.verdict=''}}
  TahoeField{visible:root.editing;Layout.fillWidth:true;text:root.editing ? Rosa.Prefs.weatherPlace:'';placeholderText:I18n.tr('City or city,country');onEditingFinished:if(root.editing)root.choose(text.trim())}
  Text{visible:!!root.verdict;Layout.fillWidth:true;text:root.verdict;textFormat:Text.PlainText;color:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:12;wrapMode:Text.WordWrap}
  SettingsRow{label:I18n.tr('Temperature');kind:'choice';choices:['Celsius (°C)','Fahrenheit (°F)'];selection:Rosa.Prefs.weatherFahrenheit ? 1:0;onPicked:index=>Rosa.Prefs.set('weatherFahrenheit',index===1)}
  SettingsRow{label:I18n.tr('Weather alerts');kind:'switch';checked:Rosa.Prefs.weatherEnabled;separator:false;onToggled:value=>Rosa.Prefs.set('weatherEnabled',value)}
 }
}
