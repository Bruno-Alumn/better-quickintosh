import QtQuick
import Quickshell

// Tells Hyprland that what was typed since the shortcut can come now (macos-keys.lua, holdKeysFor). A mapped
// layer with the keyboard is not enough: Qt activates its window one round trip later, and until then it drops
// every key without a word.
Item {
 id:root
 required property string namespace
 readonly property bool ready:Window.active && Window.activeFocusItem!==null
 onReadyChanged:if(ready)Quickshell.execDetached(['hyprctl','eval','if KEYS_CAN_COME then KEYS_CAN_COME("'+root.namespace+'") end'])
}
