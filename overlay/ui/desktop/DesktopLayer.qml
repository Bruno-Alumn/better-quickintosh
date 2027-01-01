import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services
import qs.ui.widgets
import qs.components.glass
import qs.file_drag
import "DesktopGrid.js" as Grid

Scope {
    id: root
    Connections {
        target: WorkspaceWatcher
        function onChanged() {
            if (WidgetState.galleryZone === "desktop" || WidgetState.resizingId !== "") {
                if (WidgetState.editingZone === "desktop") WidgetState.editingId = ""
                WidgetState.closeGallery()
            }
        }
    }
    Component.onCompleted:{KeepAwake.claimOwner(root);ShelfState.claimStatistics(root)}
    Component.onDestruction:{KeepAwake.releaseOwner(root);ShelfState.releaseStatistics(root)}

    // Get Info. On the desktop itself a window in the middle of the display was over it.
    // The keyboard stays with the desktop, where Escape and any click close it. Only the card takes the
    // pointer: when a layer under the pointer goes away, Hyprland gives the keyboard to the window behind.
    PanelWindow {
        visible: DesktopFiles.infoTarget !== null
        screen: Grid.homeScreen(Quickshell.screens)
        WlrLayershell.namespace: "quickshell:desktop-info"
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        anchors { top: true; right: true; bottom: true; left: true }
        mask: Region { item: info.children[1] } // its Rectangle
        DesktopInfoCard { id: info }
    }

    PanelWindow {
    visible: !Startup.Gate.pending

        id: win
        Shortcut{sequence:"Escape";context:Qt.ApplicationShortcut;enabled:WidgetState.resizingId!=="";onActivated:WidgetState.resizingId=""}
        Shortcut{sequence:"Escape";enabled:DesktopFiles.infoTarget!==null && WidgetState.resizingId==="";onActivated:DesktopFiles.infoTarget=null}
        Shortcut{sequence:"Escape";enabled:menu.visible;onActivated:menu.close()}
        mask: DesktopInputMask {output:win.screen}

        screen: Grid.homeScreen(Quickshell.screens)
        onScreenChanged: hitboxSyncTimer.restart()

        WlrLayershell.namespace: "quickshell:desktop"
        WlrLayershell.layer:GameMode.enabled ? WlrLayer.Bottom:WidgetState.resizingId!=="" || WidgetState.galleryZone==="desktop" ? WlrLayer.Top:WlrLayer.Bottom
        WlrLayershell.keyboardFocus:GameMode.enabled ? WlrKeyboardFocus.None: QuickLookState.returnToDesktop || WidgetState.resizingId!=="" ? WlrKeyboardFocus.Exclusive : DesktopFiles.renaming !== "" || WidgetState.typing || taking.running || menu.visible ? WlrKeyboardFocus.Exclusive : DesktopFiles.desktopFocused ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
        // Hyprland gives the keyboard to whatever takes it under the pointer. The desktop only does once
        // it was clicked: the pointer on its way over the wallpaper took it from the window being typed
        // in, and Delete then put the selected files in the Trash. From None it has to be taken.
        // When its menu goes away, which has the keyboard, Hyprland focuses the window behind. Not while
        // another layer has the keyboard for itself: this one, as long as the menu is open.
        // Never while a button is down: Hyprland lets go of the buttons for a layer that takes the keyboard,
        // so that no file could be dragged and no band drawn.
        // Until it has it: a busy shell may show a frame only after a fixed time is over.
        // "active" may be left over from before a window opened, which has the keyboard now. Hyprland hears that
        // it is asked for with the next frame, so then two of them have to be out before "active" counts.
        Timer {
            id: taking
            property int tries: 0
            property int frames: 0
            property bool leftOver: false
            interval: 120
            repeat: true
            onTriggered: look(stage.Window.active)
            function begin() { tries = 0; frames = 0; leftOver = stage.Window.active; restart(); draw() }
            function look(active) {
                if (!active) leftOver = false
                if (active && (!leftOver || frames >= 2) || ++tries >= 8) stop()
                else if (leftOver) draw()
            }
            function draw() { if (stage.Window.window) stage.Window.window.update() }
        }
        Connections {
            target: stage.Window.window
            enabled: taking.running
            function onFrameSwapped() { taking.frames++ }
        }
        Binding { target: DesktopFiles; property: "taking"; value: win.wanted || taking.running }
        // The gallery gives way to the menu, and takes the keyboard again when it closes.
        Binding { target: WidgetState; property: "desktopMenuOpen"; value: menu.visible }
        readonly property bool held: stage.held || FileDragState.busy
        property bool wanted: false
        function take() {
            if (WidgetState.galleryZone !== "") return // it has the keyboard, for its search and for Escape
            if (win.held) win.wanted = true
            else taking.begin()
        }
        onHeldChanged: {
            if (win.held || !win.wanted) return
            win.wanted = false
            if (DesktopFiles.desktopFocused) taking.begin()
        }
        Connections {
            target: menu
            function onVisibleChanged() { if (!menu.visible && DesktopFiles.desktopFocused) win.take() }
        }
        Connections {
            target: DesktopFiles
            function onDesktopFocusedChanged() {
                if (!DesktopFiles.desktopFocused) { taking.stop(); DesktopFiles.infoTarget = null }
                else if (Hyprland.activeToplevel) win.take()
            }
        }
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        anchors { top: true; right: true; bottom: true; left: true }

        IdleInhibitor {
            window: win
            enabled: KeepAwake.enabled || KeepAwake.active === true
        }

        GlassBackdrop {
            visible:!GameMode.enabled
            id:desktopWidgetBackdrop; element:"widgets"
            needed:WidgetState.desktop.length>0 || WidgetState.galleryZone!=="" || WidgetState.galleryDrag!==null || WidgetState.resizingId!==""
            Component.onCompleted:WidgetState.desktopBackdrop=desktopWidgetBackdrop
            Component.onDestruction:if(WidgetState.desktopBackdrop===desktopWidgetBackdrop)WidgetState.desktopBackdrop=null
            captureWindows: false
            gateEnabled: false
            showDesktopWidgets: false
        }

        // Where a click does not mean the empty desktop, for Reveal Desktop.
        FileView {
            id: desktopHitboxesFile
            path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickintosh-desktop-hitboxes.tsv"
        }
        Timer {
            id: hitboxSyncTimer
            interval: 80
            onTriggered: win.writeDesktopHitboxes()
        }
        function writeDesktopHitboxes() {
            // The boxes are relative to this display. Readers skip lines they do not know.
            const lines = ["monitor\t" + (win.screen ? win.screen.name : "")]
            // Hyprland's units: ours are larger by the Shell Scale of Settings.
            const scale = Number(Quickshell.env("QT_SCALE_FACTOR")) || 1
            const add = (x, y, w, h) => lines.push([Math.floor(x * scale), Math.floor(y * scale), Math.ceil(w * scale), Math.ceil(h * scale)].join("\t"))
            // While the widget gallery, a resize or the file information is up, all of it is taken.
            if (WidgetState.galleryZone === "desktop" || WidgetState.resizingId !== "" || DesktopFiles.infoTarget !== null)
                add(0, 0, win.width || 4096, win.height || 4096)
            else {
                if (WidgetState.iconsShown) for (const icon of DesktopFiles.layout) add(icon.x, icon.y, icon.w, icon.h)
                for (const r of stage.widgetRects()) add(stage.x + r.x, stage.y + r.y, r.w, r.h)
            }
            desktopHitboxesFile.setText(lines.join("\n") + "\n")
        }
        Connections {
            target: WidgetState
            function onDesktopChanged() { hitboxSyncTimer.restart() }
            function onShowDesktopWidgetsChanged() { hitboxSyncTimer.restart() }
            function onIconsShownChanged() { hitboxSyncTimer.restart() }
            function onGalleryZoneChanged() { hitboxSyncTimer.restart() }
            function onResizingIdChanged() { hitboxSyncTimer.restart() }
        }
        Connections {
            target: DesktopFiles
            function onLayoutChanged() { hitboxSyncTimer.restart() }
            function onInfoTargetChanged() { hitboxSyncTimer.restart() }
        }

        DesktopIconGrid {
            id: stage
            contextMenu: menu
            // Also without a window: the keyboard was nobody's after a click on the desktop.
            onPressed: { DesktopFiles.clicked = true; win.take(); DesktopFiles.infoTarget = null }
            anchors.fill: parent
            anchors.topMargin: WidgetState.desktopOffsetY
            anchors.leftMargin: WidgetState.desktopOffsetX
            anchors.rightMargin: 4
            anchors.bottomMargin: 0

            PadUI.ControllerScope {
                area: "widgets"
                scope: stage
                priority: 11
                active: win.visible && PadServices.Controllers.desktopArea==="widgets"
                onDismissed: { PadServices.Controllers.desktopArea="" }
                handler:code=>{if(code===6){WidgetState.openGallery("desktop");return true}return false}
            }

            Repeater {
                model: ScriptModel {
                    values: WidgetState.desktop
                    objectProp: "id"
                }

                delegate: DesktopWidgetSlot {
                    area: stage
                    contextMenu: menu
                }
            }

            Rectangle {
                id: dropGuide
                property var shape: null
                property real gx: 0
                property real gy: 0
                property bool active: false
                x: dropGuide.gx
                y: dropGuide.gy
                width: dropGuide.shape ? dropGuide.shape.w : 0
                height: dropGuide.shape ? dropGuide.shape.h : 0
                radius: 22
                color: Qt.rgba(Theme.accent.r,Theme.accent.g,Theme.accent.b,0.18)
                border.width: 2
                border.color: Qt.rgba(Theme.accent.r,Theme.accent.g,Theme.accent.b,0.75)
                opacity: dropGuide.active ? 1 : 0
                visible: opacity > 0
                Behavior on x {
                    enabled: dropGuide.opacity > 0.5
                    NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                }
                Behavior on y {
                    enabled: dropGuide.opacity > 0.5
                    NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                }
                Behavior on opacity {
                    NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                }
            }

            Item{
                readonly property var dragSpec:WidgetState.galleryDrag
                readonly property var target:dragSpec ? WidgetState.snap(dragSpec,dragSpec.x-WidgetState.desktopSize(dragSpec).w/2,dragSpec.y-WidgetState.desktopSize(dragSpec).h/2,!!dragSpec.free):null
                visible:!!dragSpec && dragSpec.outside && dragSpec.screen===win.screen.name
                x:target ? target.x:0
                y:target ? target.y:0
                width:dragSpec ? WidgetState.desktopSize(dragSpec).w:0;height:dragSpec ? WidgetState.desktopSize(dragSpec).h:0
                opacity:.65;z:500
                WidgetView{anchors.fill:parent;visible:!!parent.dragSpec;widgetData:parent.dragSpec || ({type:'personalclock',size:'s',theme:'transparent'})}
            }
            DropArea {
                anchors.fill: parent
                keys: ["text/plain"]

                function parse(drag) {
                    if (!drag.hasText || drag.text.indexOf("widget:") !== 0) return null
                    var parts = drag.text.split(":")
                    return { type: parts[1], size: parts[2], variant: parts[3] || "", theme: parts[4] || "glass" }
                }

                function track(drag) {
                    var spec = parse(drag)
                    if (!spec) return
                    var d = WidgetState.desktopSize(spec)
                    var p = WidgetState.snap(spec, drag.x - d.w / 2, drag.y - d.h / 2)
                    dropGuide.shape = d
                    dropGuide.gx = p.x
                    dropGuide.gy = p.y
                    dropGuide.active = true
                }

                onEntered: function(drag) {
                    drag.accepted = WidgetState.galleryZone === "desktop" && parse(drag) !== null
                    if (drag.accepted) track(drag)
                }
                onPositionChanged: function(drag) { track(drag) }
                onExited: dropGuide.active = false
                onDropped: function(drop) {
                    var spec = parse(drop)
                    dropGuide.active = false
                    if (!spec) return
                    drop.accept(Qt.CopyAction)
                    WidgetState.addWidgetAt("desktop", spec.type, spec.size, spec.variant, dropGuide.gx, dropGuide.gy, spec.theme)
                }
            }
        }

        WidgetContextMenu {
            id: menu

            property var target: ({ kind: "desktop" })
            function show(target, item, x, y, entries) {
                menu.target = target
                const p = item.mapToItem(menu, x, y)
                menu.openAt(p.x, p.y, entries)
            }

            onChosen: function(action) {
                if (menu.target.kind === "widget") {
                    const id=menu.target.id
                    Qt.callLater(function(){
                        if(!WidgetState.entryOf("desktop",id))return
                        DesktopFiles.desktopFocused=true
                        WidgetState.applyAction("desktop",id,action)
                    })
                }
                else DesktopFiles.handle(action, menu.target)
            }
        }
    }
}
