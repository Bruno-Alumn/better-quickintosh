import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.services
import qs.components
import qs.settingsapp
import qs.ui.settings.widgets
ScrollView{
 ScrollBar.vertical:SettingsScrollBar{parent:root;x:root.width-width;y:0;height:root.height;z:20}
 id:root
 property string selectedKind:'all'
 property string appName:''
 readonly property var kinds:['all'].concat(PrivacyPreferences.kinds)
 readonly property var knownApps:Array.from(new Set(MediaCaptureState.detected.map(e=>e.app).concat(PrivacyPreferences.exceptions.map(e=>e.app)))).sort()
 contentWidth:availableWidth;contentHeight:content.y+content.implicitHeight+24;clip:true
 ScrollBar.horizontal.policy:ScrollBar.AlwaysOff
 ColumnLayout{
  id:content;x:24;y:16;width:root.availableWidth-48;spacing:18
  SettingsCard{
   SettingsRow{label:I18n.tr('Show privacy indicators');kind:'switch';checked:PrivacyPreferences.enabled;onToggled:value=>PrivacyPreferences.enabled=value}
   SettingsRow{label:I18n.tr('Dynamic Island');kind:'switch';checked:PrivacyPreferences.island;onToggled:value=>PrivacyPreferences.island=value}
   SettingsRow{label:I18n.tr('Control Center');kind:'switch';checked:PrivacyPreferences.controlCenter;onToggled:value=>PrivacyPreferences.controlCenter=value}
   SettingsRow{label:I18n.tr('Hide indicator in full screen');kind:'switch';checked:PrivacyPreferences.hideFullscreen;onToggled:value=>PrivacyPreferences.hideFullscreen=value}
   SettingsRow{label:I18n.tr('Show while Dynamic Island is expanded');kind:'switch';checked:PrivacyPreferences.showExpanded;separator:false;onToggled:value=>PrivacyPreferences.showExpanded=value}
  }
  Repeater{model:PrivacyPreferences.kinds
   delegate:SettingsCard{
    id:category;required property string modelData
    readonly property var options:PrivacyPreferences.category(modelData)
    title:PrivacyPreferences.titles[modelData]
    SettingsRow{label:I18n.tr('Show indicator');kind:'switch';checked:category.options.enabled;onToggled:value=>PrivacyPreferences.setCategory(category.modelData,'enabled',value)}
    ColorSetting{label:I18n.tr('Indicator color');value:category.options.color;onPicked:value=>PrivacyPreferences.setCategory(category.modelData,'color',String(value))}
    SettingsRow{label:I18n.tr('Priority');kind:'choice';choices:['1 — Highest','2','3','4 — Lowest'];selection:category.options.priority;separator:false;onPicked:index=>PrivacyPreferences.setCategory(category.modelData,'priority',index)}
   }
  }
  SettingsCard{title:I18n.tr('Current Access');visible:MediaCaptureState.detected.length>0
   Repeater{model:MediaCaptureState.detected;delegate:SettingsRow{
    required property var modelData;required property int index
    label:modelData.app;value:PrivacyPreferences.titles[modelData.kind];kind:'info';separator:index<MediaCaptureState.detected.length-1
   }}
  }
  SettingsCard{title:I18n.tr('Application Exceptions')
   ColumnLayout{Layout.fillWidth:true;spacing:12;Layout.topMargin:8;Layout.bottomMargin:12
    TahoeCombo{Layout.fillWidth:true;visible:root.knownApps.length>0;model:[I18n.tr('Choose an application…')].concat(root.knownApps);onActivated:index=>{if(index>0){root.appName=root.knownApps[index-1];application.text=root.appName}}}
    TahoeField{id:application;Layout.fillWidth:true;placeholderText:I18n.tr('Application name or process');selectByMouse:true;onTextEdited:root.appName=text}
    RowLayout{Layout.fillWidth:true;spacing:12
     TahoeCombo{Layout.fillWidth:true;model:['All access types'].concat(PrivacyPreferences.kinds.map(kind=>PrivacyPreferences.titles[kind]));onActivated:index=>root.selectedKind=root.kinds[index]}
     TahoeButton { settingsAction:true;text:I18n.tr('Add Exception');enabled:!!root.appName.trim();onClicked:{const name=root.appName.trim();PrivacyPreferences.setRule(name.toLowerCase(),name,root.selectedKind,'hide');application.text='';root.appName=''}}
    }
   }
   Repeater{model:PrivacyPreferences.exceptions;delegate:SettingsRow{
    required property var modelData;required property int index
    label:modelData.app;description:modelData.kind==='all' ? 'All access types':PrivacyPreferences.titles[modelData.kind]
    kind:'choice';choices:['Follow category','Always show','Hide'];selection:modelData.mode==='show' ? 1:2;separator:index<PrivacyPreferences.exceptions.length-1
    onPicked:index=>PrivacyPreferences.setRule(modelData.id,modelData.app,modelData.kind,['default','show','hide'][index])
   }}
  }
 }
}
