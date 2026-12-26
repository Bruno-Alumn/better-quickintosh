import QtQuick

// Pointer and arrow keys in one menu: the last one used chooses the row. A menu that scrolls for the keys
// moves another row under a pointer that rests, and Qt reports that as entering it.
QtObject {
    // True from a key to the next real move of the pointer.
    property bool byKeys: false
    property point at: Qt.point(-1, -1)

    // Call it first in onEntered and onPositionChanged of every row: false if only the row has moved.
    function moved(area) {
        const now = area.mapToItem(null, area.mouseX, area.mouseY)
        const rests = Math.abs(now.x - at.x) < 0.5 && Math.abs(now.y - at.y) < 0.5
        at = now
        if (byKeys && rests) return false
        byKeys = false
        return true
    }
}
