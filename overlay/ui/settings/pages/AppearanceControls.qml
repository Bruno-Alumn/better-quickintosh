import "../../../island-shelf"
import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Fusion as Fusion
import QtQuick.Layouts
import QtQuick.Effects
import Qt5Compat.GraphicalEffects as PreviewFX
import Quickshell
import qs.services
import qs.components
import qs.settingsapp
import qs.ui.settings.widgets
ColumnLayout {
 id:root
 Layout.fillWidth:true
 spacing:16
 signal navigate(string page)
 property bool advanced:false
 readonly property var options:ShellConfig.options.appearance
 readonly property var accentColors:['#007aff','#af52de','#ff2d82','#ff3b30','#ff9500','#ffcc00','#34c759','#8e8e93']
 function chooseMode(mode){AppearanceState.chooseAppearance(mode)}
 function chooseAccent(color){options.accentMode='manual';Theme.setAccent(String(color))}
 function chooseStyle(style){WidgetState.widgetStyle=style==='auto' ? 'color':style}
 component Option: Fusion.RadioButton {
  padding:0
  font.pixelSize:13
  palette.windowText:Theme.textPrimary
  palette.text:Theme.textPrimary
  palette.base:checked ? Theme.accent : Theme.isLight ? "#e5e5e9" : "#323236"
  palette.highlight:Theme.accent
 }
 component Card:Rectangle {
  default property alias contents:body.data
  Layout.fillWidth:true
  implicitHeight:body.implicitHeight+20
  radius:12
  color:Theme.isLight ? '#f2f2f4':'#28282a'
  border.width:SettingsPreferences.accessibility.increaseContrast ? 1:0
  border.color:Theme.textSecondary
  ColumnLayout{id:body;anchors{left:parent.left;right:parent.right;top:parent.top;margins:10;leftMargin:16;rightMargin:16}spacing:6}
 }
 component Rule:Rectangle{Layout.fillWidth:true;implicitHeight:1;color:Theme.isLight ? '#14000000':'#12ffffff'}
 component Label:Text{color:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:13;Layout.fillWidth:true;wrapMode:Text.WordWrap}
 component Tile:Item {
  id:tile
  readonly property string wallpaperPreviewPath:WallpaperSettings.previewPath('',mode==='light' ? 'desktopLight':mode==='dark' ? 'desktopDark':'desktop')
  onWallpaperPreviewPathChanged:if(WallpaperSettings.isVideo(wallpaperPreviewPath))WallpaperLibrary.request(wallpaperPreviewPath)
  Component.onCompleted:if(!icon && WallpaperSettings.isVideo(wallpaperPreviewPath))WallpaperLibrary.request(wallpaperPreviewPath)
  required property string caption
  required property bool selected
  property bool icon:false
  property string mode:'light'
  property color tint:Theme.accent
  signal picked()
  implicitWidth:icon ? 73:78
  implicitHeight:Math.max(icon ? 58 : 66, captionLabel.y + captionLabel.implicitHeight)
  activeFocusOnTab:true
  Accessible.role:Accessible.RadioButton
  Accessible.name:captionLabel.text
  Accessible.checked:selected
  Keys.onSpacePressed:picked()
  Keys.onReturnPressed:picked()
  Rectangle{
   id:frame
   anchors.horizontalCenter:parent.horizontalCenter
   y:4;width:tile.icon ? 30:68;height:tile.icon ? 30:44
   radius:tile.icon ? 9:7
   color:tile.icon ? 'transparent':'#2163c8'
   clip:true
   border.width:tile.icon ? 0:1;border.color:Theme.isLight ? '#20000000':'#30ffffff'
   Image {
    anchors.fill:parent
    visible:!tile.icon
    layer.enabled:!tile.icon
    layer.effect:PreviewFX.OpacityMask{maskSource:Image{width:68;height:44;source:Quickshell.shellDir+"/assets/icons/sidebar-mask.png";smooth:true;mipmap:true}}
    source:tile.icon ? "" : Quickshell.shellDir+"/assets/icons/settings-png/tahoe-appearance.png"
    sourceClipRect:Qt.rect(tile.mode==='auto' ? 1029 : tile.mode==='light' ? 1193 : 1357,207,134,88)
    smooth:true;mipmap:true
   }
   Image {
    anchors.fill:parent
    source:tile.icon ? Quickshell.shellDir+'/assets/appearance-previews/style-'+tile.mode+'.png' : ''
    opacity:tile.mode==='clear' ? 0.8:1
    smooth:true;mipmap:true
    layer.enabled:tile.icon && tile.mode==='tinted'
    layer.effect:MultiEffect{colorization:1;colorizationColor:tile.tint}
   }
  }
  Rectangle{anchors.fill:frame;anchors.margins:-4;radius:frame.radius+4;color:'transparent';border.width:tile.selected ? 3:tile.activeFocus ? 1:0;border.color:Theme.accent}
  Text{id:captionLabel;objectName:tile.icon ? "" : "appearance-caption-"+tile.mode;anchors{top:frame.bottom;topMargin:10;horizontalCenter:parent.horizontalCenter}width:tile.icon ? 76:82;horizontalAlignment:Text.AlignHCenter;fontSizeMode:Text.HorizontalFit;minimumPixelSize:9;text:tile.icon ? tile.caption : I18n.tr(tile.caption);font.family:'SF Pro Text';font.pixelSize:12;font.weight:tile.selected ? Font.DemiBold:Font.Normal;color:tile.selected ? Theme.textPrimary:Theme.textSecondary}
  MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:tile.picked()}
 }
 Card{
  GridLayout{
   id:modes
   columns:(root.width-32)>=342 ? 4 : (root.width-32)>=340 ? 3 : 2
   Layout.fillWidth:true;columnSpacing:5;rowSpacing:8
   Label{text:I18n.tr('Appearance');Layout.columnSpan:modes.columns===4 ? 1:modes.columns;Layout.alignment:Qt.AlignTop;Layout.topMargin:6}
   Repeater{
    model:[{key:'auto',title:I18n.tr('Auto')},{key:'light',title:I18n.tr('Light')},{key:'dark',title:I18n.tr('Dark')}]
    delegate:Tile{
     required property var modelData
     Layout.alignment:Qt.AlignHCenter
     caption:modelData.title;mode:modelData.key
     selected:modelData.key==='auto' ? SettingsPreferences.profile.autoAppearance:!SettingsPreferences.profile.autoAppearance && (Theme.isLight ? modelData.key==='light':modelData.key==='dark')
     onPicked:root.chooseMode(modelData.key)
    }
   }
  }
  // The card already contributes 6 px of spacing on each side.
  Rule{objectName:"appearance-mode-divider";Layout.topMargin:4;Layout.bottomMargin:4}
  GridLayout {
   Layout.fillWidth:true
   columns:root.width>385 ? 2:1
   ColumnLayout {
    Layout.fillWidth:true
    Layout.alignment:Qt.AlignTop
    Label{objectName:"appearance-glass-label";text:I18n.tr("Liquid Glass")}
    Item { Layout.fillHeight:true }
    TahoeButton { settingsAction:true;
     objectName:"open-window-effects"
     text:I18n.tr("Advanced settings…")
     onClicked:root.navigate("compositor")
    }
   }
   ColumnLayout {
    Layout.alignment:Qt.AlignRight;Layout.preferredWidth:200;Layout.maximumWidth:200
    spacing:2
    Rectangle {
     Layout.fillWidth:true; Layout.preferredHeight:104
     id:glassSample;objectName:"glass-sample"
     radius:10;color:Theme.accent
     layer.enabled:true
     layer.effect:PreviewFX.OpacityMask {
      maskSource:Rectangle{width:glassSample.width;height:glassSample.height;radius:glassSample.radius}
     }
     readonly property string output:QsWindow.window?.screen?.name || ""
     readonly property string current:WallpaperSettings.previewPath(output,"desktop")
     readonly property bool video:WallpaperSettings.isVideo(current)
     readonly property string still:video ? (WallpaperSettings.frames[output] || "") : current
     readonly property string preview:still ? QuickLookState.urlFor(still)
         : (video ? WallpaperLibrary.thumbnails[current] || "" : "")
     function requestThumbnail(){if(video && !still)WallpaperLibrary.request(current)}
     onCurrentChanged:Qt.callLater(requestThumbnail)
     onStillChanged:Qt.callLater(requestThumbnail)
     Component.onCompleted:requestThumbnail()
     // Only filter the local wallpaper layer. The example stays dark in every
     // appearance, and all its surfaces share the slider's normalized position.
     readonly property real density:SettingsPreferences.accessibility.reduceTransparency ? 1 : glassTint.position
     readonly property bool contrast:SettingsPreferences.accessibility.increaseContrast
     readonly property real baseOpacity:contrast ? .78:.34
     readonly property real glassOpacity:baseOpacity+(1-baseOpacity)*density
     readonly property var tools:['send_copy','duplicate','search']
     function toolWidth(name){return name==='search' ? 120:28}
     Item {
      id:backdrop
      anchors.fill:parent
      layer.enabled:frost.visible
      Image {
       anchors.fill:parent
       visible:wallpaper.status!==Image.Ready
       source:visible ? Quickshell.shellDir+'/assets/control-gallery/iridescence.jpg' : ""
       fillMode:Image.PreserveAspectCrop;sourceSize:Qt.size(600,320);mipmap:true
      }
      Image {
       id:wallpaper;objectName:"glass-wallpaper"
       anchors.fill:parent
       source:glassSample.preview
       asynchronous:true;autoTransform:true
       fillMode:Image.PreserveAspectCrop;sourceSize:Qt.size(600,320);mipmap:true
      }
     }
     Item {
      id:glassMask
      anchors.fill:parent;visible:false;layer.enabled:frost.visible
      Rectangle {x:sampleWindow.x;y:sampleWindow.y;width:sampleWindow.width;height:sampleWindow.height;radius:sampleWindow.radius}
      Row {
       x:sampleTools.x;y:sampleTools.y;spacing:sampleTools.spacing
       Repeater {
        model:glassSample.tools
        delegate:Rectangle {
         required property string modelData
         width:glassSample.toolWidth(modelData);height:28;radius:14
        }
       }
      }
     }
     MultiEffect {
      id:frost
      anchors.fill:parent;source:backdrop;visible:glassSample.density<1
      autoPaddingEnabled:false;blurEnabled:true;blurMax:8;blur:.55
      maskEnabled:true;maskSource:glassMask
     }
     Rectangle {
      id:sampleWindow;objectName:"glass-window"
      anchors { left:sampleTools.left; right:sampleTools.right }
      y:43;height:54;radius:7
      color:Qt.rgba(.08,.08,.10,glassSample.glassOpacity)
      border.color:"#55ffffff"
      Accessible.ignored:true
      Row {
       x:7;y:5;spacing:3
       Repeater {
        model:["close","minimize","maximize"]
        delegate:Image{
         required property string modelData
         width:6;height:6;mipmap:true
         source:Quickshell.shellDir+"/assets/window-controls/titlebutton-"+modelData+"-dark@2.png"
        }
       }
      }
      Rectangle {
       id:sampleSidebar
       x:5;y:16;width:Math.round(sampleWindow.width*.28);height:33;radius:4
       color:Qt.rgba(1,1,1,.16+.08*glassSample.density)
       Rectangle {x:3;y:4;width:parent.width-6;height:7;radius:3;color:Theme.accent}
      }
      Column {
       id:sampleContent
       anchors { left:sampleSidebar.right; leftMargin:7; right:parent.right; rightMargin:11 }
       y:20;spacing:5
       Repeater {
        model:[51,70,59]
        delegate:Rectangle {
         required property int modelData
         width:Math.round(sampleContent.width*modelData/70);height:3;radius:1.5
         color:"white";opacity:glassSample.contrast ? .9:.48
        }
       }
      }
     }
     Row {
      id:sampleTools
      x:7;y:7;spacing:5
      Repeater {
       model:glassSample.tools
       delegate:Rectangle {
        required property string modelData
        width:glassSample.toolWidth(modelData);height:28;radius:14
        color:Qt.rgba(.08,.08,.10,glassSample.glassOpacity)
        border.width:1;border.color:'#42ffffff'
        GalleryPngIcon{x:7;y:7;size:14;iconName:modelData;foreground:"white"}
        Text{font.family:'SF Pro Text';visible:modelData==='search';x:25;width:86;elide:Text.ElideRight;anchors.verticalCenter:parent.verticalCenter;text:I18n.tr('Search');font.pixelSize:11;color:'white'}
       }
      }
     }
    }
    RowLayout {
     Layout.fillWidth:true;spacing:4
     GalleryPngIcon{iconName:"glass_clear";size:14;foreground:Theme.textSecondary}
     Fusion.Slider {
      id:glassTint;to:.9;stepSize:.01
      Layout.fillWidth:true;Layout.minimumWidth:60;implicitHeight:26
      padding:0;hoverEnabled:true
      objectName:"glass-tint-preview"
      Accessible.name:I18n.tr("Liquid Glass")
      value:Theme.glassValue('*','tintAlpha')
      onMoved:Theme.setGlassParam('*','tintAlpha',value)
      background:Rectangle {
       x:glassTint.leftPadding;y:(glassTint.height-height)/2
       width:glassTint.availableWidth;height:5;radius:2.5
       color:Theme.isLight ? "#26000000":"#40ffffff"
       Rectangle {
        width:parent.width*glassTint.position;height:parent.height
        x:glassTint.mirrored ? parent.width-width:0
        radius:parent.radius;color:Theme.accent
       }
      }
      handle:Rectangle {
       width:glassTint.pressed ? 16:14;height:width;radius:width/2
       x:glassTint.leftPadding+glassTint.visualPosition*(glassTint.availableWidth-width)
       y:(glassTint.height-height)/2;color:"white"
       border.width:glassTint.visualFocus ? 2:1
       border.color:glassTint.visualFocus ? Theme.accent:"#26000000"
      }
     }
     GalleryPngIcon{iconName:"glass_dense";size:14;foreground:Theme.textSecondary}
    }
   }
  }
 }
 Text{text:I18n.tr('Theme');Layout.fillWidth:true;Layout.bottomMargin:-9;Layout.topMargin:0;Layout.leftMargin:4;font.family:'SF Pro Text';font.pixelSize:12;font.weight:Font.DemiBold;color:Theme.textSecondary}
 Card{
  GridLayout{
   id:colors
   Layout.fillWidth:true
   columns:(root.width-32)>=388 ? 11 : (root.width-32)>=354 ? 10 : (root.width-32)>=178 ? 5 : 3
   rowSpacing:2;columnSpacing:1
   Label{Layout.bottomMargin:16;text:I18n.tr('Color');Layout.columnSpan:colors.columns===11 ? 1:colors.columns}

   Item{
    implicitWidth:32;implicitHeight:38;Layout.bottomMargin:16;Layout.alignment:Qt.AlignHCenter
    Image{anchors.centerIn:parent;width:24;height:24;source:Quickshell.shellDir+"/assets/icons/settings-png/tahoe-appearance.png";sourceClipRect:Qt.rect(875,485,46,46);smooth:true;mipmap:true
     layer.enabled:true
     layer.effect:PreviewFX.OpacityMask{maskSource:Image{width:24;height:24;source:Quickshell.shellDir+"/assets/icons/settings-png/assistant-menubar.png";smooth:true;mipmap:true}}
    }
    Rectangle{anchors.centerIn:parent;width:35;height:35;radius:18;color:'transparent';border.width:root.options.accentMode==='multicolor' ? 2:0;border.color:Theme.accent}
    Accessible.name:I18n.tr('Multicolor');Accessible.role:Accessible.Button
    activeFocusOnTab:true
    Keys.onReturnPressed:selectColor()
    Keys.onSpacePressed:selectColor()
    Accessible.onPressAction:selectColor()
    function selectColor(){root.options.accentMode='multicolor';Theme.setAccent('#007aff')}
    Rectangle{anchors.fill:parent;radius:8;color:'transparent';border.width:parent.activeFocus ? 1:0;border.color:Theme.textPrimary}
    MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:parent.selectColor()}
   }
   Repeater{model:root.accentColors
    delegate:Item{
     required property string modelData
     implicitWidth:32;implicitHeight:38;Layout.bottomMargin:16;Layout.alignment:Qt.AlignHCenter
     Rectangle{anchors.centerIn:parent;width:24;height:24;radius:14;color:parent.modelData}
     Rectangle{anchors.centerIn:parent;width:35;height:35;radius:18;color:'transparent';border.width:root.options.accentMode==='manual' && String(Theme.accent).toLowerCase()===parent.modelData ? 2:0;border.color:Theme.accent}
     Accessible.name:modelData;Accessible.role:Accessible.Button
     activeFocusOnTab:true
    Keys.onReturnPressed:selectColor()
    Keys.onSpacePressed:selectColor()
    Accessible.onPressAction:selectColor()
    function selectColor(){root.chooseAccent(modelData)}
    Rectangle{anchors.fill:parent;radius:8;color:'transparent';border.width:parent.activeFocus ? 1:0;border.color:Theme.textPrimary}
    MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:root.chooseAccent(parent.modelData)}
    }
   }
   Item{
    implicitWidth:42;implicitHeight:52;Layout.alignment:Qt.AlignHCenter
    Accessible.name:I18n.tr('This PC');Accessible.role:Accessible.RadioButton
    Accessible.checked:root.options.accentMode==='auto'
    activeFocusOnTab:true
    Keys.onReturnPressed:selectColor()
    Keys.onSpacePressed:selectColor()
    Accessible.onPressAction:selectColor()
    function selectColor(){root.options.accentMode='auto';AppearanceState.syncAccent()}
    Rectangle{anchors.horizontalCenter:parent.horizontalCenter;y:1;width:33;height:33;radius:17;color:'transparent'
     border.width:parent.activeFocus || parent.Accessible.checked ? 2:0;border.color:Theme.accent
     Rectangle{anchors.centerIn:parent;width:25;height:25;radius:13;color:AppearanceState.wallpaperAccent}
    }
    Text{font.family:'SF Pro Text';anchors.horizontalCenter:parent.horizontalCenter;y:36;text:I18n.tr('This PC');font.pixelSize:10;color:Theme.textSecondary}
    MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:parent.selectColor()}
   }
  }
  Rule{}
  SettingsRow{label:I18n.tr('Text highlight color');kind:'choice';choices:['Automatic','Custom'];selection:root.options.highlightMode==='custom' ? 1:0;separator:false;onPicked:index=>root.options.highlightMode=index ? 'custom':'accent'}
  ColorSetting{visible:root.options.highlightMode==='custom';label:I18n.tr('Highlight color');value:root.options.highlightColor;onPicked:value=>root.options.highlightColor=String(value)}
 }
 Card{
  GridLayout{
   id:styles
   columns:root.width>=438 ? 5 : root.width>=335 ? 4 : 2
   Layout.fillWidth:true;columnSpacing:4;rowSpacing:8
   Label{text:I18n.tr('Icon & widget style');Layout.columnSpan:styles.columns===5 ? 1:styles.columns;Layout.alignment:Qt.AlignTop;Layout.topMargin:6}
   Repeater{
    model:[{key:'auto',title:I18n.tr('Default')},{key:'dark',title:I18n.tr('Dark')},{key:'clear',title:I18n.tr('Clear','style')},{key:'tinted',title:I18n.tr('Tinted')}]
    delegate:Tile{
     required property var modelData
     Layout.alignment:Qt.AlignHCenter
     objectName:'widget-style-'+modelData.key
     caption:modelData.key==='clear' ? I18n.tr('Clear','style') : modelData.title;mode:modelData.key;icon:true
     selected:modelData.key===(WidgetState.widgetStyle==='auto' && Theme.isDark ? 'dark':WidgetState.widgetStyle==='color' ? 'auto':WidgetState.widgetStyle)
     tint:AppearanceState.tintInk
     onPicked:root.chooseStyle(modelData.key)
    }
   }
  }
  RowLayout{
   visible:WidgetState.widgetStyle==='dark' || (WidgetState.widgetStyle==='auto' && Theme.isDark)
   Layout.alignment:Qt.AlignRight
   spacing:10
   Repeater{
    model:[I18n.tr('Always'),I18n.tr('Automatic')]
    delegate:Option{
     required property string modelData
     required property int index
     text:modelData
     checked:(WidgetState.widgetStyle==='auto' || root.options.darkIconsAutomatic)===(index===1)
     onClicked:{root.options.darkIconsAutomatic=index===1;WidgetState.widgetStyle='dark'}
    }
   }
  }
  Rule{}
  SettingsRow{visible:WidgetState.widgetStyle==='clear';label:I18n.tr('Icon appearance');kind:'choice';choices:['Automatic','Light','Dark'];selection:['auto','light','dark'].indexOf(root.options.iconAppearance);separator:false;onPicked:index=>root.options.iconAppearance=['auto','light','dark'][index]}
  SettingsRow{visible:AppearanceState.tinted;label:I18n.tr('Tint color');kind:'choice';choices:['Matugen palette','Custom'];selection:root.options.iconTintMode==='auto' ? 0:1;onPicked:index=>root.options.iconTintMode=index===0 ? 'auto':'manual'}
  SettingsRow{visible:AppearanceState.tinted && root.options.iconTintMode==='auto';label:I18n.tr('Palette color');kind:'choice';choices:['Primary','Secondary','Tertiary'];selection:['primary','secondary','tertiary'].indexOf(root.options.iconPaletteRole);onPicked:index=>root.options.iconPaletteRole=['primary','secondary','tertiary'][index]}
  ColorSetting{visible:AppearanceState.tinted && root.options.iconTintMode==='manual';label:I18n.tr('Dark tint');value:root.options.iconDarkColor;onPicked:value=>root.options.iconDarkColor=String(value)}
  SettingsRow{visible:!AppearanceState.tinted;label:I18n.tr('Folder color');kind:'choice';choices:['Automatic','Desktop wallpaper'];selection:root.options.wallpaperFileIcons ? 1:0;separator:false;onPicked:index=>root.options.wallpaperFileIcons=index===1}
 }
 Text{font.family:'SF Pro Text';text:I18n.tr('Windows','appearance');Layout.fillWidth:true;Layout.bottomMargin:-8;Layout.leftMargin:4;font.pixelSize:12;font.weight:Font.DemiBold;color:Theme.textSecondary}
 Card{
   SettingsRow{label:I18n.tr('Sidebar icon size');kind:'choice';choices:['Small','Medium','Large'];selection:['small','medium','large'].indexOf(root.options.sidebarSize);onPicked:index=>root.options.sidebarSize=['small','medium','large'][index]}
  }
 Card{
  Label{text:I18n.tr('Show scroll bars')}
  ButtonGroup{id:scrollModes}
  Repeater{
   model:[{key:'automatic',label:I18n.tr('Automatically based on mouse or trackpad')},
          {key:'scrolling',label:I18n.tr('When scrolling')},{key:'always',label:I18n.tr('Always')}]
   delegate:Option{
    required property var modelData
    objectName:'scroll-mode-'+modelData.key
    Layout.fillWidth:true
    ButtonGroup.group:scrollModes
    text:modelData.label
    checked:root.options.scrollbarVisibility===modelData.key
    onClicked:root.options.scrollbarVisibility=modelData.key
   }
  }
  }
 Card{
  SettingsRow{objectName:'app-icons-navigation';label:I18n.tr('Application Icons');kind:'navigate';separator:false;onActivated:root.navigate('app-icons')}
 }
 Card{
  SettingsRow{label:I18n.tr('Liquid Glass');kind:'choice';choices:[I18n.tr('Clear','material'),'Tinted'];selection:Theme.glassValue('*','tintAlpha')>.56 ? 1:0;separator:false;onPicked:index=>Theme.setGlassParam('*','tintAlpha',index===1 ? .62:.12)}
  Rule{}
  SettingsRow{
   label:I18n.tr("Glass background")
   kind:"choice"
   choices:[I18n.tr("Windows behind"),I18n.tr("Desktop wallpaper")]
   selection:SettingsPreferences.inputOverrides['native-glass:windows:xray']===true ? 1:0
   onPicked:index=>SettingsPreferences.input('native-glass:windows:xray',index===1)
   separator:false
  }
 }
 SettingsCard{title:I18n.tr('Finder & GTK')
  SettingsRow{label:I18n.tr('Wallpaper colors in Finder and GTK apps');kind:'switch';checked:root.options.wallpaperGtk;onToggled:value=>root.options.wallpaperGtk=value}
 }


 TahoeButton { settingsAction:true;text:I18n.tr(root.advanced ? 'Hide advanced settings':'Rendering and widgets');onClicked:root.advanced=!root.advanced}
 ColumnLayout{
  Layout.fillWidth:true;visible:root.advanced;spacing:20
  SettingsCard{title:I18n.tr('Icons & Widgets')
   SettingsRow{label:I18n.tr('Transparent widgets');kind:'switch';checked:WidgetState.widgetStyle==='transparent';onToggled:value=>WidgetState.widgetStyle=value ? 'transparent':'auto'}
   SettingsRow{label:I18n.tr('Layer material intensity');kind:'slider';number:root.options.iconTreatmentStrength;minimum:0;maximum:1;step:.05;value:Math.round(root.options.iconTreatmentStrength*100)+'%';separator:false;onCommitted:value=>root.options.iconTreatmentStrength=value}
   TahoeButton { settingsAction:true;objectName:'reset-icons-widgets';Layout.alignment:Qt.AlignRight;text:I18n.tr('Restore Defaults');onClicked:{RenderingState.applyPreset('native');RenderingState.set('renderer','auto');RenderingState.set('measureFrames',false)}}
  }
  RenderingSettings{showReset:false}
  CornerSettings{}
 }
}
