import QtQuick
import QtQuick.Layouts
import qs.components
import qs.services
import qs.services as Core
import qs.rosa.services
import "../ui/widgets/types" as WeatherVisual
Rectangle {
 id:root
 objectName:'shelf-weather'
 signal activated()
 readonly property bool embedded:ShelfState.editing || IslandConfig.s('shelfWidgetCards')
 readonly property bool compact:height<160
 readonly property bool tight:height<140
 readonly property int hourCount:width>=300 ? 6:width>=245 ? 5:4
 radius:embedded ? 0:24;color:embedded ? 'transparent':'#08ffffff'
 border.width:embedded ? 0:1;border.color:'#12ffffff'
 function icon(code){return WeatherState._iconFor(code)}
 function hour(value,index){if(index===0)return Core.I18n.lang.toLowerCase().startsWith('pt') ? 'Agora':I18n.tr('Now');const d=new Date(value);return isNaN(d.getTime()) ? String(value).slice(-5):I18n.date(d,ShellConfig.timeFormat.startsWith('H') ? 'HH:mm':'hAP')}
 WeatherVisual.WeatherAtmosphere{anchors.fill:parent;kind:WeatherState.available ? WeatherState.kind:'';daylight:WeatherState.isDay;conditionCode:WeatherState.weatherCode;cornerRadius:root.embedded ? 12:root.radius}
 Item{id:weatherForeground;anchors.fill:parent
 ColumnLayout{anchors.fill:parent;anchors.margins:root.tight ? 8:root.compact ? 10:14;spacing:root.compact ? 3:5
  RowLayout{Layout.fillWidth:true
   Text{Layout.maximumWidth:Math.max(0,root.width-66);text:IslandConfig.s('dashboardWeatherLocation') && WeatherState.city ? WeatherState.city:Core.I18n.tr('Weather');color:'#e7e7eb';font.family:ShelfStyle.textFamily;font.pixelSize:13;font.weight:Font.DemiBold;elide:Text.ElideRight;textFormat:Text.PlainText}
   ShelfIcon{visible:WeatherState.available && IslandConfig.s('dashboardWeatherLocation');size:12;Layout.preferredWidth:12;Layout.preferredHeight:12;icon:'notch/navigation.svg';color:'#dedee5'}
   Item{Layout.fillWidth:true}
   Text{visible:WeatherState.available && !root.compact && root.width>340;text:I18n.tr('Feels like %1°').arg(Math.round(WeatherState.feelsLikeC));color:'#eef5ff';font.family:ShelfStyle.textFamily;font.pixelSize:11}
  }
  RowLayout{Layout.fillWidth:true;spacing:10
   Text{text:WeatherState.available ? Math.round(WeatherState.tempC)+'°':'—°';font.family:ShelfStyle.displayFamily;font.pixelSize:root.tight ? 30:root.compact ? 36:42;font.weight:Font.Light;color:'white'}
   ColumnLayout{Layout.fillWidth:true;spacing:2
    ShelfWeatherIcon{Layout.alignment:Qt.AlignRight;size:21;Layout.preferredWidth:21;Layout.preferredHeight:21;visible:WeatherState.available;code:WeatherState.weatherCode;daylight:WeatherState.isDay}
    Text{Layout.fillWidth:true;text:WeatherState.available ? WeatherState.description:!WeatherState.configuredPlace ? I18n.tr('No location'):(Core.I18n.lang.toLowerCase().startsWith('pt') ? 'Indisponível':I18n.tr('Unavailable'));horizontalAlignment:Text.AlignRight;elide:Text.ElideRight;font.family:ShelfStyle.textFamily;font.pixelSize:12;color:'#ededf1';textFormat:Text.PlainText}
    Text{Layout.alignment:Qt.AlignRight;visible:WeatherState.available && WeatherState.forecast.length>0;text:WeatherState.forecast.length ? I18n.tr('H:%1° L:%2°').arg(WeatherState.forecast[0].tempMax).arg(WeatherState.forecast[0].tempMin):'';font.family:ShelfStyle.textFamily;font.pixelSize:root.compact ? 10:11;color:'#edf2fa'}
   }
  }
  Item{Layout.fillHeight:true;Layout.minimumHeight:0}
  RowLayout{id:hours;Layout.fillWidth:true;spacing:root.compact ? 4:8
   Repeater{model:WeatherState.available ? WeatherState.hourly.slice(0,root.hourCount):[]
    delegate:ColumnLayout{required property var modelData;required property int index;Layout.fillWidth:true;Layout.preferredWidth:1;Layout.minimumWidth:0;Layout.horizontalStretchFactor:1;spacing:root.compact ? 2:3
     Text{Layout.alignment:Qt.AlignHCenter;text:root.hour(modelData.time,index);font.family:ShelfStyle.textFamily;font.pixelSize:root.compact ? 10:11;color:'#edf2fa'}
     ShelfWeatherIcon{Layout.alignment:Qt.AlignHCenter;size:root.tight ? 12:root.compact ? 14:16;Layout.preferredWidth:size;Layout.preferredHeight:size;code:modelData.code;daylight:modelData.isDay!==false}
     Text{Layout.alignment:Qt.AlignHCenter;text:Math.round(modelData.temp)+'°';font.family:ShelfStyle.textFamily;font.pixelSize:root.compact ? 11:12;font.weight:Font.DemiBold;color:'white'}
    }
   }
  }
 }
 }
 TapHandler{onTapped:if(WeatherState.configuredPlace)root.activated();else SettingsLauncher.open('weather')}
}
