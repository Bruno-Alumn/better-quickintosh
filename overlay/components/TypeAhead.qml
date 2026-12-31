import QtQuick
import Quickshell.Hyprland

// Tells Hyprland that what was typed since the shortcut can come now (macos-keys.lua, holdKeysFor). A mapped
// layer with the keyboard is not enough: Qt activates its window one round trip later, and until then it drops
// every key without a word.
Item {
 id:root
 required property string namespace
 readonly property bool ready:Window.active && Window.activeFocusItem!==null
 // Through the socket: on a busy computer a hyprctl of its own takes too long to start.
 onReadyChanged:if(ready && Hyprland.usingLua)Hyprland.dispatch('KEYS_CAN_COME and KEYS_CAN_COME("'+root.namespace+'") or hl.dsp.no_op()')
}
