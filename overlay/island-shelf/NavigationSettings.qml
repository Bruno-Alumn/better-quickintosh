import qs.components as Tahoe
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import qs.services
import qs.components
ColumnLayout{
 id:root;objectName:'shelf-navigation-settings'
 property bool settingsPage:false
 readonly property color ink:settingsPage ? Theme.textPrimary:ShelfStyle.primary
 Text{text:I18n.tr('Navigation');font.family:ShelfStyle.textFamily;font.pixelSize:15;font.weight:Font.DemiBold;color:root.ink}
 Rectangle{Layout.fillWidth:true;implicitHeight:options.implicitHeight+8;radius:12;color:root.settingsPage ? (Theme.isLight ? '#ffffff':'#353538'):'#0dffffff';border.width:root.settingsPage ? 0:1;border.color:'#20ffffff'
  ColumnLayout{id:options;anchors.left:parent.left;anchors.right:parent.right;anchors.margins:12;y:4;spacing:0
   Repeater{model:[{key:'navigationShown',label:I18n.tr('Show navigation'),value:ShelfNavigation.shown},{key:'navigationWidgets',label:I18n.tr('Show widgets page'),value:ShelfNavigation.widgetsShown},{key:'navigationTrayOnlyWithFiles',label:I18n.tr('Show Tray only when it contains files'),value:ShelfNavigation.trayOnlyWithFiles},{key:'navigationGestures',label:I18n.tr('Swipe between pages'),value:ShelfNavigation.gestures}]
    RowLayout{required property var modelData;Layout.fillWidth:true;Layout.preferredHeight:42
     Text{Layout.fillWidth:true;text:modelData.label;color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:13}
     Switch{id:toggle;checked:modelData.value;onToggled:ShelfNavigation.set(modelData.key,checked);padding:0;implicitWidth:40;implicitHeight:24
      indicator:Tahoe.TahoeIndicator{owner:toggle;width:Math.min(46,toggle.width)}
      contentItem:Item{}
     }
    }
   }
  }
 }
 Text{text:I18n.tr('Favorites');font.family:ShelfStyle.textFamily;font.pixelSize:15;font.weight:Font.DemiBold;color:root.ink}
 Rectangle{Layout.fillWidth:true;implicitHeight:slots.implicitHeight+16;radius:12;color:root.settingsPage ? (Theme.isLight ? '#ffffff':'#353538'):'#0dffffff';border.width:root.settingsPage ? 0:1;border.color:'#20ffffff'
  ColumnLayout{id:slots;anchors.left:parent.left;anchors.right:parent.right;anchors.margins:12;y:8;spacing:8
   Repeater{model:4
    RowLayout{required property int index;Layout.fillWidth:true
     Text{Layout.fillWidth:true;text:I18n.tr('Favorite %1').arg(index+1);font.family:ShelfStyle.textFamily;font.pixelSize:13;color:root.ink}
     ShelfChoice{objectName:'navigation-favorite-'+index;manageHold:!root.settingsPage;Layout.preferredWidth:220;model:ShelfNavigation.choices.map(item=>item.title);currentIndex:Math.max(0,ShelfNavigation.choices.findIndex(item=>item.key===(ShelfState.utilityPreferences.navigationFavorites || [])[index]));onActivated:i=>ShelfNavigation.pin(index,ShelfNavigation.choices[i].key)}
    }
   }
  }
 }
}
