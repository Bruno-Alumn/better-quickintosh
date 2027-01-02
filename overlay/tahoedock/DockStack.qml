import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import qs.file_drag
import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.components
import qs.services
Scope {
 id:root
 property bool dragging:false
 readonly property bool previewing:QuickLookState.presenting
 property bool opened:false
 property bool settingsOnly:false
 property string title:I18n.tr('')
 property string folder:''
 readonly property bool trashStack:folder==='trash'
 property bool dropMode:false
 property var selection:[]
 property int anchorIndex:0
 property bool nativeRequested:false
 property var dragPayload:[]
 property string dragOrigin:''
 property string dragImage:''
 property int dragActions:Qt.MoveAction | Qt.CopyAction | Qt.LinkAction
 property int dragAction:Qt.MoveAction
 // A folder delegate can own the drag instead of the card DropArea.
 property var dragTargets:[]
 readonly property bool dropInside:dragTargets.some(target=>target?.containsDrag)
 function trackTarget(target){dragTargets=dragTargets.filter(item=>item && item!==target);if(target.containsDrag)dragTargets=dragTargets.concat([target])}
 readonly property bool receiving:dropMode || (dragging && folder!==dragOrigin)
 signal openRequested(var paths)
 signal filesDropped(var urls,string operation,string destination)
 signal restoreRequested(var uris)
 signal emptyRequested()
 signal clearRecentRequested()
 signal fileActionRequested(string operation,var entries,string name,string destination)
 property var files:[]
 property int total:0 // in the folder; the list ends after the first hundred
 readonly property bool cut:total>files.length
 property var thumbnailMap:({})
 property point point:Qt.point(0,0)
 property string dockPosition:'bottom'
 property var screen:Quickshell.screens[0] || null // the Dock's
 property string view:'automatic'
 property string sort:'modified'
 property string display:'stack'
 property bool present:false
 property real progress:0
 property int selectedIndex:0
 // "Show all" in a fan: until it is closed, or another view is chosen.
 property bool showAll:false
 function chooseView(value){showAll=false;preferenceRequested('view',value)}
 readonly property string effectiveView:showAll ? 'grid':view==='automatic' ? (dockPosition==='bottom' && files.length<=9 ? 'fan':'grid') : view
 readonly property bool fan:effectiveView==='fan' && dockPosition==='bottom'
 signal closeRequested()
 signal folderRequested(string path)
 signal fileRequested(string path)
 signal removeRequested()
 signal preferenceRequested(string key,string value)
 Behavior on progress{NumberAnimation{duration:ShellMotion.duration(root.opened ? 240 : 170);easing.type:Easing.InOutCubic}}
 onOpenedChanged:{if(opened){closeDelay.stop();present=true;showAll=false;selectedIndex=0;selection=[];anchorIndex=0;Qt.callLater(()=>{if(!root.opened)return;root.progress=1;if(!root.dropMode && !root.dragging)keys.forceActiveFocus();if(root.opened && root.settingsOnly)preferences.open()})}else{preferences.close();progress=0;closeDelay.restart()}}
 Timer{id:closeDelay;interval:ShellMotion.duration(180);onTriggered:if(!root.opened && !root.dragging && !root.nativeRequested)root.present=false}
 ListModel{id:fileModel;dynamicRoles:true}
 function syncFiles(){
  for(let i=0;i<files.length;i++){
   let found=-1;for(let j=i;j<fileModel.count;j++)if(fileModel.get(j).path===files[i].path){found=j;break}
   if(found<0)fileModel.insert(i,{path:files[i].path,payload:files[i]});else{if(found!==i)fileModel.move(found,i,1);fileModel.setProperty(i,'payload',files[i])}
  }
  while(fileModel.count>files.length)fileModel.remove(fileModel.count-1)
  selection=selection.filter(path=>files.some(f=>f.path===path));selectedIndex=Math.min(selectedIndex,Math.max(0,fileModel.count-1))
 }
 onFilesChanged:syncFiles()
 onPreviewingChanged:if(!previewing && opened)Qt.callLater(()=>keys.forceActiveFocus())
 Connections{target:QuickLookState;function onIndexChanged(){if(root.previewing && QuickLookState.context==='stack')root.selectedIndex=QuickLookState.index}}
 function actionSelection(){const entries=picked();fileActions.entries=entries;return entries}
 function showFileMenu(index,x,y){
  if(index>=0){if(selection.indexOf(files[index].path)===-1)selectOnly(index);selectedIndex=index;fileActions.show(picked(),x,y)}else fileActions.show([],x,y)
 }
 function picked(){return files.filter(f=>selection.indexOf(f.path)!==-1)}
 function selectOnly(index){if(index<0 || index>=files.length)return;selectedIndex=index;anchorIndex=index;selection=[files[index].path]}
 function selectRange(index,add){const range=files.slice(Math.min(anchorIndex,index),Math.max(anchorIndex,index)+1).map(f=>f.path);selection=add ? Array.from(new Set(selection.concat(range))):range;selectedIndex=index}
 function pressItem(index,modifiers){
  const present=selection.indexOf(files[index].path)!==-1;selectedIndex=index
  if(modifiers & Qt.ShiftModifier)selectRange(index,!!(modifiers & Qt.ControlModifier))
  else if(modifiers & Qt.ControlModifier){if(!present)selection=selection.concat([files[index].path]);anchorIndex=index}
  else if(!present)selectOnly(index)
  return present
 }
 function clickItem(index,modifiers,wasSelected){
  if(modifiers & Qt.ShiftModifier)return
  if(modifiers & Qt.ControlModifier){if(wasSelected)selection=selection.filter(p=>p!==files[index].path)}else selectOnly(index)
 }
 function activate(item){if(item.directory)folderRequested(item.path);else openRequested(selection.length ? selection.slice():[item.path])}
 function beginDrag(item,modifiers,image){
  if(nativeRequested || dragging)return
  if(selection.indexOf(item.path)===-1)selectOnly(files.findIndex(f=>f.path===item.path))
  dragPayload=picked().map(f=>f.trashUri || QuickLookState.urlFor(f.path));dragOrigin=folder;dragImage=image
  dragActions=(modifiers & Qt.ControlModifier) ? Qt.CopyAction:(modifiers & Qt.AltModifier) ? Qt.LinkAction:Qt.CopyAction | Qt.MoveAction | Qt.LinkAction
  dragAction=(modifiers & Qt.ControlModifier) ? Qt.CopyAction:(modifiers & Qt.AltModifier) ? Qt.LinkAction:Qt.MoveAction
  nativeRequested=true
 }
 function acceptDrop(drop,destination){
  if(!drop.hasUrls || !drop.urls.every(u=>/^(file|trash):\/\//.test(String(u)))){drop.accepted=false;return}
  if(destination==='trash' && (!(drop.supportedActions & Qt.MoveAction) || !drop.urls.every(u=>String(u).startsWith('file://')))){drop.accepted=false;return}
  const operation=destination==='trash' ? 'move':destination==='recent' ? 'copy':DesktopFiles.dropOperation(drop)
  if(!operation){drop.accepted=false;return}
  if(destination==='recent' && !(drop.supportedActions & Qt.CopyAction)){drop.accepted=false;return}
  filesDropped(drop.urls.map(String),operation,destination)
  drop.accept(operation==='move' ? Qt.MoveAction:operation==='link' ? Qt.LinkAction:Qt.CopyAction)
 }
 onFolderChanged:{selection=[];selectedIndex=0;anchorIndex=0}

 PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

  id:window;visible:root.present || root.dragging;color:'transparent';exclusiveZone:-1
  BackgroundEffect.blurRegion:Region{
   Region{item:MenuBarMetrics.blurMenus && preferences.visible ? preferences.contentItem.parent:null;radius:12}
   Region{item:MenuBarMetrics.blurMenus && preferences.visible ? menuFrame.tipBase:null}
   Region{item:MenuBarMetrics.blurMenus && preferences.visible ? menuFrame.tipEnd:null}
   Region{item:MenuBarMetrics.blurMenus ? fileActions.menuSurface:null;radius:12}
   Region{item:MenuBarMetrics.blurMenus ? fileActions.renameSurface:null;radius:20}
   Region{item:MenuBarMetrics.blurMenus && card.visible && !root.fan ? card:null;radius:22}
  }
  screen:root.screen
  anchors{left:true;right:true;top:true;bottom:true}
  WlrLayershell.namespace:'quickintosh:dock-stack';WlrLayershell.layer:root.previewing ? WlrLayer.Top:WlrLayer.Overlay;WlrLayershell.keyboardFocus:root.opened && !root.dragging && !DockDrag.stackDragging && !DockDrag.desktopDragging && !root.dropMode && !root.previewing ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
  mask:Region{item:root.opened && !root.previewing ? (root.dragging || DockDrag.stackDragging || DockDrag.desktopDragging || root.dropMode ? card:window.contentItem):null}
  MouseArea{anchors.fill:parent;onClicked:root.closeRequested()}
  SafeFileDrag {id:nativeSource;origin:"stack";width:1;height:1
   active:root.nativeRequested
   supportedActions:root.dragActions;proposedAction:root.dragAction
   mimeData:({'text/uri-list':root.dragPayload.join('\r\n')+'\r\n','application/x-quickintosh-file-action':root.dragAction===Qt.CopyAction ? 'copy':root.dragAction===Qt.LinkAction ? 'link':'move'})
   imageSource:root.dragImage;imageSourceSize:Qt.size(80,80);hotSpot:Qt.point(40,40)
   onStarted:{root.dragging=true}
   onFinished:{root.nativeRequested=false;root.dragging=false;if(root.dropMode)Qt.callLater(()=>root.closeRequested())}
  }
  FocusScope{
   id:keys;anchors.fill:parent;focus:true
   Keys.onPressed:event=>{
    if(event.key===Qt.Key_F2 && root.selection.length===1){root.actionSelection();fileActions.rename();event.accepted=true;return}
    if(event.key===Qt.Key_Delete && root.selection.length){root.actionSelection();fileActions.erase();event.accepted=true;return}
    if(event.modifiers & Qt.ControlModifier){
     if(event.key===Qt.Key_C && root.selection.length){root.actionSelection();fileActions.copy(false);event.accepted=true;return}
     if(event.key===Qt.Key_X && root.selection.length){root.actionSelection();fileActions.copy(true);event.accepted=true;return}
     if(event.key===Qt.Key_V && root.folder.startsWith('/')){root.fileActionRequested('paste',[],'',root.folder);event.accepted=true;return}
    }

    if(event.key===Qt.Key_A && (event.modifiers & Qt.ControlModifier)){root.selection=root.files.map(f=>f.path);event.accepted=true;return}
    if(event.key===Qt.Key_Space && fileModel.count){const paths=root.selection.length>1 ? root.selection.slice():root.files.map(f=>f.path);QuickLookState.show(paths,root.selection.length>1 ? 0:root.selectedIndex,'stack');event.accepted=true;return}
    if(event.key===Qt.Key_Escape){root.closeRequested();event.accepted=true}
    else if(event.key===Qt.Key_Return || event.key===Qt.Key_Enter){if(fileModel.count)root.activate(fileModel.get(root.selectedIndex).payload);event.accepted=true}
    else if([Qt.Key_Down,Qt.Key_Up,Qt.Key_Left,Qt.Key_Right].includes(event.key)){
     // A fan runs upwards from the Dock and draws only its first nine files.
     const down=root.effectiveView==='grid' ? 5:root.fan ? -1:1
     const step=event.key===Qt.Key_Up ? -down:event.key===Qt.Key_Down ? down:event.key===Qt.Key_Left ? -1:1
     const last=(root.fan ? Math.min(9,fileModel.count):fileModel.count)-1
     if(last<0){event.accepted=true;return}
     const next=root.selection.length ? Math.max(0,Math.min(last,root.selectedIndex+step)):0;if(event.modifiers & Qt.ShiftModifier)root.selectRange(next,!!(event.modifiers & Qt.ControlModifier));else root.selectOnly(next);event.accepted=true
    }
   }
  }
  Item{
   id:card

PadUI.ControllerScope {
        area: "stack"
        scope: card
        priority: 55
        active: root.opened
        onDismissed: { root.closeRequested() }
        
    }
   visible:root.present && !root.settingsOnly
   width:root.fan ? 430 : root.effectiveView==='list' ? 390 : 570
   // Leave space above the header for at least a few scrollable menu rows.
   height:Math.min(Math.max(110,window.height-(root.fan ? 100:226)),root.fan ? 88+Math.min(9,fileModel.count)*60 : root.effectiveView==='list' ? 100+Math.min(11,fileModel.count)*42 : 104+Math.max(1,Math.ceil(Math.min(20,fileModel.count)/5))*106)
   Rectangle{anchors.fill:parent;visible:!root.fan;radius:22;color:MenuBarMetrics.menuFill;border.color:MenuBarMetrics.submenuBorder}
   readonly property real finalX:root.dockPosition==='left' ? Math.min(window.width-width-12,root.point.x+48) : root.dockPosition==='right' ? Math.max(12,root.point.x-width-48) : Math.max(12,Math.min(window.width-width-12,root.point.x-width+76))
   readonly property real minimumY:root.fan ? 42:Math.min(164,Math.max(42,window.height-height-20))
   readonly property real finalY:Math.max(minimumY,root.dockPosition==='bottom' ? root.point.y-height-46 : Math.min(window.height-height-20,root.point.y-height/2))
   x:finalX;y:finalY
   opacity:root.progress
   transformOrigin:root.dockPosition==='bottom' ? Item.BottomRight:root.dockPosition==='left' ? Item.Left:Item.Right
   scale:.84+.16*root.progress
   transform:Translate{x:root.dockPosition==='left' ? -30*(1-root.progress) : root.dockPosition==='right' ? 30*(1-root.progress):0;y:root.dockPosition==='bottom' ? 42*(1-root.progress):0}
   MouseArea{anchors.fill:parent;acceptedButtons:Qt.LeftButton | Qt.RightButton;onClicked:mouse=>{if(mouse.button===Qt.RightButton){const p=card.mapToItem(window.contentItem,mouse.x,mouse.y);root.showFileMenu(-1,p.x,p.y)}else root.selection=[]}}
   DropArea{id:cardDrop;anchors.fill:parent
    onContainsDragChanged:root.trackTarget(cardDrop)
    onEntered:drag=>{drag.accepted=drag.hasUrls}
    onDropped:drop=>{root.acceptDrop(drop,root.folder);if(root.dropMode)root.closeRequested()}
   }
   Rectangle{anchors.fill:parent;radius:22;color:'#08ffffff';visible:cardDrop.containsDrag}
   Text{x:18;y:16;text:root.title+(root.selection.length>1 ? ' · '+I18n.tr('%1 selected').arg(root.selection.length):'');color:Theme.textPrimary;font.family:'SF Pro Display';font.pixelSize:17;font.weight:Font.DemiBold;visible:!root.fan}
   Rectangle{
    id:moreButton;objectName:'stack-options-button'
    anchors.right:parent.right;anchors.rightMargin:14;y:11;width:30;height:30;radius:9;color:menuMouse.containsMouse ? (Theme.isLight ? '#24000000':'#36ffffff'):'transparent'
    Text{anchors.centerIn:parent;text:I18n.tr('•••');color:Theme.textPrimary;font.pixelSize:12}
    MouseArea{id:menuMouse;anchors.fill:parent;hoverEnabled:true;function padActivate(){preferences.open()}
onClicked:padActivate()}
   }
   component StackOption: MenuItem {
    id:option
    // Not `checked`: choosing the current option again would toggle that off.
    property bool marked:false
    implicitHeight:MenuBarMetrics.menuRowHeight
    indicator:null
    readonly property bool selected:enabled && preferences.itemAt(preferences.currentIndex)===option
    background:Item {
     Rectangle{anchors.fill:parent;anchors.topMargin:1;anchors.bottomMargin:1;radius:6;color:option.selected ? MenuBarMetrics.menuHighlight:'transparent'}
    }
    contentItem:Item{
     opacity:option.enabled ? 1:.4
     Text{x:8;width:parent.width-34;anchors.verticalCenter:parent.verticalCenter
      text:option.text;font.family:'SF Pro Text';font.pixelSize:13;elide:Text.ElideRight
      color:option.selected ? menuFrame.selectionText:Theme.textPrimary}
     GalleryPngIcon{anchors.right:parent.right;anchors.rightMargin:8;anchors.verticalCenter:parent.verticalCenter
      size:14;visible:option.marked;iconName:'check';foreground:option.selected ? menuFrame.selectionText:Theme.textPrimary}
    }
    padding:0
   }
   component StackDivider: MenuSeparator {
    implicitHeight:9
    padding:0
    background:null
    contentItem:Item{Rectangle{x:6;width:parent.width-12;height:1;y:4;color:Theme.isLight ? '#18000000':'#22ffffff'}}
   }
   Menu{
    id:preferences;parent:window.contentItem
PadUI.ControllerScope {
        area: "stackPreferences"
        scope: preferences.contentItem
        priority: 86
        active: preferences.visible
        onDismissed: { preferences.close() }
        
    }

    popupType:Popup.Item
    margins:8;padding:6
    width:Math.min(268,window.width-16)
    objectName:'stack-options'
    readonly property string side:root.settingsOnly ? root.dockPosition:'bottom'
    readonly property real anchorX:root.settingsOnly ? root.point.x : card.x+moreButton.x+moreButton.width/2
    readonly property real anchorTop:root.settingsOnly ? root.point.y-11 : card.y-11
    height:Math.min(contentHeight+12,Math.max(0,(side==='bottom' ? anchorTop : window.height-8)-MenuBarMetrics.panelTop))
    contentItem:ListView{
     implicitHeight:contentHeight;model:preferences.contentModel;clip:true
     currentIndex:preferences.currentIndex;interactive:contentHeight>height
     boundsBehavior:Flickable.StopAtBounds
     ScrollIndicator.vertical:ScrollIndicator{}
    }
    x:Math.round(Math.max(8,Math.min(window.width-width-8,side==='left' ? anchorX+11 : side==='right' ? anchorX-width-11 : root.settingsOnly ? anchorX-width/2 : card.x+card.width-width)))
    y:Math.round(Math.max(MenuBarMetrics.panelTop,Math.min(window.height-height-8,side==='bottom' ? anchorTop-height : root.point.y-height/2)))
    background:DockMenuFrame{
     id:menuFrame
     side:preferences.side
     anchorOffset:vertical ? root.point.y-preferences.y : preferences.anchorX-preferences.x
    }
    onClosed:if(root.opened && root.settingsOnly)root.closeRequested()
    StackOption{text:I18n.tr('Display as Stack');marked:root.display==='stack';onTriggered:root.preferenceRequested('display','stack')}
    StackOption{text:I18n.tr('Display as Folder');marked:root.display==='folder';onTriggered:root.preferenceRequested('display','folder')}
    StackDivider{}
    StackOption{text:I18n.tr('Fan');marked:root.view==='fan';enabled:root.dockPosition==='bottom';onTriggered:root.chooseView('fan')}
    StackOption{text:I18n.tr('Grid');marked:root.view==='grid';onTriggered:root.chooseView('grid')}
    StackOption{text:I18n.tr('List');marked:root.view==='list';onTriggered:root.chooseView('list')}
    StackOption{text:I18n.tr('Automatic');marked:root.view==='automatic';onTriggered:root.chooseView('automatic')}
    StackDivider{}
    StackOption{text:I18n.tr('Sort by Name');marked:root.sort==='name';onTriggered:root.preferenceRequested('sort','name')}
    StackOption{text:I18n.tr('Sort by Date Added');marked:root.sort==='added';onTriggered:root.preferenceRequested('sort','added')}
    StackOption{text:I18n.tr('Sort by Date Modified');marked:root.sort==='modified';onTriggered:root.preferenceRequested('sort','modified')}
    StackOption{text:I18n.tr('Sort by Kind');marked:root.sort==='kind';onTriggered:root.preferenceRequested('sort','kind')}
    StackDivider{}
    StackOption{text:I18n.tr('Open in File Manager');onTriggered:{Quickshell.execDetached(['xdg-open',root.folder==='trash' ? 'trash:///':root.folder==='recent' ? Quickshell.env('HOME'):root.folder]);root.closeRequested()}}
    StackOption{text:I18n.tr('Put Back');height:visible ? implicitHeight:0;visible:root.trashStack;enabled:root.selection.length>0;onTriggered:{const uris=root.picked().map(f=>f.trashUri).filter(Boolean);if(uris.length)root.restoreRequested(uris)}}
    StackOption{text:I18n.tr('Empty Trash…');height:visible ? implicitHeight:0;visible:root.trashStack;enabled:fileModel.count>0;onTriggered:root.emptyRequested()}
    StackOption{text:I18n.tr('Clear Recent Files…');height:visible ? implicitHeight:0;visible:root.folder==='recent';onTriggered:root.clearRecentRequested()}
    StackOption{text:I18n.tr('Remove from Dock');height:visible ? implicitHeight:0;visible:!root.trashStack;onTriggered:root.removeRequested()}
   }
   Text{visible:!fileModel.count;anchors.centerIn:parent;text:I18n.tr('No items yet');color:Theme.textSecondary;font.pixelSize:14}
   Loader{
    id:content;active:!root.settingsOnly;x:14;y:root.fan ? 26:52;width:parent.width-28;height:parent.height-y-43
    sourceComponent:root.fan ? fanView : root.effectiveView==='grid' ? gridView:listView
   }
   Component{
    id:gridView
    Item{
     id:scrollFrame
     GridView{id:files;clip:true;width:parent.width-stackBar.width-12;height:parent.height;model:fileModel;cellWidth:width/5;cellHeight:106;cacheBuffer:106;boundsBehavior:Flickable.StopAtBounds
      Connections{target:root;function onSelectedIndexChanged(){files.positionViewAtIndex(root.selectedIndex,GridView.Contain)}}
      ScrollBar.vertical:ScrollBar{id:stackBar;objectName:"stack-scrollbar";parent:scrollFrame;x:parent.width-width;y:0;height:parent.height}
      delegate:FileTile{required property var payload;required property int index;item:payload;itemIndex:index;width:GridView.view.cellWidth;height:GridView.view.cellHeight;square:true}
     }
    }
   }
   Component{
    id:listView
    Item{
     id:scrollFrame
     ListView{id:files;clip:true;width:parent.width-stackBar.width-12;height:parent.height;model:fileModel;reuseItems:true;cacheBuffer:84;boundsBehavior:Flickable.StopAtBounds
      Connections{target:root;function onSelectedIndexChanged(){files.positionViewAtIndex(root.selectedIndex,ListView.Contain)}}
      ScrollBar.vertical:ScrollBar{id:stackBar;objectName:"stack-scrollbar";parent:scrollFrame;x:parent.width-width;y:0;height:parent.height}
      delegate:FileTile{required property var payload;required property int index;item:payload;itemIndex:index;width:ListView.view.width;height:42}
     }
    }
   }
   Component{
    id:fanView
    Item{
     Repeater{model:Math.min(9,fileModel.count)
      FileTile{required property int index;item:root.files[index] || ({});itemIndex:index;width:parent.width-25;height:56;y:(Math.min(9,fileModel.count)-index-1)*60;x:Math.pow(index,1.3)*2.2;fan:true}
     }
    }
   }
   Rectangle{
    anchors.bottom:parent.bottom;anchors.bottomMargin:9;anchors.horizontalCenter:parent.horizontalCenter;width:parent.width-28;height:29;radius:9;color:folderMouse.containsMouse ? MenuBarMetrics.selectedFill:root.fan ? MenuBarMetrics.submenuFill:MenuBarMetrics.menuBorder
    Text{anchors.centerIn:parent;text:(root.fan && fileModel.count>9 ? (root.cut ? I18n.tr('Show %1 of %2 items').arg(fileModel.count).arg(root.total):I18n.tr('Show all %1 items').arg(fileModel.count)):(root.cut ? I18n.tr('%1 of %2 items').arg(fileModel.count).arg(root.total)+' · ':'')+I18n.tr('Open in File Manager'))+'  ↗';color:Theme.textPrimary;font.pixelSize:12}
    MouseArea{id:folderMouse;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onClicked:{if(root.fan && fileModel.count>9)root.showAll=true;else{Quickshell.execDetached(['xdg-open',root.folder==='trash' ? 'trash:///':root.folder==='recent' ? Quickshell.env('HOME'):root.folder]);root.closeRequested()}}}
   }
  }
 }
 FileActions{id:fileActions;enabled:root.opened && !root.settingsOnly && !root.dragging && !root.dropMode;folder:root.folder;host:window.contentItem
  onRequested:(operation,entries,name,destination)=>root.fileActionRequested(operation,entries,name,destination)
  onRestoreRequested:uris=>root.restoreRequested(uris)
 }
 component FileTile:Item{
  id:entry

function padActivate() {root.activate(entry.item)}
        function padContext() {
            root.selectOnly(entry.itemIndex)
            const p=entry.mapToItem(window.contentItem,width/2,height/2)
            root.showFileMenu(entry.itemIndex,p.x,p.y)
        }
  property var item:({})
  property int itemIndex:0
  property bool square:false
  property bool fan:false
  readonly property bool nativeThreshold:fileMouse.drag.active
  onNativeThresholdChanged:if(nativeThreshold){fileMouse.moved=true;root.beginDrag(entry.item,fileMouse.pressModifiers,entry.source)}
  readonly property string thumbnail:root.thumbnailMap[item.path] || item.thumbnail || ''
  readonly property string source:thumbnail || (item.image ? 'file://'+item.path.split('/').map(encodeURIComponent).join('/') : item.directory ? IconResolver.forFolder():IconResolver.forFile(item.name || ''))
  Rectangle{anchors.fill:parent;anchors.margins:2;radius:9;color:root.selection.indexOf(entry.item.path)!==-1 ? (Theme.isLight ? '#26000000':'#3dffffff'):fileMouse.containsMouse ? (Theme.isLight ? '#10000000':'#16ffffff'):'transparent';visible:!entry.fan}
  Rectangle{visible:entry.fan;anchors.right:icon.left;anchors.rightMargin:10;anchors.verticalCenter:parent.verticalCenter;width:Math.min(label.implicitWidth+22,parent.width-85);height:28;radius:7;color:root.selection.indexOf(entry.item.path)!==-1 ? Theme.accent:fileMouse.containsMouse ? MenuBarMetrics.menuFill:MenuBarMetrics.submenuFill}
  Image{
   id:icon;property bool failed:false;Connections{target:entry;function onSourceChanged(){icon.failed=false}}
   onStatusChanged:if(status===Image.Error && !failed)failed=true
   width:entry.square ? 60:entry.fan ? 54:30;height:width
   x:entry.square ? (parent.width-width)/2 : entry.fan ? parent.width-width:8;y:entry.square ? 3:(parent.height-height)/2
   source:failed || !entry.source ? Qt.resolvedUrl(entry.item.directory ? 'fallback-folder.png':'fallback-file.png'):entry.source;autoTransform:true;sourceSize:Qt.size(128,128);fillMode:Image.PreserveAspectFit;asynchronous:true;smooth:true;mipmap:true
   rotation:entry.fan ? -entry.itemIndex*2.2:0
  }
  Text{
   id:label;textFormat:Text.PlainText;x:entry.square ? 3:entry.fan ? 32:48;y:entry.square ? 67:0;width:entry.square ? parent.width-6:entry.fan ? parent.width-108:parent.width-58;height:entry.square ? 34:parent.height
   text:entry.item.name || '';color:entry.fan && root.selection.indexOf(entry.item.path)!==-1 ? menuFrame.selectionText:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:entry.fan ? 12:11;elide:Text.ElideMiddle;wrapMode:entry.square ? Text.WrapAnywhere:Text.NoWrap;maximumLineCount:2
   horizontalAlignment:entry.square ? Text.AlignHCenter:entry.fan ? Text.AlignRight:Text.AlignLeft;verticalAlignment:Text.AlignVCenter
  }
  DropArea{id:folderDrop;anchors.fill:parent;enabled:!!entry.item.directory
   onContainsDragChanged:root.trackTarget(folderDrop)
   Component.onDestruction:root.dragTargets=root.dragTargets.filter(target=>target!==folderDrop)
   onEntered:drag=>{drag.accepted=drag.hasUrls;if(drag.accepted){openFolder.start()}}
   onExited:openFolder.stop()
   onDropped:drop=>{openFolder.stop();root.acceptDrop(drop,entry.item.path);if(root.dropMode)root.closeRequested()}
   Timer{id:openFolder;interval:650;onTriggered:root.folderRequested(entry.item.path)}
  }
  Item{id:dragProxy;width:1;height:1}
  MouseArea{id:fileMouse;anchors.fill:parent;acceptedButtons:Qt.LeftButton | Qt.RightButton;preventStealing:true;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;drag.target:pressedButtons===Qt.LeftButton ? dragProxy:null;drag.threshold:8
   property bool moved:false
   property bool wasSelected:false
   property int pressModifiers:0
   onPressed:mouse=>{pressModifiers=mouse.modifiers;moved=false;if(mouse.button===Qt.RightButton){if(root.selection.indexOf(entry.item.path)===-1)root.selectOnly(entry.itemIndex);root.selectedIndex=entry.itemIndex;return}wasSelected=root.pressItem(entry.itemIndex,mouse.modifiers)}
   onPositionChanged:if(drag.active){moved=true;root.beginDrag(entry.item,pressModifiers,entry.source)}
   onClicked:mouse=>{if(moved || root.dragging)return;if(mouse.button===Qt.RightButton){const p=entry.mapToItem(window.contentItem,mouse.x,mouse.y);root.showFileMenu(entry.itemIndex,p.x,p.y)}else root.clickItem(entry.itemIndex,pressModifiers,wasSelected)}
   onDoubleClicked:mouse=>{if(mouse.button===Qt.LeftButton && !moved && !root.dragging)root.activate(entry.item)}
  }
 }
}
