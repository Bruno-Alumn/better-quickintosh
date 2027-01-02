import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components
import "../../../../components/MenuKeys.js" as MenuKeys

PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

    id: root
    required property var menuHandle
    required property real anchorX
    signal closeRequested()
    property var path: []
    Component.onCompleted: StatusMenuState.activate(root)
    Component.onDestruction: StatusMenuState.release(root)
    anchors { left:true; right:true; top:true; bottom:true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell:statusmenu"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    Shortcut { sequence:"Escape"; onActivated:root.closeRequested() }
    Shortcut { sequence:"Down"; onActivated:root.step(1) }
    Shortcut { sequence:"Up"; onActivated:root.step(-1) }
    Shortcut { sequences:["Return","Enter","Space"]; onActivated:root.enter() }
    Shortcut { sequence:"Right"; onActivated:if(root.keyPanel?.current?.expandable)root.enter() }
    Shortcut { sequence:"Left"; onActivated:root.leave() }
    // The panel the keys are in: a submenu once Right went into it or the pointer is there.
    property int level:0
    readonly property var keyPanel:panels.count>0 ? panels.itemAt(Math.min(level,panels.count-1)):null
    MenuPointer { id:pointer }
    function leave() {
        if(level<1)return
        level--
        const row=path[level]
        select(level,null)
        pointer.byKeys=true
        if(row && keyPanel)keyPanel.current=row
    }
    function step(by) {
        if(!keyPanel)return
        pointer.byKeys=true
        if(path.length>keyPanel.index)select(keyPanel.index,null)
        keyPanel.step(by)
    }
    function enter() {
        const row=keyPanel?.current
        if(!row)return
        pointer.byKeys=true
        if(row.expandable)level=keyPanel.index+1
        row.activate()
        // Its rows come when the app has answered.
        if(row.expandable && keyPanel)keyPanel.first()
    }
    MouseArea {
        anchors.fill:parent
        acceptedButtons:Qt.AllButtons
        onClicked: padActivate()
function padActivate() { root.closeRequested() }

    }

    ListModel { id:depths; ListElement { level:0 } }
    function prune(depth) {
        if (depth < path.length && !path[depth]) select(depth, null)
    }
    function select(depth, row) {
        if (path[depth] === row) return
        const next = path.slice(0, depth)
        if (row) next.push(row)
        while(depths.count>next.length+1) depths.remove(depths.count-1)
        path = next
        if(depths.count<next.length+1) depths.append({level:next.length})
    }

    BackgroundEffect.blurRegion: Region {
        Region { item:MenuBarMetrics.blurMenus ? panels.count ? panels.itemAt(0):null:null; radius:12 }
        Region { item:MenuBarMetrics.blurMenus && panels.count>1 ? panels.itemAt(1):null; radius:12 }
        Region { item:MenuBarMetrics.blurMenus && panels.count>2 ? panels.itemAt(2):null; radius:12 }
    }

    Repeater {
        id: panels
        model:depths
        delegate: Rectangle {
            id: panel

PadUI.ControllerScope {
        area: "tray"
        scope: panel
        priority: 80+panel.index
        active: root.visible && panel.visible
        onDismissed: { if(panel.index)root.select(panel.index-1,null);else root.closeRequested() }
        
    }
            required property int index
            readonly property var owner: index ? root.path[index-1]:null
            readonly property var previous: owner?.panelItem
            x: Math.max(8,Math.min(root.width-width-8,!previous ? root.anchorX-width/2 :
                previous.x+previous.width+width+8<=root.width ? previous.x+previous.width-2 : previous.x-width+2))
            y: Math.max(MenuBarMetrics.panelTop, Math.min(root.height-height-8,
                previous ? previous.y+owner.y-previous.scrollOffset : MenuBarMetrics.panelTop))
            readonly property real scrollOffset:viewport.contentY
            // The row under the pointer or the one the keys chose, whichever came last.
            property var current:null
            property bool wanted:false
            function step(by) {
                const at=list.indexOfRow(current)
                const next=MenuKeys.step(list.count,at,by,i=>!!list.itemAt(i)?.usable)
                if(next<0)return
                wanted=false
                current=list.itemAt(next)
                viewport.contentY=MenuKeys.scroll(viewport.contentY,current.y,current.height,viewport.height)
            }
            function first() { wanted=true;current=null;step(1) }
            width: Math.min(root.width-16,MenuBarMetrics.menuWidth(rows,180,320))
            height: Math.min(root.height-MenuBarMetrics.panelTop-8,rows.height+12)
            radius:12
            color:MenuBarMetrics.menuFill
            border.color:MenuBarMetrics.menuBorder
            border.width:1
            RectangularShadow {
                visible:!MenuBarMetrics.glassEnabled
                anchors.fill:parent; z:-1; radius:12; blur:22; offset.y:6; color:"#59000000"
            }
            QsMenuOpener {
                id: opener
                menu:panel.index ? panel.owner?.entry ?? null : root.menuHandle
            }
            MouseArea { anchors.fill:parent; acceptedButtons:Qt.AllButtons }
            Flickable {
                id: viewport
                anchors.fill:parent; anchors.margins:6
                clip:true
                contentHeight:rows.height
                contentWidth:width
                boundsBehavior:Flickable.StopAtBounds
                onMovementStarted:root.select(panel.index,null)
                Column {
                    id: rows
                    width:viewport.width
                    Repeater {
                        id: list
                        function indexOfRow(row) {
                            for(let i=0;i<count;i++)if(row && itemAt(i)===row)return i
                            return -1
                        }
                        onItemAdded:if(panel.wanted)Qt.callLater(()=>{if(panel.wanted)panel.step(1)})
                        model:opener.children
                        delegate: Item {
                            id: row
                            required property var modelData
                            readonly property var entry:modelData
                            readonly property var panelItem:panel
                            readonly property bool separator:entry.isSeparator
                            readonly property bool expandable:entry.hasChildren
                            readonly property bool checked:entry.checkState===2
                            readonly property bool selected:usable && panel.current===row || root.path[panel.index]===row
                            readonly property bool usable:hit.enabled
                            function activate() { hit.padActivate() }
                            width:rows.width
                            implicitWidth:label.implicitWidth+20+(checked || expandable ? 22:0)
                            height:separator ? 9:MenuBarMetrics.menuRowHeight
                            Component.onDestruction:{
                                const depth=panel.index
                                if(root.path[depth]===row) Qt.callLater(root.prune,depth)
                            }
                            Rectangle {
                                visible:row.separator
                                anchors.centerIn:parent; width:parent.width-12; height:1
                                color:MenuBarMetrics.menuBorder
                            }
                            Rectangle {
                                anchors.fill:parent; radius:6
                                color:row.selected && hit.enabled ? MenuBarMetrics.menuHighlight:"transparent"
                                Behavior on color { ColorAnimation { duration:ShellMotion.duration(80) } }
                            }
                            CFText {
                                id:label
                                anchors { left:parent.left; leftMargin:10; right:parent.right; rightMargin:row.checked || row.expandable ? 30:10; verticalCenter:parent.verticalCenter }
                                text:row.separator ? "" : row.entry.text
                                textFormat:Text.PlainText
                                elide:Text.ElideRight
                                font.pixelSize:13
                                color:!hit.enabled ? Theme.textSecondary : row.selected ? Theme.onAccent:Theme.textPrimary
                            }
                            GalleryPngIcon {
                                visible:!row.separator && (row.checked || row.expandable)
                                anchors { right:parent.right; rightMargin:8; verticalCenter:parent.verticalCenter }
                                iconName:row.expandable ? "back":"check"
                                rotation:row.expandable && panel.x+panel.width+320>root.width ? 180:0
                                size:14; foreground:label.color
                            }
                            Timer {
                                id: delay
                                interval:130
                                onTriggered:if(hit.containsMouse)root.select(panel.index,row.expandable ? row:null)
                            }
                            MouseArea {
                                id:hit
                                anchors.fill:parent; hoverEnabled:true
                                enabled:!row.separator && row.entry.enabled
                                function choose() {
                                    const keys=pointer.byKeys
                                    if(!pointer.moved(hit) || (!keys && panel.current===row && root.level===panel.index))return
                                    panel.current=row;panel.wanted=false;root.level=panel.index;delay.restart()
                                }
                                onEntered:choose()
                                onPositionChanged:choose()
                                onExited:{delay.stop();if(panel.current===row && !pointer.byKeys)panel.current=null}
                                onClicked: padActivate()
function padActivate() {
                                    delay.stop()
                                    if(row.expandable)root.select(panel.index,row)
                                    else {
                                        row.entry.triggered()
                                        root.closeRequested()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
