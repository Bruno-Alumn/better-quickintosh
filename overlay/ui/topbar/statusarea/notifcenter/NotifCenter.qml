import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import "NotificationGrid.js" as GridSlots
import qs.services as RenderPolicy
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Services.Notifications
import qs.components.glass
import qs.components
import qs.services
import qs.ui.topbar.statusarea
import qs.ui.topbar.statusarea.notifcenter
import qs.ui.widgets

Scope {
    id: root

    property bool opened: false
    property bool warmed: false
    Timer { interval: 1100; running: RenderingState.prewarm; onTriggered: root.warmed = true }
    property var  notifServer: null
    signal closing()

    onOpenedChanged: {
        NotifService.centerOpened = root.opened
        if (!root.opened) {
            if (WidgetState.galleryZone === "notifCenter") WidgetState.closeGallery()
            if (WidgetState.editingZone === "notifCenter" && WidgetState.editingId) {
                WidgetState.flushConfiguration()
                WidgetState.editingId = ""
            }
        }
    }
    Connections{target:NotifService;function onNotificationActivated(){if(root.opened)root.closing()}}

    readonly property var displayScreen:panelScreen.screen
    FocusedScreen { id: panelScreen; held: presence.present }
    readonly property int panelWidth:   Math.min(296,(root.displayScreen?.width || 1920)-32)
    readonly property int panelMarginR: 12
    readonly property int topOffset: MenuBarMetrics.panelTop

    Presence {
        id: presence
        wanted: root.opened
        exitDuration: ShellMotion.exit(.6)
    }

    Loader {
        active: !Startup.Gate.pending && (root.warmed || presence.present)
        asynchronous: !root.opened
        sourceComponent: Component {
            PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

                id: ncWin
                Connections {
                    target: root
                    function onOpenedChanged() {
                        if (!root.opened) {
                            _widgetFlow.finish(false)
                            _widgetMenu.close()
                            notificationScroll.cancelFlick()
                        } else notificationScroll.contentY = 0
                    }
                }
                visible: presence.present

                screen:root.displayScreen
                // Its monitor was unplugged: without this the panel still counts as open.
                onClosed: if (root.opened) root.closing()

                WlrLayershell.namespace:     "quickshell:notifcenter"
                WlrLayershell.keyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
                WlrLayershell.layer:         WlrLayer.Overlay
                color:         "transparent"
                exclusiveZone: -1
                anchors { top: true; right: true; bottom: true; left: true }

                mask: !root.opened ? emptyMask : WidgetState.galleryZone === "notifCenter" ? galleryMask : menubarPassMask
                Region{id:menubarPassMask;x:0;y:32;width:ncWin.width;height:Math.max(0,ncWin.height-32)}
                Region { id: emptyMask }

                Region {
                    id: galleryMask
                    x:panel.x-10;y:panel.y;width:panel.width+10;height:panel.height
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: padActivate()
function padActivate() { root.closing() }

                }

                Item {
                    id: panel

PadUI.ControllerScope {
        area: "notifications"
        scope: panel
        priority: 54
        active: root.opened && ncWin.visible
        onDismissed: { root.closing() }
        
    }
                    readonly property bool themed: true
                visible: presence.present
                    width:  root.panelWidth
                    anchors.top:         parent.top
                    anchors.right:       parent.right
                    anchors.bottom:      parent.bottom
                    anchors.topMargin:   root.topOffset
                    anchors.rightMargin: root.panelMarginR

                    readonly property bool vis: root.opened

                    transform: Translate {
                        x: panel.vis ? 0 : root.panelWidth + root.panelMarginR
                        Behavior on x {
                            NumberAnimation {
                                duration: panel.vis ? ShellMotion.enter(.6):ShellMotion.exit(.55)
                                easing.type: panel.vis ? Easing.OutCubic:Easing.InOutCubic
                            }
                        }
                    }
                    opacity: panel.vis ? 1 : 0
                    Behavior on opacity {
                        NumberAnimation { duration: panel.vis ? ShellMotion.enter(.6):ShellMotion.exit(.55); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                    }

                    Keys.onEscapePressed:root.closing()
                    focus:root.opened
                    // A sent reply destroys the focused field; without this Esc goes nowhere.
                    function reclaimFocus() {
                        const w = panel.Window.window
                        if (root.opened && w && (!w.activeFocusItem || w.activeFocusItem === w.contentItem))
                            panel.forceActiveFocus()
                    }
                    Window.onActiveFocusItemChanged: Qt.callLater(panel.reclaimFocus)
                    MouseArea {
                        anchors.fill: parent
                        propagateComposedEvents: false
                        onPressed: panel.forceActiveFocus()
                        onClicked: function(e) { e.accepted = true }
                    }

                    DropArea {
                        anchors.fill: parent
                        keys: ["text/plain"]

                        function parse(drag) {
                            if (!drag.hasText || drag.text.indexOf("widget:") !== 0) return null
                            var parts = drag.text.split(":")
                            return { type: parts[1], size: parts[2], variant: parts[3] || "", theme: parts[4] || "glass" }
                        }

                        onEntered: function(drag) {
                            drag.accepted = WidgetState.galleryZone === "notifCenter" && parse(drag) !== null
                        }
                        onDropped: function(drop) {
                            var spec = parse(drop)
                            if (!spec) return
                            drop.accept(Qt.CopyAction)
                            const slot=_widgetFlow.slotAt(_widgetFlow.mapFromItem(this,drop.x,drop.y))
                            const before=_widgetFlow.positioned
                            WidgetState.addWidget("notifCenter", spec.type, spec.size, spec.variant, spec.theme)
                            const list=WidgetState.listOf("notifCenter")
                            if(slot>=0 && list.length===before.length+1){
                                const next=before.concat([list[list.length-1]])
                                _widgetFlow.save(next,_widgetFlow.arrange(next,before.length,slot))
                            }
                        }
                    }

                    Flickable {
                        id:notificationScroll
                        readonly property int gutter: 10
                        readonly property real cardWidth: width-gutter
                        anchors.fill: parent
                        anchors.leftMargin: -gutter
                        anchors.rightMargin: 0
                        contentWidth:  width
                        contentHeight: _col.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical:ScrollBar{
                            objectName:"notification-widget-scrollbar"
                            parent:panel;x:panel.width-width;y:0;height:notificationScroll.height;z:20
                            policy:ScrollBar.AsNeeded
                            id:notificationBar;hoverEnabled:true;width:10;padding:0;minimumSize:0.08
                            contentItem:Item{implicitWidth:10
                                Rectangle{anchors.right:parent.right;anchors.verticalCenter:parent.verticalCenter;width:notificationBar.hovered || notificationBar.pressed ? 7:4;height:parent.height;radius:width/2;color:Theme.scrollbar;opacity:notificationBar.active || notificationBar.hovered || notificationBar.pressed ? .75:0
                                    Behavior on width{NumberAnimation{duration:ShellMotion.effects(.6)}}
                                    Behavior on opacity{NumberAnimation{duration:ShellMotion.effects(.6)}}
                                }
                            }
                        }

                        ColumnLayout {
                            id: _col
                            x: notificationScroll.gutter
                            width: notificationScroll.cardWidth
                            spacing: 8

                            ColumnLayout {
                                id: _notifsBlock
                                Layout.fillWidth: true
                                visible: NotifService.trackedCount > 0
                                spacing: 8

                                SequentialAnimation {
                                    id: _clearAnim
                                    NumberAnimation { target: _notifsBlock; property: "opacity"; to: 0; duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                                    ScriptAction { script: NotifService.dismissAll() }
                                    PauseAnimation { duration: 20 }
                                    NumberAnimation { target: _notifsBlock; property: "opacity"; to: 1; duration:RenderPolicy.ShellMotion.duration(1) }
                                }

                                Repeater {
                                    model: NotifService.systemGroupModel
                                    delegate: NotifStack {
                                        viewportTop:notificationScroll.contentY-y
                                        viewportHeight:notificationScroll.height
                                        Layout.fillWidth: true
                                        Layout.topMargin: index === 0 ? 8 : 0
                                        required property string groupName
                                        required property int index
                                        appName:groupName
                                        items:(NotifService.systemGroupsList.find(group=>group.appName===groupName)?.items || [])
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.topMargin:   8
                                    Layout.leftMargin:  2
                                    Layout.rightMargin: 2
                                    visible: NotifService.trackedCount > 0

                                    EditPillGlass {
                                        Layout.preferredWidth: _ncHeaderLabel.implicitWidth + 20
                                        Layout.preferredHeight: 24
                                        height: 24
                                        radius: 12
                                        backdrop: notificationBackdrop

                                        Text {
                                            id: _ncHeaderLabel
                                            anchors.centerIn: parent
                                            text: I18n.tr("Notification Center")
                                            font.pixelSize: 12
                                            font.weight: Font.DemiBold
                                            font.family: "SF Pro Text"
                                            color: Theme.ink(parent, false)
                                            renderType: Text.NativeRendering
                                        }
                                    }

                                    Item { Layout.fillWidth: true }

                                    BoxGlass {
                                        Layout.preferredWidth: 24
                                        Layout.preferredHeight: 24
                                        radius: 12
                                        color: "transparent"
                                        light: "transparent"
                                        rimStrength: 1
                                        backdrop: notificationBackdrop

                                        NotifControl {
                                            anchors.centerIn: parent
                                            objectName: "notification-clear-all"
                                            closeIconOpacity: 1
                                            visible: NotifService.trackedCount > 0
                                            Accessible.name: I18n.tr("Clear All")
                                            onClicked: _clearAnim.start()
                                        }
                                    }
                                }

                                Repeater {
                                    model: NotifService.appGroupModel
                                    delegate: NotifStack {
                                        viewportTop:notificationScroll.contentY-y
                                        viewportHeight:notificationScroll.height
                                        Layout.fillWidth: true
                                        required property string groupName
                                        required property int index
                                        appName:groupName
                                        items:(NotifService.appGroupsList.find(group=>group.appName===groupName)?.items || [])
                                    }
                                }

                                Item {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 10
                                    visible: NotifService.trackedCount > 0
                                }
                            }

                            Item {
                                id: _widgetFlow
                                Layout.fillWidth:true
                                Layout.preferredHeight:Math.max(0,rows*step-spacing)
                                readonly property real spacing: WidgetState.gap*notificationScroll.cardWidth/WidgetState.sizeOf("m").w

                                                                readonly property bool editing:WidgetState.galleryZone==="notifCenter"
                                readonly property real step:(width+spacing)/2
                                readonly property var entries:WidgetState.notifCenter
                                readonly property var grid:arrange(entries,-1,0)
                                readonly property var positioned:entries.map((w,i)=>Object.assign({},w,{gridSlot:grid.positions[i]}))
                                readonly property var preview:held && destination>=0 ? arrange(positioned,held.index,destination):grid
                                readonly property int rows:Math.max(grid.rows+(editing ? 1:0),preview.rows)
                                property var held:null
                                property int destination:-1
                                function arrange(list,index,slot){
                                    return GridSlots.layout(list,w=>WidgetState.sizeOf(w),WidgetState.cell,WidgetState.gap,index,slot)
                                }
                                function point(slot){return Qt.point((slot%2)*step,Math.floor(slot/2)*step)}
                                function slotAt(p){
                                    if(p.x<0 || p.x>width || p.y<0 || p.y>=height)return -1
                                    return Math.floor(p.y/step)*2+(p.x>=width/2 ? 1:0)
                                }
                                function save(list,layout){
                                    const result=list.map((w,i)=>Object.assign({},w,{gridSlot:layout.positions[i]}))
                                    result.sort((a,b)=>a.gridSlot-b.gridSlot)
                                    WidgetState.setList("notifCenter",result)
                                }
                                function finish(commit){
                                    const changed=commit && held && destination>=0 && preview.positions[held.index]!==grid.positions[held.index]
                                    const result=preview
                                    held=null
                                    destination=-1
                                    if(changed)save(entries,result)
                                }
                                function track(){
                                    if(!held)return
                                    const p=held.pointer
                                    destination=p.y<0 || p.y>notificationScroll.height ? -1:slotAt(mapFromItem(notificationScroll,p.x,p.y))
                                }
                                onEditingChanged:if(!editing)finish(false)
                                Repeater {
                                    model:_widgetFlow.editing ? _widgetFlow.rows*2:0
                                    delegate:Rectangle {
                                        required property int index
                                        x:_widgetFlow.point(index).x
                                        y:_widgetFlow.point(index).y
                                        width:_widgetFlow.step-_widgetFlow.spacing
                                        height:width
                                        radius:22
                                        color:Theme.isLight ? Qt.rgba(0,0,0,0.08):"#26ffffff"
                                        border.width:1
                                        border.color:Theme.isLight ? Qt.rgba(0,0,0,0.14):"#20ffffff"
                                        visible:!_widgetFlow.preview.used[index]
                                    }
                                }
                                Timer {
                                    interval:16;repeat:true;running:!!_widgetFlow.held
                                    onTriggered:{
                                        const y=_widgetFlow.held.pointer.y,view=notificationScroll
                                        const step=y<32 ? -6:y>view.height-32 ? 6:0
                                        if(step)view.contentY=Math.max(0,Math.min(view.contentHeight-view.height,view.contentY+step))
                                        _widgetFlow.track()
                                    }
                                }
                                Shortcut{sequence:"Escape";enabled:!!_widgetFlow.held;onActivated:_widgetFlow.finish(false)}
Repeater { id:slots

                                    model: WidgetState.notifCenter

                                    delegate: Item {
                                        id: _wslot

function padContext(){
            _widgetMenu.target=modelData.id
            const p=mapToItem(_widgetMenu,width/2,height/2)
            _widgetMenu.openAt(p.x,p.y,WidgetState.menuEntries("notifCenter",modelData))
        }
                                        required property var modelData
                                        readonly property var dims: WidgetState.sizeOf(_wslot.modelData)
                                        readonly property real widgetScale:Math.min(notificationScroll.cardWidth/WidgetState.sizeOf("m").w,notificationScroll.cardWidth/Math.max(1,_wslot.dims.w))
                                        width: _wslot.dims.w*_wslot.widgetScale
                                        height: _wslot.dims.h*_wslot.widgetScale

                                                                                required property int index
                                        property point pointer
                                        property point offset
                                        readonly property bool lifted:_widgetFlow.held===_wslot
                                        readonly property point origin:_widgetFlow.point(_widgetFlow.grid.positions[index] ?? 0)
                                        x:origin.x
                                        y:origin.y
                                        readonly property var preview:_widgetFlow.point(_widgetFlow.preview.positions[index] ?? 0)
                                        z:lifted ? 10:0
                                        Component.onDestruction:if(lifted)_widgetFlow.finish(false)
                                        Rectangle{
                                            width:parent.width;height:parent.height;radius:22
                                            x:_wslot.preview ? _wslot.preview.x-parent.x:0
                                            y:_wslot.preview ? _wslot.preview.y-parent.y:0
                                            color:Theme.isLight ? Qt.rgba(0,0,0,0.14):"#40ffffff"
                                            border.width:1
                                            border.color:Theme.isLight ? Qt.rgba(0,0,0,0.30):"#80ffffff"
                                            opacity:_wslot.lifted && _widgetFlow.destination>=0 ? 1:0
                                            Behavior on opacity{NumberAnimation{duration:ShellMotion.fade()}}
                                        }
                                        DragHandler{
                                            id:moveWidget
                                            enabled: !removeHit.pressed
                                            target:null
                                            acceptedButtons:Qt.LeftButton
                                            acceptedDevices:PointerDevice.Mouse | PointerDevice.TouchPad
                                            function updatePoint(){
                                                _wslot.pointer=notificationScroll.mapFromItem(null,centroid.scenePosition.x,centroid.scenePosition.y)
                                            }
                                            onCentroidChanged:if(active)updatePoint()
                                            onActiveChanged:{
                                                if(active){
                                                    notificationScroll.cancelFlick()
                                                    updatePoint()
                                                    _wslot.offset=_wslot.mapFromItem(null,centroid.scenePressPosition.x,centroid.scenePressPosition.y)
                                                    _widgetFlow.held=_wslot
                                                    _widgetFlow.track()
                                                }else if(_wslot.lifted){
                                                    _widgetFlow.track()
                                                    _widgetFlow.finish(true)
                                                }
                                            }
                                            onCanceled:if(_wslot.lifted)_widgetFlow.finish(false)
                                        }
                                        WidgetView {
                                            width:parent.width;height:parent.height
                                            clip:true
                                            x:_wslot.lifted ? _wslot.pointer.x-_wslot.offset.x-parent.x:(_wslot.preview ? _wslot.preview.x-parent.x:0)
                                            y:_wslot.lifted ? _wslot.pointer.y-_wslot.offset.y+notificationScroll.contentY-parent.y-_widgetFlow.y:(_wslot.preview ? _wslot.preview.y-parent.y:0)
                                            Behavior on x { enabled:!_wslot.lifted; NumberAnimation{duration:ShellMotion.spatial();easing.type:Easing.BezierSpline;easing.bezierCurve:ShellMotion.spatialCurve} }
                                            Behavior on y { enabled:!_wslot.lifted; NumberAnimation{duration:ShellMotion.spatial();easing.type:Easing.BezierSpline;easing.bezierCurve:ShellMotion.spatialCurve} }
                                            scale:_wslot.lifted ? 1.025:1
                                            Behavior on scale{NumberAnimation{duration:ShellMotion.spatial();easing.type:Easing.BezierSpline;easing.bezierCurve:ShellMotion.spatialCurve}}
                                            widgetData:_wslot.modelData
                                        }
                                        // Keep the hit target independent of the widget's own input handlers.
                                        Item {
                                            id: removeTarget
                                            x: -10; y: -10
                                            width: 40
                                            height: 40
                                            z: 101
                                            visible: WidgetState.galleryZone === "notifCenter" && !_widgetFlow.held
                                            function removeItem() {
                                                WidgetState.removeWidget("notifCenter", _wslot.modelData.id)
                                            }
                                            GalleryAddBadge {
                                                removeOnly: true
                                                anchors.leftMargin: 4
                                                anchors.topMargin: 4
                                                color: Theme.popup("#e0303034")
                                                border.width: 1
                                                border.color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.16) : "#50ffffff"
                                                scale: removeHit.pressed ? 0.9 : 1
                                                added: true
                                                hovered: false
                                                onActivated: removeTarget.removeItem()
                                            }
                                            MouseArea {
                                                id: removeHit
                                                anchors.fill: parent
                                                z: 102
                                                preventStealing: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: padActivate()
function padActivate() { removeTarget.removeItem() }

                                            }
                                        }


                                        MouseArea {
                                            anchors.fill: parent
                                            acceptedButtons: Qt.RightButton
                                            onPressed: function(mouse) {
                                                _widgetMenu.target = _wslot.modelData.id
                                                var p = mapToItem(_widgetMenu, mouse.x, mouse.y)
                                                _widgetMenu.openAt(p.x, p.y, WidgetState.menuEntries("notifCenter", _wslot.modelData))
                                            }
                                        }
                                    }
                                }
                            }

                            Item {
                                Layout.fillWidth: true
                                Layout.topMargin: 10
                                Layout.preferredHeight: 28

                                EditPillGlass {
                                    anchors.centerIn: parent
                                    width: _editLabel.implicitWidth + 28
                                    backdrop: notificationBackdrop

                                    Text {
                                        id: _editLabel
                                        anchors.centerIn: parent
                                        text: I18n.tr("Edit Widgets…")
                                        color: Theme.ink(parent, false)
                                        font.pixelSize: 12
                                        font.weight: Font.Medium
                                        font.family: "SF Pro Text"
                                        renderType: Text.NativeRendering
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: padActivate()
function padActivate() { WidgetState.openGallery("notifCenter") }

                                    }
                                }
                            }

                            Item {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 10
                            }
                        }
                    }
                }

                WidgetContextMenu {
                    id: _widgetMenu

                    property string target: ""

                    onChosen: function(action) {
                        WidgetState.applyAction("notifCenter", _widgetMenu.target, action)
                    }
                }

                GlassBackdrop { id: notificationBackdrop; element: "notifcenter"; gateEnabled:false;preload:true;hostWindow:ncWin;warmItem:panel;preparationRegion:Qt.rect(screenSize.width-root.panelWidth-root.panelMarginR,root.topOffset,root.panelWidth,screenSize.height-root.topOffset);presentationActive:presence.present }
            }
        }
    }
}
