import QtQuick
import QtQuick.Effects
import QtQuick.Controls.Basic
import qs.services
import Quickshell
import qs.components.glass
Button{
 id:control
 function linearChannel(value) {
  return value <= 0.04045 ? value/12.92 : Math.pow((value+0.055)/1.055,2.4)
 }
 // Blue is for the one action that a sheet or a card is about; the others are grey, as on a Mac.
 readonly property color neutral: Theme.isLight ? '#16000000':'#22ffffff'
 readonly property color neutralFill: !enabled ? neutral : down ? (Theme.isLight ? '#30000000':'#40ffffff')
     : hovered ? (Theme.isLight ? '#20000000':'#2fffffff') : neutral
 readonly property color actionFill: !highlighted || !enabled ? neutralFill : down ? Qt.darker(Theme.accent,1.16)
     : hovered ? Qt.lighter(Theme.accent,1.08) : Theme.accent
 // On an accent, the ink of the theme (white, as on a Mac). With Increase Contrast, whichever reads best.
 readonly property color accentInk: {
  if (!enabled || capsule && !highlighted) return Theme.textPrimary
  if (!SettingsPreferences.accessibility.increaseContrast) return Theme.onAccent
  const c = capsule ? actionFill : Theme.accent
  const luminance = 0.2126*linearChannel(c.r)+0.7152*linearChannel(c.g)+0.0722*linearChannel(c.b)
  return luminance > 0.179 ? 'black' : 'white'
 }
 property bool settingsAction:false
 readonly property bool capsule:settingsAction && navigationDirection===0 && !checkable && text.length>1 && !text.startsWith('‹')
 property bool glassStyle:false
 property int navigationDirection:0
 hoverEnabled:true
 property real confirmationScale:enabled && highlighted && hovered && !SettingsPreferences.accessibility.reduceMotion ? 1.015:1
 Behavior on confirmationScale{NumberAnimation{duration:SettingsPreferences.accessibility.reduceMotion ? 0:180;easing.type:Easing.InOutSine}}
 readonly property bool settingsMaterial:!control.capsule && control.glassStyle && QsWindow.window && QsWindow.window.title==='Settings'
 readonly property int motionDuration:SettingsPreferences.accessibility.reduceMotion ? 0:110
 implicitHeight:settingsAction ? 26:32;implicitWidth:Math.max(64,label.implicitWidth+24)
 padding:settingsAction ? 4:7;leftPadding:12;rightPadding:12;font.family:'SF Pro Text';font.pixelSize:12
 opacity:enabled ? 1:.7
 background:Item {
  scale:control.confirmationScale;transformOrigin:Item.Center
  Rectangle {
   anchors.fill:parent;visible:!control.settingsMaterial
   radius:control.settingsAction ? height/2:9
   color:control.capsule ? control.actionFill : control.highlighted || control.checked ? (!control.enabled ? control.neutral:control.down ? Qt.darker(Theme.accent,1.12):Theme.accent):control.down ? '#40a0a6b0':control.hovered ? '#30a0a6b0':Theme.isLight ? '#c8ffffff':'#303f424c'
   border.width:control.capsule ? (control.visualFocus ? 2:SettingsPreferences.accessibility.increaseContrast ? 1:0):1
   border.color:control.capsule ? (control.highlighted ? control.accentInk:Theme.accent):Theme.isLight ? '#20000000':'#28ffffff'
  }
  Loader {
   anchors.fill:parent;active:control.settingsMaterial
   sourceComponent:BoxGlass {
   anchors.fill:parent
   radius:height/2
   color:control.highlighted || control.checked ? !control.enabled ? control.neutral:control.down ? Qt.darker(Theme.accent,1.12):Theme.accent:Theme.isLight ? '#b8ffffff':'#354b4c52'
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
 Text{id:label;textFormat:Text.PlainText;anchors.fill:parent;visible:control.navigationDirection===0;text:I18n.tr(control.text);font:control.font;color:control.capsule || ((control.highlighted || control.checked) && !control.settingsMaterial) ? control.accentInk : (control.highlighted || control.checked) && control.enabled ? Theme.onAccent:Theme.textPrimary;horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight}
 }
}
