import qs.components as Tahoe
import QtQuick
import Quickshell
import QtQuick.Controls.Basic
import QtQuick.Layouts
import QtQuick.Controls.impl as ControlsImpl
import qs.components
import qs.services
Item{
 id:root

 property bool controllerPage:false
 property Item controllerSurface:null

 // Only in Settings itself: naming SettingsState in the shell would start its service there.
 readonly property var settingsState:Controllers.settingsClient ? SettingsState:null
 readonly property bool controllerPresentation:controllerPage && !Controllers.settingsClient
 property bool controllerLiteral:false
 property bool controllerLive:false
 readonly property real controllerFont:controllerPage ? SettingsPreferences.accessibility.textScale:1
 readonly property int controllerText:Text.PlainText // a file or a network can be named <img src=...>

 property bool groupSeparator:false
 property int iconIndex:-1
 property string routeIcon:''
 property string label:I18n.tr('')
 // A name that the user or an application gave: "Home" stays the network "Home".
 property bool literal:false
 readonly property string shownLabel:literal ? label:I18n.tr(label)
 property string description:I18n.tr('')
 property string value:''
 property bool liveVolume:false
 property bool livePercentage:false
 property string valueIdentity:''
 property int maximumLength:32767
 property string kind:'info'
 property bool checked:false
 property bool separator:true
 property bool available:true
 property var choices:[]
 property int selection:0
 property real number:0
 property real minimum:0
 property real maximum:1
 property real step:0.01
 property bool resetVisible:false
 property bool resetEnabled:false
 signal resetRequested()
 property string buttonText:I18n.tr('Open…')
 property string secondaryButtonText:''
 signal secondaryActivated()
 signal activated()
 signal toggled(bool value)
 signal picked(int index)
 signal edited(string value)
 signal committed(real value)
 Layout.fillWidth:true
 implicitHeight:controllerSurface ? controllerSurface.implicitHeight:Math.max(description ? 56:40,labels.implicitHeight+14,root.controllerPage && controllerValue.item ? controllerValue.item.implicitHeight+12:0)
 activeFocusOnTab:available && kind==='navigate'
 Keys.onReturnPressed:if(available && kind==='navigate')activated()
 Keys.onSpacePressed:if(available && kind==='navigate')activated()
 Rectangle{
  anchors.fill:parent;radius:7;color:'transparent'
  border.width:!root.controllerSurface && root.activeFocus && !(root.controllerPage && Controllers.method==='controller') ? 2:0;border.color:Theme.accent
 }
 property int fieldWidth:190
 opacity:available ? 1:description ? .75:.5 // what is missing is there to be read
 Accessible.name:root.shownLabel
 Accessible.description:I18n.tr(root.description)
 Accessible.role:root.kind==='navigate' ? Accessible.Link:Accessible.Grouping
 Accessible.onPressAction:if(root.available && root.kind==='navigate')root.activated()
 Rectangle{anchors{left:parent.left;right:parent.right;bottom:parent.bottom}height:root.groupSeparator ? 1:0;color:Theme.isLight ? '#10000000':'#18ffffff'}
 RowLayout{
  visible:!root.controllerSurface;anchors.fill:parent;anchors.leftMargin:0;anchors.rightMargin:0;spacing:14
  SettingsSidebarIcon{
   visible:!!root.routeIcon
   Layout.preferredWidth:22;Layout.preferredHeight:22
   source:visible ? Quickshell.shellDir+'/assets/icons/settings/'+root.routeIcon : ''
  }
  Image{visible:root.iconIndex>=0;Layout.preferredWidth:22;Layout.preferredHeight:22;source:Quickshell.shellDir+'/assets/icons/settings-png/'+(root.iconIndex===0 ? (Theme.isLight ? 'light-stageWidget.png':'stageWidget.png'):root.iconIndex===1 ? 'widgets.png':root.iconIndex===2 ? 'auto-lock.png':'backups.png');sourceSize:Qt.size(128,128);sourceClipRect:root.iconIndex===0 ? Qt.rect(38,35,56,54):Qt.rect(0,0,128,128);fillMode:Image.PreserveAspectFit;smooth:true;mipmap:true}

  ColumnLayout{
   id:labels;Layout.fillWidth:true;Layout.minimumWidth:root.kind==='choice' ? Math.min(120,root.width*.32):0;spacing:4
   Text{Layout.fillWidth:true;text:root.shownLabel;textFormat:root.controllerText;color:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:Math.round((root.controllerPresentation ? 14:13)*root.controllerFont);wrapMode:root.controllerPresentation ? Text.Wrap:Text.WordWrap}
   Text{Layout.fillWidth:true;text:I18n.tr(root.description);textFormat:root.controllerText;visible:!!text;color:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:Math.round(12*root.controllerFont);wrapMode:root.controllerPresentation ? Text.Wrap:Text.WordWrap}
  }
  TahoeButton { settingsAction:true;
   visible:root.secondaryButtonText.length>0
   enabled:root.available
   text:root.secondaryButtonText
   onClicked:root.secondaryActivated()
  }
  Loader{
   id:controllerValue;active:!root.controllerSurface
   Layout.maximumWidth:root.kind==='switch' ? 46:root.width*(root.kind==='choice' ? .62:.48)
   Layout.preferredWidth:root.kind==='switch' ? 46:root.kind==='slider' ? 190:root.kind==='choice' ? (item ? Math.min(300,item.implicitWidth):76):root.kind==='field' ? root.fieldWidth:root.kind==='shortcut' ? 190:item ? Math.min(300,item.implicitWidth):0
   Layout.preferredHeight:item ? item.implicitHeight:30
   enabled:root.available
   sourceComponent:root.kind==='switch' ? toggle:root.kind==='choice' ? choice:root.kind==='slider' ? slider:root.kind==='apps' ? apps:root.kind==='color' ? color:root.kind==='time' ? time:root.kind==='shortcut' ? shortcut:root.kind==='field' ? field:root.kind==='button' ? button:info
  }
  TahoeButton { settingsAction:true;visible:root.resetVisible;enabled:root.resetEnabled;text:I18n.tr('Reset');Accessible.name:I18n.tr('Reset')+' '+root.shownLabel;onClicked:root.resetRequested()}
 }
 Rectangle{anchors.fill:parent;anchors.leftMargin:-12;anchors.rightMargin:-12;radius:7;color:Theme.fillHover;visible:rowMouse.containsMouse && root.kind==='navigate';z:-1}
 MouseArea{id:rowMouse;anchors.fill:parent;anchors.leftMargin:-12;anchors.rightMargin:-12;anchors.topMargin:-4;anchors.bottomMargin:-4;enabled:!root.controllerSurface && root.available && root.kind==='navigate';hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onClicked:root.activated()}
 Component{id:info;RowLayout{spacing:9;implicitHeight:Math.max(30,detailValue.implicitHeight)
  Text{id:detailValue;visible:text!=='';Layout.preferredWidth:Math.max(80,Math.min(260,root.width*.42));wrapMode:Text.Wrap;maximumLineCount:3;text:root.value;textFormat:root.controllerText;color:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:Math.round(12*root.controllerFont);elide:Text.ElideRight;horizontalAlignment:Text.AlignRight}
  ControlsImpl.IconImage{visible:root.kind==='navigate';source:Quickshell.shellDir+'/assets/icons/settings-png/history-chevron.png';mirror:true;Layout.preferredWidth:12;Layout.preferredHeight:12;fillMode:Image.PreserveAspectFit;mipmap:true;color:Theme.textSecondary}
 }}
 Component{id:button;TahoeButton { settingsAction:true;font.pixelSize:Math.round(12*root.controllerFont);text:I18n.tr(root.buttonText);onClicked:root.activated()}}
 Component{id:time;SettingsTime{label:root.shownLabel;value:root.value;onEdited:time=>root.edited(time)}}
 Component{id:shortcut;ShortcutRecorder{value:root.value;onRecorded:chord=>root.edited(chord)}}
 Component{id:apps;SettingsAppPicker{value:root.value;onEdited:value=>root.edited(value)}}
 Component{id:color;ColorSetting{label:root.shownLabel;compact:true;value:root.value;onPicked:value=>root.edited(String(value))}}
 // A text longer than its field shows how it begins. Not by activeFocus: that goes with a menu or to another window, and comes back.
 Component{id:field;TahoeField{id:entry;Component.onCompleted:cursorPosition=0;onFocusChanged:if(!focus)cursorPosition=0;function send(){if(root.settingsState)root.settingsState.error='';root.edited(text);if(root.settingsState?.error)restore()}function restore(){if(!activeFocus || acceptableInput)text=Qt.binding(()=>root.value)}
  Connections{target:root.settingsState;function onFailed(){if(!entry.activeFocus)entry.restore()}}
  font.pixelSize:Math.round(12*root.controllerFont);Accessible.name:root.shownLabel;onTextChanged:{if(root.controllerLive && acceptableInput && text!==root.value)root.edited(text);if(!focus)cursorPosition=0}maximumLength:root.maximumLength;text:root.value;selectByMouse:true;onEditingFinished:if(acceptableInput && text!==root.value)send();Keys.onEscapePressed:{text=root.value;focus=false}}}
 Component{id:choice;TahoeCombo{Accessible.name:root.shownLabel;literalChoices:root.controllerLiteral;font.pixelSize:Math.round(13*root.controllerFont);implicitHeight:root.controllerPresentation ? 32:26;model:root.choices;currentIndex:root.selection;displayText:currentIndex<0 ? I18n.tr('Not selected'):currentText;onActivated:index=>root.picked(index)}}
 Component{id:toggle;Switch{
  id:control
  Accessible.name:root.shownLabel
  hoverEnabled:true
  focusPolicy:Qt.StrongFocus
  implicitWidth:46;implicitHeight:26;padding:0;checked:root.checked
  onToggled:root.toggled(checked)
  // It did not work: show again what is true.
  Connections{target:root.settingsState;function onFailed(){control.checked=Qt.binding(()=>root.checked)}}
  indicator:Tahoe.TahoeIndicator{owner:control;width:Math.min(46,control.width)}
 }}
 Component{id:slider;Item{
  implicitHeight:32
  RowLayout{anchors.fill:parent;spacing:10
   Text{objectName:'settings-slider-value';visible:root.livePercentage || !!root.value;Layout.preferredWidth:visible ? Math.max(44,implicitWidth):0;text:root.livePercentage ? Math.round(control.value*100)+'%':root.value;color:Theme.textSecondary;font.pixelSize:Math.round((root.controllerPresentation ? 12:11)*root.controllerFont);horizontalAlignment:Text.AlignRight;elide:Text.ElideRight}
   TahoeSlider{
    id:control;objectName:'settings-slider-control';Accessible.name:root.shownLabel;Layout.fillWidth:true;fillColor:Theme.accent;from:root.minimum;to:root.maximum;stepSize:root.step
    property bool pending:false
    property string gestureIdentity:''
    function finish(pointer){
     if(root.livePercentage && pointer && gestureIdentity!==root.valueIdentity)return
     pending=root.livePercentage && Math.abs(root.number-value)>Math.max(.001,root.step/2)
     root.committed(value)
     if(pending)settle.restart()
    }
    Binding{target:control;property:'value';value:root.number;when:!root.livePercentage || (!control.pressed && !control.pending);restoreMode:Binding.RestoreNone}
    onPressedChanged:{if(pressed){gestureIdentity=root.valueIdentity;pending=root.livePercentage;settle.stop()}else finish(true)}
    onMoved:{
     if(pressed && root.liveVolume && gestureIdentity===root.valueIdentity)root.committed(value)
     if(root.livePercentage && !pressed){pending=true;settle.restart()}
    }
    Keys.onReleased:event=>{if([Qt.Key_Left,Qt.Key_Right,Qt.Key_Home,Qt.Key_End,Qt.Key_Up,Qt.Key_Down,Qt.Key_PageUp,Qt.Key_PageDown].includes(event.key))finish(false)}
    Connections{target:root
     function onNumberChanged(){if(!control.pressed && control.pending && Math.abs(root.number-control.value)<=Math.max(.001,root.step/2)){control.pending=false;settle.stop()}}
     function onValueIdentityChanged(){control.pending=false;settle.stop()}
    }
    Timer{id:settle;interval:1500;onTriggered:control.pending=false}
   }
  }
 }}
}
