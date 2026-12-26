import QtQuick
import QtQuick.Effects
import Quickshell
Item {
 id:root
 property real level:1
 property bool charging:basename==='battery-charging'
 property bool forceTint:false
 property string icon:''
 property real size:ShelfStyle.icon
 property color color:ShelfStyle.primary
 readonly property string basename:icon.replace(/^.*\//,'').replace(/\.(svg|png)$/,'')
 readonly property var generated:({"battery-command": "battery-command", "cpu": "cpu", "backward": "backward", "close": "close", "tray": "tray", "basket": "basket", "search": "search", "text": "text", "pause": "pause", "folder-plus": "folder-plus", "home": "home", "camera": "camera", "refresh": "refresh", "music": "music", "calendar": "calendar", "settings": "settings", "clock": "clock", "play": "play", "forward": "forward", "grid": "grid", "link": "link", "coffee": "coffee", "copy": "copy", "trash": "trash", "plus": "plus", "document": "document", "folder": "folder", "check-circle": "check-circle", "headphones": "headphones", "clipboard": "clipboard", "archive": "archive", "phone": "phone", "microphone": "microphone", "volume": "volume", "laptop-reference": "laptop-reference", "bell": "bell", "skip-back": "backward", "skip-forward": "forward", "battery-status": "battery", "battery-charging": "battery", "vpn": "shield", "zap": "bolt", "x": "close", "refresh-cw": "refresh", "rotate-ccw": "refresh", "smartphone": "phone", "mic": "microphone", "package": "archive", "shopping-basket": "basket", "inbox": "tray", "widgets": "grid", "calender": "calendar", "laptop": "laptop-reference", "type": "text", "file-text": "document", "file": "document", "trash-2": "trash", "volume-1": "volume", "volume-2": "volume", "volume-x": "volume-off", "hard-drive": "drive", "map-pin": "pin", "edit-3": "edit", "more-horizontal": "more", "layout": "layout", "monitor": "laptop-reference", "check-circle-2": "check-circle", "alert-triangle": "alert", "external-link": "external", "background": "image", "cloud-rain": "cloud", "cloud-snow": "cloud", "chevron-right": "chevron", "chevron-left": "chevron", "arrow-right": "arrow", "arrow-up-right": "external", "maximize": "external", "maximize-2": "external", "minimize-2": "external", "rotate-cw": "refresh", "video-off": "camera-off", "shield-check": "shield", "eye-off": "eye", "lock-keyhole": "lock", "server": "server", "mic-off": "mic-off", "bolt": "bolt", "camera-off": "camera-off", "circle": "circle", "chevron": "chevron", "heart": "heart", "target": "target", "more": "more", "drive": "drive", "droplet": "droplet", "sparkles": "sparkles", "watch": "watch", "image": "image", "check": "check", "command": "command", "upload": "upload", "battery": "battery", "sun": "sun", "alert": "alert", "download": "download", "sliders": "sliders", "moon": "moon", "arrow": "arrow", "layers": "layers", "edit": "edit", "wifi": "wifi", "chart": "chart", "lock": "lock", "mail": "mail", "video": "video", "external": "external", "shield": "shield", "send": "send", "volume-off": "volume-off", "key": "key", "list": "list", "cloud": "cloud", "terminal": "terminal", "paperclip": "paperclip", "minus": "minus", "pin": "pin", "navigation": "navigation", "bluetooth": "bluetooth", "eye": "eye", "battery-fill": "battery-fill", "stop": "stop", "lyrics": "lyrics", "calculator": "calculator", "emoji-face": "emoji-face", "translate-language": "translate-language", "teleprompter-display": "teleprompter-display", "developer-code": "developer-code", "breather-wind": "breather-wind", "notes-vault": "notes-vault", "api-cloud-usage": "api-cloud-usage", "cloud-sun": "cloud", "clouds": "cloud", "cloud-drizzle": "cloud", "cloud-lightning": "cloud", "applications-a": "applications-a"})
 readonly property bool fullBattery:basename==='battery-status' && level>=1
 readonly property string asset:fullBattery ? 'battery-full':generated[basename] || 'document'
 // The supplied laptop's heavier base puts its alpha mass 6.263px below
 // the canvas center. Balance that existing PNG at every requested size.
 readonly property real opticalCenterOffsetY:asset==='laptop-reference' ? -6.263/368*size:0
 readonly property bool needsTint:forceTint || Math.abs(color.r-color.g)>.001 || Math.abs(color.g-color.b)>.001
 implicitWidth:size;implicitHeight:size
 Accessible.ignored:true
 // Every bitmap has the same measured 368px optical box on a 512px canvas.
 // The transparent gutter is outside the logical box; visible pixels stay inside it.
 Image {
  id:artwork;objectName:'generated-icon-image'
  rotation:root.basename==='chevron-left' ? 180:0
  anchors.centerIn:parent;width:root.size*512/368;height:width
  anchors.verticalCenterOffset:root.opticalCenterOffsetY
  source:Qt.resolvedUrl('icons/review/'+root.asset+'.png')
  sourceSize:(root.fullBattery || root.asset==='battery') ? Qt.size(512,512):Qt.size(Math.ceil(width*Screen.devicePixelRatio),Math.ceil(height*Screen.devicePixelRatio))
  fillMode:Image.PreserveAspectFit;mipmap:true;smooth:true;cache:true
  opacity:(root.needsTint ? 1:root.color.r)*root.color.a
  layer.enabled:root.needsTint
  layer.effect:MultiEffect{colorization:1;colorizationColor:root.color}
 }
 // A clipped PNG fill preserves the charge level without drawing glyphs.
 Item {
  // Clip the solid PNG in the same coordinate system as the outline.
  readonly property real span:root.size*306/368
  visible:root.asset==='battery';x:root.size*17/368;y:0;height:root.size
  // A 5% fill is only 0.67 px at 16 px and disappears into the rim.
  // Reserve a visible sliver inside the stroke for nonempty island batteries.
  readonly property real minimumFill:root.basename==='battery-status' ? Math.max(1.25,1.5/Screen.devicePixelRatio)+root.size*4/368+Math.min(root.level,0.15)*5:0
  width:root.level>0 ? Math.min(span,Math.max(minimumFill,span*root.level)):0
  clip:true
  Image {
   x:artwork.x-parent.x;y:artwork.y
   width:artwork.width;height:artwork.height
   source:Qt.resolvedUrl('icons/review/battery-full.png')
   sourceSize:Qt.size(512,512);fillMode:Image.PreserveAspectFit;mipmap:true;smooth:true
   opacity:(root.needsTint ? 1:root.color.r)*root.color.a
   layer.enabled:root.needsTint
   layer.effect:MultiEffect{colorization:1;colorizationColor:root.color}
  }
 }
 // The battery silhouette is PNG artwork as well; charging adds a second PNG.
 Image {
  visible:root.charging && ['battery','battery-status','battery-charging'].includes(root.basename)
  anchors.centerIn:parent;width:root.size*.55;height:width
  source:Qt.resolvedUrl('icons/review/bolt.png');sourceSize:Qt.size(128,128);fillMode:Image.PreserveAspectFit;mipmap:true;smooth:true
 }
}
