import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import QtQuick.Dialogs
import Quickshell
import Quickshell.Widgets
import qs.services
Item{
 id:root;objectName:'shelf-queue'
 property bool showPlayer:true
 property bool inlineActions:false
 signal requestLyrics()
 signal requestOutput()
 onRequestLyrics:if(!inlineActions)ShelfState.reveal(9)
 onRequestOutput:if(!inlineActions)ShelfState.togglePlayer(root.QsWindow.window?.screen?.name || '')
 property var reviewQueue:null
 readonly property string watchId:String(Date.now())+String(Math.random())
 signal closeQueue()
 signal requestReorder(string trackId,string anchorId,string position,string revision)
 onRequestReorder:(trackId,anchorId,position,revision)=>ShelfState.moveQueue(player,trackId,anchorId,position,revision)
 readonly property string player:MprisState.activePlayer?.dbusName || ''
 readonly property bool watching:visible && !!QsWindow.window && QsWindow.window.visible
 readonly property var queue:reviewQueue || (ShelfState.queueData.player===player ? ShelfState.queueData:({supported:false,items:[]}))
 property bool loadingTimedOut:false
 readonly property bool loading:!!player && !queue.fetched && !loadingTimedOut
 Timer{id:loadingDeadline;interval:12000;running:root.watching && !!root.player && !root.queue.fetched;onTriggered:root.loadingTimedOut=true}
 onQueueChanged:{if(queue.fetched)loadingTimedOut=false;if(dragging && String(queue.revision || '')!==dragRevision)cancelDrag();Qt.callLater(syncModel)}
 readonly property var nextItems:{const rows=queue.items || [];const index=rows.findIndex(row=>row.id===queue.current);return index>=0 ? rows.slice(index+1):rows}
 property bool dragging:false
 property string draggedId:''
 property string dragRevision:''
 property string dragPlayer:''
 property int dragStart:-1
 property real pointerY:0
 property string modelStamp:''
 readonly property bool canReorder:queue.reorderable===true && !ShelfState.queueReordering
 ListModel{id:queueRows;dynamicRoles:true}
 function syncModel(force){
  if(dragging || ShelfState.queueReordering)return
  const stamp=JSON.stringify(nextItems)
  if(!force && stamp===modelStamp)return
  modelStamp=stamp;queueRows.clear()
  for(const entry of nextItems)queueRows.append({entry:entry})
 }
 function rowIndex(id){for(let i=0;i<queueRows.count;++i)if(queueRows.get(i).entry.id===id)return i;return -1}
 function beginDrag(id,y){
  if(!canReorder || nextItems.length<2)return
  dragStart=rowIndex(id);if(dragStart<0)return
  draggedId=id;dragRevision=String(queue.revision || '');dragPlayer=player;pointerY=y
  dragging=true;ShelfState.interaction(true)
 }
 function moveDrag(y){
  if(!dragging)return
  pointerY=y
  const from=rowIndex(draggedId),to=Math.max(0,Math.min(queueRows.count-1,Math.floor((y+list.contentY)/68)))
  if(from>=0 && from!==to)queueRows.move(from,to,1)
 }
 function cancelDrag(){
  if(!dragging)return
  if(dragging)ShelfState.interaction(false)
  dragging=false;draggedId='';syncModel(true)
 }
 function finishDrag(){
  if(!dragging)return
  const from=rowIndex(draggedId),id=draggedId,valid=player===dragPlayer && String(queue.revision || '')===dragRevision
  const anchor=queueRows.count>1 ? queueRows.get(from+1<queueRows.count ? from+1:from-1).entry.id:''
  const position=from+1<queueRows.count ? 'before':'after'
  dragging=false;draggedId='';ShelfState.interaction(false)
  if(valid && from>=0 && from!==dragStart && anchor)root.requestReorder(id,anchor,position,dragRevision)
  else syncModel(true)
 }
 onNextItemsChanged:Qt.callLater(syncModel)
 Connections{target:ShelfState;function onQueueReorderingChanged(){if(!ShelfState.queueReordering)root.syncModel(true)}}
 Timer{interval:30;repeat:true;running:root.dragging && (root.pointerY<32 || root.pointerY>list.height-32)
  onTriggered:{const delta=root.pointerY<32 ? -8:8;list.contentY=Math.max(0,Math.min(Math.max(0,list.contentHeight-list.height),list.contentY+delta));root.moveDrag(root.pointerY)}
 }
 function refresh(){if(!reviewQueue)ShelfState.watchQueue(watchId,player,watching && !!player)}
 Timer{interval:4000;repeat:true;running:root.watching && !!root.player && !root.reviewQueue;onTriggered:root.refresh()}
 onPlayerChanged:{cancelDrag();loadingTimedOut=false;loadingDeadline.restart();if(watching)refresh()}
 onWatchingChanged:{if(!watching)cancelDrag();refresh()}
 Component.onCompleted:{syncModel(true);refresh()}
 Component.onDestruction:{if(dragging)ShelfState.interaction(false);ShelfState.watchQueue(watchId,player,false)}
 Connections{target:MprisState;function onActivePlayerChanged(){if(root.watching)root.refresh()}}
 Connections{target:MprisState.activePlayer;function onTrackChanged(){if(root.watching)root.refresh()}}
 FileDialog{id:audio;title:I18n.tr('Add to Playing Next');nameFilters:[I18n.tr('Media (*.mp3 *.wav *.flac *.ogg *.opus *.m4a *.aac *.mp4 *.mkv)').replace(' *.mkv',root.queue.provider==='quickgaming' ? '':' *.mkv')];onAccepted:ShelfState.send({action:'queueAction',player:root.player,operation:'add',path:String(selectedFile)})}
 ColumnLayout{anchors.fill:parent;spacing:10
  ShelfMedia{visible:root.showPlayer;Layout.fillWidth:true;Layout.preferredHeight:176;inlineActions:true;showPopout:true;queueSelected:true;onOpenQueue:root.closeQueue();onOpenLyrics:root.requestLyrics();onOpenOutput:root.requestOutput()}
  Rectangle{Layout.alignment:Qt.AlignHCenter;Layout.preferredWidth:96;Layout.preferredHeight:1;color:'#18ffffff';visible:root.showPlayer}
  RowLayout{Layout.fillWidth:true;Layout.topMargin:8
   Text{Layout.fillWidth:true;text:I18n.tr('Playing Next');color:'#a5a5aa';font.family:ShelfStyle.textFamily;font.pixelSize:14;font.weight:Font.DemiBold}
   ShelfButton{visible:root.queue.editable===true;flat:true;icon:'notch/plus.svg';accessibleLabel:I18n.tr('Add media');onClicked:audio.open()}
  }
  ListView{id:list;objectName:'queue-tracks';Layout.fillWidth:true;Layout.fillHeight:true;clip:true;spacing:6;model:queueRows;interactive:!root.dragging
   moveDisplaced:Transition{NumberAnimation{properties:"x,y";duration:130;easing.type:Easing.OutCubic}}
   ScrollBar.vertical:ShelfScrollBar{}
   delegate:Rectangle{required property var entry;required property int index;readonly property var modelData:entry;width:Math.max(0,list.width-16);height:62;radius:12;color:root.draggedId===modelData.id ? '#28ffffff':rowHover.containsMouse ? '#16ffffff':'transparent'
    MouseArea{id:rowHover;hoverEnabled:true;anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:ShelfState.send({action:'queueAction',player:root.player,operation:'jump',id:parent.modelData.id})}
    RowLayout{anchors.fill:parent;anchors.margins:7;spacing:10
     ClippingRectangle{Layout.preferredWidth:44;Layout.preferredHeight:44;radius:8;color:'#242429';Image{id:queueArtwork;objectName:'queue-artwork';anchors.fill:parent;source:modelData.art;sourceSize:Qt.size(76,76);fillMode:Image.PreserveAspectCrop;asynchronous:true}ShelfIcon{objectName:'queue-artwork-fallback';anchors.centerIn:parent;visible:queueArtwork.status!==Image.Ready;size:21;icon:'notch/music.svg'}}
     ColumnLayout{Layout.fillWidth:true;spacing:2
      Text{Layout.fillWidth:true;text:modelData.title;textFormat:Text.PlainText;elide:Text.ElideRight;color:'white';font.family:ShelfStyle.textFamily;font.pixelSize:16;font.weight:Font.DemiBold}
      Text{Layout.fillWidth:true;text:modelData.artist;textFormat:Text.PlainText;elide:Text.ElideRight;color:'#9999a3';font.family:ShelfStyle.textFamily;font.pixelSize:14}
     }
     Item{objectName:'queue-drag-handle';visible:root.queue.reorderable===true && entry.reorderable!==false;Layout.preferredWidth:32;Layout.preferredHeight:40
      opacity:root.canReorder ? 1:.4
      Accessible.role:Accessible.Button;Accessible.name:I18n.tr('Reorder %1').arg(modelData.title)
      ShelfIcon{anchors.centerIn:parent;size:21;icon:'notch/list.svg';color:'#8e8e93'}
      MouseArea{anchors.fill:parent;enabled:root.canReorder;preventStealing:true;cursorShape:pressed ? Qt.ClosedHandCursor:Qt.OpenHandCursor
       onPressed:mouse=>root.beginDrag(modelData.id,mapToItem(list,mouse.x,mouse.y).y)
       onPositionChanged:mouse=>{if(pressed)root.moveDrag(mapToItem(list,mouse.x,mouse.y).y)}
       onReleased:root.finishDrag()
       onCanceled:root.cancelDrag()
      }
     }
     ShelfButton{visible:root.queue.editable===true;flat:true;icon:'notch/minus.svg';accessibleLabel:I18n.tr('Remove from queue');onClicked:ShelfState.send({action:'queueAction',player:root.player,operation:'remove',id:modelData.id})}
    }
   }
   Text{objectName:'queue-status';visible:list.count===0;anchors.centerIn:parent;width:parent.width;text:!root.player ? I18n.tr('Play music to see Playing Next.'):root.loading ? I18n.tr('Loading Playing Next…'):root.queue.supported ? I18n.tr('This queue is empty.'):root.queue.status==='bridge_required' ? I18n.tr('Reopen Spotify to connect Playing Next.'):root.queue.status==='error' || root.loadingTimedOut ? I18n.tr('Could not load the queue. Retrying…'):root.queue.status==='unavailable' ? I18n.tr('This player is no longer available.'):I18n.tr('This player does not expose Playing Next.');wrapMode:Text.Wrap;horizontalAlignment:Text.AlignHCenter;color:'#9999a3';font.family:ShelfStyle.textFamily;font.pixelSize:13}
  }
 }
 DropArea{anchors.fill:parent;z:-1;onDropped:drop=>{if(root.queue.editable && drop.urls.length){for(const url of drop.urls)ShelfState.send({action:'queueAction',player:root.player,operation:'add',path:String(url)});drop.acceptProposedAction()}}}
}
