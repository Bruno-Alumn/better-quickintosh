import qs.settingsapp
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.services
import qs.components
import qs.ui.settings.widgets
ColumnLayout {
 id: root
 function syncDisplays(){
  if(visible && !MonitorState.loading && !MonitorState.pending && !MonitorState.dirty)
   MonitorState.refresh()
 }
 Component.onCompleted:syncDisplays()
 onVisibleChanged:if(visible)Qt.callLater(syncDisplays)
 spacing: 0
 property string selection: ""
 readonly property var chosen: MonitorState.drafts.find(s=>s.output===selection)
     || MonitorState.drafts.find(s=>!s.disabled && !s.mirror) || MonitorState.drafts[0] || null
 readonly property string selected: chosen?.output || ""
 readonly property var hardware: MonitorState.monitors.find(s=>s.name===selected) || null
 readonly property var modes: hardware?.availableModes || []
 readonly property string resolution: (chosen?.mode || "preferred").split("@")[0]
 readonly property var peers: MonitorState.drafts.filter(s=>s.output!==selected && !s.disabled && !s.mirror).map(s=>s.output)
 readonly property bool mirroredByOthers: MonitorState.drafts.some(s=>s.mirror===selected && !s.disabled)
 readonly property bool multiple: MonitorState.drafts.length>1
 readonly property var offeredScales: [1.5,1.25,1,.85,.75]
 readonly property real chosenScale: chosen ? MonitorState.chosenScale(chosen,offeredScales):-1
 readonly property bool canMove: !!chosen && !chosen.disabled && !chosen.mirror
 property bool advanced: false
 property bool profilesOpen: false
 property bool arranging: false
 readonly property var profileKeys: ["auto","srgb","dcip3","dp3","adobe","wide","edid","hdr","hdredid"]
 // EDID order often puts 60 Hz first, even when already running at 240 Hz.
 function modeForResolution(resolution, current, rates) {
  if(resolution==='preferred')return resolution
  const modes=rates.filter(m=>m.startsWith(resolution+'@'))
  const hz=parseFloat(current.split('@')[1])
  const same=modes.find(m=>Math.abs(parseFloat(m.split('@')[1])-hz)<0.01)
  return (same || modes[0] || resolution).replace('Hz','')
 }
 function update(p){if(chosen)MonitorState.update(selected,p)}
 function formatRate(rate){return Number(parseFloat(rate).toFixed(2))+" Hz"}
 function coordinate(axis, value){
  if(!chosen || !/^-?\d+$/.test(value))return
  const point=MonitorState.position(chosen)
  point[axis]=Number(value)
  update({position:point.x+"x"+point.y})
 }
 component Caption: Text {
  font.family:"SF Pro Text"
  font.pixelSize:13
  color:Theme.textPrimary
  verticalAlignment:Text.AlignVCenter
  elide:Text.ElideRight
  textFormat:Text.PlainText
 }
 component Line: RowLayout {
  property string label:I18n.tr("")
  Layout.fillWidth:true
  Layout.minimumHeight:40
  spacing:10
  Caption { Layout.fillWidth:true; Layout.minimumWidth:60; text:parent.label }
 }
 component Choice: TahoeCombo {
  Layout.maximumWidth:Math.max(120,root.width*.6)
  Layout.minimumWidth:110
  enabled:count>0
 }
 component Disclosure: AbstractButton {
  id:disclosure
  required property bool expanded
  Layout.fillWidth:true
  // Keep the baseline aligned with the form, including the hover hit area.
  Layout.leftMargin:-10
  Layout.rightMargin:-10
  leftPadding:10
  rightPadding:12
  implicitHeight:40
  hoverEnabled:true
  background:Rectangle {
   radius:9
   color:disclosure.down ? Qt.alpha(Theme.textPrimary,.14):disclosure.hovered || disclosure.visualFocus ? Theme.fillHover:"transparent"
   Behavior on color { ColorAnimation {duration:SettingsPreferences.accessibility.reduceMotion ? 0:100} }
  }
  contentItem:RowLayout {
   Caption { Layout.fillWidth:true; text:disclosure.text; font.weight:Font.Medium }
   Caption { text:I18n.tr("›"); font.pixelSize:19; font.weight:Font.DemiBold; color:Theme.textSecondary; rotation:disclosure.expanded ? 90:0
    Behavior on rotation { NumberAnimation {duration:SettingsPreferences.accessibility.reduceMotion ? 0:140} }
   }
  }
 }
 ContentPage {
  id:page
  Layout.fillWidth:true
  Layout.fillHeight:true
  Layout.minimumHeight:0
  ColumnLayout {
   Layout.fillWidth:true
   spacing:6
   Item {
    id:map
    Layout.fillWidth:true
    Layout.preferredHeight:root.multiple ? 230:144
    readonly property var screens:MonitorState.drafts.filter(s=>!s.disabled && !s.mirror)
    readonly property var bounds:{
     let l=Infinity,t=Infinity,r=-Infinity,b=-Infinity
     for(const s of screens){
      const p=MonitorState.position(s),d=MonitorState.dimensions(s)
      l=Math.min(l,p.x);t=Math.min(t,p.y);r=Math.max(r,p.x+d.w);b=Math.max(b,p.y+d.h)
     }
     return screens.length ? {x:l,y:t,w:r-l,h:b-t}:{x:0,y:0,w:1,h:1}
    }
    // Spare room around the group lets a display be dragged to any side.
    readonly property real factor:Math.max(0,Math.min((width-(root.multiple ? 96:48))/bounds.w,(height-(root.multiple ? 72:32))/bounds.h))
    Repeater {
     model:map.screens
     delegate:Rectangle {
      id:screenCard
      required property var modelData
      objectName:"display-"+modelData.output
      readonly property bool selected:root.selected===modelData.output
      readonly property var pos:MonitorState.position(modelData)
      readonly property var dims:MonitorState.dimensions(modelData)
      property point offset:Qt.point(0,0)
      x:(map.width-map.bounds.w*map.factor)/2+(pos.x-map.bounds.x)*map.factor+offset.x
      y:(map.height-map.bounds.h*map.factor)/2+(pos.y-map.bounds.y)*map.factor+offset.y-5
      z:dragArea.pressed ? 3:selected ? 2:1
      width:dims.w*map.factor
      height:dims.h*map.factor
      radius:Math.min(7,width/6)
      color:"#19191b"
      border.width:selected && root.multiple ? 2:1
      border.color:selected && root.multiple ? Theme.accent:dragArea.containsMouse ? Theme.textSecondary:"#646467"
      Rectangle {
       visible:map.screens.length===1
       anchors.top:parent.bottom; anchors.horizontalCenter:parent.horizontalCenter
       width:24;height:12
       gradient:Gradient{GradientStop{position:0;color:"#737378"} GradientStop{position:1;color:"#ccccd0"}}
       Rectangle{anchors.top:parent.bottom;anchors.horizontalCenter:parent.horizontalCenter;width:52;height:3;radius:1.5;color:"#b6b6bc"}
      }
      Image {
       anchors.fill:parent;anchors.margins:5
       sourceSize.width:500
       fillMode:Image.PreserveAspectCrop
       asynchronous:true
       objectName:"wallpaper-preview-"+output
       readonly property string output:screenCard.modelData.output
       readonly property string path:{
        const project=WallpaperSettings.projectFor(output)
        if(project?.preview)return project.preview
        const path=WallpaperSettings.previewPath(output,"desktop")
        if(!WallpaperSettings.independent(output) && path===ShellConfig.options.wallpaper.path)
         return path.replace(/(macOS Tahoe 26 )(Light|Dark)( Wallpaper\.[a-z]+)$/,Theme.isDark ? "$1Dark$3":"$1Light$3")
        return path
       }
       readonly property bool video:WallpaperSettings.isVideo(path)
       readonly property string asset:video && path.startsWith("file://") ? decodeURIComponent(path.slice(7)):path
       function requestPreview(){if(video && asset)WallpaperLibrary.request(asset)}
       onAssetChanged:requestPreview()
       onVideoChanged:requestPreview()
       Component.onCompleted:requestPreview()
       source:video ? (WallpaperLibrary.thumbnails[asset] || "")
                    : !path ? "" : path.startsWith("/") ? "file://"+path.split("/").map(encodeURIComponent).join("/"):path
       clip:true
       Rectangle {
        anchors.fill:parent;visible:parent.status!==Image.Ready
        gradient:Gradient{GradientStop{position:0;color:"#78d3ee"} GradientStop{position:.48;color:"#376fc8"} GradientStop{position:1;color:"#202752"}}
       }
       Rectangle {
        visible:map.screens.length>1 && width>20 && parent.height>28
        anchors.centerIn:parent;radius:12;height:24;width:Math.min(parent.width-6,connector.implicitWidth+18);color:"#aa151518"
        Caption{id:connector;anchors.centerIn:parent;width:parent.width-12;text:screenCard.modelData.output;color:"white";font.pixelSize:11;horizontalAlignment:Text.AlignHCenter}
       }
      }
      MouseArea {
       id:dragArea
       anchors.fill:parent;enabled:root.multiple && MonitorState.editable
       hoverEnabled:true
       // The page scrolls; without this it takes over the drag after a few pixels.
       preventStealing:true
       cursorShape:map.screens.length>1 ? (pressed ? Qt.ClosedHandCursor:Qt.OpenHandCursor):Qt.PointingHandCursor
       property point start
       property var target:null
       onPressed:mouse=>{target=null;root.selection=screenCard.modelData.output;start=mapToItem(map,mouse.x,mouse.y)}
       onPositionChanged:mouse=>{
        if(!pressed || map.screens.length<2 || !map.factor)return
        const p=mapToItem(map,mouse.x,mouse.y)
        const dx=p.x-start.x,dy=p.y-start.y
        if(!target && Math.hypot(dx,dy)<4)return
        const pos=screenCard.pos,f=map.factor
        target=MonitorState.magnet(screenCard.modelData.output,pos.x+dx/f,pos.y+dy/f,10/f)
        screenCard.offset=Qt.point((target.x-pos.x)*f,(target.y-pos.y)*f)
       }
       onCanceled:{target=null;screenCard.offset=Qt.point(0,0)}
       onReleased:{
        const drop=target
        target=null
        screenCard.offset=Qt.point(0,0)
        if(drop)root.update({position:drop.x+"x"+drop.y})
       }
      }
     }
    }
   }
   Caption {
    Layout.fillWidth:true;horizontalAlignment:Text.AlignHCenter
    font.pixelSize:16;font.weight:Font.DemiBold
    text:root.hardware?.model || root.hardware?.description || root.selected || (MonitorState.loading ? I18n.tr("Loading…"):I18n.tr("No displays connected"))
   }
   Caption {
    Layout.fillWidth:true;horizontalAlignment:Text.AlignHCenter;color:Theme.textSecondary;font.pixelSize:12
    visible:!!root.hardware
    text:{
     if(root.chosen?.disabled)return root.selected+"  ·  "+I18n.tr("Disabled")
     const [size,rate]=(root.chosen?.mode || "preferred").split("@")
     const mode=size==="preferred" ? I18n.tr("Default for display"):size.replace("x"," × ")
     return [root.hardware?.model || root.hardware?.description ? root.selected:"",mode,rate ? root.formatRate(rate):""].filter(Boolean).join("  ·  ")
    }
   }
   Caption {Layout.fillWidth:true;horizontalAlignment:Text.AlignHCenter;visible:map.screens.length>1;color:Theme.textSecondary;font.pixelSize:12;text:I18n.tr("Drag displays to arrange them.")}
   RowLayout {
    Layout.fillWidth:true;visible:root.multiple
    Caption {Layout.fillWidth:true;text:I18n.tr("Display")}
    Choice {
     objectName:"display-selector"
     model:MonitorState.drafts.map(s=>s.output)
     currentIndex:model.indexOf(root.selected)
     onActivated:i=>root.selection=model[i]
    }
   }
  }
  ContentSection {
   visible:root.multiple && !!root.chosen
   enabled:MonitorState.editable
   ConfigSwitch {
    objectName:"display-enabled"
    text:I18n.tr("Enabled")
    checked:!root.chosen?.disabled
    enabled:!root.mirroredByOthers && (!!root.chosen?.disabled || !!root.chosen?.mirror || MonitorState.activeCount>1)
    onToggled:v=>root.update({disabled:!v})
   }
   Line {
    label:I18n.tr("Use as")
    visible:!root.chosen?.disabled
    Choice {
     objectName:"display-mirror"
     enabled:root.peers.length>0 && !root.mirroredByOthers
     model:[I18n.tr("Extended display")].concat(root.peers.map(name=>I18n.tr("Mirror")+" "+name))
     currentIndex:root.peers.indexOf(root.chosen?.mirror)+1
     onActivated:i=>root.update({mirror:i ? root.peers[i-1]:""})
    }
   }
  }
  ContentSection {
   visible:!!root.chosen && !root.chosen.disabled
   enabled:MonitorState.editable
   ColumnLayout {
    Layout.fillWidth:true;spacing:8
    Line {
     label:I18n.tr("Scale")
     TahoeButton { settingsAction:true;objectName:"scale-down";text:I18n.tr("−");Accessible.name:I18n.tr("Decrease scale");implicitWidth:32;enabled:!!root.chosen && MonitorState.nextScale(root.chosen,-1)<root.chosen.scale-.006;onClicked:root.update({scale:MonitorState.nextScale(root.chosen,-1)})}
     Caption {Layout.preferredWidth:54;horizontalAlignment:Text.AlignHCenter;text:Math.round((root.chosen?.scale || 1)*100)+"%";font.weight:Font.Medium}
     TahoeButton { settingsAction:true;objectName:"scale-up";text:I18n.tr("+");Accessible.name:I18n.tr("Increase scale");implicitWidth:32;enabled:!!root.chosen && MonitorState.nextScale(root.chosen,1)>root.chosen.scale+.006;onClicked:root.update({scale:MonitorState.nextScale(root.chosen,1)})}
    }
    RowLayout {
     Layout.fillWidth:true;Layout.leftMargin:4;Layout.rightMargin:4;spacing:12
     Repeater {
      model:root.offeredScales
      delegate:AbstractButton {
       id:preset
       required property real modelData
       objectName:"scale-"+modelData
       Layout.fillWidth:true;Layout.preferredWidth:80;Layout.minimumWidth:0;implicitHeight:86
       hoverEnabled:true
       checked:root.chosenScale===modelData
       Accessible.name:I18n.tr("Scale")+" "+Math.round(modelData*100)+"%"
       required property int index
       padding:0
       background:Item {}
       contentItem:ColumnLayout {
        spacing:6
        Rectangle {
         Layout.fillWidth:true;Layout.fillHeight:true
         radius:9
         color:preset.down ? Qt.alpha(Theme.accent,.22):preset.hovered ? Theme.fillHover:Theme.isLight ? "#f6f6f8":"#38383b"
         border.width:1;border.color:Theme.isLight ? "#14000000":(Theme.isLight ? '#10000000':'#18ffffff')
         Rectangle {
          anchors.fill:parent;anchors.margins:-3;radius:12
          border.width:2.5;border.color:Theme.accent;color:"transparent"
          visible:preset.checked || preset.visualFocus
         }
         Caption {
          anchors.centerIn:parent;text:I18n.tr("Aa")
          font.pixelSize:Math.round(22*preset.modelData)
          font.weight:Font.Medium
         }
        }
        Item {
         id:under
         Layout.fillWidth:true;Layout.preferredWidth:0;Layout.preferredHeight:16
         // A long one reaches over the next button, which has none, and never past the row.
         Caption {
          readonly property real middle:(under.width-implicitWidth)/2
          x:preset.index===0 ? Math.max(0,middle):preset.index===root.offeredScales.length-1 ? Math.min(under.width-implicitWidth,middle):middle
          height:parent.height
          font.pixelSize:11;color:Theme.textSecondary
          text:preset.hovered || preset.visualFocus ? Math.round(preset.modelData*100)+"%"
              : [I18n.tr("Larger text"),"",I18n.tr("Default"),"",I18n.tr("More space")][preset.index]
         }
        }
       }
       onClicked:if(root.chosen)root.update({scale:MonitorState.effectiveScale(root.chosen,modelData)})
      }
     }
    }
   }
   Line {
    label:I18n.tr("Resolution")
    Choice {
     objectName:"display-resolution"
     readonly property var sizes:["preferred"].concat([...new Set(root.modes.map(m=>m.split("@")[0]).concat(root.resolution))].filter(s=>s!=="preferred"))
     model:sizes.map(s=>s==="preferred" ? I18n.tr("Default for display"):s.replace("x"," × "))
     currentIndex:sizes.indexOf(root.resolution)
     onActivated:i=>root.update({mode:root.modeForResolution(sizes[i],root.chosen.mode,root.modes)})
    }
   }
   Line {
    label:I18n.tr("Refresh rate")
    visible:root.resolution!=="preferred"
    Choice {
     objectName:"display-rate"
     readonly property real hz:parseFloat((root.chosen?.mode || "").split("@")[1])
     readonly property var rates:{
      const list=[...new Set(root.modes.filter(m=>m.startsWith(root.resolution+"@")).map(m=>parseFloat(m.split("@")[1])).filter(Number.isFinite))]
      if(Number.isFinite(hz) && !list.some(r=>Math.abs(r-hz)<.01))list.push(hz)
      return list.sort((a,b)=>b-a)
     }
     model:rates.map(r=>root.formatRate(r))
     currentIndex:rates.findIndex(r=>Math.abs(r-hz)<.01)
     onActivated:i=>root.update({mode:root.resolution+"@"+rates[i]})
    }
   }
  }
  ContentSection {
   visible:!!root.chosen && !root.chosen.disabled
   enabled:MonitorState.editable
   Line {
    label:I18n.tr("Rotation")
    Choice {
     objectName:"display-rotation"
     model:[I18n.tr("Normal"),"90°","180°","270°",I18n.tr("Flipped"),I18n.tr("Flipped")+" 90°",I18n.tr("Flipped")+" 180°",I18n.tr("Flipped")+" 270°"]
     currentIndex:root.chosen?.transform || 0
     onActivated:i=>root.update({transform:i})
    }
   }
   Line {
    label:I18n.tr("Color profile")
    Choice {
     objectName:"display-color"
     model:[I18n.tr("Automatic"),"sRGB","DCI-P3","Display P3","Adobe RGB",I18n.tr("Wide gamut"),"EDID","HDR","HDR (EDID)"]
     currentIndex:root.profileKeys.indexOf(root.chosen?.cm || "auto")
     onActivated:i=>root.update({cm:root.profileKeys[i]})
    }
   }
   ConfigSwitch {objectName:"night-shift";text:I18n.tr("Night Shift");enabled:NightShift.available;checked:NightShift.enabled;onToggled:v=>NightShift.enabled=v}
   ConfigSwitch {
    objectName:"night-sun";text:I18n.tr("Sunset to Sunrise")
    enabled:NightShift.available;checked:ShellConfig.options.session.nightShiftSchedule==='sun'
    onToggled:v=>ShellConfig.options.session.nightShiftSchedule=v ? 'sun':'off'
   }
   ConfigSwitch {
    objectName:"night-schedule";text:I18n.tr("Custom schedule")
    enabled:NightShift.available;checked:ShellConfig.options.session.nightSchedule
    onToggled:v=>ShellConfig.options.session.nightSchedule=v
   }
   SettingsRow {
    visible:ShellConfig.options.session.nightSchedule
    label:I18n.tr("From");kind:"time";value:ShellConfig.options.session.nightFrom
    onEdited:time=>ShellConfig.options.session.nightFrom=time
   }
   SettingsRow {
    visible:ShellConfig.options.session.nightSchedule
    label:I18n.tr("To");kind:"time";value:ShellConfig.options.session.nightTo
    onEdited:time=>ShellConfig.options.session.nightTo=time
   }
   ConfigSlider {
    objectName:"display-temperature";visible:NightShift.enabled;enabled:NightShift.available
    text:I18n.tr("Color temperature")
    from:NightShift.minTemperature;to:NightShift.maxTemperature
    value:NightShift.temperature;decimals:0;valueSuffix:" K"
    onMoved:v=>NightShift.setTemperature(v)
   }
   Disclosure {objectName:"advanced-toggle";text:I18n.tr("Advanced");expanded:root.advanced;onClicked:root.advanced=!root.advanced}
   ConfigSwitch {visible:root.advanced;objectName:"display-vrr";text:I18n.tr("Variable refresh rate");checked:!!root.chosen?.vrr;onToggled:v=>root.update({vrr:v ? 1:0})}
   ConfigSwitch {visible:root.advanced;objectName:"display-depth";text:I18n.tr("10-bit color");checked:root.chosen?.bitdepth===10;onToggled:v=>root.update({bitdepth:v ? 10:8})}
  }
  ContentSection {
   title:I18n.tr('Brightness & True Tone')
   ConfigSwitch {text:I18n.tr('Automatically adjust brightness');checked:AmbientDisplay.autoBrightness;onToggled:v=>AmbientDisplay.setAutoBrightness(v)}
   ConfigSwitch {text:I18n.tr('True Tone');checked:AmbientDisplay.trueTone;onToggled:v=>AmbientDisplay.setTrueTone(v)}
   SettingsRow {
    label:I18n.tr('Check the light');description:I18n.tr('The camera measures it, and its light blinks each time.')
    kind:'choice';available:AmbientDisplay.trueTone || AmbientDisplay.autoBrightness
    choices:[I18n.tr('Every Minute'),I18n.tr('Every Few Minutes'),I18n.tr('Every 10 Minutes'),I18n.tr('Only After Unlocking')];selection:AmbientDisplay.intervalIndex
    onPicked:index=>AmbientDisplay.setInterval(AmbientDisplay.intervals[index])
   }
   SettingsRow {
    label:AmbientDisplay.lightingLabel+' · '+AmbientDisplay.appliedTempK+' K'
    kind:'button';buttonText:I18n.tr('Adapt Now');available:AmbientDisplay.trueTone || AmbientDisplay.autoBrightness
    onActivated:AmbientDisplay.sampleNow()
   }
  }
  ContentSection {
   enabled:MonitorState.editable
   visible:root.canMove
   Disclosure {objectName:"position-toggle";text:I18n.tr("Arrangement");expanded:root.arranging;onClicked:root.arranging=!root.arranging}
   Line {
    visible:root.arranging;label:I18n.tr("Position")
    Caption{text:I18n.tr("X");color:Theme.textSecondary}
    TahoeField {
     objectName:"position-x";Layout.preferredWidth:82;selectByMouse:true
     text:String(MonitorState.position(root.chosen || {}).x)
     validator:IntValidator{}
     onEditingFinished:root.coordinate("x",text)
    }
    Caption{text:I18n.tr("Y");color:Theme.textSecondary}
    TahoeField {
     objectName:"position-y";Layout.preferredWidth:82;selectByMouse:true
     text:String(MonitorState.position(root.chosen || {}).y)
     validator:IntValidator{}
     onEditingFinished:root.coordinate("y",text)
    }
   }
   Line {
    visible:root.arranging && root.peers.length>0
    label:I18n.tr("Align with")
    Choice {id:neighbor;model:root.peers}
   }
   GridLayout {
    visible:root.arranging && root.peers.length>0
    Layout.fillWidth:true;columns:width<450 ? 2:4
    Repeater {
     model:["left","right","above","below"]
     delegate:TahoeButton { settingsAction:true;
      required property int index
      required property string modelData
      Layout.fillWidth:true
      objectName:"align-"+modelData
      text:[I18n.tr("Left"),I18n.tr("Right"),I18n.tr("Above"),I18n.tr("Below")][index]
      onClicked:MonitorState.beside(root.selected,neighbor.currentText,modelData)
     }
    }
   }
  }
  ContentSection {
   enabled:MonitorState.editable
   Disclosure {objectName:"profiles-toggle";text:I18n.tr("Display Profiles");expanded:root.profilesOpen;onClicked:root.profilesOpen=!root.profilesOpen}
   SettingsFormRow {
    visible:root.profilesOpen;Layout.fillWidth:true
    TahoeCombo {
     id:profiles
     objectName:"display-profiles"
     Layout.fillWidth:true;Layout.minimumWidth:60;Layout.preferredWidth:100
     model:Object.keys(MonitorState.profiles)
     enabled:count>0
     displayText:count ? currentText:I18n.tr("No saved profiles")
    }
    TahoeButton { settingsAction:true;objectName:"profile-load";text:I18n.tr("Load");enabled:profiles.currentIndex>=0;onClicked:MonitorState.loadProfile(profiles.currentText)}
    TahoeButton { settingsAction:true;objectName:"profile-remove";text:I18n.tr("Remove");enabled:profiles.currentIndex>=0;onClicked:MonitorState.deleteProfile(profiles.currentText)}
   }
   SettingsFormRow {
    visible:root.profilesOpen;Layout.fillWidth:true
    TahoeField {id:profileName;objectName:"profile-name";Layout.fillWidth:true;placeholderText:I18n.tr("Profile name");maximumLength:64}
    TahoeButton { settingsAction:true;objectName:"profile-save";text:I18n.tr("Save");enabled:!!root.chosen && !!profileName.text.trim();onClicked:MonitorState.saveProfile(profileName.text.trim())}
   }
  }

 }
 Rectangle {
  id:footer
  objectName:"display-footer"
  Layout.fillWidth:true
  Layout.maximumWidth:760
  Layout.alignment:Qt.AlignHCenter
  Layout.leftMargin:16;Layout.rightMargin:16;Layout.bottomMargin:12;Layout.topMargin:8
  radius:13
  border.width:1
  border.color:Theme.isLight ? "#16000000":(Theme.isLight ? '#10000000':'#18ffffff')
  implicitHeight:actions.implicitHeight+22
  readonly property bool shown:MonitorState.pending!==null || MonitorState.dirty || MonitorState.error!==""
  visible:shown || opacity>0
  enabled:shown
  opacity:shown ? 1:0
  Behavior on opacity {NumberAnimation {duration:SettingsPreferences.accessibility.reduceMotion ? 0:140}}
  color:Theme.isLight ? "#edffffff":"#ed2b2b2d"
  GridLayout {
   id:actions
   anchors.centerIn:parent;width:parent.width-28
   columns:width<440 ? 1:2;rowSpacing:8;columnSpacing:12
   Caption {
    Layout.fillWidth:true;Layout.minimumWidth:40;wrapMode:Text.WordWrap;maximumLineCount:3
    color:MonitorState.error ? (Theme.isLight ? "#b82c23":"#ff8c83"):Theme.textPrimary
    text:MonitorState.error && /HYPRLAND_INSTANCE_SIGNATURE|hyprctl|socket/i.test(MonitorState.error) ? I18n.tr("Display service unavailable. Check the Hyprland session.") : MonitorState.error || (MonitorState.pending ? I18n.tr("Keep these display settings?")+"  "+MonitorState.secondsLeft+" s":I18n.tr("Unsaved changes"))
    font.weight:Font.Medium
   }
   RowLayout {
    Layout.alignment:Qt.AlignRight;spacing:8
    TahoeButton { settingsAction:true;
     objectName:"display-cancel"
     Layout.minimumWidth:88
     text:MonitorState.pending ? I18n.tr("Revert"):I18n.tr("Cancel")
     enabled:!MonitorState.loading
     onClicked:MonitorState.pending ? MonitorState.revert():MonitorState.reset()
    }
    TahoeButton { settingsAction:true;
     objectName:"display-apply"
     Layout.minimumWidth:88
     highlighted:MonitorState.pending || MonitorState.dirty
     text:!MonitorState.started ? I18n.tr("Refresh"):MonitorState.pending ? I18n.tr("Keep Changes"):MonitorState.dirty ? I18n.tr("Apply"):I18n.tr("Refresh")
     enabled:!MonitorState.loading && (!MonitorState.started || !MonitorState.pending || MonitorState.secondsLeft>0)
     onClicked:{
      if(!MonitorState.started)MonitorState.refresh()
      else if(MonitorState.pending)MonitorState.confirm()
      else if(MonitorState.dirty)MonitorState.apply()
      else MonitorState.refresh()
     }
    }
   }
  }
 }
}
