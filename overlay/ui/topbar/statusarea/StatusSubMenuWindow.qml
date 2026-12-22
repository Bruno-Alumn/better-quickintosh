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
    readonly property bool glassEnabled:glassMaterial && RenderingState.options.glassEnabled && !SettingsPreferences.accessibility.reduceTransparency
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
    property bool needsKeyboard: false
    onOpenedChanged: {
        if (!opened && loader.item && loader.item.hasOwnProperty("connectivityPanel"))
            loader.item.closeContextMenu()
        if (!opened && loader.item && typeof loader.item.cancelPrompt === "function")
            loader.item.cancelPrompt()
    }
    signal closeRequested()

    Presence { id: presence; wanted: root.opened || root.closingAnimation; exitDuration:0 }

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
                id: panel
                visible: presence.present
                mask: Region {x:0;y:32;width:panel.width;height:root.opened ? Math.max(0,panel.height-32):0}
                property bool entered: false
                Component.onCompleted: panel.entered = true

                anchors {
                    top:   true
                    left:  true
                    right: true
                }
                implicitHeight: screen.height
                color:          "transparent"
                exclusiveZone:  -1

                WlrLayershell.layer:         WlrLayer.Overlay
                WlrLayershell.namespace: root.glassMaterial ? "quickshell:statusmenu":"quickshell:traymenu"
                BackgroundEffect.blurRegion:Region{item:root.glassEnabled ? menuContainer:null}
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
                    x:      Math.min(Math.max(root.xPos - 20, 10), screen.width - width - 10)
                    y:      MenuBarMetrics.panelTop
                    width:  252
                    height: loader.item ? loader.item.implicitHeight : 0
                    Behavior on height {
                        enabled: root.opened && panel.entered && loader.item?.connectivityPanel === true
                        NumberAnimation { duration: ShellMotion.duration(150); easing.type: Easing.OutCubic }
                    }
                    z:      1
                    radius:      10
                    color:MenuBarMetrics.menuFill;border.width:1;border.color:MenuBarMetrics.menuBorder
                    // Padding and inactive rows belong to the menu; only a click outside closes it.
                    MouseArea { anchors.fill:parent; z:-1; acceptedButtons:Qt.AllButtons }
                        RectangularShadow { visible:!root.glassEnabled; anchors.fill:parent; z:-1; radius:parent.radius; blur:22; offset.y:6; color:'#59000000' }


                    opacity:         (root.opened && panel.entered) ? 1 : 0
                    scale:1
                    transformOrigin: Item.Top
                    Behavior on opacity { NumberAnimation { duration:ShellMotion.duration(160); easing.type:root.opened ? Easing.OutCubic:Easing.InQuad; onRunningChanged:{root.animating=running;if(!running && !root.opened)root.closingAnimation=false} } }
                    

                    Binding {
                        target:   loader.item
                        property: "parent"
                        value:    menuContainer
                    }
                    Binding {
                        target:   loader.item
                        property: "width"
                        value:    menuContainer.width
                    }
                }

                
            }
        }
    }
}
