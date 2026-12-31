import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import Quickshell
import qs.services
import qs.ui.topbar.statusarea.notifcenter
Item {
 id:root;property var notices:[]
 property double now:Date.now()
 readonly property bool preview:SettingsPreferences.canPreview()
 Timer {
  interval:15000;repeat:true;triggeredOnStart:true
  running:root.visible && root.notices.length>0
  onTriggered:root.now=Date.now()
 }
 function age(received){
  const minutes=Math.max(0,Math.floor((now-received)/60000))
  if(minutes===0)return I18n.tr('now')
  if(minutes<60)return I18n.tr('%1m').arg(minutes)
  if(minutes<1440)return I18n.tr('%1h').arg(Math.floor(minutes/60))
  return I18n.date(new Date(received),'dd MMM')
 }
 function plain(text){return NotifService.plainBody(text)}
 ColumnLayout{anchors.fill:parent;spacing:12
  RowLayout{Layout.fillWidth:true
   ShelfIcon{size:18;icon:'notch/bell.svg'}
   Text{Layout.fillWidth:true;text:I18n.tr('Notifications');font.family:ShelfStyle.textFamily;font.pixelSize:15;font.weight:Font.DemiBold;color:'white'}
   ShelfButton{flat:true;icon:NotifService.dndEnabled ? 'notch/moon.svg':'notch/bell.svg';selected:NotifService.dndEnabled;accessibleLabel:I18n.tr('Do Not Disturb');onClicked:NotifService.dndEnabled=!NotifService.dndEnabled}
  }
  ListView{id:list;objectName:'shelf-notification-list';Layout.fillWidth:true;Layout.fillHeight:true;spacing:12;clip:true;model:ScriptModel{values:root.notices} // an array makes every card anew, with the reply in it
   boundsBehavior:Flickable.StopAtBounds
   ScrollBar.vertical:ShelfScrollBar{}
   delegate:Rectangle {
    id:card;objectName:'shelf-notification-card';required property var modelData
    property string sent:''
    property bool replyHeld:false
    readonly property double receivedAt:NotifService.receivedTime(modelData)
    readonly property bool canReply:root.preview && !SettingsPreferences.locked && !!modelData?.hasInlineReply
    readonly property string summary:root.preview && modelData?.summary || modelData?.appName || I18n.tr('Notification')
    readonly property var actions:root.preview ? Array.from(modelData?.actions || []).filter(a=>a.identifier!=='inline-reply' && a.identifier!=='default'):[]
    function open(){if(!SettingsPreferences.locked)NotifService.activateNotification(modelData)}
    function dismiss(){NotifService.dismissNotification(modelData)}
    activeFocusOnTab:true
    Accessible.role:Accessible.Button;Accessible.name:summary
    Accessible.onPressAction:open()
    Keys.onReturnPressed:open()
    Keys.onDeletePressed:dismiss()
    border.width:activeFocus ? 1:0;border.color:ShelfStyle.secondary
    x:swipe.active ? swipe.activeTranslation.x:0
    Behavior on x {enabled:!swipe.active;NumberAnimation{duration:140;easing.type:Easing.OutCubic}}
    width:Math.max(0,list.width-16);height:content.implicitHeight+20;radius:22;color:root.notices.length===1 ? 'transparent':ShelfStyle.surface
    function send(){const text=field.text.trim();if(!canReply || !text)return;modelData.sendInlineReply(text);sent=text;field.text=''}
    Component.onDestruction:if(replyHeld)ShelfState.interaction(false)
    ColumnLayout{id:content;anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:10;spacing:8
     RowLayout {
      Layout.fillWidth:true;spacing:10
      DragHandler {
       id:swipe
       target:null;yAxis.enabled:false
       property real distance:0
       onActiveTranslationChanged:if(active)distance=activeTranslation.x
       onActiveChanged:{
        if(active)distance=0
        else if(Math.abs(distance)>Math.max(58,card.width*.3))card.dismiss()
       }
      }
      Item {
       Layout.preferredWidth:40;Layout.preferredHeight:40;Layout.alignment:Qt.AlignTop
       Rectangle {
        anchors.fill:parent;radius:20;color:'#636366'
        Text{anchors.centerIn:parent;text:card.summary.slice(0,2).toUpperCase();textFormat:Text.PlainText;font.family:ShelfStyle.textFamily;font.pixelSize:16;color:'white'}
       }
       NotifIcon{anchors.fill:parent;icon:LayeredIcons.notificationIcon(card.modelData);appName:card.modelData.appName || '';size:40;visible:!!resolvedSource}
       TapHandler{onTapped:card.open()}
      }
      ColumnLayout {
       Layout.fillWidth:true;spacing:0
       RowLayout {
        Layout.fillWidth:true;spacing:6
        Text {
         Layout.fillWidth:true;text:card.summary;color:'white';font.family:ShelfStyle.textFamily
         font.pixelSize:15;font.weight:Font.DemiBold;elide:Text.ElideRight;textFormat:Text.PlainText
         TapHandler{onTapped:card.open()}
        }
        Text{objectName:'notification-age';text:root.age(card.receivedAt);color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:11}
        ShelfButton{flat:true;implicitWidth:24;implicitHeight:24;icon:'x';accessibleLabel:I18n.tr('Dismiss');onClicked:card.dismiss()}
       }
       Text {
        Layout.fillWidth:true;visible:!!text
        text:!root.preview ? '':card.sent ? I18n.tr('You: %1').arg(card.sent):root.plain(card.modelData.body)
        font.family:ShelfStyle.textFamily;font.pixelSize:13;color:card.sent ? '#64b5ff':'#d1d1d6'
        wrapMode:Text.Wrap;maximumLineCount:5;elide:Text.ElideRight;textFormat:Text.PlainText
        TapHandler{onTapped:card.open()}
       }
      }
     }
     Image{visible:root.preview && !card.sent && !!card.modelData.image;Layout.fillWidth:true;Layout.preferredHeight:visible && status!==Image.Error ? 145:0;source:visible ? card.modelData.image || '':'';fillMode:Image.PreserveAspectFit;sourceSize:Qt.size(600,300);asynchronous:true}
     RowLayout{visible:card.canReply && !card.sent;Layout.fillWidth:true;spacing:8
      TextField{id:field;objectName:'notification-reply';Layout.fillWidth:true;implicitHeight:34;leftPadding:14;rightPadding:14;placeholderText:card.modelData.inlineReplyPlaceholder || I18n.tr('Reply');Accessible.name:placeholderText;placeholderTextColor:ShelfStyle.secondary;color:'white';font.family:ShelfStyle.textFamily;font.pixelSize:14;selectByMouse:true
       background:Rectangle{radius:19;color:'#24ffffff';border.width:field.activeFocus ? 1:0;border.color:'#0a84ff'}
       onActiveFocusChanged:{if(card.replyHeld!==activeFocus){card.replyHeld=activeFocus;ShelfState.interaction(activeFocus)}}
       onAccepted:card.send()
      }
      ShelfButton{implicitWidth:34;implicitHeight:34;icon:'notch/send.svg';iconSize:17;selected:true;selectedColor:'#0a84ff';accessibleLabel:I18n.tr('Send reply');enabled:field.text.trim().length>0;onClicked:card.send()}
     }
     Flow{visible:!card.sent && card.actions.length>0;Layout.fillWidth:true;spacing:6
      Repeater{model:card.actions
       delegate:ShelfButton{required property var modelData;text:modelData.text || I18n.tr('Open');onClicked:modelData.invoke()}
      }
     }
    }
   }
   Text{anchors.centerIn:parent;visible:list.count===0;text:I18n.tr('No notifications');color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:14}
  }
 }
}
