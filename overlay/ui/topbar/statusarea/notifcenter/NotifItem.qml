import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Controls.Basic
import Quickshell
import qs.components.glass
import qs.components
import qs.services
BoxGlass{
 id:root
 objectName:"tahoe-notification-card"
 property var notification:null
 property bool showClose:true
 property bool isStack:false
 property bool managedReply:false
 property var stackItems:[]
 property bool expanded:false
 property bool dismissing:false
 property bool replying:false
 property double receivedAt:Date.now()
 property double clock:Date.now()
 signal stackDismissRequested()
 signal stackExpansionRequested()
 signal replyRequested(var notification)
 readonly property bool controlsVisible:hover.hovered || closeBtn.hovered || options.visible || root.replying || keyboardInside
 // Reached with Tab: the card itself or one of its buttons. A clicked button does not count.
 readonly property bool keyboardInside:{
  const active=root.Window.activeFocusItem
  if(!active || (active!==cardKey && active.visualFocus!==true))return false
  for(let item=active;item;item=item.parent)if(item===root)return true
  return false
 }
 readonly property string app:String(notification?.appName || '')
 readonly property string summary:SettingsPreferences.canPreview() ? String(notification?.summary || ''):I18n.tr('Notification')
 readonly property string body:SettingsPreferences.canPreview() ? NotifService.plainBody(notification?.body):''
 readonly property bool canReply:!SettingsPreferences.locked && SettingsPreferences.canPreview() && notification?.hasInlineReply===true
 readonly property var actions:SettingsPreferences.canPreview() ? Array.from(notification?.actions || []).filter(a=>a.identifier!=='default' && !(root.canReply && a.identifier==='inline-reply')):[]
 readonly property var fileTarget:SettingsPreferences.canPreview() ? NotifService.fileTargetFor(notification):null
 readonly property string timeLabel:{const minutes=Math.max(0,Math.floor((clock-receivedAt)/60000));return minutes===0 ? I18n.tr('Now'):minutes<60 ? minutes+' '+I18n.tr('min ago'):minutes<1440 ? Math.floor(minutes/60)+' '+I18n.tr('h ago'):I18n.date(new Date(receivedAt),'dd MMM')}
 readonly property bool canExpand:!root.isStack && (root.expanded || bodyText.truncated || titleMeasure.advanceWidth>Math.max(0,titleHeader.width-timeText.implicitWidth-6))
 TextMetrics{id:titleMeasure;font:titleText.font;text:titleText.text}
 property real departure:1
 property real arrival:0
 Component.onCompleted:entry.start()
 NumberAnimation{id:entry;target:root;property:"arrival";from:0;to:1;duration:ShellMotion.enter(.45);easing.type:Easing.OutCubic}
 readonly property real naturalHeight:Math.max(64,content.implicitHeight+24)
 implicitHeight:naturalHeight
 height:naturalHeight
 Layout.preferredHeight:height
 radius:23
 color:Theme.isLight && Theme.themed(root) ? '#30ffffff':'#28000000'
 light:Qt.rgba(1,1,1,.18)
 rimStrength:1.0
 opacity:departure*arrival
 transform:Translate{x:(1-root.departure)*30}
 enabled:!dismissing
 HoverHandler{id:hover}
 Timer{interval:30000;running:root.visible && !!root.Window.window?.visible;repeat:true;onRunningChanged:if(running)root.clock=Date.now();onTriggered:root.clock=Date.now()}
 onNotificationChanged:{receivedAt=NotifService.receivedTime(notification);clock=Date.now();replying=false;expanded=false;exit.stop();dismissing=false;departure=1}
 function closeExpanded(){replying=false;expanded=false}
 function dismissAnimated(){if(dismissing || !notification)return;dismissing=true;entry.stop();exit.start()}
 function defaultAction(){return NotifService.findDefaultAction(notification)}
 function visibleActions(){return actions}
 function beginReply(){expanded=true;replying=true;Qt.callLater(()=>replyInput.forceActiveFocus())}
 function focusCard(){cardKey.forceActiveFocus(Qt.TabFocusReason)}
 function openOptions(){options.popup()}
 function closeOptions(){options.close()}
 function sendReply(){const text=replyInput.text.trim();if(!text || !canReply)return;notification.sendInlineReply(text);replyInput.clear();replying=false;dismissAnimated()}
 NumberAnimation{id:exit;target:root;property:'departure';to:0;duration:ShellMotion.exit(.65);easing.type:Easing.InOutCubic;onFinished:{const n=root.notification;if(n)NotifService.dismissNotification(n)}}
 TapHandler{acceptedButtons:Qt.RightButton;onTapped:root.openOptions()}
 MouseArea{anchors.fill:parent;acceptedButtons:Qt.LeftButton;function padContext(){root.openOptions()}
onClicked: padActivate()
KeyTarget{id:cardKey;name:root.summary || root.app;details:root.summary ? [root.app,root.body].filter(text=>text).join(', '):root.body;radius:root.radius;ring:Theme.accent;onActivated:parent.padActivate();onMenuRequested:{root.openOptions();options.byKey=true}}
function padActivate() {if(root.isStack){root.stackExpansionRequested();return}NotifService.activateNotification(root.notification)}}
 ColumnLayout{
  id:content;anchors{left:parent.left;right:parent.right;verticalCenter:parent.verticalCenter;leftMargin:14;rightMargin:14}
spacing:8
  RowLayout{Layout.fillWidth:true;spacing:10
   Item{objectName:'notification-card-icon';Layout.minimumWidth:28;Layout.maximumWidth:28;Layout.preferredHeight:28;Layout.alignment:Qt.AlignVCenter
    NotifIcon{id:appIcon;anchors.fill:parent;icon:LayeredIcons.notificationIcon(root.notification);appName:root.app;size:28}
    Rectangle{anchors.fill:parent;radius:8;color:Theme.themed(root) ? Theme.fillControl:'#18ffffff';visible:!appIcon.resolvedSource;Text{anchors.centerIn:parent;text:([...root.app][0] || '').toUpperCase();color:Theme.ink(root, false);font.family:'SF Pro Display';font.pixelSize:15;font.weight:Font.DemiBold}}
   }
   ColumnLayout{objectName:'notification-card-text';Layout.fillWidth:true;Layout.minimumWidth:0;spacing:2
    Item{id:titleHeader;Layout.fillWidth:true;implicitHeight:Math.max(24,titleText.implicitHeight)
     Text{id:titleText;objectName:'notification-card-title';wrapMode:root.expanded ? Text.Wrap:Text.NoWrap;maximumLineCount:root.expanded ? 6:1;anchors{left:parent.left;right:cardTrailing.left;rightMargin:6;verticalCenter:parent.verticalCenter}
text:root.summary || root.app;font.family:'SF Pro Text';font.pixelSize:12;font.weight:Font.DemiBold;color:Theme.ink(root, false);elide:Text.ElideRight;textFormat:Text.PlainText}
     RowLayout{id:cardTrailing;anchors{right:parent.right;verticalCenter:parent.verticalCenter}
spacing:6
      Text{id:timeText;objectName:'notification-card-time';text:root.timeLabel;font.family:'SF Pro Text';font.pixelSize:10;color:Theme.ink(root, true)}
      ToolButton{objectName:'notification-details-control';visible:root.canExpand;opacity:root.controlsVisible ? 1:0;enabled:root.controlsVisible;Layout.minimumWidth:24;Layout.maximumWidth:24;Layout.minimumHeight:24;Layout.maximumHeight:24;padding:0;leftInset:0;rightInset:0;topInset:0;bottomInset:0;Accessible.name:I18n.tr('Show details');onClicked:{if(root.expanded)root.closeExpanded();else root.expanded=true}
    background:Rectangle{radius:10;color:parent.hovered ? '#30ffffff':'transparent'}
    contentItem:Item{CFVI{anchors.centerIn:parent;icon:Quickshell.shellPath('quicklook/icons/chevron-right.svg');size:12;color:Theme.ink(root, true);rotation:root.expanded ? -90:90}}
   }
     }
    }
    Text{id:bodyText;objectName:'notification-card-body';Layout.fillWidth:true;visible:!!root.body;text:root.body;font.family:'SF Pro Text';font.pixelSize:12;color:Theme.ink(root, false);wrapMode:Text.WordWrap;maximumLineCount:root.expanded ? 12:2;elide:Text.ElideRight;textFormat:Text.PlainText}
   }
  }
  Flow{objectName:'notification-actions';Layout.fillWidth:true;spacing:6;visible:!root.replying && root.controlsVisible && (root.actions.length>0 || root.canReply || !!root.fileTarget)
   TahoeButton{objectName:'notification-reply-control';visible:root.canReply;text:I18n.tr('Reply');onClicked:(root.isStack || root.managedReply) ? root.replyRequested(root.notification):root.beginReply()}
   Repeater{model:root.actions;delegate:TahoeButton{required property var modelData;text:modelData.text;onClicked:NotifService.activateNotification(root.notification,modelData)}}
   TahoeButton{visible:root.actions.length===0 && !!root.fileTarget;text:I18n.tr('Open');onClicked:{NotifService.notificationActivated();NotifService.openFileTarget(root.fileTarget)}}
   TahoeButton{visible:root.actions.length===0 && !!root.fileTarget;text:I18n.tr('Show in Finder');onClicked:{NotifService.notificationActivated();NotifService.revealFileTarget(root.fileTarget)}}
  }
  ColumnLayout{Layout.fillWidth:true;visible:root.replying;spacing:6
   TextArea{id:replyInput;objectName:"notification-reply-input";Layout.fillWidth:true;Layout.preferredHeight:70;placeholderText:root.notification?.inlineReplyPlaceholder || I18n.tr('Reply');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.ink(root, false);wrapMode:TextEdit.Wrap;selectByMouse:true;background:Rectangle{radius:12;color:Theme.isLight && Theme.themed(root) ? '#60ffffff':'#28000000';border.color:'#28ffffff'}
// The hidden editor keeps focus after Cancel; let Esc through to close the panel.
Keys.onEscapePressed:event=>{if(root.replying)root.replying=false;else event.accepted=false}
Keys.onReturnPressed:event=>{if(event.modifiers & Qt.ShiftModifier)event.accepted=false;else root.sendReply()}
Keys.onEnterPressed:event=>{if(event.modifiers & Qt.ShiftModifier)event.accepted=false;else root.sendReply()}}
   RowLayout{Layout.alignment:Qt.AlignRight
    TahoeButton{text:I18n.tr('Cancel');onClicked:root.replying=false}
    TahoeButton{text:I18n.tr('Send');enabled:root.canReply && replyInput.text.trim().length>0;onClicked:root.sendReply()}
   }
  }

 }
 NotifControl{
  id:closeBtn;objectName:'notification-clear-control'
  x:-6;y:-6;z:20;width:20;height:20;implicitWidth:20;implicitHeight:20
  visible:root.showClose;opacity:root.controlsVisible ? 1:0;enabled:root.controlsVisible
  Behavior on opacity{NumberAnimation{duration:ShellMotion.fade(.6);easing.type:Easing.OutCubic}}
  onClicked:root.isStack ? root.stackDismissRequested():root.dismissAnimated()
  background:Rectangle{
   radius:10;antialiasing:true
   color:Theme.isLight && Theme.themed(root)
    ? (closeBtn.down ? Qt.rgba(0.84,0.85,0.88,0.96):closeBtn.hovered ? Qt.rgba(0.90,0.91,0.94,0.96):Qt.rgba(0.96,0.96,0.98,0.90))
    : (closeBtn.down ? Qt.rgba(0.32,0.33,0.36,0.96):closeBtn.hovered ? Qt.rgba(0.24,0.25,0.28,0.96):Qt.rgba(0.16,0.17,0.20,0.90))
   border.width:1;border.color:Theme.isLight && Theme.themed(root) ? Qt.rgba(0,0,0,0.15):Qt.rgba(1,1,1,0.24)
  }
  contentItem:Item{
   CFVI{anchors.centerIn:parent;icon:'notch/x.svg';size:9;color:Theme.isLight && Theme.themed(root) ? Qt.rgba(0.12,0.13,0.16,0.88):Qt.rgba(1,1,1,0.92)}
  }
 }
 component Option:MenuItem{
  implicitHeight:30;leftPadding:12;rightPadding:12
  contentItem:Text{text:parent.text;font.family:'SF Pro Text';font.pixelSize:12;color:parent.highlighted ? Theme.onAccent:Theme.ink(root, false);verticalAlignment:Text.AlignVCenter}
  background:Rectangle{radius:7;color:parent.highlighted ? MenuBarMetrics.menuHighlight:'transparent'}
 }
 Menu{id:options;objectName:"notification-options-menu"
  property bool byKey:false
  onClosed:if(byKey){byKey=false;root.focusCard()}
  enter:Transition{NumberAnimation{property:'opacity';from:0;to:1;duration:ShellMotion.effects(.6);easing.type:Easing.OutCubic}}
  exit:Transition{NumberAnimation{property:'opacity';from:1;to:0;duration:ShellMotion.effects(.5);easing.type:Easing.InCubic}}
  Option{text:I18n.tr('Mute for 1 hour');onTriggered:SettingsPreferences.rule(root.app,'mutedUntil',Date.now()+3600000)}
  Option{text:I18n.tr('Turn Off Notifications');onTriggered:SettingsPreferences.rule(root.app,'allowed',false)}
  MenuSeparator{}
  Option{text:I18n.tr('Notification Settings');onTriggered:SettingsLauncher.open('notifications')}
  background:Rectangle{radius:14;color:MenuBarMetrics.submenuFill;border.color:MenuBarMetrics.submenuBorder}
 }
}
