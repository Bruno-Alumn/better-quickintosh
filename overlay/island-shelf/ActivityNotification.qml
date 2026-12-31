import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import qs.components
import "NotificationContent.js" as Notice
import qs.services

Item {
    id: root
    objectName:'activity-notification'
    required property var activity
    property bool replying: false
    readonly property string senderKey: String(activity.appName || '')+'\n'+String(activity.title || '')
    readonly property string title: Notice.plain(activity.title) || activity.appName || I18n.tr('Notification')
    readonly property var messages:activity.messages?.length ? activity.messages:[Notice.plain(activity.subtitle)]
    readonly property string message:messages.filter(Boolean).slice(-3).join('\n')
    readonly property bool attachmentReady: attachment.status === Image.Ready
    readonly property real attachmentRatio: attachment.implicitHeight > 0 ? attachment.implicitWidth/attachment.implicitHeight : 1
    implicitHeight: Math.max(40, messageColumn.implicitHeight) + 24
    signal action(string name, string value)
    onSenderKeyChanged: {
        reply.text = ''
        if (replying) {replying = false; action('editing','false')}
    }
    onActivityChanged: if (replying && activity.canReply!==true) {replying=false;action('editing','false')}
    // Escape, a click elsewhere, another display: what is written stays for as long as the notification does.
    function leaveReply() {if (replying) {replying=false;action('editing','false')}}
    readonly property bool keyed: Window.active
    onKeyedChanged: if (!keyed) leaveReply()
    Component.onDestruction: if (replying) action('editing','false')

    DragHandler {
        id: dismissSwipe
        target: null
        enabled: !root.replying
        xAxis.enabled: false
        yAxis.enabled: true
        acceptedButtons: Qt.LeftButton
        property real releaseOffset: 0
        readonly property real threshold: Math.min(64, Math.max(36, root.height * .35))
        onTranslationChanged: if (active) releaseOffset = activeTranslation.y
        onActiveChanged: {
            if (active) releaseOffset = 0
            else if (releaseOffset < -threshold) root.action('dismiss', '')
        }
    }

    Item {
        id: avatar
        objectName: 'notification-avatar'
        x:16; y: root.implicitHeight <= 72 ? (root.height-height)/2 : 12
        width:40; height:40
        Rectangle {anchors.fill:parent; radius:20; antialiasing:true; color:'#77777b'}
        Text {anchors.centerIn:parent; text:root.activity.initials || ''; color:'white'; font.family:ShelfStyle.textFamily; font.pixelSize:17}
        CircularPortrait {
            id: portrait
            anchors.fill:parent
            source: root.activity.avatar || root.activity.appIcon || ''
            visible: status===Image.Ready
        }
        Rectangle {
            visible: !!root.activity.avatar && !!root.activity.appIcon
            x:30; y:32; width:12; height:12; radius:3; color:'#0a84ff'
            Image {anchors.fill:parent; source:parent.visible ? root.activity.appIcon || '':''; sourceSize:Qt.size(24,24); fillMode:Image.PreserveAspectFit; asynchronous:true}
        }
    }
    Column {
        id: messageColumn
        objectName: 'notification-content'
        x:68; y:Math.max(12,(root.height-implicitHeight)/2); width:Math.max(1,root.width-x-16); spacing:6
        Item {
            id: header
            objectName:'notification-header'
            width:parent.width; height:Math.max(sender.implicitHeight,stamp.implicitHeight)
            Text {
                id:sender; objectName:'notification-title'
                x:0; y:0; width:Math.max(1,parent.width-stamp.width-8)
                text:root.title; textFormat:Text.PlainText; elide:Text.ElideRight
                color:'white'; font.family:ShelfStyle.textFamily; font.pixelSize:14; font.weight:Font.DemiBold
            }
            Text {
                id:stamp; objectName:'notification-time'; anchors.right:parent.right; anchors.verticalCenter:parent.verticalCenter
                text:(root.activity.count>1 ? String(root.activity.count)+' · ':'')+(root.activity.time || I18n.tr('now')); color:ShelfStyle.secondary
                font.family:ShelfStyle.textFamily; font.pixelSize:11
                width:Math.min(implicitWidth,parent.width*0.3); elide:Text.ElideRight
            }
        }
        CFClippingRect {
            id:mediaFrame; objectName:'notification-attachment'
            visible:root.attachmentReady
            width:visible ? Math.min(messageColumn.width,160*root.attachmentRatio):0
            height:visible ? Math.min(160,width/root.attachmentRatio):0
            radius:10
            Image {
                id:attachment; anchors.fill:parent
                source:root.activity.image || ''; sourceSize:Qt.size(640,640)
                fillMode:Image.PreserveAspectFit; asynchronous:true
            }
        }
        Text {
            id:body; objectName:'notification-message'
            width:parent.width; visible:root.message.length>0
            text:root.message; textFormat:Text.PlainText; wrapMode:Text.Wrap
            maximumLineCount:4; elide:Text.ElideRight
            color:'white'; font.family:ShelfStyle.textFamily; font.pixelSize:12
        }
        RowLayout {
            id:replyRow; objectName:'notification-reply-row'
            visible:root.activity.canReply===true
            width:parent.width; height:32; spacing:8
            ShelfButton {
                objectName:'activity-reply-open'; visible:!root.replying
                text:I18n.tr('Reply'); implicitHeight:28
                onClicked:{root.replying=true;root.action('editing','true');reply.forceActiveFocus()}
            }
            TextField {
                id:reply; objectName:'activity-reply-input'
                visible:root.replying; Layout.fillWidth:true; implicitHeight:32
                placeholderText:I18n.tr('Reply'); color:'white'; font.family:ShelfStyle.textFamily; font.pixelSize:13
                leftPadding:10;rightPadding:10;selectByMouse:true
                background:Rectangle{radius:16;color:'#252528'}
                onAccepted:root.sendReply()
                Keys.onEscapePressed:root.leaveReply()
            }
            ShelfButton {
                objectName:'activity-reply-send'; visible:root.replying
                implicitWidth:30;implicitHeight:30;icon:'notch/send.svg';accessibleLabel:I18n.tr('Send reply')
                enabled:reply.text.trim().length>0;onClicked:root.sendReply()
            }
        }
    }
    function snapshot() {return {height:implicitHeight,avatar:portrait.source.toString(),attachment:mediaFrame.visible,attachmentHeight:mediaFrame.height,count:activity.count || 1,message:message}}
    function sendReply() {
        const text=reply.text.trim();if(!text)return
        action('reply',text);reply.text='';replying=false;action('editing','false')
    }
}
