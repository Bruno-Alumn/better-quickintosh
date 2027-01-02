import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import Quickshell
import Quickshell.Wayland
import QtQuick
import qs.components.glass
import qs.components
import qs.services
import qs.ui.topbar.statusarea

Scope {
    id: root
    property bool animating:false
    property bool closingAnimation:false
    Connections{target:root;function onOpenedChanged(){
        if(root.opened){root.closingAnimation=false;return}
        root.closingAnimation=presence.present && ShellMotion.duration(160)>0
        Qt.callLater(function(){if(!root.opened && !root.animating)root.closingAnimation=false})
    }}
    property bool opened: false
    property bool warmed: false
    Timer { interval: 400; running: RenderingState.prewarm; onTriggered: root.warmed = true }
    signal closeRequested()
    signal stepRequested(int direction)
    signal openAbout()
    signal lockRequested()
    signal powerRequested(string action)

    Presence { id: presence; wanted: root.opened || root.closingAnimation; exitDuration:0 }
    FocusedScreen { id: panelScreen; held: presence.present }

    Loader {
        active: !Startup.Gate.pending && (root.warmed || presence.present)
        asynchronous: !root.opened
        sourceComponent: Component {
            PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

                id: panel
                screen: panelScreen.screen
                onClosed: if (root.opened) root.closeRequested()
                BackgroundEffect.blurRegion:Region{item:MenuBarMetrics.blurMenus ? appleMenu:null;radius:12}
                visible: presence.present
                mask: Region {x:0;y:32;width:panel.width;height:root.opened ? Math.max(0,panel.height-32):0}
                property bool entered: false
                Component.onCompleted: panel.entered = true

                anchors {
                    top: true
                    left: true
                    right: true
                }
                implicitHeight: screen ? screen.height : 0
                color: "transparent"
                exclusiveZone: -1
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.namespace: "quickshell:applemenu"
                WlrLayershell.keyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

                MouseArea {
                    anchors.fill: parent
                    z: 0
                    onClicked: root.closeRequested()
                }

                AppleMenu {
                    id: appleMenu

PadUI.ControllerScope {
        area: "system"
        scope: appleMenu
        priority: 60
        active: root.opened
        onDismissed: { root.closeRequested() }
        wrap:true
    }
                    onTransitioningChanged:{root.animating=appleMenu.transitioning;if(!root.animating && !root.opened)root.closingAnimation=false}
                    x: 12
                    y: MenuBarMetrics.panelTop
                    z: 1
                    focus: true
                    Keys.onPressed: event => appleMenu.keyPressed(event)
                    onStepRequested: direction => root.stepRequested(direction)
                    opened: root.opened && panel.entered
                    onCloseRequested: root.closeRequested()
                    onOpenAbout: root.openAbout()
                    onLockRequested: root.lockRequested()
                    onPowerRequested: function(action) { root.powerRequested(action) }
                }

                GlassBackdrop { element: "menus";preload:true;hostWindow:panel;warmItem:appleMenu;preparationRegion:Qt.rect(12,MenuBarMetrics.panelTop,appleMenu.width,appleMenu.height);presentationActive:presence.present }
            }
        }
    }
}
