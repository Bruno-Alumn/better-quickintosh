import QtQuick
import QtQuick.Controls
import qs.services
Slider {
 id:control;property bool settingsPage:false;property bool manageHold:true;property bool holding:false;onPressedChanged:{if(manageHold && holding!==pressed){holding=pressed;ShelfState.interaction(holding)}}
 Component.onDestruction:if(holding)ShelfState.interaction(false)
 implicitHeight:26;leftPadding:5;rightPadding:5
 background:Rectangle{x:control.leftPadding;y:(control.height-height)/2;width:control.availableWidth;height:4;radius:2;color:control.settingsPage ? (Theme.isLight ? '#26000000':'#3bffffff'):'#393940'
  Rectangle{height:4;radius:2;width:parent.width*control.visualPosition;color:control.settingsPage ? Theme.accent:'#d9d9df'}
 }
 handle:Rectangle{x:control.leftPadding+control.visualPosition*(control.availableWidth-width);y:(control.height-height)/2;width:control.settingsPage ? 20:12;height:control.settingsPage ? 14:12;radius:height/2;color:control.settingsPage ? 'white':'#f0f0f5';border.width:control.settingsPage ? 1:0;border.color:control.activeFocus ? Theme.accent:'#30000000'}
}
