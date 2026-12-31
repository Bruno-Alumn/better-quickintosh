import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as Controls
import qs.services
Rectangle {
 id:root
 property url logo:''
 property var facts:[]
 property string modelName:"Quickintosh"
 property string subtitle:"Linux"
 property var hostWindow:null
 signal moveRequested()
 signal closeRequested()
 signal moreRequested()
 implicitWidth:315
 implicitHeight:470
 radius:18
 color:Theme.isLight ? '#e2e1df':'#2b2b2e'
 border.width:1
 border.color:Theme.isLight ? '#30000000':'#29ffffff'
 Accessible.name:I18n.tr('About Quickintosh')
 WindowControls {
  x:14;y:8;buttonSize:12;window:root.hostWindow;showMaximize:false
  onCloseRequested:root.closeRequested()
 }
 MouseArea {anchors.fill:parent;onPressed:root.moveRequested();z:-1}
 Image {
  x:(parent.width-width)/2;y:59;width:208;height:120
  source:root.logo;sourceSize:Qt.size(624,360);fillMode:Image.PreserveAspectFit;smooth:true;mipmap:true
 }
 Text {
  x:24;y:236;width:parent.width-48;height:30
  HoverHandler { id:modelHover }
  Controls.ToolTip.visible: truncated && modelHover.hovered
  Controls.ToolTip.text: text
  text:root.modelName;elide:Text.ElideRight;minimumPixelSize:15;fontSizeMode:Text.HorizontalFit;horizontalAlignment:Text.AlignHCenter
  color:Theme.textPrimary;font.family:'SF Pro Display';font.pixelSize:25;font.weight:Font.Bold
 }
 Text {
  y:270;width:parent.width;text:root.subtitle;horizontalAlignment:Text.AlignHCenter
  color:Theme.textSecondary;font.pixelSize:12
 }
 Column {
  id:factColumn;x:10;y:308;width:parent.width-20;spacing:3
  Repeater {
   model:root.facts
   Item {
    id:factRow
    required property var modelData
    width:factColumn.width;height:Math.max(label.implicitHeight,value.implicitHeight)
    Text {
     id:label;objectName:'about-fact-label';x:0;y:0;width:130
     text:factRow.modelData.label;color:Theme.textPrimary
     font.family:'SF Pro Text';font.pixelSize:13
     horizontalAlignment:Text.AlignRight
    }
    Text {
     id:value;objectName:'about-fact-value';x:139;y:0;width:parent.width-x
     HoverHandler { id:factHover }
     Controls.ToolTip.visible: truncated && factHover.hovered
     Controls.ToolTip.text: text
     text:factRow.modelData.value || '—';color:Theme.textSecondary
     font.family:'SF Pro Text';font.pixelSize:13;minimumPixelSize:11;fontSizeMode:Text.HorizontalFit;wrapMode:Text.Wrap;maximumLineCount:2;elide:Text.ElideRight
    }
   }
  }
 }
 Rectangle {
  objectName:'about-more';x:(parent.width-width)/2;y:Math.max(406,factColumn.y+factColumn.height+8)
  width:144;height:29;radius:7
  color:more.containsMouse ? Theme.isLight ? '#ffffff':'#626266':Theme.isLight ? '#f6f6f6':'#505054'
  Text{anchors.centerIn:parent;text:I18n.tr('More Info…');color:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:12}
  MouseArea{id:more;anchors.fill:parent;hoverEnabled:true;onClicked:root.moreRequested()}
 }
}
