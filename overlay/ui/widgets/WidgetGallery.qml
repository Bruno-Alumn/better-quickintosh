import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import qs.services as RenderPolicy
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components
import qs.components.glass
Scope {
 id:root
 readonly property bool opened:WidgetState.galleryZone!==''
 Presence{id:presence;wanted:root.opened;exitDuration:180}
 property string category:'all'
 property string query:''
 readonly property var filtered:WidgetRegistry.galleryTypes.filter(t=>(category==='all' || t.type===category) && (!query || I18n.tr(t.title).toLowerCase().includes(query.toLowerCase())))
 onOpenedChanged:if(opened){category='all';query=''}
 Loader{
  active:presence.present
  sourceComponent:PanelWindow{
    Binding on visible { when: Startup.Gate.pending; value: false }

   Component {
    id: flight
    WidgetView {
     required property var ownerSlot
     enabled:false
     z:999
     widgetData:ownerSlot ? Object.assign({},ownerSlot.spec,{id:"preview"}) : ({type:"clock",size:"s",id:"preview"})
     width:ownerSlot ? ownerSlot.width:0
     height:ownerSlot ? ownerSlot.height:0
     scale:ownerSlot ? ownerSlot.scale:1
     x:ownerSlot ? ownerSlot.landing.x-width/2+(1-ownerSlot.arrival)*ownerSlot.originX:0
     y:ownerSlot ? ownerSlot.landing.y-height/2+(1-ownerSlot.arrival)*ownerSlot.originY:0
    }
   }
   id:win;visible:WidgetState.editingId===''
   property real galleryOffsetX:0
   property real galleryOffsetY:0
   property point galleryPointerStart:Qt.point(0,0)
   property point galleryOffsetStart:Qt.point(0,0)
   function beginGalleryMove(area,x,y){galleryPointerStart=area.mapToItem(win.contentItem,x,y);galleryOffsetStart=Qt.point(galleryOffsetX,galleryOffsetY)}
   function moveGallery(area,x,y){
    const point=area.mapToItem(win.contentItem,x,y),baseX=(win.width-panel.width)/2,baseY=win.height-panel.height-18
    galleryOffsetX=Math.max(12-baseX,Math.min(win.width-panel.width-12-baseX,galleryOffsetStart.x+point.x-galleryPointerStart.x))
    galleryOffsetY=Math.max(12-baseY,Math.min(win.height-panel.height-12-baseY,galleryOffsetStart.y+point.y-galleryPointerStart.y))
   }
   anchors{left:true;right:true;top:true;bottom:true}
   color:'transparent';exclusiveZone:-1
   WlrLayershell.namespace:'quickintosh:widget-gallery';WlrLayershell.layer:WlrLayer.Overlay
   WlrLayershell.keyboardFocus:WidgetState.typing || WidgetState.desktopMenuOpen ? WlrKeyboardFocus.None:WlrKeyboardFocus.Exclusive
   mask:Region{item:WidgetState.galleryDrag ? win.contentItem:panel}
   GlassBackdrop{element:'widget-editor'}
   BoxGlass{
    id:panel

PadUI.ControllerScope {
        area: "widgetsGallery"
        scope: panel
        priority: 76
        active: root.opened
        onDismissed: { WidgetState.closeGallery() }
        
    }
    transform:Translate{
     y:root.opened ? 0:panel.height+24
     Behavior on y{NumberAnimation{duration:RenderPolicy.ShellMotion.duration(175);easing.type:Easing.OutCubic}}
    }
    opacity:root.opened ? 1:0;scale:root.opened ? 1:.97
    Behavior on opacity{NumberAnimation{duration:RenderPolicy.ShellMotion.duration(150)}}
    Behavior on scale{NumberAnimation{duration:RenderPolicy.ShellMotion.duration(150);easing.type:Easing.OutCubic}}
    x:Math.max(12,Math.min(win.width-width-12,(win.width-width)/2+win.galleryOffsetX));y:Math.max(12,Math.min(win.height-height-12,win.height-height-18+win.galleryOffsetY))
    width:Math.min(parent.width-40,1080);height:Math.min(parent.height-60,556);radius:24;color:Theme.isLight ? '#d8f0f0f4':'#d824252c'
    FocusScope{
     anchors.fill:parent;focus:true;Keys.onEscapePressed:WidgetState.closeGallery()
     RowLayout{
      anchors.fill:parent;anchors.margins:16;spacing:20
      ColumnLayout{
       Layout.preferredWidth:Math.min(224,panel.width*.29);Layout.minimumWidth:160;Layout.maximumWidth:224;Layout.fillHeight:true;spacing:12
       Text{text:I18n.tr('Widgets');font.family:'SF Pro Display';font.pixelSize:25;font.weight:Font.Bold;color:Theme.textPrimary;Layout.leftMargin:8;MouseArea{id:galleryMoveLeft;objectName:"widget-gallery-drag-handle";anchors.fill:parent;cursorShape:pressed ? Qt.ClosedHandCursor:Qt.OpenHandCursor
 onPressed:mouse=>win.beginGalleryMove(galleryMoveLeft,mouse.x,mouse.y)
 onPositionChanged:mouse=>{if(pressed)win.moveGallery(galleryMoveLeft,mouse.x,mouse.y)}
 onDoubleClicked:{win.galleryOffsetX=0;win.galleryOffsetY=0}}
}
       GallerySearchField{Layout.fillWidth:true;placeholderText:I18n.tr('Search Widgets');selectByMouse:true;text:root.query;onTextEdited:root.query=text}
       ListView{
        Layout.fillWidth:true;Layout.fillHeight:true;clip:true;spacing:1
        ScrollBar.vertical:GalleryScrollBar{objectName:"widget-category-scroll"}
        model:[{type:'all',title:I18n.tr('All Widgets'),icon:'notch/columns.svg',tint:'#8e8e93'}].concat(WidgetRegistry.galleryTypes)
        delegate:Rectangle{
         required property var modelData;width:ListView.view.width-13;height:46;radius:9;color:root.category===modelData.type ? (Theme.isLight ? '#20000000':'#32ffffff'):categoryMouse.containsMouse ? (Theme.isLight ? '#10000000':'#16ffffff'):'transparent'
         RowLayout{anchors.fill:parent;anchors.leftMargin:9;anchors.rightMargin:8;spacing:9
          GalleryPngIcon{
           readonly property var shared:({all:'all',musicsticker:'media',display:'display',clock:'utilities',focus:'focus'})
           iconName:modelData.type==='gamepads'?'game':shared[modelData.type] ? 'category-'+shared[modelData.type] : 'widget-'+modelData.type
           size:26;colored:true
          }
          Text{text:I18n.tr(modelData.title);Layout.fillWidth:true;color:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:12;elide:Text.ElideRight}
         }
         MouseArea{id:categoryMouse;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;function padActivate(){root.category=modelData.type;list.positionViewAtBeginning()}
onClicked:padActivate()}
        }
       }
      }
      Rectangle{Layout.fillHeight:true;implicitWidth:1;color:'#24a0a0a0'}
      ColumnLayout{
       Layout.fillWidth:true;Layout.minimumWidth:0;Layout.fillHeight:true;spacing:10
       RowLayout{Layout.fillWidth:true
        Text{text:WidgetState.galleryZone==='desktop' ? I18n.tr('Desktop Widgets'):I18n.tr('Notification Center Widgets');font.pixelSize:17;font.family:'SF Pro Display';font.weight:Font.DemiBold;color:Theme.textPrimary;Layout.fillWidth:true;MouseArea{id:galleryMoveRight;objectName:"widget-gallery-drag-handle";anchors.fill:parent;cursorShape:pressed ? Qt.ClosedHandCursor:Qt.OpenHandCursor
 onPressed:mouse=>win.beginGalleryMove(galleryMoveRight,mouse.x,mouse.y)
 onPositionChanged:mouse=>{if(pressed)win.moveGallery(galleryMoveRight,mouse.x,mouse.y)}
 onDoubleClicked:{win.galleryOffsetX=0;win.galleryOffsetY=0}}
}
        TahoeCombo{model:['Automatic','Full Color','Liquid Glass','Tinted','Transparent'];currentIndex:Math.max(0,['auto','color','clear','tinted','transparent'].indexOf(WidgetState.galleryTheme));onActivated:i=>WidgetState.galleryTheme=['auto','color','clear','tinted','transparent'][i]}
       }
       Item{
        id:galleryViewport;objectName:"widget-gallery-viewport";Layout.fillWidth:true;Layout.fillHeight:true;clip:true
       ListView{
        id:list;anchors.fill:parent;anchors.rightMargin:22;clip:true;reuseItems:true;cacheBuffer:100;spacing:24
        model:root.filtered;ScrollBar.vertical:GalleryScrollBar{id:galleryScrollbar;objectName:"widget-gallery-scrollbar";thumbObjectName:"widget-gallery-scroll-thumb";parent:galleryViewport;anchors.right:parent.right;anchors.top:parent.top;anchors.bottom:parent.bottom}
        delegate:Column{
         id:section;required property var modelData;width:list.width;spacing:12
         Text{text:I18n.tr(section.modelData.title);color:Theme.textPrimary;font.family:'SF Pro Display';font.pixelSize:16;font.weight:Font.DemiBold}
         Flow{
           id:previews;width:parent.width;spacing:18
           Repeater{
            model:WidgetRegistry.tilesOf(section.modelData.type)
            delegate:Column{
             id:tile;required property var modelData;readonly property var dims:WidgetState.sizeOf(modelData.size);readonly property real previewScale:Math.max(.1,Math.min(.66,(list.width-8)/dims.w,(list.height-36)/dims.h));spacing:8
             Item{
              id:face;
function padActivate(){widgetBadge.activated()}
width:Math.round(tile.dims.w*tile.previewScale);height:Math.round(tile.dims.h*tile.previewScale)
              Drag.dragType:Drag.None;Drag.supportedActions:Qt.CopyAction;Drag.proposedAction:Qt.CopyAction
              Drag.mimeData:({'text/plain':'widget:'+(tile.modelData.type || section.modelData.type)+':'+tile.modelData.size+':'+(tile.modelData.variant || '')+':'+WidgetState.galleryTheme})
              Drag.hotSpot.x:width/2;Drag.hotSpot.y:height/2
              WidgetView{
               readonly property real previewTop:section.y+previews.y+tile.y-list.contentY
               previewInView:previewTop < list.height && previewTop+face.height > 0
               transformOrigin:Item.TopLeft;scale:tile.previewScale;widgetData:({id:'preview',type:(tile.modelData.type || section.modelData.type),variant:tile.modelData.variant,size:tile.modelData.size,theme:WidgetState.galleryTheme})}
              Rectangle{anchors.fill:parent;radius:18;color:addMouse.containsMouse ? '#16ffffff':'transparent';border.width:addMouse.containsMouse ? 1:0;border.color:'#60ffffff'}
              readonly property string widgetType: tile.modelData.type || section.modelData.type
              function existsIn(zone) {
               return WidgetState.hasWidget(zone,widgetType,tile.modelData.size,tile.modelData.variant,WidgetState.galleryTheme)
              }
              GalleryAddBadge {
               id: widgetBadge
               onActivated:{
                const zone=WidgetState.galleryZone
                const args=[zone,face.widgetType,tile.modelData.size,tile.modelData.variant,WidgetState.galleryTheme]
                const item=WidgetState.matchWidget(...args)
                if(item) WidgetState.removeWidget(zone,item.id)
                else {
                 const p=face.mapToItem(win.contentItem,face.width/2,face.height/2)
                 WidgetState.addWidget(...args.concat([{x:p.x,y:p.y,screen:win.screen.name,scale:tile.previewScale,overlay:win.contentItem,factory:flight}]))
                }
               }
               symbolName: "widget-add-symbol"
               added: face.existsIn(WidgetState.galleryZone)
               hovered: addMouse.containsMouse
              }
              MouseArea{
               id:addMouse;anchors.fill:parent;hoverEnabled:true;preventStealing:true;cursorShape:Qt.PointingHandCursor;drag.threshold:0
               property real startX:0;property real startY:0;property bool dragged:false
               function updateDrag(event){
                const point=addMouse.mapToItem(win.contentItem,event.x,event.y)
                const gx=point.x,gy=point.y
                WidgetState.galleryDrag={type:(tile.modelData.type || section.modelData.type),size:tile.modelData.size,variant:tile.modelData.variant || '',theme:WidgetState.galleryTheme,x:gx,y:gy,screen:win.screen.name,free:!!(event.modifiers & Qt.ControlModifier),outside:point.y<panel.y || point.x<panel.x || point.x>panel.x+panel.width || point.y>panel.y+panel.height}
               }
               onPressed:event=>{startX=event.x;startY=event.y;dragged=false}
               onPositionChanged:event=>{if(pressed && (dragged || Math.hypot(event.x-startX,event.y-startY)>12)){dragged=true;if(!face.existsIn("desktop"))updateDrag(event)}}
               onReleased:event=>{
                if(dragged && root.opened && WidgetState.galleryDrag){updateDrag(event);const d=WidgetState.galleryDrag;if(d && d.outside){const shape=WidgetState.desktopSize(d);WidgetState.addWidgetAt('desktop',d.type,d.size,d.variant,d.x-shape.w/2-WidgetState.desktopOffsetX,d.y-shape.h/2-WidgetState.desktopOffsetY,d.theme,d.free)}}
                WidgetState.galleryDrag=null
               }
               onCanceled:WidgetState.galleryDrag=null
               onClicked:if(!dragged)widgetBadge.activated()

              }

             }
             Text{width:face.width;text:I18n.tr(tile.modelData.label);color:Theme.textSecondary;horizontalAlignment:Text.AlignHCenter;font.pixelSize:11}
            }
           }
         }
        }
        Text{anchors.centerIn:parent;text:I18n.tr('No Widgets Found');visible:list.count===0;color:Theme.textSecondary}
       }
       }
       RowLayout{Layout.fillWidth:true
        Text{Layout.fillWidth:true;text:I18n.tr('Click to add, or drag a widget onto your desktop.');font.pixelSize:11;color:Theme.textSecondary;wrapMode:Text.WordWrap}
        TahoeButton{text:I18n.tr('Done');highlighted:true;id:galleryDone;objectName:"widget-gallery-done";hoverEnabled:true
         onClicked:WidgetState.closeGallery()}
       }
      }
     }
    }
   }
  }
 }
}
