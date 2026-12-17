import QtQuick
import QtQuick.Effects
import QtQuick.Window
import Quickshell

Item {
 id:root
 property int size:16
 property bool pixelAligned:false
 property color tintColor:"white"
 property bool quiet:false
 property bool muted:false
 property string level:""
 readonly property string resolvedLevel:muted ? "muted":level || (quiet ? "low":"high")
 width:size;height:size
 Accessible.ignored:true
 Image {
  objectName:'sound-level-png'
  x:root.pixelAligned ? Math.round((parent.width-width)/2*Screen.devicePixelRatio)/Screen.devicePixelRatio:(parent.width-width)/2
  y:root.pixelAligned ? Math.round((parent.height-height)/2*Screen.devicePixelRatio)/Screen.devicePixelRatio:(parent.height-height)/2
  width:root.size;height:root.size
  source:Qt.url('file://'+Quickshell.env('HOME')+'/.local/share/quickintosh/apple-icons/'+(root.resolvedLevel==='muted' ? 'volume-muted.png':root.resolvedLevel==='medium' ? 'volume-medium.png':root.resolvedLevel==='low' ? 'volume-low.png':'volume-high.png'))
  sourceSize:root.pixelAligned ? Qt.size(Math.round(width*Screen.devicePixelRatio),Math.round(height*Screen.devicePixelRatio)):Qt.size(Math.ceil(width*Screen.devicePixelRatio*2),Math.ceil(height*Screen.devicePixelRatio*2))
  fillMode:Image.PreserveAspectFit
  smooth:true;mipmap:!root.pixelAligned
  layer.enabled:root.tintColor!==Qt.rgba(1,1,1,1)
  layer.textureSize:root.pixelAligned ? Qt.size(Math.round(width*Screen.devicePixelRatio),Math.round(height*Screen.devicePixelRatio)):Qt.size(0,0)
  layer.effect:MultiEffect{colorization:1;colorizationColor:root.tintColor}
 }
}
