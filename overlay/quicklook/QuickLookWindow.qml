import qs.startup as Startup
import qs.file_drag
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtMultimedia
import Quickshell
import qs.services
import qs.components
import Quickshell.Io
FloatingWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

 id:window
 visible:window.contentPresented
 title:I18n.tr('Quickintosh Quick Look — ')+(window.info.name || '')
 onClosed:QuickLookState.close()
 color:'transparent';implicitWidth:Math.min(880,(window.screen?.width || 940)-60);implicitHeight:Math.min(650,(window.screen?.height || 710)-60);minimumSize:Qt.size(460,320)
 // Decode inside the existing preview before mapping its native window.
 // There is no fixed delay: a cached image can present immediately.
 readonly property bool readyToPresent:QuickLookState.error!=='' || (kind!=='' && (raster ? !!previewLoader.item?.contentReady:kind==='video' ? videoReadyUrl===String(info.url || ''):true))
 property string videoReadyUrl:''
 property bool contentPresented:false
 function presentContent(){if(QuickLookState.opened && readyToPresent && !window.presented){window.contentPresented=true;window.presented=true;window.motionProgress=1}}
 onReadyToPresentChanged:if(readyToPresent && QuickLookState.opened)Qt.callLater(window.presentContent)
 onVisibleChanged:{QuickLookState.windowPresented=visible;if(visible && QuickLookState.opened){QuickLookState.focusPending=true;QuickLookState.focusSent=false;QuickLookState.focusDeadline=Date.now()+1800;QuickLookState.requestFocus()}}
 property bool glassReady: true
 readonly property rect glassRegion: Qt.rect(QuickLookState.geometry.x || 0, QuickLookState.geometry.y || 0, window.width, window.height)
 readonly property bool videoFrames:window.kind==='video' && video.contentRect.width>0 && video.contentRect.height>0
 property real zoom:1
 onFilePathChanged:{zoom=1;angle=0;indexSheet=false}
 onPreviewUrlChanged:if(previewLoader?.item?.objectName==='quicklook-image-scroll'){previewLoader.item.contentX=0;previewLoader.item.contentY=0}
 property real angle:0
 property bool indexSheet:false
 onIndexSheetChanged:{if(indexSheet){player.pause();picked=QuickLookState.index}keys.forceActiveFocus()}
 // The tile of the index sheet that Return opens.
 property int picked:0
 function openPicked(i){if(i<0 || i>=QuickLookState.paths.length)return;window.indexSheet=false;QuickLookState.show(QuickLookState.paths,i,QuickLookState.context)}
 function pick(key,columns,rows){
  const last=QuickLookState.paths.length-1,by={[Qt.Key_Left]:-1,[Qt.Key_Right]:1,[Qt.Key_Up]:-columns,[Qt.Key_Down]:columns,[Qt.Key_PageUp]:-columns*rows,[Qt.Key_PageDown]:columns*rows}[key]
  if(key===Qt.Key_Home || key===Qt.Key_End){picked=key===Qt.Key_Home ? 0:last;return true}
  if(by===undefined)return false
  let next=picked+by
  // In the column it is in, but the last row can be shorter.
  if(next<0)next=by===-1 ? 0:picked%columns
  else if(next>last)next=Math.floor(picked/columns)<Math.floor(last/columns) ? last:picked
  picked=Math.max(0,next)
  return true
 }
 readonly property color wash:Theme.isLight ? '#10000000':'#16ffffff'
 readonly property color hairline:Theme.isLight ? '#20000000':'#26ffffff'
 readonly property bool turned:Math.abs(angle%180)===90
 function displayName(path){
  const name=path.split('/').pop()
  if(!path.startsWith('file:'))return name
  try{return decodeURIComponent(name)}catch(_){return name}
 }
 property bool imageDragging:false
 readonly property color foreground:Theme.isLight ? '#202127':'#f6f7fb'
 readonly property color secondary:Theme.isLight ? '#535761':'#b9bbc5'
 property var retainedInfo: ({})
 property bool presented: false
 readonly property var info:QuickLookState.opened ? QuickLookState.data : retainedInfo
 readonly property string fileUrl:info.url || ''
 readonly property string filePath:info.path || ''
 readonly property string fileName:info.name || ''
 readonly property string previewUrl:info.preview || ''
 readonly property var dragMimeData:({'text/uri-list':fileUrl+'\r\n','text/plain':filePath})
 property real motionProgress:0
 onMotionProgressChanged:QuickLookState.presentationProgress=motionProgress
 function finishPresentation(){
  if(QuickLookState.opened)return
  window.motionProgress=0
  window.contentPresented=false
  player.stop();trimPopup.close();shareMenu.close();window.fullscreen=false
  window.retainedInfo=({})
 }
 Connections {
  target: QuickLookState
  function onDataChanged() { if (QuickLookState.opened) window.retainedInfo=QuickLookState.data }
  function onOpenedChanged() {
   if (QuickLookState.opened) {
    window.retainedInfo=QuickLookState.data
    Qt.callLater(window.presentContent)
   } else {
    window.presented=false
    window.finishPresentation()
   }
  }
 }
 readonly property string kind:info.kind || ''
 readonly property bool raster:['image','pdf'].includes(kind)
 Shortcut{sequence:'Space';enabled:QuickLookState.opened && !trimPopup.opened && !shareMenu.visible;context:Qt.ApplicationShortcut;onActivated:window.closePreview()}
 Shortcut{sequence:'Escape';enabled:QuickLookState.opened && !trimPopup.opened && !shareMenu.visible;context:Qt.ApplicationShortcut;onActivated:window.stepBack()}
 function actionIcon(label){return ({'✂':'scissors','×':'x','⛶':'maximize','‹':'chevron-left','›':'chevron-right','✎':'edit-3','↶':'rotate-ccw','▦':'grid','↗':'external-link','⋯':'more-horizontal','−':'minus','+':'plus','Ⅱ':'pause','▶':'play','󰖁':'volume-x','󰕾':'volume-2'})[label] || ''}
 readonly property bool fileReady:!!filePath && !QuickLookState.error && !QuickLookState.loading && !QuickLookState.opening
 readonly property bool canEdit:fileReady && raster && !!previewUrl && !indexSheet && !QuickLookState.error
 readonly property bool canMarkup:canEdit && CaptureState.enabled && !CaptureState.busy // editFile starts its program
 readonly property bool canTrim:fileReady && !indexSheet && player.duration>0 && !QuickLookState.saving && !QuickLookState.error
 readonly property bool browseFiles:QuickLookState.paths.length>1 || QuickLookState.finderPreview
 function markup(){
  if(!canMarkup)return
  const file=previewUrl
  CaptureState.editFile(file)
  QuickLookState.close()
 }
 function reveal(){if(fileReady)Quickshell.execDetached(['quickintosh-finder','--select',filePath])}
 function closePreview(){QuickLookState.close()}
 function stepBack(){if(indexSheet)indexSheet=false;else closePreview()}
 function timeText(ms){const s=Math.floor(ms/1000);return (s>=3600 ? Math.floor(s/3600)+':':'')+String(Math.floor(s/60)%60).padStart(2,'0')+':'+String(s%60).padStart(2,'0')}
 function sizeText(n){return n>=1048576 ? (n/1048576).toFixed(1)+' MB':n>=1024 ? (n/1024).toFixed(1)+' KB':n+' B'}
 Connections{target:QuickLookState;function onActivated(){Qt.callLater(()=>keys.forceActiveFocus())}function onOpenedChanged(){if(QuickLookState.opened){window.indexSheet=false;Qt.callLater(()=>keys.forceActiveFocus())}else{player.pause();trimPopup.close();shareMenu.close()}}}
 Process {
  command: ['hyprctl', '-j', 'hyprglass', 'status']
  running: true
  stdout: StdioCollector {
   onStreamFinished: {
    try { window.glassReady = JSON.parse(text).versionCheck === 'match' }
    catch (_) { window.glassReady = false }
   }
  }
 }
 FocusScope{
  id:keys;anchors.fill:parent;focus:true
  enabled:QuickLookState.opened
  opacity:1
  scale:1
  transformOrigin:Item.Center
  Keys.onPressed:event=>{
   if(shareMenu.visible || trimPopup.opened)return
   if(event.key===Qt.Key_Escape){window.stepBack();event.accepted=true}
   else if(event.key===Qt.Key_Space && !(event.modifiers & Qt.ControlModifier)){window.closePreview();event.accepted=true}
   else if((event.key===Qt.Key_Return || event.key===Qt.Key_Enter) && (event.modifiers & (Qt.ControlModifier|Qt.MetaModifier)) && QuickLookState.paths.length>1){if(!event.isAutoRepeat)window.indexSheet=!window.indexSheet;event.accepted=true}
   else if(window.indexSheet){if(event.key===Qt.Key_Return || event.key===Qt.Key_Enter){if(!event.isAutoRepeat)window.openPicked(window.picked);event.accepted=true}else event.accepted=window.pick(event.key,sheet.columns,Math.max(1,Math.floor(sheet.height/sheet.cellHeight)))}
   else if(event.key===Qt.Key_Return || event.key===Qt.Key_Enter){if(window.fileReady && !event.isAutoRepeat)QuickLookState.openDefault();event.accepted=true}
   else if(event.key===Qt.Key_Left || event.key===Qt.Key_Up || event.key===Qt.Key_Right || event.key===Qt.Key_Down){QuickLookState.navigate(event.key===Qt.Key_Up ? 2:event.key===Qt.Key_Down ? 3:event.key===Qt.Key_Left ? 4:5);event.accepted=true}
   else if(event.key===Qt.Key_Plus || event.key===Qt.Key_Equal){window.zoom=Math.min(5,window.zoom+.25);event.accepted=true}
   else if(event.key===Qt.Key_Minus){window.zoom=Math.max(.25,window.zoom-.25);event.accepted=true}
  }
  Rectangle{
   // Cover the native glass surface. Hyprland clips its outer corners.
   id:surface;anchors.fill:parent
   color:window.glassReady && !Theme.plainSurfaces ? (Theme.isLight ? '#dcf6f6f8' : '#dc202023') : (Theme.isLight ? '#f6f6f8' : '#202023')
   opacity:window.imageDragging ? .4 : 1
   Rectangle{
    anchors.fill:content;anchors.margins:-5;radius:14
    color:Theme.isLight ? '#baffffff':'#64000000'
    border.width:1;border.color:window.hairline
   }
   Item{
    id:header;height:60;anchors{left:parent.left;right:parent.right;top:parent.top}
    MouseArea{anchors.fill:parent;onPressed:window.startSystemMove()
onDoubleClicked:window.fullscreen=!window.fullscreen}
    Capsule{group:leftActions}
    Capsule{group:rightActions}
    Row{id:leftActions;anchors.left:parent.left;anchors.leftMargin:17;anchors.verticalCenter:parent.verticalCenter;spacing:2
     Action{label:I18n.tr('×');danger:true;tip:I18n.tr('Close');onTriggered:window.closePreview()}
     Action{visible:window.width>=520;label:'⛶';tip:window.fullscreen ? I18n.tr('Exit Full Screen'):I18n.tr('Full Screen');selected:window.fullscreen;onTriggered:window.fullscreen=!window.fullscreen}
     Action{visible:window.width>=620 && window.browseFiles;label:I18n.tr('‹');tip:I18n.tr('Previous file');enabled:QuickLookState.context==='finder' || QuickLookState.index>0;onTriggered:QuickLookState.navigate(4)}
     Action{visible:window.width>=620 && window.browseFiles;label:I18n.tr('›');tip:I18n.tr('Next file');enabled:QuickLookState.context==='finder' || QuickLookState.index<QuickLookState.paths.length-1;onTriggered:QuickLookState.navigate(5)}
    }
    Text{textFormat:Text.PlainText;id:fileTitle;anchors.verticalCenter:parent.verticalCenter;anchors.left:leftActions.right;anchors.right:rightActions.left;anchors.margins:16
     text:window.indexSheet ? I18n.tr('Index Sheet') : window.info.name || I18n.tr('Quick Look');elide:Text.ElideMiddle;horizontalAlignment:Text.AlignLeft;color:window.foreground;font.family:'SF Pro Display';font.pixelSize:14;font.weight:Font.DemiBold
     SafeFileDrag {id:titleDrag; width:1;height:1
      active:titleMouse.drag.active;supportedActions:Qt.CopyAction | Qt.MoveAction;proposedAction:Qt.CopyAction
      mimeData:window.dragMimeData;imageSource:window.raster ? window.previewUrl:IconResolver.forFile(window.fileName);imageSourceSize:Qt.size(80,80)
     }
     MouseArea{id:titleMouse;anchors.fill:parent;drag.target:titleDrag;drag.threshold:8;cursorShape:Qt.OpenHandCursor}
    }
    Row{id:rightActions;anchors.right:openButton.left;anchors.rightMargin:12;anchors.verticalCenter:parent.verticalCenter;spacing:2
     Action{label:'✎';tip:I18n.tr('Markup a copy');visible:window.raster && window.width>=720;enabled:window.canMarkup;onTriggered:window.markup()}
     Action{label:'✂';tip:I18n.tr('Trim');visible:['audio','video'].includes(window.kind) && window.width>=660;enabled:window.canTrim;onTriggered:trimPopup.open()}
     Action{label:I18n.tr('↶');tip:I18n.tr('Rotate preview');visible:window.raster && window.width>=760;enabled:window.canEdit;onTriggered:window.angle-=90}
     Action{label:'▦';selected:window.indexSheet;tip:I18n.tr('Index Sheet');visible:QuickLookState.paths.length>1 && window.width>=820;onTriggered:window.indexSheet=!window.indexSheet}
     Action{visible:window.width>=860;label:'↗';tip:I18n.tr('Show in Finder');enabled:window.fileReady;onTriggered:window.reveal()}
     Action{id:more;label:'⋯';selected:shareMenu.visible;tip:I18n.tr('More actions')
      onTriggered:{
       const point=more.mapToItem(keys,more.width,more.height)
       shareMenu.x=Math.max(8,Math.min(window.width-shareMenu.width-8,point.x-shareMenu.width))
       shareMenu.y=point.y+7
       shareMenu.open()
      }
     }
    }
    Action{
     id:openButton;anchors.right:parent.right;anchors.rightMargin:14;anchors.verticalCenter:parent.verticalCenter
     label:!window.info.application ? I18n.tr('Open With')+'…':window.width>=640 ? I18n.tr('Open with %1').arg(window.info.application):I18n.tr('Open')
     wide:true;tip:window.info.application ? I18n.tr('Open with %1').arg(window.info.application):I18n.tr('Open with another app…');enabled:window.fileReady
     onTriggered:QuickLookState.openDefault()
    }
   }
   Item{
    id:content;anchors{top:header.bottom;left:parent.left;right:parent.right;bottom:footer.top}
anchors.margins:18;anchors.topMargin:6;anchors.bottomMargin:8;clip:true
    VideoOutput{id:video;anchors.fill:parent;anchors.bottomMargin:50;visible:window.kind==='video' && !window.indexSheet;fillMode:VideoOutput.PreserveAspectFit;endOfStreamPolicy:VideoOutput.KeepLastFrame}
    Loader{id:previewLoader;anchors.fill:parent;active:!QuickLookState.error && window.kind!=='' && !window.indexSheet
     sourceComponent:window.raster ? imagePreview:window.kind==='video' || window.kind==='audio' ? mediaPreview:window.kind==='text' || window.kind==='binary' ? textPreview:window.kind==='archive' ? directoryPreview:window.kind==='font' ? fontPreview:genericPreview
    }
    BusyIndicator{anchors.centerIn:parent;running:QuickLookState.loading && !['image','video','audio'].includes(window.kind);visible:running}
    Text{textFormat:Text.PlainText;anchors.centerIn:parent;width:parent.width-60;text:I18n.tr(QuickLookState.error);color:Theme.isLight ? '#ae2820':'#ffb4ad';font.pixelSize:14;wrapMode:Text.Wrap;horizontalAlignment:Text.AlignHCenter;visible:QuickLookState.error!==''}
    GridView{anchors.fill:parent;id:sheet;visible:window.indexSheet;model:visible ? QuickLookState.paths:null
     readonly property int columns:Math.max(1,Math.floor(width/146))
     cellWidth:width/columns;cellHeight:136;clip:true
     // Not currentIndex: the grid has no tiles yet when the sheet opens, and forgets it.
     function follow(){positionViewAtIndex(window.picked,GridView.Contain)}
     onVisibleChanged:if(visible)Qt.callLater(follow)
     Connections{target:window;function onPickedChanged(){if(sheet.visible)sheet.follow()}}
     ScrollBar.vertical:ScrollBar{}
     delegate:Rectangle{required property string modelData;required property int index;width:sheet.cellWidth-8;height:128;radius:14
      readonly property bool chosen:index===window.picked
      Accessible.role:Accessible.Button;Accessible.name:window.displayName(modelData);Accessible.selected:chosen;Accessible.onPressAction:window.openPicked(index)
      color:chosen ? '#307daaff':tile.containsMouse ? window.wash:'transparent'
      border.width:chosen ? 2:0;border.color:'#508df8'
      Image{anchors.top:parent.top;anchors.topMargin:8;anchors.horizontalCenter:parent.horizontalCenter;width:110;height:75;fillMode:Image.PreserveAspectFit;source:/\.(png|jpe?g|webp|gif|svg|avif)$/i.test(modelData) ? QuickLookState.urlFor(modelData):IconResolver.forFile(modelData);asynchronous:true;sourceSize:Qt.size(220,150)}
      Text{textFormat:Text.PlainText;anchors.bottom:parent.bottom;anchors.bottomMargin:8;width:parent.width-12;anchors.horizontalCenter:parent.horizontalCenter;text:window.displayName(modelData);color:window.foreground;elide:Text.ElideMiddle;horizontalAlignment:Text.AlignHCenter;font.pixelSize:11}
      MouseArea{id:tile;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onClicked:window.openPicked(index)}
     }
    }
   }
   RowLayout{
    id:footer;height:36;anchors{left:parent.left;right:parent.right;bottom:parent.bottom}
anchors.margins:17;anchors.bottomMargin:10;spacing:10
    Text{textFormat:Text.PlainText;Layout.fillWidth:true;text:QuickLookState.saving ? I18n.tr('Saving copy…'):I18n.tr(QuickLookState.notice) || (window.info.mime ? window.info.mime+' · '+window.sizeText(window.info.size || 0):'');color:window.secondary;elide:Text.ElideMiddle;font.family:'SF Pro Text';font.pixelSize:11}
    Rectangle{
     visible:window.raster && !window.indexSheet
     implicitWidth:tools.implicitWidth+6;implicitHeight:tools.implicitHeight+6
     radius:height/2;color:window.wash;border.color:window.hairline
     RowLayout{
      id:tools;spacing:4;anchors.centerIn:parent
     Action{label:I18n.tr('Save rotation');wide:true;visible:window.raster && window.angle%360!==0;tip:I18n.tr('Save a rotated copy');enabled:window.canEdit && !QuickLookState.saving;onTriggered:{QuickLookState.saving=true;QuickLookState.send({action:'rotate',path:window.kind==='pdf' ? window.info.preview:window.info.path,document:window.kind==='pdf' ? window.filePath:'',page:window.info.page || 1,degrees:window.angle})}}
    Action{objectName:'quicklook-zoom-out';label:I18n.tr('−');visible:window.raster;tip:I18n.tr('Zoom out');enabled:window.canEdit && window.zoom>.25;onTriggered:window.zoom=Math.max(.25,window.zoom-.25)}
    Text{objectName:'quicklook-zoom-label';textFormat:Text.PlainText;visible:window.raster;text:Math.round(window.zoom*100)+'%';color:window.foreground;font.pixelSize:11}
    Action{objectName:'quicklook-zoom-in';label:I18n.tr('+');visible:window.raster;tip:I18n.tr('Zoom in');enabled:window.canEdit && window.zoom<5;onTriggered:window.zoom=Math.min(5,window.zoom+.25)}
    Action{label:I18n.tr('‹');visible:window.kind==='pdf';enabled:window.fileReady && (window.info.page || 1)>1;tip:I18n.tr('Previous page');onTriggered:QuickLookState.inspect(window.info.page-1)}
    Text{textFormat:Text.PlainText;visible:window.kind==='pdf';text:(window.info.page || 1)+' / '+(window.info.pages || 1);color:window.foreground;font.pixelSize:11}
    Action{label:I18n.tr('›');visible:window.kind==='pdf';enabled:window.fileReady && window.info.page<window.info.pages;tip:I18n.tr('Next page');onTriggered:QuickLookState.inspect(window.info.page+1)}
     }
    }
   }
  }
  Rectangle{
   id:hint;objectName:'quicklook-hint';z:80
   property Item owner:null
   readonly property point point:owner ? owner.mapToItem(keys,owner.width/2,owner.height/2):Qt.point(0,0)
   visible:!!owner && owner.hovered && !owner.down && window.contentPresented
   width:Math.min(keys.width-24,hintLabel.implicitWidth+22);height:28;radius:10
   Rectangle{z:-1;anchors.fill:parent;anchors.margins:-1;radius:11;color:"transparent";border.color:"#20000000"}
   x:Math.round(Math.max(12,Math.min(keys.width-width-12,point.x-width/2)))
   y:Math.round(point.y+(point.y<keys.height/2 ? 25:-height-25))
   color:Theme.isLight ? '#fafafafa':'#fa343436'
   border.color:window.hairline
   Text{id:hintLabel;anchors.centerIn:parent;width:parent.width-20;textFormat:Text.PlainText
    text:hint.owner?.tip || '';elide:Text.ElideMiddle;horizontalAlignment:Text.AlignHCenter
    font.family:'SF Pro Text';font.pixelSize:12;color:window.foreground}
  }
  // Native resize grabs start inside the client, clear of the outside-click shield.
  Repeater{
   model:[Qt.LeftEdge,Qt.RightEdge,Qt.TopEdge,Qt.BottomEdge,Qt.LeftEdge|Qt.TopEdge,Qt.RightEdge|Qt.TopEdge,Qt.LeftEdge|Qt.BottomEdge,Qt.RightEdge|Qt.BottomEdge]
   delegate:MouseArea{
    required property int modelData
    readonly property bool horizontal:!!(modelData & (Qt.LeftEdge|Qt.RightEdge))
    readonly property bool vertical:!!(modelData & (Qt.TopEdge|Qt.BottomEdge))
    width:horizontal ? (vertical ? 12:6):window.width-24
    height:vertical ? (horizontal ? 12:6):window.height-24
    x:modelData & Qt.RightEdge ? window.width-width:horizontal ? 0:12
    y:modelData & Qt.BottomEdge ? window.height-height:vertical ? 0:12
    z:50;enabled:!window.fullscreen
    cursorShape:horizontal && vertical ? (!!(modelData & Qt.LeftEdge)===!!(modelData & Qt.TopEdge) ? Qt.SizeFDiagCursor:Qt.SizeBDiagCursor):horizontal ? Qt.SizeHorCursor:Qt.SizeVerCursor
    onPressed:event=>{event.accepted=true;window.startSystemResize(modelData)}
   }
  }
 }
 Component{id:imagePreview
  Flickable{id:imageScroll;objectName:'quicklook-image-scroll';readonly property bool contentReady:window.info.mime==='image/gif' ? animation.status===AnimatedImage.Ready:rasterImage.status===Image.Ready;contentWidth:width*window.zoom;contentHeight:height*window.zoom;clip:true;boundsBehavior:Flickable.StopAtBounds
   WheelHandler{
    acceptedModifiers:Qt.ControlModifier
    acceptedDevices:PointerDevice.Mouse | PointerDevice.TouchPad
    target:null
    onWheel:event=>{
     const delta=event.angleDelta.y || event.pixelDelta.y
     if(!delta)return
     const oldZoom=window.zoom
     const nextZoom=Math.max(.25,Math.min(5,oldZoom*Math.pow(1.15,delta/120)))
     const point=Qt.point(event.x,event.y)
     const x=(imageScroll.contentX+point.x)/oldZoom
     const y=(imageScroll.contentY+point.y)/oldZoom
     window.zoom=nextZoom
     imageScroll.contentX=Math.max(0,Math.min(imageScroll.contentWidth-imageScroll.width,x*nextZoom-point.x))
     imageScroll.contentY=Math.max(0,Math.min(imageScroll.contentHeight-imageScroll.height,y*nextZoom-point.y))
     event.accepted=true
    }
   }
   Item{id:image
    width:(window.turned ? imageScroll.height:imageScroll.width)*window.zoom
    height:(window.turned ? imageScroll.width:imageScroll.height)*window.zoom
    x:(Math.max(imageScroll.width,imageScroll.contentWidth)-width)/2
    y:(Math.max(imageScroll.height,imageScroll.contentHeight)-height)/2
    rotation:window.angle
    Image{id:rasterImage;anchors.fill:parent;visible:window.info.mime!=='image/gif';source:window.info.mime!=='image/gif' ? window.info.preview || '':'';fillMode:Image.PreserveAspectFit;asynchronous:true;cache:true;retainWhileLoading:true;autoTransform:true;sourceSize:Qt.size(Math.ceil((window.width-32)*window.zoom*(window.screen?.devicePixelRatio || 1)),Math.ceil((window.height-110)*window.zoom*(window.screen?.devicePixelRatio || 1)));onStatusChanged:if(status===Image.Error)QuickLookState.error='Preview is unavailable for this image format.'}
    AnimatedImage{id:animation;anchors.fill:parent;visible:window.info.mime==='image/gif';source:window.info.mime==='image/gif' ? window.info.preview || '':'';fillMode:Image.PreserveAspectFit;asynchronous:true;playing:QuickLookState.opened;cache:false;onStatusChanged:if(status===AnimatedImage.Error)QuickLookState.error='Preview is unavailable for this image format.'}
    SafeFileDrag {width:1;height:1
     active:imageDrag.active;mimeData:window.dragMimeData;supportedActions:Qt.CopyAction | Qt.MoveAction;proposedAction:Qt.CopyAction;imageSource:window.info.preview || '';imageSourceSize:Qt.size(96,96)
     onStarted:window.imageDragging=true
     onFinished:window.imageDragging=false
     DragHandler{id:imageDrag;target:null;acceptedModifiers:Qt.AltModifier}
    }
   }
   ScrollBar.vertical:ScrollBar{objectName:'quicklook-image-vertical-scroll'}
ScrollBar.horizontal:ScrollBar{objectName:'quicklook-image-horizontal-scroll'}
  }
 }
 Connections{target:video.videoSink;function onVideoFrameChanged(){if(window.kind==='video' && video.videoSink.videoSize.width>0 && video.videoSink.videoSize.height>0)window.videoReadyUrl=String(window.info.url || '')}}
 MediaPlayer{id:player;source:(QuickLookState.opened || window.contentPresented) && ['video','audio'].includes(window.kind) ? window.info.url || '':'';audioOutput:AudioOutput{id:audio;volume:.65}
videoOutput:video
  onErrorOccurred:(code,message)=>QuickLookState.error=message
  // A voice message in an MP4 has no first picture to wait for.
  onMediaStatusChanged:if(window.kind==='video' && !hasVideo && (mediaStatus===MediaPlayer.LoadedMedia || mediaStatus===MediaPlayer.BufferedMedia))window.videoReadyUrl=String(window.info.url || '')
  onPlaybackStateChanged:QuickLookState.mediaPlaying=playbackState===MediaPlayer.PlayingState
  onSourceChanged:{window.videoReadyUrl='';video.clearOutput();if(source.toString()!=='')play()}
 }
 Component{id:mediaPreview
  Item{
   Loader{active:window.contentPresented && window.kind==='audio';anchors.centerIn:parent;sourceComponent:CFVI{size:88;icon:Quickshell.shellPath('quicklook/icons/music.svg');color:window.secondary}}
   RowLayout{anchors{bottom:parent.bottom;left:parent.left;right:parent.right}
height:42;spacing:10
    Action{label:player.playbackState===MediaPlayer.PlayingState ? 'Ⅱ':'▶';tip:player.playbackState===MediaPlayer.PlayingState ? I18n.tr('Pause'):I18n.tr('Play');onTriggered:player.playbackState===MediaPlayer.PlayingState ? player.pause():player.play()}
    Text{textFormat:Text.PlainText;text:window.timeText(player.position);color:window.foreground;font.pixelSize:11}
    MediaSlider{id:seek;enabled:player.seekable && player.duration>0;Layout.fillWidth:true;from:0;to:Math.max(1,player.duration);onMoved:player.position=value;Binding{target:seek;property:'value';value:player.position;when:!seek.pressed}}
    Text{textFormat:Text.PlainText;text:window.timeText(player.duration);color:window.foreground;font.pixelSize:11}
    Action{label:audio.muted ? '󰖁':'󰕾';selected:audio.muted;tip:audio.muted ? I18n.tr('Unmute audio'):I18n.tr('Mute audio');onTriggered:audio.muted=!audio.muted}
    MediaSlider{Layout.preferredWidth:85;from:0;to:1;value:audio.volume;onMoved:{audio.volume=value;audio.muted=false}}
   }
  }
 }
 Component{id:textPreview;ScrollView{clip:true;TextArea{Keys.forwardTo:[keys];text:window.info.text || '';readOnly:true;selectByMouse:true;textFormat:TextEdit.PlainText;wrapMode:TextEdit.Wrap;font.family:'SF Mono';font.pixelSize:13;color:window.foreground;selectionColor:'#3878c8';selectedTextColor:'white';padding:14;background:null}}}
 Component{id:directoryPreview
  ListView{clip:true;model:window.info.entries || [];spacing:2;ScrollBar.vertical:ScrollBar{}
   delegate:Rectangle{required property var modelData;required property int index;width:ListView.view.width;height:36;color:index%2 ? window.wash:'transparent';radius:6
    Text{textFormat:Text.PlainText;anchors.left:parent.left;anchors.leftMargin:12;anchors.verticalCenter:parent.verticalCenter;width:parent.width-20;text:(modelData.directory ? '▸  ':'')+modelData.name;color:window.foreground;elide:Text.ElideMiddle;font.pixelSize:12}
   }
  }
 }
 Component{id:fontPreview;ScrollView{clip:true;FontLoader{id:font;source:window.info.url || ''}TextArea{readOnly:true;text:I18n.tr('Aa Bb Cc\n\nThe quick brown fox jumps over the lazy dog.\n0123456789\n\nÁÀÂÃÉÊÍÓÔÕÚÇ');font.family:font.name;font.pixelSize:36;color:window.foreground;background:null;wrapMode:TextEdit.Wrap}}}
 Component{id:genericPreview;Item{Image{anchors.centerIn:parent;width:120;height:120;source:window.kind==='directory' ? IconResolver.forFolder():IconResolver.forFile(window.info.name || '');fillMode:Image.PreserveAspectFit}}}
 component Command:MenuItem{
  id:entry;hoverEnabled:true
  implicitHeight:visible ? 32:0
  leftPadding:12;rightPadding:12
  contentItem:Text{
   text:entry.text;textFormat:Text.PlainText;font.family:'SF Pro Text';font.pixelSize:13
   color:entry.highlighted && entry.enabled ? 'white':window.foreground
   opacity:entry.enabled ? 1:.45;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight
  }
  background:Rectangle{radius:9;color:entry.highlighted && entry.enabled ? (entry.down ? '#005bc4':'#0877e8'):'transparent'}
 }
 Menu{
  id:shareMenu;parent:keys;width:Math.min(window.width-16,Math.max(226,implicitContentWidth+16));height:Math.min(implicitHeight,window.height-y-10)
  padding:6;modal:true;focus:true;closePolicy:Popup.CloseOnEscape | Popup.CloseOnPressOutside
  background:Rectangle{radius:15;color:MenuBarMetrics.submenuFill;border.color:MenuBarMetrics.submenuBorder}
  Command{text:I18n.tr('Rotate preview');visible:window.raster;enabled:window.canEdit;onTriggered:window.angle-=90}
  Command{text:I18n.tr('Markup a copy');visible:window.raster;enabled:window.canMarkup;onTriggered:window.markup()}
  Command{text:I18n.tr('Trim…');visible:['audio','video'].includes(window.kind);enabled:window.canTrim;onTriggered:trimPopup.open()}
  Command{text:I18n.tr('Index Sheet');visible:QuickLookState.paths.length>1;onTriggered:window.indexSheet=!window.indexSheet}
  Command{text:window.fullscreen ? I18n.tr('Exit Full Screen'):I18n.tr('Full Screen');onTriggered:window.fullscreen=!window.fullscreen}
  Command{text:I18n.tr('Open with another app…');enabled:window.fileReady;onTriggered:QuickLookState.openDefault(true)}
  Command{text:I18n.tr('Show in Finder');enabled:window.fileReady;onTriggered:window.reveal()}
  Command{text:I18n.tr('Copy file location');enabled:window.fileReady;onTriggered:Quickshell.execDetached(['wl-copy','--',window.info.path])}
 }
 TrimDialog{
  id:trimPopup;parent:keys;fileName:window.info.name || '';mediaKind:window.kind;durationMs:player.duration
  onOpened:player.pause()
  onPreviewRequested:position=>player.position=position
  onTrimAccepted:(start,end)=>{QuickLookState.saving=true;QuickLookState.send({action:'trim',path:window.info.path,start:start/1000,end:end/1000})}
 }
 component MediaSlider:Slider{
  id:control;hoverEnabled:true;opacity:enabled ? 1:.4;focusPolicy:Qt.NoFocus;implicitHeight:28;leftPadding:5;rightPadding:5
  background:Rectangle{x:control.leftPadding;y:(control.height-height)/2;width:control.availableWidth;height:3;radius:2;color:Theme.isLight ? '#30202127':'#40ffffff'
   Rectangle{width:control.visualPosition*parent.width;height:parent.height;radius:2;color:window.foreground}
  }
  handle:Rectangle{x:control.leftPadding+control.visualPosition*(control.availableWidth-width);y:(control.height-height)/2;width:control.pressed ? 14:control.hovered ? 12:10;height:width;radius:width/2;color:window.foreground;border.width:1;border.color:Theme.isLight ? '#20000000':'#30ffffff'}
 }
 component Capsule:Rectangle{
  required property Item group
  anchors.centerIn:group;width:group.width+6;height:group.height+6;radius:height/2
  color:window.wash;border.color:window.hairline
 }
 component Action:Rectangle{
  property bool danger:false
  property bool selected:false
  readonly property bool hovered:enabled && visible && mouse.containsMouse && !shareMenu.visible && !trimPopup.opened
  readonly property bool down:enabled && mouse.pressed && mouse.containsMouse
  objectName:'quicklook-'+tip
  activeFocusOnTab:true
  Keys.onReturnPressed:if(enabled)triggered()
  Keys.onEnterPressed:if(enabled)triggered()
  Accessible.role:Accessible.Button
  Accessible.name:tip || label
  Accessible.onPressAction:if(enabled)triggered()
  id:action
  property string label:'';property string tip:'';property bool wide:false
  readonly property string symbol:window.actionIcon(label)
  signal triggered()
  width:wide ? Math.min(168,Math.max(82,actionLabel.implicitWidth+24)):30;height:wide ? 34:30;radius:height/2
  color:danger && hovered ? (down ? '#bd3128':'#e34339')
        :down ? (Theme.isLight ? '#37000000':'#55ffffff')
        :selected && hovered ? (Theme.isLight ? '#550078ff':'#824d9cff')
        :selected ? (Theme.isLight ? '#350078ff':'#554d9cff')
        :hovered ? (Theme.isLight ? '#1e000000':'#22ffffff')
        :wide ? window.wash:'transparent'
  border.width:activeFocus ? 2:wide ? 1:0
  border.color:activeFocus ? '#4599ff':window.hairline
  opacity:enabled ? 1:.35
  Text{id:actionLabel;visible:action.wide || !action.symbol;textFormat:Text.PlainText;anchors.fill:parent;anchors.leftMargin:action.wide ? 10:0;anchors.rightMargin:anchors.leftMargin;text:action.label;color:window.foreground;font.family:'SF Pro Text';font.pixelSize:action.wide ? 12:18;font.weight:Font.DemiBold;elide:Text.ElideRight;horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter}
  // The window is used again, and a VectorImage stays empty in one that was closed: a new one each time.
  Loader{active:window.contentPresented && !action.wide && !!action.symbol;anchors.centerIn:parent;sourceComponent:CFVI{size:17;icon:action.symbol ? Quickshell.shellPath('quicklook/icons/'+action.symbol+'.svg'):'';color:action.danger && action.hovered ? 'white':window.foreground}}
  MouseArea{id:mouse;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onClicked:action.triggered()}
  Timer{
   interval:520;running:action.hovered && !mouse.pressed && window.contentPresented
   onTriggered:hint.owner=action
  }
  onHoveredChanged:if(!hovered && hint && hint.owner===action)hint.owner=null
  onDownChanged:if(down && hint.owner===action)hint.owner=null
 }
}
