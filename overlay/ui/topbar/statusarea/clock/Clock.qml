import Quickshell
import QtQuick
import qs.services
Item{
 id:root
 property color color:TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen:null,"right")
 implicitWidth:label.implicitWidth
 implicitHeight:24
 SystemClock{id:clock;precision:String(ShellConfig.options.topbar.clockFormat).indexOf('s')!==-1 ? SystemClock.Seconds:SystemClock.Minutes}
 Text{
  id:label;anchors.verticalCenter:parent.verticalCenter
  text:I18n.date(clock.date,ShellConfig.options.topbar.clockTextVisible ? ShellConfig.options.topbar.clockFormat:'HH:mm')
  color:root.color;font.family:'SF Pro Text';font.pixelSize:13;font.weight:Font.Medium
  renderType:Text.NativeRendering
 }
}
