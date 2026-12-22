import QtQuick
import QtQuick.Effects
import QtQuick.Controls.Basic
import qs.services
import Quickshell
import qs.components.glass
Button{
 id:control
 property bool glassStyle:false
 property int navigationDirection:0
 hoverEnabled:true
 property real confirmationScale:enabled && highlighted && hovered && !SettingsPreferences.accessibility.reduceMotion ? 1.015:1
 Behavior on confirmationScale{NumberAnimation{duration:SettingsPreferences.accessibility.reduceMotion ? 0:180;easing.type:Easing.InOutSine}}
 readonly property bool settingsMaterial:control.glassStyle && QsWindow.window && QsWindow.window.title==='Settings'
 readonly property int motionDuration:SettingsPreferences.accessibility.reduceMotion ? 0:110
 implicitHeight:32;implicitWidth:Math.max(64,label.implicitWidth+24)
 padding:7;leftPadding:12;rightPadding:12;font.family:'SF Pro Text';font.pixelSize:12
 opacity:enabled ? 1:.4
 background:Item {
  scale:control.confirmationScale;transformOrigin:Item.Center
  Rectangle {
   anchors.fill:parent;visible:!control.settingsMaterial
   radius:9;color:control.highlighted || control.checked ? (control.down ? Qt.darker(Theme.accent,1.12):Theme.accent):control.down ? '#40a0a6b0':control.hovered ? '#30a0a6b0':Theme.isLight ? '#c8ffffff':'#303f424c'
   border.width:1;border.color:Theme.isLight ? '#20000000':'#28ffffff'
  }
  Loader {
   anchors.fill:parent;active:control.settingsMaterial
   sourceComponent:BoxGlass {
   anchors.fill:parent
   radius:height/2
   color:control.highlighted || control.checked ? control.down ? Qt.darker(Theme.accent,1.12):Theme.accent:Theme.isLight ? '#b8ffffff':'#354b4c52'
   light:Theme.isLight ? '#aaffffff':'#65ffffff';rimStrength:control.down ? .35:.65
   Rectangle {
    anchors.fill:parent;radius:height/2
    color:control.down ? Theme.isLight ? '#16000000':'#18ffffff':control.hovered ? '#12ffffff':'transparent'
    Behavior on color{ColorAnimation{duration:control.motionDuration}}
   }
   Rectangle {
    anchors.fill:parent;radius:height/2;color:'transparent'
    border.width:control.activeFocus ? 2:0;border.color:Theme.accent
   }
   }
  }
 }

 contentItem:Item{
 scale:control.confirmationScale;transformOrigin:Item.Center
 Image{anchors.centerIn:parent;width:18;height:18;visible:control.navigationDirection!==0;source:Quickshell.shellDir+'/assets/icons/chevron-'+(control.navigationDirection<0 ? 'left':'right')+'-bold.svg';sourceSize:Qt.size(36,36);fillMode:Image.PreserveAspectFit;smooth:true;layer.enabled:visible;layer.effect:MultiEffect{colorization:1;colorizationColor:Theme.textPrimary}}
 Text{id:label;anchors.fill:parent;visible:control.navigationDirection===0;text:I18n.tr(control.text);font:control.font;color:control.highlighted || control.checked ? Theme.onAccent:Theme.textPrimary;horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight}
 }
}
