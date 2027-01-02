import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import qs.file_drag
import QtQuick
import QtQuick.Window
import qs.components.glass
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.components
import qs.services
import qs.ui.topbar.statusarea

Scope {
    id: root
    FocusedScreen { id: panelScreen; held: ControlCatalog.galleryOpen }

    Loader {
        active: ControlCatalog.galleryOpen

        sourceComponent: Component {
            PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

                id: win
                screen: panelScreen.screen
                onClosed: ControlCatalog.galleryOpen = false

                visible: true
                property string title:I18n.tr("Edit Controls")
                anchors { left:true;right:true;top:true;bottom:true }
                exclusiveZone:-1
                WlrLayershell.namespace:"quickintosh:control-gallery"
                WlrLayershell.layer:WlrLayer.Overlay
                WlrLayershell.keyboardFocus:WlrKeyboardFocus.Exclusive
                mask:Region { item:panel }
                property real offsetX:0
                property real offsetY:0
                property point pointerStart:Qt.point(0,0)
                property point offsetStart:Qt.point(0,0)
                function beginGalleryMove(area,x,y) {
                    pointerStart=area.mapToItem(win.contentItem,x,y)
                    offsetStart=Qt.point(offsetX,offsetY)
                }
                function moveGallery(area,x,y) {
                    const point=area.mapToItem(win.contentItem,x,y)
                    offsetX=Math.max(12-(width-panel.width)/2,Math.min((width-panel.width)/2-12,offsetStart.x+point.x-pointerStart.x))
                    offsetY=Math.max(12-(height-panel.height)/2,Math.min((height-panel.height)/2-12,offsetStart.y+point.y-pointerStart.y))
                }
                color: "transparent"



                GlassBackdrop{objectName:"control-gallery-backdrop";element:"widget-editor";gateEnabled:false;excludedPid:Quickshell.processId}
                GalleryFrame {
                    id: panel

PadUI.ControllerScope {
        area: "controlGallery"
        scope: panel
        priority: 74
        active: ControlCatalog.galleryOpen
        onDismissed: { ControlCatalog.galleryOpen=false }
        
    }
                    objectName:"control-gallery-panel"
                    width:Math.min(win.width-40,768)
                    height:Math.min(win.height-60,860)
                    x:(win.width-width)/2+win.offsetX
                    y:(win.height-height)/2+win.offsetY
                    focus:true
                    Keys.onEscapePressed:ControlCatalog.galleryOpen=false
                    window: win

                    readonly property var sections: ControlCatalog.categories.map(function(cat) {
                        return {
                            cat: cat,
                            items: ControlCatalog.controls.filter(function(c) {
                                var inQuery = panel.query === "" || c.title.toLowerCase().indexOf(panel.query.toLowerCase()) >= 0
                                return c.category === cat.key && inQuery
                            })
                        }
                    }).filter(function(s) {
                        return s.items.length > 0 && (panel.category === "all" || panel.category === s.cat.key)
                    })

                    categories: [{ key: "all", title: I18n.tr("All Controls"), icon: "notch/columns.svg", tint: "#8e8e93" }].concat(
                        ControlCatalog.categories.map(function(c) {
                            return { key: c.key, title: c.title, icon: c.icon, tint: c.tint }
                        }))
                    searchPlaceholder: I18n.tr("Search Controls")
                    hint: I18n.tr("Drag a control into Control Center, or click it to add.")
                    emptyText: I18n.tr("No Controls Found")
                    empty: panel.sections.length === 0
                    onDone: ControlCatalog.galleryOpen = false

                    Repeater {
                        model: panel.sections

                        delegate: ColumnLayout {
                            id: section
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                text: section.modelData.cat.title
                                color: Theme.textPrimary
                                font.pixelSize: 13
                                font.weight: Font.Bold
                                font.family: "SF Pro Text"
                                renderType: Text.NativeRendering
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: flow.implicitHeight + 16
                                color: "transparent"

                                Flow {
                                    id: flow
                                    readonly property int columns: width >= 400 ? 3 : width >= 250 ? 2 : 1
                                    readonly property real cell: Math.floor((width-spacing*(columns-1))/columns)
                                    x: 4
                                    y: 8
                                    width: parent.width - 8
                                    spacing: 18

                                    Repeater {
                                        model: section.modelData.items

                                        delegate: Column {
                                            id: tile
                                            width: Math.max(flow.cell,face.width)
                                            
                                            required property var modelData
                                            readonly property bool added: ShellConfig.ccWidgetVisible(tile.modelData.id)

                                            spacing: 6

                                            ControlPreview {
                                                id: face

function padActivate(){controlBadge.activated()}
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                info: tile.modelData
                                                opacity: 1

                                                SafeFileDrag {id:controlDrag
                                                active: dragHandler.active
                                                
                                                supportedActions: Qt.CopyAction
                                                proposedAction: Qt.CopyAction
                                                mimeData: ({ "text/plain": "cc:" + tile.modelData.id })
                                                hotSpot.x: face.width / 2
                                                hotSpot.y: face.height / 2

                                                }

                                                MouseArea {
                                                    id: faceArea
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    property point pressPoint
                                                    property bool moved:false
                                                    onPositionChanged:event=>{if(pressed && Math.hypot(event.x-pressPoint.x,event.y-pressPoint.y)>12)moved=true}
                                                    onPressed:event=>{pressPoint=Qt.point(event.x,event.y);moved=false;if(!tile.added)face.grabToImage(function(result) { controlDrag.imageSource = result.url }, Qt.size(Math.ceil(face.width*Screen.devicePixelRatio),Math.ceil(face.height*Screen.devicePixelRatio)))
                                                    }
                                                    onClicked: if(!moved)controlBadge.activated()
                                                }

                                                DragHandler {
                                                    id: dragHandler; enabled: !tile.added
                                                    target: null
                                                    grabPermissions: PointerHandler.CanTakeOverFromAnything
                                                }

                                                GalleryAddBadge {
                                                    id:controlBadge
                                                    objectName:'control-add-badge-'+tile.modelData.id
                                                    added:tile.added
                                                    onActivated:{
                                                        const type=tile.modelData.id
                                                        const item=ControlCatalog.items.find(it=>it.type===type)
                                                        if(item) ControlCatalog.remove(item.uid)
                                                        else ControlCatalog.add(type)
                                                    }
                                                    hovered:faceArea.containsMouse
                                                }
                                            }

                                            Text {
                                                width: tile.width
                                                horizontalAlignment: Text.AlignHCenter
                                                text: tile.modelData.title
                                                wrapMode: Text.WordWrap
                                                color: Theme.textPrimary
                                                font.pixelSize: 11
                                                font.weight: Font.Medium
                                                font.family: "SF Pro Text"
                                                renderType: Text.NativeRendering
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
}
