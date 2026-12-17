import QtQuick
import QtQuick.Window
import QtQuick.Shapes
import QtQuick.Controls
import Quickshell
import qs.services
import qs.components.glass
Slider {
 id:control
 property color fillColor:Theme.isGlass ? '#f5f5f7':Theme.accent
 property bool autoHideHandle:false
 property Item glassBackdrop:GlassRegistry.lookup(QsWindow.window)
 property bool recentlyChanged:false
 readonly property bool handleShown:!autoHideHandle || pressed || hovered || activeFocus || recentlyChanged
 implicitWidth:160;implicitHeight:24
 leftPadding:0;rightPadding:0;topPadding:3;bottomPadding:3
 hoverEnabled:true;from:0;to:1;stepSize:.01
 onValueChanged:if(autoHideHandle){recentlyChanged=true;settle.restart()}
 Component.onCompleted:{recentlyChanged=false;settle.stop()}
 Timer{id:settle;interval:1100;onTriggered:control.recentlyChanged=false}
 background:Item {
  x:control.leftPadding;y:control.topPadding+(control.availableHeight-height)/2;width:control.availableWidth;height:5
  Rectangle{antialiasing:true;anchors.fill:parent;radius:2.5;color:Theme.isLight ? '#26000000':'#3bffffff';border.width:1;border.color:Theme.isLight ? '#13000000':'#12ffffff'}
  Rectangle{antialiasing:true;width:Math.max(0,Math.min(parent.width,control.visualPosition*parent.width));height:parent.height;radius:2.5;color:control.fillColor
   Rectangle{antialiasing:true;anchors{left:parent.left;right:parent.right;top:parent.top;leftMargin:2;rightMargin:2}height:1;radius:1;color:'#42ffffff'}
  }
 }
 handle:Item {
  x:control.leftPadding+control.visualPosition*(control.availableWidth-width)
  y:control.topPadding+(control.availableHeight-height)/2
  width:control.pressed ? 24:20;height:control.pressed ? 16:14
  opacity:control.handleShown ? 1:0
  Item {
   x:-2;y:-2;width:parent.width+4;height:parent.height+6
   layer.enabled:true;layer.smooth:true;layer.samples:4
   layer.textureSize:Qt.size(Math.ceil(width*Screen.devicePixelRatio*2),Math.ceil(height*Screen.devicePixelRatio*2))
   Item {
    x:2;y:2;width:parent.width-4;height:parent.height-6
    // CurveRenderer evaluates the rounded silhouette per pixel. Rendering a
    // tessellated Rectangle into a larger texture does not refine its corners.
    Shape {
     id:handleShadow
     anchors.fill:parent
     preferredRendererType:Shape.CurveRenderer
     ShapePath {
      strokeWidth:0
      fillColor:Theme.isLight ? '#26000000':'#44000000'
      PathRectangle{x:-1;y:2;width:handleShadow.width+2;height:handleShadow.height;radius:height/2}
     }
    }
    BoxGlass{anchors.fill:parent;radius:height/2;backdrop:control.glassBackdrop;color:control.pressed ? '#75ffffff':Theme.isLight ? '#ddffffff':'#c5e5ebef';light:'#e6ffffff';rimStrength:control.pressed ? 1:.8}
    Shape {
     id:handleFace
     objectName:'slider-handle-curves'
     anchors.fill:parent
     preferredRendererType:Shape.CurveRenderer
     ShapePath {
      strokeWidth:0
      fillColor:control.pressed ? '#25ffffff':'#cfffffff'
      PathRectangle{width:handleFace.width;height:handleFace.height;radius:height/2}
     }
     ShapePath {
      strokeWidth:1;strokeColor:'#e0ffffff';fillColor:'transparent'
      objectName:'slider-handle-highlight'
      capStyle:ShapePath.RoundCap
      // Keep the shine on the straight segment of the capsule. A fixed
      // 4px inset leaks past its round shoulders as the pressed handle grows.
      startX:handleFace.height/2;startY:1.5
      PathLine{objectName:'slider-handle-highlight-end';x:handleFace.width-handleFace.height/2;y:1.5}
     }
     ShapePath {
      id:handleRim
      strokeWidth:control.activeFocus ? 2:1
      strokeColor:control.activeFocus ? Theme.accent:Theme.isLight ? '#38ffffff':'#50ffffff'
      fillColor:'transparent'
      PathRectangle {
       x:handleRim.strokeWidth/2;y:handleRim.strokeWidth/2
       width:handleFace.width-handleRim.strokeWidth
       height:handleFace.height-handleRim.strokeWidth
       radius:height/2
      }
     }
    }
   }
  }
  Behavior on width{NumberAnimation{duration:ShellMotion.fade(.35);easing.type:Easing.OutCubic}}
  Behavior on height{NumberAnimation{duration:ShellMotion.fade(.35);easing.type:Easing.OutCubic}}
  Behavior on opacity{NumberAnimation{duration:ShellMotion.fade(.35)}}
 }
}
