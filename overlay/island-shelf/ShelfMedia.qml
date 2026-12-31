import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import qs.services
Item {
 id:root
 clip:true
 signal openLyrics()
 signal openSources()
 signal openQueue()
 signal openOutput()
 property bool inlineActions:false
 property bool queueSelected:false
 onOpenQueue:if(!inlineActions)ShelfState.openDetail("queue")
 onOpenOutput:if(!inlineActions)ShelfState.togglePlayer(root.QsWindow.window?.screen?.name || '')
 onOpenLyrics:if(!inlineActions)ShelfState.reveal(9)
 onOpenSources:if(!inlineActions)ShelfState.reveal(10)
 property bool portrait:false
 property bool largeArtwork:portrait
 property bool showUtilityButtons:true
 ShelfArtworkTint{id:albumTint;source:root.artwork}
 readonly property bool playing:sample ? sample.playing!==false:MprisState.isPlaying
 property bool showPopout:true
 property var demo:({})
 readonly property var sample:demo && demo.media ? demo.media:null
 readonly property string title:sample ? sample.title:MprisState.trackTitle
 readonly property string artist:sample ? sample.artist:MprisState.trackArtist
 readonly property string artworkKey:sample ? JSON.stringify(sample):JSON.stringify([MprisState.activePlayer?.dbusName,MprisState.nativeArtUrl,MprisState.trackTitle])
 property var rejectedArtworks:[]
 onArtworkKeyChanged:rejectedArtworks=[]
 readonly property string artwork:(sample ? [sample.art || '']:[MprisState.expandedArtUrl,MprisState.expandedFallbackArtUrl,MprisState.applicationArtUrl]).find(url=>url && !rejectedArtworks.includes(url)) || ''
 function rejectArtwork(url){if(url && !rejectedArtworks.includes(String(url)))rejectedArtworks=rejectedArtworks.concat([String(url)])}
 readonly property real duration:sample ? sample.length:MprisState.length
 readonly property real position:sample ? sample.progress*sample.length:MprisState.position
 readonly property bool hasVolume:!sample && !!MprisState.activePlayer && MprisState.activePlayer.volumeSupported && MprisState.activePlayer.canControl
 readonly property Item hero:portrait ? cover:smallCover
 readonly property var qaLayout:({width:width,height:height,portrait:portrait,coverWidth:cover.width,titleWidth:metadata.width,seekWidth:seek.width,transportWidth:transport.width,volume:hasVolume,title:title,titleElided:trackTitle.truncated,lyricsGap:lyricsBadge.x-titleViewport.width,lyricsCenter:lyricsBadge.y+lyricsBadge.height/2,titleCenter:trackTitle.y+trackTitle.height/2})
 property bool held:false
 readonly property bool watching:visible && !!QsWindow.window && QsWindow.window.visible
 function syncWatch(){if(held!==watching){held=watching;MprisState.watchPosition(held)}}
 function timeText(value){const n=Math.max(0,Math.floor(value || 0));return Math.floor(n/60)+':'+String(n%60).padStart(2,'0')}
 onWatchingChanged:syncWatch()
 Component.onCompleted:syncWatch()
 Component.onDestruction:if(held)MprisState.watchPosition(false)
 MouseArea{anchors.fill:parent;acceptedButtons:Qt.RightButton;onClicked:event=>contextMenu.toggleAt(root,event.x,event.y)}
 ShelfMenu{id:contextMenu
  ShelfMenuItem{symbol:'notch/list.svg';text:I18n.tr('Playing Next');onTriggered:root.openQueue()}
  ShelfMenuItem{symbol:'notch/type.svg';text:I18n.tr('Lyrics');onTriggered:root.openLyrics()}
  ShelfMenuItem{symbol:'notch/layout.svg';text:I18n.tr('Customize Home');onTriggered:{ShelfState.reveal(0);ShelfState.editing=true}}
  ShelfMenu{id:sourcesMenu;title:I18n.tr('Source')
   Instantiator{model:MprisState.players
    delegate:ShelfMenuItem{required property var modelData;symbol:'notch/music.svg';checkable:true;checked:MprisState.activePlayer===modelData;text:modelData.identity || I18n.tr('Media player');onTriggered:MprisState.selectPlayer(modelData)}
    onObjectAdded:(index,object)=>sourcesMenu.insertItem(index,object)
    onObjectRemoved:(index,object)=>sourcesMenu.removeItem(object)
   }
   ShelfMenuSeparator{}
   ShelfMenuItem{symbol:'notch/sliders.svg';text:I18n.tr('App volumes');onTriggered:ShelfState.reveal(10)}
  }
  ShelfMenuSeparator{}
  ShelfMenuItem{symbol:'notch/grid.svg';text:I18n.tr('Open Command Center');onTriggered:ShelfState.reveal(8)}
  ShelfMenuItem{symbol:'notch/settings.svg';text:I18n.tr('Open Settings');onTriggered:SettingsLauncher.open('')}
 }
 ColumnLayout {
  anchors.fill:parent
  anchors.bottomMargin:4
  spacing:root.portrait ? 16:root.height<170 ? 4:8
  ClippingRectangle {
   id:cover
   Layout.alignment:Qt.AlignHCenter
   Layout.fillWidth:false
   Layout.preferredWidth:root.portrait ? Math.min(root.width,Math.max(80,root.height-228)):0
   Layout.preferredHeight:Layout.preferredWidth
   visible:root.portrait && root.largeArtwork
   radius:20;color:'#151517'
   Image{id:coverArt;objectName:'media-cover-art';onStatusChanged:if(status===Image.Error)root.rejectArtwork(source);anchors.fill:parent;source:root.artwork;visible:!motionArt.visible;sourceSize:Qt.size(700,700);fillMode:Image.PreserveAspectCrop;asynchronous:true;mipmap:true}
   AnimatedImage{id:motionArt;anchors.fill:parent;source:/\.(gif|webp|apng)(?:[?#]|$)/i.test(root.artwork) ? root.artwork:'';visible:source!=='' && status===Image.Ready;playing:root.visible && root.playing;fillMode:Image.PreserveAspectCrop;asynchronous:true;cache:true;mipmap:true}
   ShelfIcon{objectName:'media-cover-fallback';anchors.centerIn:parent;visible:coverArt.status!==Image.Ready && !motionArt.visible;size:48;icon:'notch/music.svg';color:ShelfStyle.secondary}
  }
  RowLayout {
   Layout.fillWidth:true;Layout.maximumHeight:root.portrait ? Infinity:smallCover.width;spacing:14
   ClippingRectangle {
    id:smallCover
    Layout.preferredWidth:root.queueSelected ? 60:root.height<170 ? 44:68
    Layout.preferredHeight:width
    visible:!root.portrait || !root.largeArtwork;radius:14;color:'#151517'
    Image{id:smallCoverArt;objectName:'media-small-art';onStatusChanged:if(status===Image.Error)root.rejectArtwork(source);anchors.fill:parent;source:root.artwork;sourceSize:Qt.size(160,160);fillMode:Image.PreserveAspectCrop;asynchronous:true;mipmap:true}
    ShelfIcon{objectName:'media-small-fallback';anchors.centerIn:parent;visible:smallCoverArt.status!==Image.Ready;size:25;icon:'notch/music.svg';color:ShelfStyle.secondary}
   }
   ColumnLayout {
    id:metadata;Layout.fillWidth:true;spacing:4
    objectName:'player-metadata'
    Item{
     Layout.fillWidth:true;implicitHeight:Math.max(trackTitle.implicitHeight,18)
     Item{id:titleViewport;objectName:"player-title-viewport";width:Math.min(titleMeasure.layoutWidth,Math.max(0,parent.width-(lyricsBadge.visible ? lyricsBadge.width+7:0)));height:parent.height;anchors.verticalCenter:parent.verticalCenter;clip:true
      TextMetrics{id:titleMeasure;font:trackTitle.font;text:trackTitle.text;readonly property real layoutWidth:Math.ceil(Math.max(advanceWidth,trackTitle.implicitWidth))+1}
      Text{id:trackTitle;objectName:"player-title-text";width:titleHover.containsMouse && titleMeasure.layoutWidth>titleViewport.width ? titleMeasure.layoutWidth:titleViewport.width;anchors.verticalCenter:parent.verticalCenter;text:root.title || I18n.tr('Nothing playing');textFormat:Text.PlainText;font.family:ShelfStyle.displayFamily;font.pixelSize:root.portrait ? 23:18;font.weight:Font.DemiBold;color:ShelfStyle.primary;elide:Text.ElideRight;wrapMode:Text.NoWrap
       SequentialAnimation on x{running:titleHover.containsMouse && titleMeasure.layoutWidth>titleViewport.width;loops:Animation.Infinite;alwaysRunToEnd:false
        PauseAnimation{duration:650}
        NumberAnimation{from:0;to:Math.min(0,titleViewport.width-titleMeasure.layoutWidth);duration:Math.max(1000,(titleMeasure.layoutWidth-titleViewport.width)*28);easing.type:Easing.Linear}
        PauseAnimation{duration:900}
        NumberAnimation{to:0;duration:0}
       }
      }
      HoverHandler{id:titleHover;onHoveredChanged:if(!hovered)trackTitle.x=0;readonly property bool containsMouse:hovered}
     }
     Rectangle{id:lyricsBadge;objectName:"player-lyrics-button";visible:root.showPopout;x:titleViewport.x+titleViewport.width+7;anchors.verticalCenter:parent.verticalCenter;width:16;height:18;radius:4;color:'#ededf0'
      Text{anchors.fill:parent;leftPadding:1;horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter;text:'L';font.family:ShelfStyle.textFamily;font.pixelSize:11;font.weight:Font.Bold;color:'#27272a'}
      Accessible.role:Accessible.Button;Accessible.name:I18n.tr('Lyrics')
      MouseArea{anchors.fill:parent;onClicked:root.openLyrics()}
     }
    }
    Text{Layout.fillWidth:true;text:root.artist || (root.sample ? '':MprisState.identity);textFormat:Text.PlainText;font.family:ShelfStyle.displayFamily;font.pixelSize:16;font.weight:Font.Medium;color:'#b5b5bb';elide:Text.ElideRight}
   }
   ShelfAudioMeter{visible:!root.portrait && root.playing;Layout.preferredWidth:34;Layout.preferredHeight:28;tint:albumTint.color}
  }
  Item{visible:!root.portrait;Layout.fillHeight:true;Layout.minimumHeight:12}
  RowLayout {
   Layout.fillWidth:true;Layout.maximumHeight:20;spacing:10
   Text{text:root.timeText(root.position);font.family:ShelfStyle.textFamily;font.pixelSize:13;font.weight:Font.Medium;font.features:({tnum:1});color:'#b5b5bb'}
   MediaSeek {
    id:seek
    Layout.fillWidth:true
    Layout.minimumWidth:0
    to:Math.max(1,root.duration)
    value:root.position
    enabled:!root.sample && MprisState.canSeek && root.duration>0
   }
   Text{text:root.duration>0 ? '−'+root.timeText(root.duration-root.position):'—:—';font.family:ShelfStyle.textFamily;font.pixelSize:13;font.weight:Font.Medium;font.features:({tnum:1});color:'#b5b5bb'}
  }
  RowLayout {
   id:transport;Layout.fillWidth:true;Layout.maximumHeight:Layout.preferredHeight;Layout.preferredHeight:root.queueSelected ? 56:root.portrait ? 54:40;spacing:Math.max(2,Math.min(18,(transport.width-144-(root.showUtilityButtons ? (root.queueSelected ? 108:96):0))/6))
   ShelfButton{objectName:"player-queue-button";visible:root.showUtilityButtons;implicitWidth:root.queueSelected ? 52:40;implicitHeight:root.queueSelected ? 52:40;Layout.leftMargin:6;selected:root.queueSelected;flat:true;icon:'notch/list.svg';iconSize:26;accessibleLabel:I18n.tr('Playing Next');onClicked:root.openQueue()}
   Item{Layout.fillWidth:true}
   MediaTransport {
    Layout.fillHeight:true
    spacing:transport.spacing
    playing:root.playing
    preview:!!root.sample
    portrait:root.portrait
    buttonWidth:!root.portrait && !root.queueSelected && root.width<260 ? 36:48
   }
   Item{Layout.fillWidth:true}
   ShelfButton{objectName:'player-output-button';visible:root.showUtilityButtons;flat:true;implicitWidth:40;implicitHeight:40;Layout.minimumWidth:40;Layout.maximumWidth:40;Layout.minimumHeight:40;Layout.maximumHeight:40;radius:Math.min(width,height)/2;Layout.rightMargin:6;icon:'laptop.png';iconSize:32;foreground:'#eeeeef';accessibleLabel:I18n.tr('Floating player');onClicked:root.openOutput()}
  }
  RowLayout {
   visible:root.hasVolume && (root.portrait || root.height>=210);Layout.fillWidth:true;spacing:10
   ShelfIcon{size:14;Layout.preferredWidth:14;icon:'notch/volume-1.svg';color:ShelfStyle.secondary}
   ShelfSlider{Layout.fillWidth:true;from:0;to:1;value:root.hasVolume ? MprisState.activePlayer.volume:0;Accessible.name:I18n.tr('Player volume');onMoved:if(root.hasVolume)MprisState.activePlayer.volume=value}
   ShelfIcon{size:18;Layout.preferredWidth:18;icon:'notch/volume-2.svg';color:ShelfStyle.secondary}
  }
 }
}
