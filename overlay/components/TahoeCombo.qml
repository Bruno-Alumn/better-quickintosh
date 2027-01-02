import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.impl as Impl
import qs.services
import "NumericChoiceOrder.js" as NumericChoices
ComboBox{
 id:control
 property bool literalChoices:false

 property var iconSources:[]
 readonly property color highlightColor:AppearanceState.wallpaperAccent
 // Use the higher contrast of black and white on the current palette.
 function linear(channel){
  return channel<=.04045 ? channel/12.92:Math.pow((channel+.055)/1.055,2.4)
 }
 readonly property color highlightText:.2126*linear(highlightColor.r)+.7152*linear(highlightColor.g)+.0722*linear(highlightColor.b)>.179 ? "black":"white"
 component AppIcon:Image {
  width:18;height:18;anchors.verticalCenter:parent.verticalCenter
  sourceSize:Qt.size(36,36);fillMode:Image.PreserveAspectFit
  visible:status===Image.Ready
  readonly property int inset:visible ? width+6:0
 }
 readonly property var popupOrder:{const source=model;const labels=[];for(let i=0;i<count;i++)labels.push(textAt(i));return NumericChoices.order(labels)}
 // Temporarily override selection, then restore a caller's binding. With
 // RestoreBinding an unbound control retains its new value rather than reverting.
 property int requestedIndex:-1
 property bool selecting:false
 Binding{target:control;property:"currentIndex";value:control.requestedIndex;when:control.selecting;restoreMode:Binding.RestoreBinding}
 function activateModelIndex(index){requestedIndex=index;selecting=true;try{activated(index)}finally{selecting=false}}
 function choosePosition(position){if(position<0 || position>=popupOrder.length)return;activateModelIndex(popupOrder[position]);popup.close()}
 function navigate(event){
  if(event.key===Qt.Key_Up || event.key===Qt.Key_Down){
   const index=popup.visible ? optionList.currentIndex:popupOrder.indexOf(currentIndex)
   const next=Math.max(0,Math.min(count-1,index+(event.key===Qt.Key_Up ? -1:1)))
   if(popup.visible){optionList.currentIndex=next;optionList.positionViewAtIndex(next,ListView.Contain)}else if(next>=0 && next<count){activateModelIndex(popupOrder[next])}
   event.accepted=true
  }else if(popup.visible && (event.key===Qt.Key_Return || event.key===Qt.Key_Enter)){choosePosition(optionList.currentIndex);event.accepted=true}
 }
 Keys.onPressed:event=>navigate(event)
 property bool openBelow:false
 property string emptyText:""
 readonly property int optionHeight:openBelow ? 34:26
 implicitHeight:26;implicitWidth:Math.max(76,Math.ceil(display.implicitWidth)+fieldIcon.inset+44)
 leftPadding:8;rightPadding:indicator.width+20;font.family:'SF Pro Text';font.pixelSize:13
 background:Rectangle{radius:6;color:control.hovered || control.popup.visible ? Theme.fillHover:'transparent'}
 FontMetrics{id:optionFont;font:control.font}
 // As wide as its longest option: a translation is often longer than the English word. Asked when it opens.
 function popupWidth(){
  let widest=0
  for(let i=0;i<control.count;i++)widest=Math.max(widest,optionFont.advanceWidth(control.literalChoices ? control.textAt(i):I18n.tr(control.textAt(i))))
  const room=control.Window.window ? control.Window.window.width-16:480
  return Math.max(control.width,180,Math.min(480,room,Math.ceil(widest)+56+(control.iconSources.some(Boolean) ? 24:0)))
 }
 contentItem:Item {
  AppIcon{id:fieldIcon;objectName:"choice-current-icon";source:control.iconSources[control.currentIndex] || ""}
  Text {
   id:display;x:fieldIcon.inset;width:Math.max(0,parent.width-x);height:parent.height
   text:control.literalChoices ? control.displayText:I18n.tr(control.displayText);font:control.font;color:Theme.textPrimary;textFormat:Text.PlainText
   // Beside its chevron, also where the field is wider than the word.
   horizontalAlignment:control.Layout.fillWidth || fieldIcon.inset>0 ? Text.AlignLeft:Text.AlignRight
   verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight
  }
 }
 indicator:Impl.IconImage {
  x:control.width-width-10;anchors.verticalCenter:parent.verticalCenter
  width:14;height:14;source:"../assets/control-gallery/expand_more.png";color:Theme.textSecondary
 }
 delegate:ItemDelegate{
  id:option
  required property int index
  readonly property int sourceIndex:control.popupOrder[index]
  objectName:"choice-"+sourceIndex
  width:control.popup.width-12
  implicitHeight:control.optionHeight
  padding:0
  text:control.literalChoices ? control.textAt(sourceIndex):I18n.tr(control.textAt(sourceIndex))
  highlighted:optionList.currentIndex===index
  onHoveredChanged:if(hovered)optionList.currentIndex=index
  onClicked:control.choosePosition(index)
  contentItem:Item{
   AppIcon{id:appIcon;x:8;objectName:"choice-icon-"+option.sourceIndex;source:control.iconSources[option.sourceIndex] || ""}
   Impl.IconImage {
    anchors.right:parent.right;anchors.rightMargin:8;anchors.verticalCenter:parent.verticalCenter
    width:13;height:13;source:"../assets/control-gallery/check.png"
    visible:option.sourceIndex===control.currentIndex;color:option.highlighted ? control.highlightText:Theme.textPrimary
   }
   Text {
    x:8+appIcon.inset;anchors.verticalCenter:parent.verticalCenter;width:Math.max(0,parent.width-x-30)
    text:option.text;textFormat:Text.PlainText;font:control.font;color:option.highlighted ? control.highlightText:Theme.textPrimary;elide:Text.ElideRight
   }
  }
  background:Rectangle{radius:6;color:option.highlighted ? control.highlightColor:'transparent';Behavior on color{ColorAnimation{duration:SettingsPreferences.accessibility.reduceMotion ? 0:90}}}
 }

 popup:Popup{
  id:menu
  property int fitted:180
  property real zoom:1 // Settings enlarges its whole page, but no popup
  onAboutToShow:{fitted=control.popupWidth();zoom=control.mapToItem(null,1,0).x-control.mapToItem(null,0,0).x || 1}
  // It ends where its chevron ends; the margins keep it inside the window.
  x:control.Layout.fillWidth ? 0:control.width-width/zoom
  onOpened:{optionList.currentIndex=control.popupOrder.indexOf(control.currentIndex);optionList.positionViewAtIndex(Math.max(0,optionList.currentIndex),ListView.Contain)}
  margins:8
  y:control.openBelow ? control.height+6:-(6+Math.min(7,Math.max(0,control.popupOrder.indexOf(control.currentIndex)))*26);width:Math.max(control.width,menu.fitted);padding:6;implicitHeight:Math.min(300,Math.max(control.openBelow ? 48:0,contentItem.implicitHeight+12))
  enter:Transition{ParallelAnimation{NumberAnimation{property:'opacity';from:0;to:1;duration:SettingsPreferences.accessibility.reduceMotion ? 0:160;easing.type:Easing.OutCubic}NumberAnimation{property:'scale';from:.97;to:1;duration:SettingsPreferences.accessibility.reduceMotion ? 0:180;easing.type:Easing.OutCubic}}}
  exit:Transition{NumberAnimation{property:'opacity';to:0;duration:SettingsPreferences.accessibility.reduceMotion ? 0:140;easing.type:Easing.OutCubic}}
  background:Rectangle {
   radius:12
   color:MenuBarMetrics.submenuFill
   border.width:SettingsPreferences.accessibility.increaseContrast ? 2:1
   border.color:MenuBarMetrics.submenuBorder
  }
  contentItem:ListView{id:optionList;objectName:"numericChoiceList";clip:true;implicitHeight:contentHeight;model:control.popup.visible ? control.popupOrder:null;delegate:control.delegate;Keys.onPressed:event=>control.navigate(event);footer:Text{width:parent.width;height:control.count===0 && control.emptyText ? 36:0;visible:height>0;text:control.emptyText;font:control.font;color:Theme.textSecondary;verticalAlignment:Text.AlignVCenter;horizontalAlignment:Text.AlignHCenter;elide:Text.ElideRight}ScrollIndicator.vertical:ScrollIndicator{}}
 }
}
