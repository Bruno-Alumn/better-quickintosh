import qs.startup as Startup
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.ui.widgets
import "DesktopGrid.js" as Grid
Scope {
 Variants {
  model:Quickshell.screens
  delegate:PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

   id:win
        mask: DesktopInputMask {output:win.screen}
   required property var modelData
   screen:modelData
   visible:GameMode.enabled || modelData!==Grid.homeScreen(Quickshell.screens)
   anchors{left:true;right:true;top:true;bottom:true}
   exclusionMode:ExclusionMode.Ignore;color:'transparent'
   WlrLayershell.layer:WlrLayer.Bottom
   WlrLayershell.namespace:'quickintosh:desktop-input'
   MouseArea {
    anchors.fill:parent;acceptedButtons:Qt.RightButton
    onPressed:mouse=>{DesktopFiles.desktopFocused=true;menu.openAt(mouse.x,mouse.y,DesktopFiles.desktopMenu())}
   }
   WidgetContextMenu {
    id:menu
    onChosen:action=>DesktopFiles.handle(action,{kind:"desktop"})
   }
  }
 }
}
