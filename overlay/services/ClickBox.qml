import QtQuick
import qs.services

// The parts of a surface that take clicks, in its own coordinates. See ClickBoxes.
QtObject {
    id: root
    required property string layer // its namespace
    required property string display
    property var boxes: []
    function tell() { ClickBoxes.put(String(root), layer, display, boxes) }
    onBoxesChanged: tell()
    onDisplayChanged: tell()
    Component.onCompleted: tell()
    Component.onDestruction: ClickBoxes.put(String(root), layer, display, [])
}
