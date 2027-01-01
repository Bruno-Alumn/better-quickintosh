import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Hyprland
import qs.services
import qs.components
WidgetBase {
 id:root
    readonly property bool paused: SettingsPreferences.locked || (root.desktopWidget && !!Hyprland.focusedWorkspace?.hasFullscreen)

    QtObject{
        id:resourceWatch
        readonly property bool shown:root.visible && (!!root.Window.window?.visible && root.Window.window.contentItem.opacity>0) && !root.isSnapshot && !root.paused
        readonly property bool systemActive:shown && root.mode==='system'
        readonly property bool storageActive:shown && root.mode==='storage'
        property bool systemHeld:false
        property bool storageHeld:false
        function sync(){
            if(systemActive!==systemHeld){systemHeld=systemActive;ResourcesState.watch(systemHeld)}
            if(storageActive!==storageHeld){storageHeld=storageActive;ResourcesState.watchStorage(storageHeld)}
        }
        onSystemActiveChanged:sync()
        onStorageActiveChanged:sync()
        Component.onCompleted:sync()
        Component.onDestruction:{
            if(systemHeld)ResourcesState.watch(false)
            if(storageHeld)ResourcesState.watchStorage(false)
        }
    }

 property string mode:'shortcuts'
 readonly property bool compact:width<190
 readonly property color foreground:look?.primary || Theme.textPrimary
 readonly property color secondary:look?.secondary || Theme.textSecondary
 readonly property color accent:Theme.accent
 readonly property string heading:I18n.tr(mode==='display' ? 'Display':mode==='storage' ? 'Storage':mode==='system' ? 'Activity':mode==='microphone' ? 'Microphone':'Shortcuts')
 readonly property var metrics:!['storage','system'].includes(mode) ? []:mode==='storage' ? [{title:I18n.tr('Used'),value:ResourcesState.storagePercent,detail:ResourcesState.storageUsedGb.toFixed(1)+' / '+ResourcesState.storageTotalGb.toFixed(1)+' GB'}]:[{title:I18n.tr('CPU'),value:ResourcesState.cpuPercent,detail:''},{title:I18n.tr('Memory'),value:ResourcesState.memoryPercent,detail:ResourcesState.memoryUsedGb.toFixed(1)+' GB'}]
 ColumnLayout {
  anchors.fill:parent;spacing:8
  Text{Layout.fillWidth:true;text:root.heading;color:root.secondary;font.family:root.widgetData?.widgetFont || 'SF Pro Text';font.pixelSize:11;font.weight:Font.DemiBold;elide:Text.ElideRight}
  ColumnLayout {
   visible:root.mode==='microphone';Layout.fillWidth:true;Layout.fillHeight:true;spacing:8
   RowLayout {
    Layout.fillWidth:true;Layout.fillHeight:true;spacing:10
    Rectangle {
     Layout.preferredWidth:root.compact ? 40:56;Layout.preferredHeight:width;radius:width/2
     color:Qt.rgba(root.accent.r,root.accent.g,root.accent.b,ExtraControls.microphoneMuted ? .10:.22)
     CFVI{anchors.centerIn:parent;size:root.compact ? 22:29;icon:ExtraControls.microphoneMuted ? 'notch/mic-off.svg':'notch/mic.svg';color:ExtraControls.microphoneMuted ? root.secondary:root.accent}
    }
    ColumnLayout{Layout.fillWidth:true;spacing:3
     Text{Layout.fillWidth:true;text:I18n.tr(!ExtraControls.available('extra_microphone') ? 'No Input':ExtraControls.microphoneMuted ? 'Muted':'On');color:root.foreground;font.family:root.widgetData?.widgetFont || 'SF Pro Display';font.pixelSize:root.compact ? 18:28;font.weight:Font.DemiBold;elide:Text.ElideRight}
     Text{visible:!root.compact;Layout.fillWidth:true;text:I18n.tr(!ExtraControls.available('extra_microphone') ? 'Connect a microphone':ExtraControls.microphoneMuted ? 'Microphone is muted':'Ready to speak');color:root.secondary;font.pixelSize:11;elide:Text.ElideRight}
    }
   }
   Rectangle {
    Layout.fillWidth:true;Layout.preferredHeight:30;radius:15
    color:microphoneMouse.containsMouse ? Qt.rgba(root.accent.r,root.accent.g,root.accent.b,.30):Qt.rgba(root.accent.r,root.accent.g,root.accent.b,.16)
    opacity:ExtraControls.available('extra_microphone') ? 1:.45
    Text{anchors.centerIn:parent;text:I18n.tr(ExtraControls.microphoneMuted ? 'Unmute':'Mute');color:root.foreground;font.pixelSize:12;font.weight:Font.Medium}
    MouseArea{id:microphoneMouse;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;enabled:ExtraControls.available('extra_microphone');onClicked:padActivate()
     function padActivate() { ExtraControls.run('extra_microphone') }
    }
   }
  }
  GridLayout {
   visible:root.mode==='shortcuts';columns:2;Layout.fillWidth:true;Layout.fillHeight:true;rowSpacing:6;columnSpacing:6
   Repeater{
    model:[{id:'extra_clipboard',label:I18n.tr('Clipboard'),icon:'notch/clipboard.svg'},{id:'extra_quicknote',label:I18n.tr('Quick Note'),icon:'notch/book.svg'},{id:'extra_wallpaper',label:I18n.tr('Wallpaper'),icon:'notch/image.svg'},{id:'extra_settings',label:I18n.tr('Settings'),icon:'settings/general.svg'}]
    delegate:Rectangle{
     id:tile;required property var modelData
     Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:42;radius:12
     color:Qt.rgba(root.accent.r,root.accent.g,root.accent.b,shortcutMouse.pressed ? .30:shortcutMouse.containsMouse ? .22:.10)
     border.width:1;border.color:Qt.rgba(root.accent.r,root.accent.g,root.accent.b,.10)
     CFVI{size:root.compact ? 19:23;icon:tile.modelData.icon;color:root.accent;x:root.compact ? (parent.width-width)/2:11;y:root.compact ? 5:(parent.height-height)/2}
     Text{
      x:root.compact ? 2:43;y:root.compact ? 26:0;width:parent.width-x-(root.compact ? 2:6);height:root.compact ? parent.height-y:parent.height
      text:tile.modelData.label;color:root.foreground;font.family:root.widgetData?.widgetFont || 'SF Pro Text';font.pixelSize:root.compact ? 9:11;font.weight:Font.Medium
      horizontalAlignment:root.compact ? Text.AlignHCenter:Text.AlignLeft;verticalAlignment:Text.AlignVCenter;wrapMode:Text.WordWrap
     }
     MouseArea{id:shortcutMouse;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onClicked: padActivate()
function padActivate() { ExtraControls.run(tile.modelData.id) }
}
    }
   }
  }
  ColumnLayout {
   visible:root.mode==='storage' || root.mode==='system';Layout.fillWidth:true;Layout.fillHeight:true;spacing:10
   Repeater{model:root.metrics.length
    ColumnLayout{required property int index;readonly property var modelData:root.metrics[index] || ({title:'',value:0,detail:''});Layout.fillWidth:true;spacing:5
     RowLayout{Layout.fillWidth:true;Text{text:modelData.title;color:root.secondary;font.pixelSize:11;Layout.fillWidth:true}Text{text:Math.round(modelData.value)+'%';color:root.foreground;font.pixelSize:root.compact || root.metrics.length>1 ? 20:27;font.weight:Font.DemiBold}}
     Rectangle{Layout.fillWidth:true;implicitHeight:6;radius:3;color:Qt.rgba(root.accent.r,root.accent.g,root.accent.b,.12);Rectangle{width:parent.width*Math.max(0,Math.min(1,modelData.value/100));height:parent.height;radius:3
      color:root.look?.theme!=="color" ? root.accent:root.mode==="storage" ? "#65e4ee":modelData.detail ? "#ffc069":"#70f6b0"}}
     Text{visible:text.length>0;text:modelData.detail;color:root.secondary;font.pixelSize:10}
    }
   }
   Item{Layout.fillHeight:true}
   TahoeButton{visible:root.size==='l';text:I18n.tr('Details');onClicked:SettingsLauncher.open(root.mode==='storage' ? 'storage':'activity')}
  }
  ColumnLayout{
   visible:root.mode==='display';Layout.fillWidth:true;Layout.fillHeight:true;spacing:6
   RowLayout{Layout.fillWidth:true;CFVI{icon:'sun-small.svg';size:28;color:root.accent}Text{text:BrightnessController.available ? Math.round(BrightnessController.value*100)+'%':'—';color:root.foreground;font.pixelSize:root.compact ? 25:27;font.weight:Font.DemiBold;Layout.fillWidth:true}}
   // Other utility cards must not instantiate hidden brightness controls.
   Loader {
    Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:18;Layout.maximumHeight:32 // what the font leaves
    active:root.mode==='display'
    sourceComponent:Slider {
     id:brightness
     objectName:'widget-brightness'
     implicitHeight:32
     leftPadding:0;rightPadding:0
     from:.01;to:1;stepSize:.01
     enabled:BrightnessController.available
     value:BrightnessController.value
     onMoved:BrightnessController.set(value)
     background:Rectangle {
      x:brightness.leftPadding;y:(brightness.height-height)/2
      width:brightness.availableWidth;height:6;radius:3;color:Qt.rgba(root.foreground.r,root.foreground.g,root.foreground.b,.23)
      Rectangle{width:parent.width*brightness.visualPosition;height:parent.height;radius:3;color:root.foreground}
     }
     // Keep the handle in the widget scene, without a nested glass texture.
     handle:Rectangle {
      implicitWidth:26;implicitHeight:18
      x:brightness.leftPadding+brightness.visualPosition*(brightness.availableWidth-width)
      y:(brightness.height-height)/2
      radius:height/2;antialiasing:true;color:brightness.pressed ? '#dfeaff':'#f5f5f7'
      border.width:1;border.color:'#33000000' // it is as white as a light card
     }
    }
   }
   TahoeButton{Layout.fillWidth:true;highlighted:NightShift.enabled;text:I18n.tr('Night Shift')+(root.compact ? '':' · '+I18n.tr(NightShift.enabled ? 'On':'Off'));onClicked:NightShift.toggle()}
  }
 }
}
