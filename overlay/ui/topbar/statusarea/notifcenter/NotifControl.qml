import QtQuick.Window
import QtQuick
import QtQuick.Effects
import Quickshell
import QtQuick.Controls.Basic
import qs.services

ToolButton {
 id:control
 implicitWidth:24
 implicitHeight:24
 padding:0
 leftInset:0
 rightInset:0
 topInset:0
 bottomInset:0
 font.family:'SF Pro Text'
 font.pixelSize:16
 readonly property bool isClose: text.length === 0
 readonly property color labelInk: Theme.ink(control, false)
 property real closeIconOpacity: Theme.textSecondary.a
 Accessible.name:I18n.tr('Clear')
 background:Item {
  Rectangle {
   anchors.centerIn:parent
   width:control.isClose ? 20 : parent.width
   height:20
   radius:height/2
   color:control.isClose
         ? (control.down ? (Theme.isLight ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(1, 1, 1, 0.28))
            : control.hovered ? Theme.fillControl : Theme.fillHover)
         : Qt.alpha(control.labelInk, control.down ? 0.20 : control.hovered || control.visualFocus ? 0.14 : 0.08)
   border.width:!control.isClose && control.visualFocus ? 1 : 0
   border.color:Qt.alpha(control.labelInk, 0.65)
   Behavior on color {
    enabled:!control.isClose
    ColorAnimation { duration:ShellMotion.effects(.5) }
   }
  }
 }
 contentItem:Item {
  Image {
        // Keep icon textures above physical resolution without reducing the existing 64px budget.
        sourceSize: Qt.size(Math.max(1,Math.ceil(width*Screen.devicePixelRatio*2)), Math.max(1,Math.ceil(height*Screen.devicePixelRatio*2)))

   anchors.centerIn:parent
   opacity:control.closeIconOpacity
   width:12
   height:12
   source:control.isClose ? Quickshell.shellPath('island-shelf/icons/review/close.png') : ''
   smooth: true
   mipmap: true
   layer.enabled: control.isClose
   layer.effect: MultiEffect {
    colorization: 1
    colorizationColor: Theme.ink(control, false)
   }
  }
  Text {
   anchors.centerIn:parent
   text:control.text
   font:control.font
   color:Qt.alpha(control.labelInk, 0.88)
  }
 }
}
