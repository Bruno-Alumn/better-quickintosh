import qs.startup as Startup
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services
import qs.components
import qs.components.glass
import qs.ui.topbar.statusarea
import qs.ui.topbar.statusarea.notifcenter
Scope{
 id:root
 property var notifServer:null
 property var inputRegions:[]
 property bool warmed:false
 property bool preparationHeld:false
 function syncPreparation(){
  if(preparationHeld===hasPopups)return
  preparationHeld=hasPopups
  GlassPrewarm.activePanels=Math.max(0,GlassPrewarm.activePanels+(preparationHeld ? 1:-1))
 }
 Component.onCompleted:syncPreparation()
 Component.onDestruction:if(preparationHeld)GlassPrewarm.activePanels=Math.max(0,GlassPrewarm.activePanels-1)
 readonly property var displayScreen:bannerScreen.screen
 FocusedScreen{id:bannerScreen;held:root.hasPopups}
 readonly property bool hasPopups:NotifService.popupModel.count>0
 onHasPopupsChanged:{syncPreparation();if(hasPopups)warmed=true}
 readonly property int popupWidth:Math.min(378,(root.displayScreen?.width || 1920)-40)
 IpcHandler{target:'notificationBanners';function state():string{return JSON.stringify({count:NotifService.popupModel.count,regions:root.inputRegions.length,present:bannerLoader.item?.visible || false,banners:bannerLoader.item?.snapshot() || []})}}
 Loader{
  id:bannerLoader
  active:root.warmed || root.hasPopups
  sourceComponent:PanelWindow{
   id:bannerWin
    Binding on visible { when: Startup.Gate.pending; value: false }

   visible:root.hasPopups;color:'transparent';exclusiveZone:-1
   function snapshot(){let result=[];for(let i=0;i<bannerRepeater.count;i++){const item=bannerRepeater.itemAt(i);if(item)result.push({progress:item.progress,leaving:item.leaving,input:item.inputActive,hovered:item.pointerInside,height:item.height})}return result}
   screen:root.displayScreen
   anchors{top:true;right:true}
   implicitWidth:root.popupWidth+40;implicitHeight:Math.max(1,column.implicitHeight+64)
   WlrLayershell.namespace:'quickintosh:notification-banners';WlrLayershell.layer:WlrLayer.Overlay;WlrLayershell.keyboardFocus:WlrKeyboardFocus.None
   mask:Region{regions:root.inputRegions}
   GlassBackdrop{id:bannerGlass;element:'notifpopup';gateEnabled:false}
   Column{
    id:column;clip:false;anchors{top:parent.top;right:parent.right;topMargin:48;rightMargin:14}
spacing:10
    move:Transition{NumberAnimation{properties:'y';duration:ShellMotion.spatial(.48);easing.type:Easing.OutCubic}}
    Repeater{
     id:bannerRepeater
     model:NotifService.popupModel
     delegate:Item{
      id:wrap
      clip:false
      required property var notifObj
      required property int popupToken
      // Keep the native surface and capture target stable throughout departure.
      // Removing the delegate after the visual exit lets the column reflow once.
      width:root.popupWidth;height:card.height
      readonly property bool inputActive:!leaving && progress>.02 && !!notifObj
      readonly property bool bannerHovered:hover.hovered || closeBtn.hovered
      readonly property bool pointerInside:bannerHovered
      // Region.item does not observe movement of the item's ancestors.
      // Bind surface coordinates explicitly so reflow cannot leave stale hit boxes.
      Region{id:cardInput;x:Math.round(column.x+wrap.x+(1-wrap.progress)*38)-6;y:Math.round(column.y+wrap.y)-6;width:wrap.inputActive ? wrap.width+6:0;height:wrap.inputActive ? wrap.height+6:0;radius:23}
      ClickBox{layer:'quickintosh:notification-banners';display:bannerWin.screen?.name || '';boxes:bannerWin.visible && wrap.inputActive ? [Qt.rect(cardInput.x,cardInput.y,cardInput.width,cardInput.height)] : []}
      Component.onDestruction:{
       root.inputRegions=root.inputRegions.filter(region=>region!==cardInput)
       if(dismissAfter)NotifService.dismissSoon(notifObj) // a sixth banner took its place before it was gone
      }
      property real progress:0
      property bool leaving:false
      property bool dismissAfter:false
      onNotifObjChanged:if(!notifObj)Qt.callLater(()=>NotifService.removePopup(null,true))
      readonly property string app:String(notifObj?.appName || '')
      readonly property string summary:SettingsPreferences.canPreview() ? String(notifObj?.summary || ''):I18n.tr('Notification')
      readonly property string body:SettingsPreferences.canPreview() ? NotifService.plainBody(notifObj?.body):''
      readonly property var actions:SettingsPreferences.canPreview() ? Array.from(notifObj?.actions || []).filter(action=>action.identifier!=='default'):[]
      readonly property var fileTarget:SettingsPreferences.canPreview() ? NotifService.fileTargetFor(notifObj):null
      function hide(dismiss){if(leaving)return;leaving=true;dismissAfter=!!dismiss;arrival.stop();departure.start()}
      function invoke(action){const notification=notifObj;hide(false);NotifService.activateNotification(notification,action)}
      Component.onCompleted:{root.inputRegions=root.inputRegions.concat([cardInput]);arrival.start()}
      NumberAnimation{id:arrival;target:wrap;property:'progress';from:0;to:1;duration:ShellMotion.enter(.56);easing.type:Easing.OutCubic}
      NumberAnimation{id:departure;target:wrap;property:'progress';to:0;duration:ShellMotion.exit(.65);easing.type:Easing.InOutCubic;onFinished:{const n=wrap.notifObj,dismiss=wrap.dismissAfter;wrap.dismissAfter=false;NotifService.finishPopup(wrap.popupToken);if(dismiss)NotifService.dismissSoon(n)}}
      Connections{target:NotifService;function onDismissGenChanged(){wrap.hide(false)}function onPopupRemovalRequested(notification){if(notification===wrap.notifObj)wrap.hide(false)}
       function onPopupRenewed(notification){if(notification!==wrap.notifObj || wrap.leaving)return;NotifService.renewalTaken=true;if(lifetime.running)lifetime.restart()}}
      HoverHandler{id:hover;parent:card;enabled:wrap.inputActive}
      Timer{id:lifetime;interval:SettingsPreferences.notifications.duration;running:!wrap.leaving && !wrap.bannerHovered;onTriggered:wrap.hide(false)}
      Item{
       id:card;clip:false;width:parent.width;height:content.implicitHeight+28;opacity:wrap.progress;transformOrigin:Item.TopRight
       transform:Translate{x:(1-wrap.progress)*38}
       BoxGlass{anchors.fill:parent;radius:23;visible:!bannerGlass.nativeOverride}
       Rectangle{
        anchors.fill:parent;radius:23;antialiasing:true
        color:bannerGlass.nativeOverride ? (Theme.isLight ? Qt.rgba(0.96,0.96,0.98,0.54):Qt.rgba(0.09,0.10,0.12,0.52)):'transparent'
        border.width:1;border.color:Theme.isLight ? Qt.rgba(0,0,0,0.14):Qt.rgba(1,1,1,0.22)
        Rectangle{
         visible:bannerGlass.nativeOverride;anchors.fill:parent;anchors.margins:1;radius:22;antialiasing:true
         color:'transparent';border.width:1;border.color:Theme.isLight ? Qt.rgba(1,1,1,0.45):Qt.rgba(1,1,1,0.08)
        }
       }
       MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:wrap.invoke(null)}
       RowLayout{
        id:content;objectName:'notification-banner-content';anchors{left:parent.left;right:parent.right;top:parent.top;margins:14}
spacing:12
        Item{objectName:'notification-banner-icon';Layout.minimumWidth:38;Layout.maximumWidth:38;Layout.preferredHeight:38;Layout.alignment:Qt.AlignVCenter
         Rectangle{anchors.fill:parent;radius:10;color:Theme.fillControl;visible:!appIcon.resolvedSource;Text{anchors.centerIn:parent;text:([...wrap.app][0] || '•').toUpperCase();color:Theme.textPrimary;font.family:'SF Pro Display';font.pixelSize:20;font.weight:Font.DemiBold}}
         NotifIcon{id:appIcon;anchors.fill:parent;icon:LayeredIcons.notificationIcon(wrap.notifObj);appName:wrap.app;size:38;visible:!!resolvedSource}
        }
        ColumnLayout{objectName:'notification-banner-text';Layout.fillWidth:true;Layout.minimumWidth:0;spacing:5
         Item{Layout.fillWidth:true;implicitHeight:20
          Text{anchors{left:parent.left;right:bannerTime.left;rightMargin:8;verticalCenter:parent.verticalCenter}
text:wrap.app;color:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:11;font.weight:Font.DemiBold;elide:Text.ElideRight;textFormat:Text.PlainText}
          Text{id:bannerTime;objectName:'notification-banner-time';anchors{right:parent.right;verticalCenter:parent.verticalCenter}
text:I18n.tr('Now');color:Theme.textSecondary;font.family:'SF Pro Text';font.pixelSize:10}
         }
         Text{visible:!!wrap.summary;Layout.fillWidth:true;text:wrap.summary;color:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:13;font.weight:Font.DemiBold;wrapMode:Text.WordWrap;maximumLineCount:2;elide:Text.ElideRight;textFormat:Text.PlainText}
         Text{visible:!!wrap.body;Layout.fillWidth:true;text:wrap.body;color:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:12;wrapMode:Text.WordWrap;maximumLineCount:3;elide:Text.ElideRight;textFormat:Text.PlainText}
         Flow{visible:wrap.actions.length>0 || !!wrap.fileTarget;Layout.fillWidth:true;spacing:6
          Repeater{model:wrap.actions;delegate:TahoeButton{required property var modelData;text:modelData.text;onClicked:wrap.invoke(modelData)}}
          TahoeButton{visible:wrap.actions.length===0 && !!wrap.fileTarget;text:I18n.tr('Open');onClicked:{const ft=wrap.fileTarget;wrap.hide(true);NotifService.openFileTarget(ft)}}
          TahoeButton{visible:wrap.actions.length===0 && !!wrap.fileTarget;text:I18n.tr('Show in Finder');onClicked:{const ft=wrap.fileTarget;wrap.hide(true);NotifService.revealFileTarget(ft)}}
         }
        }
       }
       NotifControl{
        id:closeBtn;objectName:'notification-banner-clear'
        x:-6;y:-6;z:20;width:20;height:20;implicitWidth:20;implicitHeight:20
        opacity:wrap.bannerHovered ? 1:0;enabled:wrap.bannerHovered
        Behavior on opacity{NumberAnimation{duration:ShellMotion.fade(.6);easing.type:Easing.OutCubic}}
        Accessible.name:I18n.tr('Dismiss')
        onClicked:wrap.hide(true)
        background:Rectangle{
         radius:10;antialiasing:true
         color:Theme.isLight
          ? (closeBtn.down ? Qt.rgba(0.84,0.85,0.88,0.96):closeBtn.hovered ? Qt.rgba(0.90,0.91,0.94,0.96):Qt.rgba(0.96,0.96,0.98,0.90))
          : (closeBtn.down ? Qt.rgba(0.32,0.33,0.36,0.96):closeBtn.hovered ? Qt.rgba(0.24,0.25,0.28,0.96):Qt.rgba(0.16,0.17,0.20,0.90))
         border.width:1;border.color:Theme.isLight ? Qt.rgba(0,0,0,0.15):Qt.rgba(1,1,1,0.24)
        }
        contentItem:Item{
         CFVI{anchors.centerIn:parent;icon:'notch/x.svg';size:9;color:Theme.isLight ? Qt.rgba(0.12,0.13,0.16,0.88):Qt.rgba(1,1,1,0.92)}
        }
       }
      }
     }
    }
   }
  }
 }
}
