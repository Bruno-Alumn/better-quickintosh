import qs.components as Tahoe
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import qs.components
import qs.services
import qs.rosa.services
ColumnLayout {
 id:root
 property bool settingsPage:false
 property bool showAdvancedSections:true
 property color ink:settingsPage ? Theme.textPrimary:'white'
 property color muted:settingsPage ? Theme.textSecondary:'#9999a3'
 spacing:16
 Text{visible:!root.settingsPage;text:I18n.tr('Choose your island');color:root.ink;font.family:ShelfStyle.displayFamily;font.pixelSize:20;font.weight:Font.DemiBold}
 Text{visible:!root.settingsPage;Layout.fillWidth:true;text:I18n.tr('Choose a floating pill or a notch attached to the top edge. Changes apply immediately.');color:root.muted;font.family:ShelfStyle.textFamily;font.pixelSize:12;wrapMode:Text.WordWrap}
 RowLayout{Layout.fillWidth:true;Layout.topMargin:root.settingsPage ? 8:0;spacing:12
  Repeater{model:[{key:'island',title:I18n.tr('Dynamic Island'),subtitle:I18n.tr('Floating pill')},{key:'notch',title:I18n.tr('Notch'),subtitle:I18n.tr('Attached to the top')}]
   delegate:Rectangle{required property var modelData;Layout.fillWidth:true;implicitHeight:142;radius:18;color:root.settingsPage ? (Theme.isLight ? '#ffffff':'#353538'):'#17171b';border.width:IslandConfig.s('surfaceMode')===modelData.key ? 2:1;border.color:IslandConfig.s('surfaceMode')===modelData.key ? Theme.accent:root.settingsPage ? Theme.panelRim:'#333339'
    ColumnLayout{anchors.fill:parent;anchors.margins:14;spacing:8
     Rectangle{Layout.fillWidth:true;Layout.preferredHeight:66;radius:10;color:'#26262d';clip:true
      Rectangle{anchors.horizontalCenter:parent.horizontalCenter;y:modelData.key==='notch' ? -12:12;width:modelData.key==='notch' ? 112:106;height:32;radius:modelData.key==='notch' ? 12:16;color:'black'



      }
     }
     Text{text:modelData.title;color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:14;font.weight:Font.DemiBold}
     Text{text:modelData.subtitle;color:root.muted;font.family:ShelfStyle.textFamily;font.pixelSize:11}
    }
    TapHandler{onTapped:IslandConfig.setStyle('surfaceMode',modelData.key)}
    Behavior on border.color{ColorAnimation{duration:SettingsPreferences.accessibility.reduceMotion ? 0:140}}
   }
  }
 }
 RowLayout{Layout.fillWidth:true
  Text{Layout.fillWidth:true;text:I18n.tr('Other displays');color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:13}
  TahoeCombo{Layout.preferredWidth:170;model:[I18n.tr('Dynamic Island'),I18n.tr('Notch')];currentIndex:IslandConfig.s('externalSurfaceMode')==='notch' ? 1:0;onActivated:i=>IslandConfig.setStyle('externalSurfaceMode',i ? 'notch':'island')}
 }
 RowLayout{Layout.fillWidth:true
 Text{Layout.fillWidth:true;text:I18n.tr('Interaction');color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:13}
 TahoeCombo{Layout.preferredWidth:200;model:[I18n.tr('Hover and click'),I18n.tr('Click'),I18n.tr('Custom')];currentIndex:['droppy','classic','custom'].indexOf(IslandConfig.s('interactionPreset'));onActivated:i=>IslandConfig.setStyle('interactionPreset',['droppy','classic','custom'][i])}
 }
 Text{text:I18n.tr('Shelf material');color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:14;font.weight:Font.DemiBold}
 RowLayout{Layout.fillWidth:true;spacing:8
  Repeater{model:[{key:'black',title:I18n.tr('Black'),icon:'notch/moon.svg'},{key:'glass',title:I18n.tr('Liquid Glass'),icon:'notch/droplet.svg'},{key:'dynamic',title:I18n.tr('Fade'),icon:'notch/layers.svg'}]
   delegate:ShelfButton{settingsPage:root.settingsPage;required property var modelData;Layout.fillWidth:true;text:modelData.title;icon:modelData.icon;selected:IslandConfig.s('shelfMaterial')===modelData.key;onClicked:IslandConfig.setStyle('shelfMaterial',modelData.key)}
  }
 }
 RowLayout{Layout.fillWidth:true
  Text{Layout.fillWidth:true;text:I18n.tr('Width');color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:13}
  ShelfSlider{settingsPage:root.settingsPage;manageHold:!root.settingsPage;Layout.preferredWidth:180;from:600;to:1400;stepSize:20;value:IslandConfig.s('shelfWidth');onMoved:IslandConfig.setStyle('shelfWidth',value)}
  Text{Layout.preferredWidth:42;text:IslandConfig.s('shelfWidth')+' px';color:root.muted;font.family:ShelfStyle.textFamily;font.pixelSize:11}
 }
 RowLayout{Layout.fillWidth:true
  Text{Layout.fillWidth:true;text:I18n.tr('Height');color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:13}
  ShelfSlider{settingsPage:root.settingsPage;manageHold:!root.settingsPage;Layout.preferredWidth:180;from:200;to:520;stepSize:10;value:IslandConfig.s('shelfHeight');onMoved:IslandConfig.setStyle('shelfHeight',value)}
  Text{Layout.preferredWidth:42;text:IslandConfig.s('shelfHeight')+' px';color:root.muted;font.family:ShelfStyle.textFamily;font.pixelSize:11}
 }
 RowLayout{Layout.fillWidth:true;Layout.bottomMargin:root.settingsPage ? 8:0
  Text{Layout.fillWidth:true;text:I18n.tr('Shake dragged files to open basket');color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:13}
  Switch{id:shakeToggle;checked:IslandConfig.s('trayShakeEnabled')!==false;onToggled:IslandConfig.setStyle('trayShakeEnabled',checked);padding:0;implicitWidth:38;implicitHeight:23;Accessible.name:I18n.tr('Shake dragged files to open basket')
   indicator:Tahoe.TahoeIndicator{owner:shakeToggle;width:Math.min(46,shakeToggle.width)}
   contentItem:Item{}
  }
 }

 IconSettings{visible:root.showAdvancedSections;Layout.fillWidth:true;settingsPage:root.settingsPage}
 NavigationSettings{visible:root.showAdvancedSections;Layout.fillWidth:true;settingsPage:root.settingsPage}
}
