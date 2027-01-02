import qs.services as RenderPolicy
import qs.components
import QtQuick
import QtQuick.Effects
import qs.services
Item {
 id:root
 property var entry:({})
 property var thumbnailMap:({})
 readonly property bool previewStack:!!entry.stack && entry.display!=='folder' && entry.previews && entry.previews.length>0
 property real iconSize:52
 property bool dropTarget:false
 property string label:''
 property bool keyed:false
 Accessible.role:Accessible.Button
 Accessible.name:label
 Accessible.focused:keyed
 Accessible.ignored:!visible
 Accessible.onPressAction:activated(0)
 property real dropScale:dropTarget ? 1.06:1
 Behavior on dropScale{NumberAnimation{duration:RenderPolicy.ShellMotion.duration(110);easing.type:Easing.OutCubic}}
 property real zoom:1
 property bool vertical:false
 // Half of the space to each neighbour, so a click between two icons reaches one.
 property real gap:0
 property bool indicators:true
 property bool animateLaunch:true
 property bool dragging:false
 property bool suppressClick:false
 property real pressX:0
 property real pressY:0
 signal activated(int modifiers)
 signal scrolled()
 signal contextRequested()
 signal hovered(bool on)
 property real dragSceneX:0
 property real dragSceneY:0
 signal dragMoved(real delta,real outside)
 signal dragFinished(real delta,real outside)
 width:vertical ? iconSize+16 : iconSize
 height:vertical ? iconSize : iconSize+16
 property real bounce:0
 // Started, and it has no window yet: the icon goes on bouncing.
 property bool starting:false
 onStartingChanged:if(starting)launch()
 readonly property bool bouncing:bouncer.running || again.running
 Timer{id:again;interval:200;onTriggered:if(root.starting)root.launch()}
 SequentialAnimation {id:bouncer;loops:2;onFinished:if(root.starting)again.restart();NumberAnimation{target:root;property:'bounce';to:16;duration:RenderPolicy.ShellMotion.duration(150);easing.type:Easing.OutQuad}NumberAnimation{target:root;property:'bounce';to:0;duration:RenderPolicy.ShellMotion.duration(200);easing.type:Easing.InQuad}}
 function launch(){if(animateLaunch && entry.kind==='app' && !entry.running && !bouncer.running && RenderPolicy.ShellMotion.duration(150)>0)bouncer.restart()}
 Item {
  id:artwork
  visible:!root.dragging
  x:(parent.width-width)/2;y:root.vertical ? (parent.height-height)/2:parent.height-8-height
  transformOrigin:root.vertical ? (ShellConfig.options.dockAppearance.position==='right' ? Item.Right:Item.Left):Item.Bottom
  width:root.iconSize;height:width;scale:root.dragging ? 1:root.zoom*root.dropScale
  transform:Translate{y:(!root.dragging && !root.vertical ? -root.bounce : 0);x:(!root.dragging && root.vertical ? (ShellConfig.options.dockAppearance.position==='right' ? -root.bounce : root.bounce) : 0);Behavior on x{enabled:!root.dragging;NumberAnimation{duration:RenderPolicy.ShellMotion.duration(160);easing.type:Easing.OutCubic}}Behavior on y{enabled:!root.dragging;NumberAnimation{duration:RenderPolicy.ShellMotion.duration(160);easing.type:Easing.OutCubic}}}
  Rectangle{visible:root.keyed;anchors.fill:parent;anchors.margins:-3;radius:width*.24;color:'transparent';border.width:2;border.color:'#0a84ff'}
  // Qt's platform icon provider shares QPixmap state with the GUI thread.
  // Decode local files in the background, never image:// provider requests.
  DockOptics {id:optics;anchors.fill:parent;image:picture;normalize:root.entry.kind==='app'}
  Image {
   id:picture
   property bool failed:false;readonly property string candidate:root.entry.kind==='app' ? DockIcons.appArtwork(root.entry.key,root.entry.name,root.entry.icon) : root.entry.icon || '';onCandidateChanged:failed=false;onStatusChanged:if(status===Image.Error && !failed)failed=true;asynchronous:!failed && !!candidate && !candidate.startsWith("image:");visible:!root.previewStack;anchors.fill:parent;anchors.margins:optics.normalize ? 0 : -Math.min(ShellConfig.options.dockAppearance.iconOverflow,root.gap+root.iconSize*.035)
   scale:optics.factor
   transform:Translate{x:optics.dx;y:optics.dy}
   source:failed || !candidate ? IconResolver.generic():candidate;sourceSize:Qt.size(128,128);smooth:true;mipmap:true;fillMode:Image.PreserveAspectFit
   layer.enabled:false
   layer.effect:IconTreatment{}
  }
  Repeater {
   model:root.previewStack ? root.entry.previews.slice(0,3) : []
   Item {
    required property var modelData;required property int index
    width:parent.width;height:parent.height;z:3-index
    x:index*2;y:-index*3;rotation:index===0 ? 0 : -index*5
    Image{id:preview;property bool failed:false;readonly property string candidate:root.thumbnailMap[parent.modelData.path] || parent.modelData.thumbnail || (parent.modelData.image ? 'file://'+parent.modelData.path.split('/').map(encodeURIComponent).join('/') : parent.modelData.directory ? IconResolver.forFolder() : IconResolver.forFile(parent.modelData.name));onCandidateChanged:failed=false;onStatusChanged:if(status===Image.Error && !failed)failed=true;anchors.fill:parent;source:failed || !candidate ? Qt.resolvedUrl(parent.modelData.directory ? 'fallback-folder.png':'fallback-file.png'):candidate;autoTransform:true;sourceSize:Qt.size(128,128);fillMode:Image.PreserveAspectFit;asynchronous:!candidate.startsWith("image:");smooth:true;mipmap:true;antialiasing:true}

   }
  }
  Text {anchors.right:parent.right;anchors.bottom:parent.bottom;visible:!!root.entry.stack;text:I18n.tr('⌃');color:'white';font.pixelSize:18;style:Text.Outline;styleColor:'#50000000'}
 }
 Rectangle {
  readonly property bool active:root.indicators && !!root.entry.running
  width:4;height:4;radius:2;color:Theme.textPrimary
  // The Dock is clear glass: a dark dot on a dark wallpaper needs an edge to be seen.
  Rectangle{z:-1;anchors.centerIn:parent;width:6;height:6;radius:3;color:'#99ffffff';visible:Theme.isLight && !Theme.plainSurfaces}
  opacity:active ? 1 : 0
  scale:active ? 1 : 0.4
  visible:opacity>0.01
  x:root.vertical ? (ShellConfig.options.dockAppearance.position==="right" ? parent.width-7 : 3) : (parent.width-width)/2;y:root.vertical ? (parent.height-height)/2 : parent.height-7
  Behavior on opacity{NumberAnimation{duration:RenderPolicy.ShellMotion.duration(180);easing.type:Easing.OutCubic}}
  Behavior on scale{NumberAnimation{duration:RenderPolicy.ShellMotion.duration(220);easing.type:Easing.OutBack}}
 }
 property double lastWheelAt:0
 MouseArea {
  id:mouse
  // Down to the edge of the screen, so a click there still reaches the icon.
  readonly property real edgeReach:48
  x:root.vertical ? (ShellConfig.options.dockAppearance.position==='left' ? -edgeReach:-root.iconSize*(root.zoom-1)):-root.iconSize*(root.zoom-1)/2-root.gap
  y:root.vertical ? -root.iconSize*(root.zoom-1)/2-root.gap:-root.iconSize*(root.zoom-1)
  width:root.width+root.iconSize*(root.zoom-1)+(root.vertical ? edgeReach:root.gap*2)
  height:root.height+root.iconSize*(root.zoom-1)+(root.vertical ? root.gap*2:edgeReach)
  hoverEnabled:true;acceptedButtons:Qt.LeftButton|Qt.RightButton;cursorShape:Qt.PointingHandCursor
  onEntered:root.hovered(true)
  onExited:root.hovered(false)
  onPressed:m=>{const p=mouse.mapToItem(null,m.x,m.y);root.pressX=p.x;root.pressY=p.y;root.dragging=false;root.suppressClick=false
   // Open on press, as macOS does: a finger that slides before the release of a
   // touchpad click would otherwise lose the menu. Control-click is the same gesture.
   if(m.button===Qt.RightButton || (m.button===Qt.LeftButton && (m.modifiers & Qt.ControlModifier))){root.suppressClick=true;root.contextRequested()}}
  onPositionChanged:m=>{const p=mouse.mapToItem(null,m.x,m.y);if(pressedButtons===Qt.LeftButton && !root.suppressClick && (root.dragging || Math.hypot(p.x-root.pressX,p.y-root.pressY)>10)){root.dragSceneX=p.x;root.dragSceneY=p.y;root.dragging=true;root.dragMoved(root.vertical ? p.y-root.pressY:p.x-root.pressX,root.vertical ? Math.abs(p.x-root.pressX):Math.abs(p.y-root.pressY))}}
  onReleased:m=>{if(root.dragging){root.suppressClick=true;const p=mouse.mapToItem(null,m.x,m.y);root.dragFinished(root.vertical ? p.y-root.pressY : p.x-root.pressX,root.vertical ? Math.abs(p.x-root.pressX) : Math.abs(p.y-root.pressY));root.dragging=false}}
  onCanceled:{root.dragging=false;root.dragFinished(0,-1)}
  onClicked:m=>{if(root.suppressClick){root.suppressClick=false;return}root.launch();root.activated(m.modifiers)}
  onWheel:w=>{
   const dy=w.angleDelta.y || w.pixelDelta.y || w.angleDelta.x || w.pixelDelta.x
   if(Math.abs(dy)<1)return
   const now=Date.now()
   if(now-root.lastWheelAt<200)return
   root.lastWheelAt=now
   if((root.entry.instances && root.entry.instances.length>0) || root.entry.kind==='stack' || root.entry.kind==='trash')root.scrolled()
  }
 }
}
