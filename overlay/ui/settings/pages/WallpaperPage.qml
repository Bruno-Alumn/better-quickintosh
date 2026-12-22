import QtQuick
import "../../../island-shelf"
import QtQuick.Dialogs
import qs.ui.settings.widgets
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components
import qs.components.glass
Item {
 id:root
 Component.onCompleted:WallpaperLibrary.refresh()
 property string activeTarget:'desktop'
 property string group:'personal'
 property string query:''
 property string display:''
 property bool advanced:false
 property string sorting:'name'
 readonly property var prefs:ShellConfig.options.wallpaper
 FileDialog{id:file;title:I18n.tr('Choose Wallpaper');nameFilters:['Images and Videos (*.jpg *.jpeg *.png *.webp *.gif *.avif *.mp4 *.webm *.mkv *.mov *.m4v)'];onAccepted:{const path=decodeURIComponent(selectedFile.toString().replace(/^file:\/\//,''));WallpaperSettings.apply(root.display,root.activeTarget,{path:path,video:/\.(mp4|webm|mkv|mov|m4v)$/i.test(path)})}}
 FolderDialog{id:folder;title:I18n.tr('Add Wallpaper Folder');onAccepted:WallpaperSettings.addFolder(decodeURIComponent(selectedFolder.toString().replace(/^file:\/\//,'')))}
 readonly property var shown:{
  let list=group==='shipped' ? WallpaperLibrary.shipped:group==='favorites' ? WallpaperLibrary.personal.concat(WallpaperLibrary.shipped.filter(item=>!WallpaperLibrary.personal.some(own=>own.path===item.path))):WallpaperLibrary.personal
  if(group==='favorites')list=list.filter(item=>root.prefs.favorites.includes(item.path))
  else if(group==='video')list=list.filter(item=>item.video)
  else list=list.filter(item=>!item.video)
  list=list.slice().sort((a,b)=>sorting==='recent' ? Number(b.version.split(':')[0])-Number(a.version.split(':')[0]):a.name.localeCompare(b.name));const q=query.toLowerCase();return q ? list.filter(item=>item.name.toLowerCase().includes(q)):list
 }
 function pathOf(target){return WallpaperSettings.previewPath(display,target)}
 readonly property string currentPath:root.pathOf(root.activeTarget)
 function apply(item){WallpaperSettings.apply(display,activeTarget,item)}
 ColumnLayout{
  anchors.fill:parent;anchors.margins:16;spacing:18
  RowLayout{
   Layout.fillWidth:true
   TahoeCombo{Layout.fillWidth:true;contentItem:Text{text:parent.displayText;font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textSecondary;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight;objectName:'wallpaper-display-label'}model:['All Displays'].concat(Quickshell.screens.map(s=>s.name));onActivated:i=>root.display=i ? model[i]:''}
   TahoeButton{text:I18n.tr('Add Background…');onClicked:file.open()}
   TahoeButton{text:I18n.tr('Add Folder…');onClicked:folder.open()}
   TahoeButton{text:I18n.tr('Refresh');onClicked:WallpaperLibrary.refresh()}
  }
  RowLayout{
   Layout.fillWidth:true;spacing:12
   Repeater{
    model:[{key:'desktop',label:I18n.tr('Desktop')},{key:'lockscreen',label:I18n.tr('Lock Screen')}]
    delegate:ColumnLayout{
     required property var modelData
     Layout.fillWidth:true;Layout.preferredWidth:1;spacing:6
     CFClippingRect{
      id:previewFrame
      Layout.fillWidth:true;Layout.preferredHeight:root.advanced && root.height<640 ? 90:Math.max(90,Math.min(130,width*.44));radius:12;clip:true;color:Theme.isLight ? '#e0e0e5':'#24252c'
      readonly property string selectedPath:root.pathOf(modelData.key)
      readonly property bool selectedVideo:WallpaperSettings.isVideo(selectedPath)
      onSelectedPathChanged:if(WallpaperSettings.isVideo(selectedPath))WallpaperLibrary.request(selectedPath)
      Component.onCompleted:if(selectedVideo)WallpaperLibrary.request(selectedPath)
      Image{anchors.fill:parent;source:previewFrame.selectedVideo ? (WallpaperLibrary.thumbnails[previewFrame.selectedPath] || ''):previewFrame.selectedPath ? QuickLookState.urlFor(previewFrame.selectedPath):'';sourceSize:Qt.size(560,260);fillMode:Image.PreserveAspectCrop;asynchronous:true}
      Rectangle{anchors.fill:parent;radius:12;color:'transparent';border.width:root.activeTarget===modelData.key ? 2:1;border.color:root.activeTarget===modelData.key ? Theme.accent:'#30ffffff'}
      MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:root.activeTarget=modelData.key}
     }
     Text{Layout.alignment:Qt.AlignHCenter;text:modelData.label;font.family:'SF Pro Text';font.pixelSize:13;color:root.activeTarget===modelData.key ? Theme.textPrimary:Theme.textSecondary}
    }
   }
  }
  Rectangle{Layout.fillWidth:true;implicitHeight:1;color:Theme.isLight ? "#18000000":"#20ffffff"}
  RowLayout{
   Layout.fillWidth:true;spacing:8
   Repeater{model:[{key:'personal',label:I18n.tr('Your Photos')},{key:'shipped',label:I18n.tr('Collections')},{key:'video',label:I18n.tr('Videos')},{key:'favorites',label:I18n.tr('Favorites')}]
    delegate:TahoeButton{required property var modelData;text:modelData.label;checkable:true;checked:root.group===modelData.key;highlighted:checked;onClicked:{root.group=modelData.key;grid.positionViewAtBeginning()}}
   }
   Item{Layout.fillWidth:true}
   TahoeButton{text:I18n.tr('Shuffle');enabled:root.shown.length>0;onClicked:root.apply(root.shown[Math.floor(Math.random()*root.shown.length)])}
  }
  TahoeField{id:search;implicitHeight:38;Layout.fillWidth:true;placeholderText:I18n.tr('Search wallpapers');selectByMouse:true;onTextChanged:filterDelay.restart()}
  Timer{id:filterDelay;interval:100;onTriggered:{root.query=search.text;grid.positionViewAtBeginning()}}
  GridView{
   id:grid;Layout.fillWidth:true;Layout.fillHeight:true;clip:true
   cellWidth:Math.floor(width/Math.max(2,Math.floor(width/root.prefs.thumbnailSize)));cellHeight:root.prefs.thumbnailSize*.65+(root.prefs.showNames ? 24:8)
   cacheBuffer:128;reuseItems:true;boundsBehavior:Flickable.StopAtBounds
   model:root.shown
   ScrollBar.vertical:ScrollBar{}
   delegate:Item{
    id:tile;required property var modelData;width:grid.cellWidth;height:grid.cellHeight
    readonly property string thumb:WallpaperLibrary.thumbnails[modelData.path] || ''
    readonly property bool inView:y+height>=grid.contentY && y<=grid.contentY+grid.height
    onInViewChanged:if(inView)WallpaperLibrary.request(modelData.path)
    onModelDataChanged:if(inView)WallpaperLibrary.request(modelData.path)
    Component.onCompleted:if(inView)WallpaperLibrary.request(modelData.path)
    CFClippingRect{
     anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:5;height:parent.height-(root.prefs.showNames ? 24:8);radius:10;clip:true;color:Theme.isLight ? '#dadce2':'#24262e'
     Image{anchors.fill:parent;source:tile.thumb;sourceSize:Qt.size(320,198);fillMode:Image.PreserveAspectCrop;asynchronous:true;cache:true}
     Text{font.family:'SF Pro Text';anchors.centerIn:parent;text:modelData.video ? '▶':'◈';visible:!tile.thumb;color:Theme.textSecondary;font.pixelSize:22}
     Rectangle{anchors.fill:parent;radius:10;color:mouse.containsMouse ? '#18ffffff':'transparent';border.width:root.currentPath===modelData.path ? 2:1;border.color:root.currentPath===modelData.path ? Theme.accent:'#24ffffff'}
     MouseArea{id:mouse;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;acceptedButtons:Qt.LeftButton|Qt.RightButton;onClicked:event=>{if(event.button===Qt.RightButton)WallpaperSettings.favorite(modelData.path);else root.apply(modelData)}
     Rectangle{anchors.right:parent.right;anchors.top:parent.top;anchors.margins:6;width:26;height:26;radius:13;visible:mouse.containsMouse || root.prefs.favorites.includes(modelData.path);color:'#90000000';Text{font.family:'SF Pro Text';anchors.centerIn:parent;text:root.prefs.favorites.includes(modelData.path) ? '★':'☆';color:'white';font.pixelSize:18}MouseArea{anchors.fill:parent;onClicked:WallpaperSettings.favorite(modelData.path)}}}
    }
    Text{visible:root.prefs.showNames;anchors.left:parent.left;anchors.right:parent.right;anchors.bottom:parent.bottom;anchors.margins:6;height:16;text:modelData.name;font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textSecondary;horizontalAlignment:Text.AlignHCenter;elide:Text.ElideMiddle}
   }
   Column{anchors.centerIn:parent;spacing:16;visible:grid.count===0;Text{anchors.horizontalCenter:parent.horizontalCenter;text:WallpaperLibrary.loaded ? I18n.tr('No wallpapers found'):I18n.tr('Loading wallpapers…');font.family:'SF Pro Text';font.pixelSize:16;color:Theme.textSecondary}}
  }
  RowLayout{Layout.fillWidth:true
   TahoeButton{text:I18n.tr('Options…');onClicked:root.advanced=!root.advanced}
   TahoeCombo{model:['Name','Newest'];onActivated:i=>root.sorting=i ? 'recent':'name'}
   Item{Layout.fillWidth:true}
   TahoeButton{visible:root.display!=='';text:I18n.tr('Use All Displays Settings');onClicked:WallpaperSettings.inherit(root.display)}
  }
  ScrollView{id:optionsScroll;visible:root.advanced;Layout.fillWidth:true;Layout.preferredHeight:Math.max(80,Math.min(240,root.height-560));clip:true
   padding:12
   background:Rectangle{radius:12;color:Theme.isLight ? '#f5f5f7':'#2B2B2D'}
   ColumnLayout{width:Math.max(0,optionsScroll.availableWidth-20);spacing:12
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';text:I18n.tr('Picture position');color:Theme.textPrimary;Layout.fillWidth:true}TahoeCombo{model:['Fill','Fit','Stretch','Center'];currentIndex:['fill','fit','stretch','center'].indexOf(root.prefs.fit);onActivated:i=>root.prefs.fit=['fill','fit','stretch','center'][i]}}
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';text:I18n.tr('Transition');color:Theme.textPrimary;Layout.fillWidth:true}TahoeCombo{model:['Instant','Fast','Smooth'];currentIndex:root.prefs.transitionMs===0 ? 0:root.prefs.transitionMs<400 ? 1:2;onActivated:i=>root.prefs.transitionMs=[0,350,700][i]}}
    ColorSetting{label:I18n.tr('Background Color');value:root.prefs.backgroundColor;onPicked:value=>root.prefs.backgroundColor=String(value)}
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';text:I18n.tr('Dim');color:Theme.textPrimary;Layout.fillWidth:true}TahoeSlider{Layout.preferredWidth:150;from:0;to:.8;value:root.prefs.dim;onMoved:root.prefs.dim=value}}
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';text:I18n.tr('Thumbnail size');color:Theme.textPrimary;Layout.fillWidth:true}TahoeSlider{Layout.preferredWidth:150;from:120;to:260;value:root.prefs.thumbnailSize;onMoved:root.prefs.thumbnailSize=Math.round(value)}}
    ConfigSwitch{text:I18n.tr('Show filenames');checked:root.prefs.showNames;onToggled:v=>root.prefs.showNames=v}
    Text{font.family:'SF Pro Text';text:I18n.tr('Animated wallpaper performance');color:Theme.textPrimary;font.pixelSize:14;font.weight:Font.DemiBold}
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';text:I18n.tr('Video resolution');color:Theme.textPrimary;Layout.fillWidth:true}TahoeCombo{model:['Original','720p HD','1080p Full HD','1440p QHD','2160p 4K'];currentIndex:Math.max(0,[0,720,1080,1440,2160].indexOf(root.prefs.videoHeight));onActivated:i=>root.prefs.videoHeight=[0,720,1080,1440,2160][i]}}
    RowLayout{Layout.fillWidth:true;Text{font.family:'SF Pro Text';text:I18n.tr('Video frame rate');color:Theme.textPrimary;Layout.fillWidth:true}TahoeCombo{model:['Original','15 FPS','24 FPS','30 FPS','60 FPS','120 FPS'];currentIndex:Math.max(0,[0,15,24,30,60,120].indexOf(root.prefs.videoFps));onActivated:i=>root.prefs.videoFps=[0,15,24,30,60,120][i]}}
    Text{font.family:'SF Pro Text';visible:WallpaperVideo.busy || WallpaperVideo.error!=='';Layout.fillWidth:true;wrapMode:Text.WordWrap;text:WallpaperVideo.busy ? I18n.tr('Preparing optimized wallpaper…'):WallpaperVideo.error;color:Theme.textSecondary;font.pixelSize:12}
    WallpaperDiagnostics{}
    ConfigSwitch{text:I18n.tr('Play animated wallpapers');checked:root.prefs.videoEnabled;onToggled:v=>root.prefs.videoEnabled=v}
    ConfigSwitch{text:I18n.tr('Pause videos on battery');checked:root.prefs.videoPauseBattery;onToggled:v=>root.prefs.videoPauseBattery=v}
    ConfigSwitch{text:I18n.tr('Pause videos when maximized');checked:root.prefs.pauseMaximized;onToggled:v=>root.prefs.pauseMaximized=v}
    ConfigSwitch{text:I18n.tr('Pause videos in full screen');checked:root.prefs.pauseFullscreen;onToggled:v=>root.prefs.pauseFullscreen=v}
    RowLayout{Layout.fillWidth:true;ConfigSwitch{Layout.fillWidth:true;text:I18n.tr('Change wallpaper');checked:root.prefs.shuffleEnabled;onToggled:v=>root.prefs.shuffleEnabled=v}TahoeCombo{model:['15 seconds','1 minute','15 minutes','1 hour','1 day'];currentIndex:Math.max(0,[15,60,900,3600,86400].indexOf(root.prefs.shuffleSeconds));onActivated:i=>root.prefs.shuffleSeconds=[15,60,900,3600,86400][i]}}
    ConfigSwitch{Layout.fillWidth:true;text:I18n.tr('Random order');checked:root.prefs.shuffleRandom;onToggled:v=>root.prefs.shuffleRandom=v}
    ConfigSwitch{Layout.fillWidth:true;text:I18n.tr('Favorites only');checked:root.prefs.shuffleFavorites;onToggled:v=>root.prefs.shuffleFavorites=v}
    ShelfButton{Layout.alignment:Qt.AlignRight;text:I18n.tr('Restore playback defaults');onClicked:{root.prefs.videoHeight=0;root.prefs.videoFps=0;root.prefs.videoEnabled=true;root.prefs.videoPauseBattery=false;root.prefs.pauseFullscreen=true;root.prefs.pauseMaximized=false}}
    Repeater{model:root.prefs.folders;delegate:RowLayout{required property string modelData;Text{font.family:'SF Pro Text';text:modelData;elide:Text.ElideMiddle;color:Theme.textSecondary;Layout.fillWidth:true}TahoeButton{text:I18n.tr('Remove');onClicked:WallpaperSettings.removeFolder(modelData)}}}
   }
  }
 }
}
