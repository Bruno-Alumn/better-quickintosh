import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import Quickshell
import Quickshell.Wayland
import QtQuick
import qs.ui.topbar.menubar.globalmenu.data
import QtQuick.Layouts
import QtQuick.VectorImage
import QtQuick.Effects
import qs.components.glass
import qs.components
import qs.ui.topbar.menubar.globalmenu
import qs.services
import "AppMenu.js" as AppMenu

Scope {
    id: root
    readonly property var actionImages: ({"New Finder Window": "open_in_new.png", "New Window": "open_in_new.png", "New Terminal Window": "open_in_new.png", "Open": "open_in_new.png", "Open File": "open_in_new.png", "New Folder": "create_new_folder.png", "Add Folder to Workspace": "create_new_folder.png", "New Tab": "tab.png", "Close Window": "close.png", "Close Folder": "close.png", "Clear": "close.png", "Get Info": "info.png", "About": "info.png", "About Quickintosh": "info.png", "Show Release Notes": "info.png", "Rename": "mode_edit.png", "Copy": "content_copy.png", "Copy Result": "content_copy.png", "Duplicate": "content_copy.png", "Duplicate Selection": "content_copy.png", "Duplicate Workspace": "content_copy.png", "Quick Look": "visibility.png", "Show Hidden Files": "visibility.png", "Move to Trash": "delete.png", "Trash": "delete.png", "Remove All Breakpoints": "delete.png", "Undo": "undo.png", "Revert File": "undo.png", "Redo": "redo.png", "Cut": "content_cut.png", "Paste": "content_paste.png", "Select All": "select_all.png", "As Icons": "apps.png", "As List": "view_list.png", "Zoom In": "zoom_in.png", "Zoom Out": "zoom_out.png", "Actual Size": "aspect_ratio.png", "Zoom": "aspect_ratio.png", "Reload": "refresh.png", "Restart Running Task": "refresh.png", "Clean Up": "cleaning_services.png", "Show View Options": "tune.png", "Preferences": "tune.png", "Open Configurations": "tune.png", "Configure Tasks": "tune.png", "Configure Default Build Task": "tune.png", "Back": "arrow_back.png", "Previous Tab": "arrow_back.png", "Forward": "arrow_forward.png", "Next Tab": "arrow_forward.png", "Enclosing Folder": "arrow_upward.png", "Home": "home.png", "Welcome": "home.png", "Desktop": "desktop_mac.png", "Desktop & Dock Settings": "desktop_mac.png", "Go to Folder": "folder.png", "Open Folder": "folder.png", "Open Workspace from File": "folder.png", "Documents": "description.png", "Documentation": "description.png", "View License": "description.png", "Math Notes": "description.png", "Downloads": "file_download.png", "Install Additional Debuggers": "file_download.png", "Pictures": "image.png", "Music": "music_note.png", "Videos": "movie.png", "Video Tutorials": "movie.png", "Recent Files": "history.png", "Open Recent": "history.png", "Show History": "history.png", "Computer": "computer.png", "Network": "lan.png", "Switch Group": "filter_list.png", "Bring Finder to Front": "tab_unselected.png", "Switch Editor": "tab_unselected.png", "Quickintosh Help": "help_outline.png", "Finder Help": "help_outline.png", "Calculator User Guide": "help_outline.png", "Help": "help_outline.png", "Tips and Tricks": "help_outline.png", "Settings": "settings.png", "Settings Sync": "settings.png", "System Settings": "settings.png", "Add Configuration": "settings.png", "Minimize": "expand_more.png", "Search": "search.png", "Find": "search.png", "Search Feature Requests": "search.png", "Open Process Explorer": "search.png", "Basic": "calculate.png", "Scientific": "calculate.png", "Programmer": "code.png", "Toggle Developer Tools": "code.png", "Editor Playground": "code.png", "Convert": "swap_horiz.png", "RPN Mode": "swap_horiz.png", "Save": "save.png", "Save All": "save.png", "Save Workspace As": "save.png", "Auto Save": "save.png", "Share": "share.png", "Keyboard Shortcuts": "keyboard.png", "Keyboard Shortcuts Reference": "keyboard.png", "Profiles": "person_outline.png", "New Window with Profile": "person_outline.png", "Turn on Settings Sync": "sync.png", "New Terminal": "terminal.png", "Run Task": "play_arrow.png", "Run Active File": "play_arrow.png", "Run Selected Text": "play_arrow.png", "Terminate Task": "stop.png", "Show Running Tasks": "assignment.png", "Report Issue": "bug_report.png", "New Breakpoint": "bug_report.png", "Enable All Breakpoints": "bug_report.png", "Disable All Breakpoints": "bug_report.png", "Get Started with Accessibility Features": "accessibility.png", "Privacy Statement": "privacy_tip.png", "Switch to Ctrl+Click for Multi-Cursor": "touch_app.png", "Column Selection Mode": "view_column.png", "Editor Layout": "view_column.png", "Appearance": "palette.png", "Open View": "dashboard.png", "Testing": "science.png", "Output": "output.png", "Last Edit Location": "restore.png", "Add Previous Occurrence": "restore.png", "Go to Declaration": "launch.png", "Go to Type Definition": "launch.png", "Open Walkthrough": "launch.png", "Join Us on YouTube": "launch.png", "Ask @vscode": "chat.png"})
    // "Cut" comes with the icon of cropping a picture; there is one for cutting.
    function iconOf(item) { return item.icon === "notch/crop.svg" ? "" : item.icon || "" }
    readonly property var localizedImages: {
        const table = {}
        for (const label in actionImages) {
            table[normalize(label)] = actionImages[label]
            for (const suffix of ["", "…", "..."])
                table[normalize(I18n.tr(label + suffix))] = actionImages[label]
        }
        return table
    }
    function normalize(label) {
        return String(label || "").replace(/(…|[.]{3})$/, "").trim().toLowerCase()
    }
    Connections {target:root;function onOpenedChanged(){if(root.opened && root.menuDepth===0)StatusMenuState.activate(root);else if(!root.opened)StatusMenuState.release(root)}}
    Component.onDestruction:StatusMenuState.release(root)

    property bool animating:false
    property bool closingAnimation:false
    Connections{target:root;function onOpenedChanged(){
        if(root.opened){root.closingAnimation=false;return}
        root.closingAnimation=presence.present && ShellMotion.duration(160)>0
        Qt.callLater(function(){if(!root.opened && !root.animating)root.closingAnimation=false})
    }}
    property bool opened: false
    property int menuDepth:0
    // The bar this menu hangs from. Without it the compositor picks the focused monitor,
    // and a submenu could open on the monitor the pointer has moved to.
    property var hostScreen:null
    property bool subPrepared:false
    Timer{interval:2600;running:true;onTriggered:if(root.menuDepth===0)root.subPrepared=true}
    property int xPos: 0
    // Where the menu that this one belongs to begins: without room on its right, this one goes to its left.
    property int parentX: -1
    function placeX(width,space){
        const left=root.parentX-width+2
        return root.xPos+width+10>space && root.parentX>=0 && left>=10 ? left:Math.max(10,Math.min(root.xPos,space-width-10))
    }
    property int menuX:0
    property int yPos: MenuBarMetrics.panelTop
    property list<var> items: []
    signal closeRequested()
    // Left inside a submenu: close that submenu only.
    signal backRequested()
    // Left/Right with nothing to open: go to the neighbouring menu bar title.
    signal stepRequested(int direction)

    property int subIndex: -1
    property bool subKeep: false
    property var subItems: []
    property int subX: 0
    property int subY: 0

    onOpenedChanged: if (!root.opened) root.subIndex = -1

    onItemsChanged: {
        if (root.subIndex >= 0 && root.items[root.subIndex])
            root.subItems = root.items[root.subIndex].submenu || []
    }
    onSubIndexChanged: {
        if (root.subIndex !== -1 && root.items[root.subIndex]) {
            root.subPrepared=true
            // An app's own submenu has no rows until the app answers.
            root.subItems = root.items[root.subIndex].submenu || []
            root.subKeep = true
        }
    }

    function luaMods(mods) {
        if (!mods || mods === "") return ""
        return mods.trim().split(" ").join(" + ")
    }

    function dispatchArg(mods, key) {
        // Hyprland rejects send_shortcut without `mods`, even for a bare key like F5.
        return "hl.dsp.send_shortcut({ mods = \"" + root.luaMods(mods) + "\", key = \"" + key + "\" })"
    }

    property int keyboardIndex:-1
    // Row under the pointer. Only one of the two is set, so one row is lit.
    property int pointerIndex:-1
    function rowLit(index){return pointerIndex===index || keyboardIndex===index || (pointerIndex<0 && keyboardIndex<0 && subIndex===index)}
    function resetSelection(){subSwitch.stop();keyboardIndex=-1;pointerIndex=-1;if(keyboardViewport)keyboardViewport.contentY=0}
    // With a submenu open, wait a moment before another row replaces it. The
    // pointer usually crosses other rows on its way into the submenu.
    Timer{
        id:subSwitch;interval:180
        property var change:null
        onTriggered:{const run=change;change=null;if(run && root.opened)run()}
    }
    function hoverRow(change){
        if(root.subIndex===-1){change();return}
        subSwitch.change=change;subSwitch.restart()
    }
    property var keyboardViewport:null
    property var keyboardRepeater:null
    FontMetrics{id:labelMetrics;font.family:"SF Pro Text";font.pixelSize:12}
    FontMetrics{id:shortcutMetrics;font.family:"SF Pro Text";font.pixelSize:11}
    function measuredWidth(){
        let width=MenuBarMetrics.actionMenuWidth
        for(const item of root.items){
            if(item.separator)continue
            const shortcut=item.nativeShortcut || (item.chord ? ShortcutSymbols.formatChord(item.chord):ShortcutSymbols.format(item.mods || '',item.key || ''))
            width=Math.max(width,Math.ceil(labelMetrics.advanceWidth(String(item.label || ''))+shortcutMetrics.advanceWidth(String(shortcut || ''))+60))
        }
        return width
    }
    function nextEnabled(direction){
        for(let offset=1;offset<=root.items.length;offset++){
            const current=root.keyboardIndex<0 ? root.pointerIndex:root.keyboardIndex
            const start=current<0 ? (direction>0 ? -1:0):current
            const i=(start+direction*offset+root.items.length)%root.items.length
            const item=root.items[i]
            if(item && !item.disabled && !item.separator){
                root.keyboardIndex=i
                root.pointerIndex=-1
                const row=root.keyboardRepeater ? root.keyboardRepeater.itemAt(i):null
                const viewport=root.keyboardViewport
                if(row && viewport){if(row.y<viewport.contentY)viewport.contentY=row.y;else if(row.y+row.height>viewport.contentY+viewport.height)viewport.contentY=Math.min(viewport.contentHeight-viewport.height,row.y+row.height-viewport.height)}
                return
            }
        }
    }
    function keyPressed(event){
        // An open submenu gets the keys: its own window never has the keyboard.
        if(root.subIndex!==-1 && subLoader.item && subLoader.item.opened){subLoader.item.keyPressed(event);return}
        // One press, one command: a held key repeats, on a busy computer even after a short press.
        if(!root.opened || event.isAutoRepeat && [Qt.Key_Return,Qt.Key_Enter,Qt.Key_Space].includes(event.key)){event.accepted=true;return}
        if(event.key===Qt.Key_Escape)root.closeRequested()
        else if(event.key===Qt.Key_Left){if(root.menuDepth>0)root.backRequested();else root.stepRequested(-1)}
        else if(event.key===Qt.Key_Down)root.nextEnabled(1)
        else if(event.key===Qt.Key_Up)root.nextEnabled(-1)
        else if([Qt.Key_Return,Qt.Key_Enter,Qt.Key_Space,Qt.Key_Right].includes(event.key)){
            const index=root.keyboardIndex<0 ? root.pointerIndex:root.keyboardIndex
            const item=root.items[index]
            if(!item || item.disabled || item.separator){if(event.key===Qt.Key_Right)root.stepRequested(1);event.accepted=true;return}
            if((item.submenu && item.submenu.length>0) || item.nativeSubmenu){const row=root.keyboardRepeater.itemAt(index);const p=row.mapToItem(null,row.width,0);subSwitch.stop();root.openSub(index,p.x,p.y)}
            else if(event.key===Qt.Key_Right)root.stepRequested(1)
            else root.trigger(item)
        }else{event.accepted=false;return}
        event.accepted=true
    }
    property var actionTarget:({})
    property double openedAt:0
    function takeTarget(){root.actionTarget=Object.assign({},GlobalMenuService.windowSnapshot)}
    Connections{target:root;function onOpenedChanged(){if(root.opened && root.menuDepth===0){root.openedAt=Date.now();root.takeTarget()}}}
    // The window clicked just before may be known only now: Close went to the one from before.
    Connections{target:GlobalMenuService;function onWindowSnapshotChanged(){if(root.opened && root.menuDepth===0 && GlobalMenuService.windowSnapshot.address && Date.now()-root.openedAt<1500)root.takeTarget()}}
    function trigger(modelData) {
        if(modelData.disabled || modelData.separator)return
        const target=Object.assign({},root.actionTarget)
        const desktop=GlobalMenuService.desktopMode
        root.subIndex=-1
        root.closeRequested()
        Qt.callLater(function(){
            if(modelData.nativeAction!==undefined){NativeAppMenus.invoke(modelData.nativeOwner,modelData.nativeAction,Number(target.pid || 0));return}
            if(modelData.helpAction){
                const url=modelData.helpAction==='finder' ? 'https://github.com/Quickintosh/quickintosh/tree/main/modules/quickintosh/finder':'https://github.com/Quickintosh/quickintosh'
                MenuActions.command(['xdg-open',url]);return
            }
            if(modelData.appAction){const lua=AppMenu.lua(modelData.appAction,target.address);if(lua)MenuActions.command(['hyprctl','eval',lua]);return}
            if(modelData.windowAction){MenuActions.windowAction(target,modelData.windowAction);return}
            if(modelData.finderAction){FinderMenus.execute(modelData.finderAction);return}
            if(modelData.userDirectory){MenuActions.location(modelData.userDirectory);return}
            if(modelData.command){MenuActions.command(modelData.command);return}
            if(desktop && modelData.desktopAction){FinderMenus.execute(modelData.desktopAction);return}
            const steps=modelData.chord || (modelData.key ? [{mods:modelData.mods || '',key:modelData.key}]:[])
            if(steps.length)MenuActions.shortcut(target,steps,modelData.terminalAction)
            else MenuActions.report('Unsupported menu action')
        })
    }

    function openSub(index, x, y) {
        const item = root.items[index]
        if (item && item.nativeSubmenu) NativeAppMenus.open(item.nativeOwner, item.nativeAction)
        root.subIndex = index
        root.subX = x
        root.subY = y
    }

    Presence { id: presence; wanted: root.opened || root.closingAnimation; exitDuration:0 }

    Connections {
        target: presence
        function onPresentChanged() {
            if (!presence.present) {
                root.subKeep = false
                // Retain the last prepared submenu rows.
            }
        }
    }

    Loader {
        active: true
        sourceComponent: Component {
            PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

                id: panel
                screen: root.hostScreen
                BackgroundEffect.blurRegion:Region{item:MenuBarMetrics.blurMenus ? menuContainer:null;radius:menuContainer.radius}
                visible:presence.present
                // A submenu is its own window above its parent. It must take input only
                // on its own box, or the parent rows stop responding. The first
                // level still covers the screen to catch clicks outside.
                mask: Region {
                    x:root.menuDepth>0 ? menuContainer.x:0
                    y:root.menuDepth>0 ? menuContainer.y:32
                    width:!root.opened ? 0:root.menuDepth>0 ? menuContainer.width:panel.width
                    height:!root.opened ? 0:root.menuDepth>0 ? menuContainer.height:Math.max(0,panel.height-32)
                }
                property bool entered: false
                Component.onCompleted: panel.entered = true

                anchors {
                    top: true
                    left: true
                    right: true
                }
                implicitHeight: screen.height
                color: "transparent"
                exclusiveZone: -1
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.namespace: "quickshell:globalmenu"
                // Only the first level takes the keyboard. Hyprland does not hand it back to
                // this window when a focused submenu closes, which left the arrow keys and
                // Escape dead until the pointer moved; keyPressed() passes keys down instead.
                WlrLayershell.keyboardFocus: root.opened && root.menuDepth===0 ? WlrKeyboardFocus.Exclusive:WlrKeyboardFocus.None

                FocusScope{
                    id:menuKeyboard;
PadUI.ControllerScope {
        area: "menu"
        scope: menuKeyboard
        priority: 80+root.menuDepth
        active: root.opened
        onDismissed: { root.closeRequested() }
        autoSelect:false
        handler: code=>{
            if(code===1 || code===13) {
                if(root.menuDepth>0) root.backRequested()
                else root.closeRequested()
            } else if(code===11 || code===12 || root.keyboardIndex<0) root.nextEnabled(code===11?-1:1)
            else if(code===0 || code===14) {
                const item=root.items[root.keyboardIndex]
                const row=menuItems.itemAt(root.keyboardIndex)
                if(item && !item.disabled && !item.separator) {
                    if(row && (item.submenu || item.nativeSubmenu)) {
                        const p=row.mapToItem(null,row.width,0)
                        root.openSub(root.keyboardIndex,p.x,p.y)
                    } else if(code===0) root.trigger(item)
                }
            }
            return true
        }
    }
anchors.fill:parent;focus:true
                    Component.onCompleted:Qt.callLater(()=>menuKeyboard.forceActiveFocus())
                    Connections{target:root;function onOpenedChanged(){if(root.opened)Qt.callLater(()=>menuKeyboard.forceActiveFocus())}}
                    Connections{target:panel;function onVisibleChanged(){if(panel.visible){root.resetSelection();menuKeyboard.forceActiveFocus()}}}
                    Keys.onPressed:event=>root.keyPressed(event)
                }
                MouseArea {
                    anchors.fill: parent
                    z: 0
                    onClicked: root.closeRequested()
                }

                GlassBackdrop { element:"menus";gateEnabled:false }

                Rectangle {
                    id: menuContainer
                    x:root.placeX(width,screen.width)
                    onXChanged:root.menuX=x
                    Component.onCompleted:root.menuX=x
                    y:Math.max(MenuBarMetrics.panelTop,Math.min(root.yPos,screen.height-height-10))
                    width: Math.min(root.measuredWidth(),Math.max(80,screen.width-20))
                    height:Math.min(itemsColumn.implicitHeight+10,Math.max(80,screen.height-MenuBarMetrics.panelTop-10))
                    z: 1
                    radius: 10
                    color: MenuBarMetrics.menuFill; border.width:1; border.color:MenuBarMetrics.menuBorder
                        RectangularShadow { visible:!MenuBarMetrics.glassEnabled; anchors.fill:parent; z:-1; radius:parent.radius; blur:22; offset.y:6; color:'#59000000' }


                    opacity:         (root.opened && panel.entered) ? 1 : 0
                    scale:1
                    transformOrigin: Item.Top
                    Behavior on opacity { NumberAnimation { duration:ShellMotion.duration(160); easing.type:root.opened ? Easing.OutCubic:Easing.InQuad; onRunningChanged:{root.animating=running;if(!running && !root.opened)root.closingAnimation=false} } }
                    Flickable{
                        id:menuScroll;anchors.fill:parent;anchors.margins:1;z:1
                        Component.onCompleted:{root.keyboardViewport=menuScroll;root.keyboardRepeater=menuItems}
                        contentWidth:width;contentHeight:itemsColumn.implicitHeight+10
                        clip:true;boundsBehavior:Flickable.StopAtBounds
                    ColumnLayout {
                        z:1
                        id: itemsColumn
                        x: 0
                        y: 5
                        width: menuScroll.width
                        spacing: 0

                        Repeater {
                            id:menuItems
                            model: root.items

                            delegate: Item {
                                id: menuRow
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                Layout.preferredHeight: modelData.separator ? 7 : MenuBarMetrics.menuRowHeight

                                property bool isDisabled: menuRow.modelData.disabled === true
                                property bool hasSubmenu: !!menuRow.modelData.nativeSubmenu || !!(menuRow.modelData.submenu && menuRow.modelData.submenu.length > 0)
                                property bool hasAction: !!((menuRow.modelData.chord && menuRow.modelData.chord.length > 0) || (menuRow.modelData.key && menuRow.modelData.key !== ""))

                                Rectangle {
                                    visible: menuRow.modelData.separator === true
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    height: 1
                                    color: Theme.separator
                                }

                                Rectangle {
                                    visible: !menuRow.modelData.separator
                                    anchors.fill: parent
                                    anchors.leftMargin: 6
                                    anchors.rightMargin: 6
                                    radius: 6
                                    color: (root.rowLit(menuRow.index) && !menuRow.isDisabled) ? MenuBarMetrics.menuHighlight : "transparent"
                                }

                                RowLayout {
                                    visible: !menuRow.modelData.separator
                                    anchors.fill: parent
                                    anchors.leftMargin: 11
                                    anchors.rightMargin: 11
                                    spacing: 7

                                    CFText {
                                        visible: menuRow.modelData.nativeChecked === true
                                        Layout.preferredWidth: 13
                                        horizontalAlignment: Text.AlignHCenter
                                        text: I18n.tr("✓")
                                        color: actionLabel.color
                                        font.family: "SF Pro Text"
                                        font.pixelSize: 12
                                    }
                                    Image {
                                        readonly property string actionImage: root.iconOf(menuRow.modelData) ? "" :
                                            root.localizedImages[root.normalize(menuRow.modelData.label)] || ""
                                        visible: menuRow.modelData.nativeChecked !== true && !!actionImage
                                        Layout.preferredWidth: 13
                                        Layout.preferredHeight: 13
                                        source: actionImage ? Quickshell.shellDir + "/assets/icons/menu-actions/" + actionImage : ""
                                        smooth: true
                                        mipmap: true
                                        layer.enabled: true
                                        layer.smooth: true
                                        layer.mipmap: true
                                        layer.textureSize: Qt.size(96, 96)
                                        layer.effect: ShaderEffect {
                                            property var source
                                            property color tint: actionLabel.color
                                            fragmentShader: Quickshell.shellDir + "/components/bar-tint.frag.qsb"
                                        }
                                    }
                                    VectorImage {
                                        visible: menuRow.modelData.nativeChecked !== true && (!!root.iconOf(menuRow.modelData) ||
                                            !root.localizedImages[root.normalize(menuRow.modelData.label)])
                                        Layout.preferredWidth: 13
                                        Layout.preferredHeight: 13
                                        source: root.iconOf(menuRow.modelData) ? Qt.resolvedUrl(Quickshell.shellDir + "/assets/icons/" + root.iconOf(menuRow.modelData)) : ""
                                        preferredRendererType: VectorImage.CurveRenderer
                                        layer.enabled: true
                                        layer.effect: MultiEffect {
                                            colorization: 1
                                            colorizationColor: actionLabel.color
                                        }
                                    }

                                    CFText {
                                        Layout.fillWidth: true
                                        id: actionLabel
                                        objectName:"menubar-action-label"
                                        elide: Text.ElideRight
                                        text: menuRow.modelData.label ? menuRow.modelData.label : ""
                                        font.family:"SF Pro Text"
                                        font.pixelSize: 12
                                        gray: menuRow.isDisabled
                                        color: (root.rowLit(menuRow.index) && !menuRow.isDisabled) ? Theme.onAccent : Theme.ink(menuRow, menuRow.isDisabled)
                                    }

                                    CFText {
                                        visible: menuRow.hasSubmenu || menuRow.hasAction || !!menuRow.modelData.nativeShortcut
                                        text: menuRow.hasSubmenu
                                              ? "›"
                                              : (menuRow.modelData.nativeShortcut || (menuRow.modelData.chord ? ShortcutSymbols.formatChord(menuRow.modelData.chord) : ShortcutSymbols.format(menuRow.modelData.mods, menuRow.modelData.key)))
                                        font.family: "SF Pro Text"
                                        font.pixelSize: 11
                                        gray: true
                                        color: (root.rowLit(menuRow.index) && !menuRow.isDisabled) ? Qt.alpha(Theme.onAccent, 0.82) : Theme.ink(menuRow, true)
                                    }
                                }

                                MouseArea {
                                    id: rowMouse
                                    visible: !menuRow.modelData.separator
                                    anchors.fill: parent
                                    hoverEnabled: !menuRow.isDisabled
                                    enabled: !menuRow.isDisabled
                                    cursorShape: Qt.PointingHandCursor
                                    onPositionChanged: {
                                        // Moving the pointer takes the highlight back from the arrow keys.
                                        if (root.pointerIndex !== menuRow.index) { root.keyboardIndex = -1; root.pointerIndex = menuRow.index }
                                    }
                                    onExited: {
                                        // Qt may report entering the next row before leaving this one.
                                        if (root.pointerIndex !== menuRow.index) return
                                        root.pointerIndex = -1
                                        subSwitch.stop()
                                    }
                                    onEntered: {
                                        root.keyboardIndex=-1
                                        root.pointerIndex=menuRow.index
                                        subSwitch.stop()
                                        if (menuRow.hasSubmenu) {
                                            if (root.subIndex !== menuRow.index)
                                                root.hoverRow(function() {
                                                    var p = menuRow.mapToItem(null, menuRow.width, 0)
                                                    root.openSub(menuRow.index, p.x, p.y)
                                                })
                                        } else if (!menuRow.modelData.separator && root.subIndex !== -1) {
                                            root.hoverRow(function() { root.subIndex = -1 })
                                        }
                                    }
                                    onClicked: {
                                        subSwitch.stop()
                                        if (menuRow.hasSubmenu) {
                                            var p = menuRow.mapToItem(null, menuRow.width, 0)
                                            root.openSub(menuRow.index, p.x, p.y)
                                        } else {
                                            root.trigger(menuRow.modelData)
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
    }

    Loader {
        id: subLoader
        active: root.subPrepared
        asynchronous:!root.opened
        source: "PopupMenu.qml"
        onLoaded: {
            item.menuDepth=root.menuDepth+1
            item.hostScreen=Qt.binding(function(){return root.hostScreen})
            item.opened = Qt.binding(function() { return root.subIndex !== -1 })
            item.actionTarget = Qt.binding(function(){return root.actionTarget})
            item.xPos = Qt.binding(function() { return root.subX })
            item.parentX = Qt.binding(function() { return root.menuX })
            item.yPos = Qt.binding(function() { return root.subY })
            item.items = Qt.binding(function() { return root.subItems })
            item.closeRequested.connect(function() {
                root.subIndex = -1
                root.closeRequested()
            })
            item.backRequested.connect(function() { root.subIndex = -1 })
            item.stepRequested.connect(function(direction) { root.stepRequested(direction) })
        }
    }
}
