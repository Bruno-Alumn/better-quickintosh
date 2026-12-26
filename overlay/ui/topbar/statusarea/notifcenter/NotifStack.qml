import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import Quickshell
import qs.components.glass
import qs.components
import qs.services
Item{
 id:root
 objectName:"tahoe-notification-stack"
 property string appName:''
 property var items:[]
 property real viewportTop:0
 property real viewportHeight:Quickshell.screens[0]?.height || 1080
 property var pendingReply:null
 property bool expanded:false
 function requestReply(notification){pendingReply=notification;expanded=true}
 property bool dismissing:false
 property var dismissTargets:[]
 property real departure:1
 readonly property int animDur:ShellMotion.spatial(.48)
 property real layoutHeight:expanded ? expandedBody.implicitHeight:topCard.height+Math.min(Math.max(0,items.length-1),2)*7
 Behavior on layoutHeight{NumberAnimation{duration:root.animDur;easing.type:Easing.OutCubic}}
 implicitHeight:layoutHeight
 clip:root.expanded ? (root.layoutHeight<expandedBody.implicitHeight-0.5):(expandedBody.opacity>0.001)
 Layout.preferredHeight:implicitHeight
 height:implicitHeight
 opacity:departure
 transform:Translate{x:(1-root.departure)*30}
 enabled:!dismissing
 function dismissAnimated(){if(dismissing || !items.length)return;dismissTargets=items.slice();dismissing=true;exit.start()}
 NumberAnimation{id:exit;target:root;property:'departure';to:0;duration:ShellMotion.exit(.65);easing.type:Easing.InOutCubic;onFinished:{NotifService.dismissGroup(root.dismissTargets);root.dismissing=false;root.departure=1}}
 // Every notification gives all stacks a new items array. Collapsing here would
 // throw away a reply being typed to an app's only notification.
 property bool replyActive:false
 property bool focusFirst:false // opened with Return
 onItemsChanged:if(!items.length || (items.length<2 && !replyActive && !pendingReply))expanded=false
 onExpandedChanged:if(!expanded)pendingReply=null
 Item{anchors.fill:parent;enabled:!root.expanded;opacity:root.expanded ? 0:1;visible:opacity>.001;Behavior on opacity{NumberAnimation{duration:ShellMotion.effects(.65)}}
  Repeater{model:Math.min(Math.max(0,root.items.length-1),2)
   delegate:BoxGlass{required property int index;z:-(index+1);width:parent.width-(index+1)*12;height:topCard.height;x:(index+1)*6;y:(index+1)*7;radius:23;color:Theme.isLight && Theme.themed(root) ? Qt.rgba(0.96,0.96,0.98,0.48):Qt.rgba(0.10,0.11,0.13,0.44);rimStrength:.7}
  }
  NotifItem{id:topCard;width:parent.width;notification:root.items[0] || null;showClose:true;isStack:root.items.length>1;managedReply:true;stackItems:root.items
   onStackExpansionRequested:{root.focusFirst=keyboardInside;root.expanded=true}
   onStackDismissRequested:root.dismissAnimated()
   onReplyRequested:notification=>root.requestReply(notification)
  }
 }
 ColumnLayout{id:expandedBody;width:parent.width;enabled:root.expanded;spacing:8;opacity:root.expanded ? 1:0;visible:opacity>.001;Behavior on opacity{NumberAnimation{duration:ShellMotion.effects(.65)}}
  RowLayout{Layout.fillWidth:true;spacing:8;visible:root.items.length>1
   Text {
    Layout.fillWidth:true
    Layout.minimumWidth:0
    Layout.alignment:Qt.AlignVCenter
    text:root.appName
    textFormat:Text.PlainText
    elide:Text.ElideRight
    maximumLineCount:1
    font.family:'SF Pro Text'
    font.pixelSize:12
    font.weight:Font.DemiBold
    color:Theme.ink(parent, false)
   }
   NotifControl {
    id:showLess
    objectName:'notification-show-less'
    Layout.alignment:Qt.AlignVCenter
    Layout.minimumWidth:implicitWidth
    text:I18n.tr('Show less')
    font.pixelSize:11
    font.weight:Font.Medium
    implicitWidth:Math.ceil(showLessLabel.advanceWidth)+20
    Accessible.name:text
    onClicked:root.expanded=false
    TextMetrics { id:showLessLabel; font:showLess.font; text:showLess.text }
   }
   NotifControl{objectName:'notification-group-clear';Layout.minimumWidth:24;Layout.maximumWidth:24;Layout.minimumHeight:24;Layout.maximumHeight:24;onClicked:root.dismissAnimated()}
  }
  Repeater{model:ScriptModel{values:root.expanded ? root.items:[];objectProp:"id"}
   delegate:Item{
    id:slot;required property var modelData
    property real measuredHeight:64
    property bool keepAlive:false
    Layout.fillWidth:true;Layout.preferredHeight:measuredHeight
    Loader{id:cardLoader;width:parent.width
     active:((slot.y+expandedBody.y+slot.measuredHeight>=root.viewportTop-200) && (slot.y+expandedBody.y<=root.viewportTop+root.viewportHeight+200)) || slot.keepAlive
     sourceComponent:NotifItem{width:slot.width;notification:slot.modelData}
     onLoaded:{slot.measuredHeight=item.height;if(root.focusFirst && slot.modelData===root.items[0]){root.focusFirst=false;Qt.callLater(item.focusCard)}if(root.pendingReply===slot.modelData){slot.keepAlive=true;root.replyActive=true;item.beginReply();root.pendingReply=null}}
    }
    Connections{target:cardLoader.item;function onHeightChanged(){if(cardLoader.item)slot.measuredHeight=cardLoader.item.height}
     function onReplyingChanged(){slot.keepAlive=!!cardLoader.item?.replying;root.replyActive=slot.keepAlive}}
    Component.onDestruction:if(slot.keepAlive)root.replyActive=false
   }
  }
 }
}
