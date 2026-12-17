import QtQuick
import QtQuick.Shapes
import QtQuick.Window
import qs.services
Item {
 id:root
 property string text:I18n.tr('')
 property string position:'bottom'
 property real pointerX:width/2
 readonly property color fill:Theme.isLight ? '#eef6f6f8':'#e624262b'
 readonly property color edge:Theme.isLight ? '#22000000':'#2effffff'
 width:Math.min(280,label.implicitWidth+24);height:30
 opacity:visible ? 1:0
 // Rasterize only the contour at twice the display resolution. Padding keeps
 // the half-pixel outline and the pointer inside the texture instead of clipping.
 Item{
  x:-6;y:-6;width:root.width+12;height:root.height+12
  layer.enabled:true
  layer.smooth:true
  layer.textureSize:Qt.size(Math.ceil(width*Screen.devicePixelRatio*2),Math.ceil(height*Screen.devicePixelRatio*2))
  Shape{x:6;y:6;width:root.width;height:root.height;preferredRendererType:Shape.CurveRenderer
  ShapePath{fillColor:root.fill;strokeColor:root.edge;strokeWidth:1
   PathSvg{path:{const w=root.width,h=root.height,r=root.position==='bottom' ? 13:9,m=Math.max(r+5,Math.min(w-r-5,root.pointerX)),n=h/2;return 'M '+r+' 0 '+(root.position==='top' ? 'H '+(m-5)+' L '+m+' -5 L '+(m+5)+' 0 ':'')+'H '+(w-r)+' Q '+w+' 0 '+w+' '+r+' '+(root.position==='right' ? 'V '+(n-5)+' L '+(w+5)+' '+n+' L '+w+' '+(n+5)+' ':'')+'V '+(h-r)+' Q '+w+' '+h+' '+(w-r)+' '+h+' '+(root.position==='bottom' ? 'H '+(m+5)+' L '+m+' '+(h+5)+' L '+(m-5)+' '+h+' ':'')+'H '+r+' Q 0 '+h+' 0 '+(h-r)+' '+(root.position==='left' ? 'V '+(n+5)+' L -5 '+n+' L 0 '+(n-5)+' ':'')+'V '+r+' Q 0 0 '+r+' 0 Z'}}
  }
 }
 }
 Text{id:label;anchors.centerIn:parent;width:Math.min(256,implicitWidth);textFormat:Text.PlainText;text:root.text;color:Theme.isLight ? '#17181b':'#f7f7fa';font.family:'SF Pro Text';font.pixelSize:13;font.weight:Font.Medium;renderType:Text.NativeRendering;elide:Text.ElideRight;horizontalAlignment:Text.AlignHCenter}
}
