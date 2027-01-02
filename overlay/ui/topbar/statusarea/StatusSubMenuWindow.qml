import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import QtQuick
import qs.components.glass
import qs.components
import qs.services

Scope {
    id: root
    property bool glassMaterial:true
    readonly property bool glassEnabled:glassMaterial && MenuBarMetrics.blurMenus
    Connections {target:root;function onOpenedChanged(){if(root.opened)StatusMenuState.activate(root);else StatusMenuState.release(root)}}
    Component.onDestruction:StatusMenuState.release(root)
    property bool animating:false
    property bool closingAnimation:false
    Connections{target:root;function onOpenedChanged(){
        if(root.opened){root.closingAnimation=false;return}
        root.closingAnimation=presence.present && ShellMotion.duration(160)>0
        Qt.callLater(function(){if(!root.opened && !root.animating)root.closingAnimation=false})
    }}
    property bool opened: false
    property bool warmed: false
    Timer { interval: 800; running: RenderingState.prewarm; onTriggered: root.warmed = true }
    property alias contentComponent: loader.sourceComponent
    property int xPos: 0
    property Item surface:null
    property var origin:null
    property real progress:1
    function enter() {
        glide.stop()
        progress=1
        if (origin && ShellMotion.duration(190)>0) glide.start()
    }
    NumberAnimation {
        id:glide; target:root; property:"progress"; from:0; to:1
        duration:ShellMotion.duration(190); easing.type:Easing.OutCubic
    }
    property bool needsKeyboard: false
    onOpenedChanged: {
        if (!opened && loader.item && loader.item.hasOwnProperty("connectivityPanel"))
            loader.item.closeContextMenu()
        if (!opened && loader.item && typeof loader.item.cancelPrompt === "function")
            loader.item.cancelPrompt()
    }
    signal closeRequested()

    Presence { id: presence; wanted: root.opened || root.closingAnimation; exitDuration:0 }
    FocusedScreen { id: panelScreen; held: presence.present }

    Loader {
        id: loader
        active: root.warmed || presence.present
        asynchronous: !root.opened
        sourceComponent: null
        onLoaded: {
            if (item) {
                item.closeRequested.connect(root.closeRequested)
                if (item.hasOwnProperty("needsKeyboard")) {
                    root.needsKeyboard = Qt.binding(function() { return item.needsKeyboard })
                }
            }
        }
        onItemChanged: {
            if (!item) root.needsKeyboard = false
        }
    }

    Loader {
        active: root.warmed || presence.present
        asynchronous: !root.opened
        sourceComponent: Component {
            PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

                id: panel
                screen: panelScreen.screen
                onClosed: if (root.opened) root.closeRequested()
                visible: presence.present
                mask: Region {x:0;y:32;width:panel.width;height:root.opened ? Math.max(0,panel.height-32):0}
                property bool entered: false
                Component.onCompleted: panel.entered = true

                anchors {
                    top:   true
                    left:  true
                    right: true
                }
                implicitHeight: screen ? screen.height : 0
                color:          "transparent"
                exclusiveZone:  -1

                WlrLayershell.layer:         WlrLayer.Overlay
                WlrLayershell.namespace: root.glassMaterial ? "quickshell:statusmenu":"quickshell:traymenu"
                BackgroundEffect.blurRegion:Region{item:root.glassEnabled && root.opened ? menuContainer:null}
                WlrLayershell.keyboardFocus: !root.opened ? WlrKeyboardFocus.None
                                             : root.needsKeyboard ? WlrKeyboardFocus.Exclusive
                                             : WlrKeyboardFocus.OnDemand
                // Esc first dismisses the panel's own menu or prompt, then the panel.
                function escapePressed() {
                    const item = loader.item
                    if (item && root.needsKeyboard) {
                        if (typeof item.closeContextMenu === "function") item.closeContextMenu()
                        if (typeof item.cancelPrompt === "function") item.cancelPrompt()
                        if (!item.needsKeyboard) return
                    }
                    root.closeRequested()
                }
                Shortcut { sequence: "Escape"; enabled: root.opened; onActivated: panel.escapePressed(); onActivatedAmbiguously: panel.escapePressed() }

                MouseArea {
                    anchors.fill: parent
                    z:            0
                    acceptedButtons:Qt.LeftButton | Qt.RightButton
                    onClicked:    root.closeRequested()
                }

                Rectangle {
                    id: menuContainer

PadUI.ControllerScope {
        area: "popover"
        scope: menuContainer
        priority: 60
        active: root.opened
        onDismissed: { root.closeRequested() }
        
    }
                    Component.onCompleted: root.surface=menuContainer
                    readonly property real targetWidth:Math.min((screen?.width || 1920)-20,loader.item?.panelWidth || 252)
                    readonly property real targetX:Math.min(Math.max(root.xPos-targetWidth/2,10),(screen?.width || 1920)-targetWidth-10)
                    readonly property real targetHeight:loader.item ? loader.item.implicitHeight : 0
                    function mix(start,end){return start+(end-start)*root.progress}
                    // A departing menu carries only its content. Follow the
                    // live destination to avoid two offset panel outlines.
                    readonly property var successor: !root.opened && StatusMenuState.switching &&
                        StatusMenuState.activeMenu !== root ? StatusMenuState.activeMenu : null
                    readonly property var follow: successor ? successor.surface : null
                    // A Wayland surface can lag its sibling by one frame.
                    // Stop painting the old contents once the new panel has appeared.
                    visible: !successor || successor.progress < .32
                    x: follow ? follow.x : root.origin ? mix(root.origin.x,targetX) : targetX
                    y: MenuBarMetrics.panelTop
                    width: follow ? follow.width : root.origin ? mix(root.origin.w,targetWidth) : targetWidth
                    height: follow ? follow.height : root.origin ? mix(root.origin.h,targetHeight) : targetHeight
                    clip: glide.running || !!successor
                    Behavior on height {
                        enabled: !glide.running && root.opened && panel.entered && loader.item?.connectivityPanel === true
                        NumberAnimation { duration: ShellMotion.duration(150); easing.type: Easing.OutCubic }
                    }
                    z:      1
                    radius: 10
                    color:successor ? "transparent" : MenuBarMetrics.menuFill;border.width:successor ? 0:1;border.color:MenuBarMetrics.menuBorder
                    // Padding and inactive rows belong to the menu; only a click outside closes it.
                    MouseArea { anchors.fill:parent; z:-1; acceptedButtons:Qt.AllButtons }
                        RectangularShadow { visible:!root.glassEnabled && !menuContainer.successor; anchors.fill:parent; z:-1; radius:parent.radius; blur:22; offset.y:6; color:'#59000000' }


                    opacity:         (root.opened && panel.entered) ? 1 : 0
                    scale:1
                    transformOrigin: Item.Top
                    Behavior on opacity { NumberAnimation { duration:menuContainer.successor ? ShellMotion.duration(125) : root.opened && root.origin ? 0 : ShellMotion.duration(160); easing.type:root.opened ? Easing.OutCubic:Easing.InQuad; onRunningChanged:{root.animating=running;if(!running && !root.opened)root.closingAnimation=false} } }
                    

                    Binding {
                        target:   loader.item
                        property: "parent"
                        value:    menuContainer
                    }
                    Binding {
                        target:   loader.item
                        property: "width"
                        value:    menuContainer.targetWidth
                    }
                    Binding {
                        target: loader.item
                        property: "opacity"
                        value: menuContainer.successor ? Math.max(0,1-menuContainer.successor.progress/.32) :
                               root.opened && root.origin ? root.progress : 1
                        when: !!loader.item
                    }
                }

                
            }
        }
    }
}
