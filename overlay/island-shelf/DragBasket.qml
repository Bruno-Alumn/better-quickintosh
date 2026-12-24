import qs.startup as Startup
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.rosa.services
import qs.components.glass
PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

 id:root
 // Retain this small, input-transparent surface after preparation. Unmapping
 // it destroys its QQuickWindow and forces glass/shader setup on every shake.
 readonly property bool presented:root.reveal>0.001 && !IslandBus.locked
 property bool surfaceRetained:false
 readonly property bool nativeOverride:false
 readonly property bool preload:RenderingState.prewarm
 readonly property bool preloadReady:!IslandBus.locked && !PrivacyPresentation.fullscreen(root.screen?.name || "")
 readonly property bool presentationActive:root.presented
 property bool materialPrepared:false
 property bool prewarming:false
 readonly property bool captureSettled:basketMaterial.captureReady
 onPresentedChanged:if(presented)surfaceRetained=true
 onPrewarmingChanged:if(prewarming)surfaceRetained=true
 onPreloadReadyChanged:if(preloadReady)GlassPrewarm.enqueue(root)
 onVisibleChanged:if(!visible)materialPrepared=false
 Component.onCompleted:GlassPrewarm.enqueue(root)
 Component.onDestruction:GlassPrewarm.remove(root)
 // Finish the native drop before opening another surface or mutating its model.
 // URL data is copied because the native QQuickDropEvent expires on return.
 function finishDrop(action,paths){if(!paths.length || IslandBus.locked)return;ShelfState.add(paths);if(action==='transform'){ShelfState.transformPaths=paths.map(u=>decodeURIComponent(u.replace(/^file:\/\//,'')));ShelfState.transformOpen=true}else if(action==='share'){ShelfState.send({action:'share',provider:ShelfState.capabilities.kdeconnect ? 'kdeconnect':'localsend',paths:paths.map(u=>decodeURIComponent(u.replace(/^file:\/\//,'')))})}else if(action==='copy')ShelfState.send({action:'copy',paths:paths.map(u=>decodeURIComponent(u.replace(/^file:\/\//,'')))});else if(action==='files')ShelfState.reveal(6);ShelfState.basketOpen=false}
 function prepareMaterial(done){if(!basketBody.grabToImage(image=>done()))done()}
 visible:root.presented && !IslandBus.locked
 // A hidden/preparing basket has neither visible pixels nor an input region.
 Binding{target:root.contentItem;property:'opacity';value:root.presented ? 1:0}
 Region{id:basketInput;item:basketBody;radius:28}
 Region{id:noInput}
 WlrLayershell.namespace:'quickintosh-drag-basket'
 WlrLayershell.layer:WlrLayer.Overlay
 WlrLayershell.keyboardFocus:WlrKeyboardFocus.None
 mask:root.presented ? basketInput:noInput
 exclusionMode:ExclusionMode.Ignore
 anchors{left:true;top:true}
 implicitWidth:260;implicitHeight:230;color:'transparent'
 margins.left:Math.max(4,Math.min(screen.width-width-4,ShelfState.basketPosition.x-screen.x-width/2))
 margins.top:Math.max(4,Math.min(screen.height-height-4,ShelfState.basketPosition.y-screen.y-height/2))
 property real reveal:ShelfState.basketOpen && !IslandBus.locked ? 1:0
 Behavior on reveal{NumberAnimation{duration:180;easing.type:Easing.OutCubic}}
 ShelfRoundedSurface{id:basketBody;visible:root.presented || root.prewarming;anchors.fill:parent;radius:28;color:'transparent';border.width:1;border.color:'#28ffffff';opacity:root.prewarming ? 1:root.reveal;scale:.94+.06*root.reveal
  ShelfPanelMaterial{id:basketMaterial;anchors.fill:parent;cornerRadius:28;presentationActive:root.presented}
  Grid{anchors.fill:parent;anchors.margins:12;columns:2;spacing:8
   Repeater{model:[{label:I18n.tr('Drop'),icon:'inbox',action:'drop'},{label:I18n.tr('Transform'),icon:'refresh-cw',action:'transform'},{label:I18n.tr('Files'),icon:'folder',action:'files'},{label:ShelfState.capabilities.share ? (ShelfState.capabilities.kdeconnect ? I18n.tr('KDE Connect'):I18n.tr('LocalSend')):I18n.tr('Copy'),icon:ShelfState.capabilities.share ? 'send':'copy',action:ShelfState.capabilities.share ? 'share':'copy'}]
    Rectangle{required property var modelData;width:114;height:99;radius:16;property bool highlighted:target.containsDrag || pointer.hovered;color:highlighted ? '#32ffffff':'#0cffffff';border.width:highlighted ? 1:0;border.color:'#38ffffff';scale:target.containsDrag ? 1.035:pointer.hovered ? 1.015:1
     Behavior on color{ColorAnimation{duration:140}}
     Behavior on scale{NumberAnimation{duration:170;easing.type:Easing.OutCubic}}
     HoverHandler{id:pointer}
     Column{anchors.centerIn:parent;spacing:12
      ShelfIcon{anchors.horizontalCenter:parent.horizontalCenter;size:26;icon:'notch/'+modelData.icon+'.svg'}
      Text{anchors.horizontalCenter:parent.horizontalCenter;text:modelData.label;color:'white';font.family:ShelfStyle.textFamily;font.pixelSize:12}
     }
     DropArea{id:target;objectName:'basket-target-'+modelData.action;anchors.fill:parent;keys:['text/uri-list'];onEntered:drag=>{if(drag.hasUrls)drag.accept(Qt.CopyAction);else drag.accepted=false};onDropped:drop=>{const paths=Array.from(drop.urls).map(String),action=modelData.action;drop.accept(Qt.CopyAction);Qt.callLater(()=>root.finishDrop(action,paths))}}
    }
   }
  }
 }
 Timer{interval:60000;running:root.presented;onTriggered:ShelfState.basketOpen=false}
 Shortcut{enabled:root.presented;sequence:'Escape';onActivated:ShelfState.basketOpen=false}
}
