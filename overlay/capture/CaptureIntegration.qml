import qs.startup as Startup
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.services
import qs.capture
import qs.rosa.services as Rosa
Scope {
 id:root
 property bool enabled:false
 property bool locked:false
 signal captured()
 Binding {target:CaptureState;property:"enabled";value:root.enabled}
 Binding {target:CaptureState;property:"locked";value:root.locked}
 GlobalShortcut {
  appid:"quickintosh"
  name:"screenshot-region"
  description:I18n.tr("Open Quickshot screenshot selection")
  onPressed:CaptureState.open('region')
 }
 GlobalShortcut {
  appid:"quickintosh"
  name:"screenshot-fullscreen"
  description:I18n.tr("Capture the display immediately")
  onPressed:CaptureState.open('fullscreen')
 }
 // As on a Mac: a file on the desktop, or with Ctrl held only the clipboard.
 GlobalShortcut {
  appid:"quickintosh"
  name:"screenshot-save"
  description:I18n.tr("Save a picture of the display")
  onPressed:CaptureState.open('fullscreen','save')
 }
 GlobalShortcut {
  appid:"quickintosh"
  name:"screenshot-save-area"
  description:I18n.tr("Save a picture of an area or a window")
  onPressed:CaptureState.open('region','save')
 }
 GlobalShortcut {
  appid:"quickintosh"
  name:"screenshot-copy"
  description:I18n.tr("Copy a picture of the display")
  onPressed:CaptureState.open('fullscreen','copy')
 }
 GlobalShortcut {
  appid:"quickintosh"
  name:"screenshot-copy-area"
  description:I18n.tr("Copy a picture of an area or a window")
  onPressed:CaptureState.open('region','copy')
 }
 GlobalShortcut {
  appid:"quickintosh"
  name:"screenshot-annotate"
  description:I18n.tr("Capture the display for annotation")
  onPressed:CaptureState.open('annotate')
 }
 GlobalShortcut {
  appid:"quickintosh"
  name:"screenshot-lens"
  description:I18n.tr("Select a region for Lens")
  onPressed:CaptureState.launch('lens')
 }
 GlobalShortcut {
  appid:"quickintosh"
  name:"screenshot-color"
  description:I18n.tr("Pick a screen color")
  onPressed:CaptureState.launch('color')
 }
 Connections {target:LauncherState;function onRequested(){if(CaptureState.opened)CaptureState.cancel()}}
 property double lastShutterAt:0
 function playShutter(){
  const now=Date.now()
  if(now-lastShutterAt<250)return
  lastShutterAt=now
  Quickshell.execDetached(['pw-play','--volume','0.55',Quickshell.env('HOME')+'/.local/share/quickintosh/sounds/screen-capture.wav'])
 }
 Connections {target:CaptureState;function onScreenshotSaved(path){
   if(CaptureState.mode==='fullscreen'){root.playShutter();if(CaptureState.options.feedback!=='notification')return}
   // The classic island, or none, does not show it.
   const island=ShellConfig.options.topbar.islandProvider==='rosa' && ShellConfig.options.topbar.notchVisible && Rosa.IslandConfig.s('enabled')
   if(island && Rosa.IslandConfig.on('shot'))Rosa.IslandBus.screenshotSaved(path)
   else if(!island)Quickshell.execDetached(['notify-send','-a','Quickintosh Capture','-i',path,'-h','string:x-quickintosh-path:'+path,'-h','string:image-path:'+path,I18n.tr('Screenshot saved'),path])
  } function onTaken(){root.playShutter()} function onCaptured(){root.captured()} function onFlashChanged(){if(CaptureState.flash)root.playShutter()} function onError(message){console.warn("Capture:",message);Quickshell.execDetached(['notify-send','-a','Quickintosh Capture',I18n.tr('Screenshot'),message])}}
 CameraMirror {}
 PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

  visible:CaptureState.recording
  anchors{bottom:true}
  margins.bottom:30;implicitWidth:Math.max(260,recordedTime.implicitWidth+stopButton.width+40);implicitHeight:46;exclusiveZone:-1;color:'transparent'
  WlrLayershell.namespace:'quickintosh:recording-control';WlrLayershell.layer:WlrLayer.Overlay;WlrLayershell.keyboardFocus:WlrKeyboardFocus.None
  Rectangle {anchors.fill:parent;radius:14;color:'#f01c1c1f';border.color:'#444449';border.width:1
   Text {id:recordedTime;anchors.left:parent.left;anchors.leftMargin:15;anchors.verticalCenter:parent.verticalCenter;text:I18n.tr('●  ')+CaptureState.recordTime;color:'#FF453A';font.family:'SF Pro Text';font.weight:Font.Medium;font.pixelSize:14}
   Rectangle {id:stopButton;anchors.right:parent.right;anchors.rightMargin:8;anchors.verticalCenter:parent.verticalCenter;width:Math.max(105,stopLabel.implicitWidth+24);height:32;radius:9;color:'#FF453A';opacity:CaptureState.recordingEnded ? .5:1;Text{id:stopLabel;anchors.centerIn:parent;text:CaptureState.recordingEnded ? I18n.tr('Saving…'):I18n.tr('Stop recording');color:'#ffffff';font.family:'SF Pro Text';font.weight:Font.DemiBold;font.pixelSize:12}MouseArea{anchors.fill:parent;enabled:!CaptureState.recordingEnded;cursorShape:Qt.PointingHandCursor;onClicked:CaptureState.send({action:'stopRecord'})}}
  }
 }
 PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

  visible:CaptureState.scrolling && root.enabled && !root.locked
  screen:Quickshell.screens.find(s=>s.name===CaptureState.frame.monitor) || Quickshell.screens[0]
  color:"transparent"
  implicitWidth:Math.min(screen.width,scrollTools.implicitWidth+32)
  implicitHeight:52
  anchors.bottom:true
  margins.bottom:18
  exclusionMode:ExclusionMode.Ignore
  WlrLayershell.namespace:"quickintosh:scroll-tools"
  WlrLayershell.layer:WlrLayer.Overlay
  WlrLayershell.keyboardFocus:WlrKeyboardFocus.None
  Rectangle {
   anchors.fill:parent;radius:26;color:"#f0202023";border.color:"#38ffffff"
   Row {
    id:scrollTools;anchors.centerIn:parent;spacing:7
    Text {anchors.verticalCenter:parent.verticalCenter;text:CaptureState.scrollHint;color:"white";font.pixelSize:12}
    Repeater {
     model:[I18n.tr("Cancel"),I18n.tr("Add"),I18n.tr("Copy")]
     Rectangle {
      required property string modelData
      required property int index
      width:label.implicitWidth+24;height:32;radius:16
      color:index===2 ? (mouse.containsMouse ? "#3599ff":"#007aff"):(mouse.containsMouse ? "#45ffffff":"#22ffffff")
      Text {id:label;anchors.centerIn:parent;text:parent.modelData;color:"white";font.pixelSize:13}
      MouseArea {
       id:mouse;anchors.fill:parent;hoverEnabled:true
       onClicked:if(parent.index===0)CaptureState.cancel();else CaptureState.scrollStep(parent.index===2)
      }
     }
    }
   }
  }
 }
 MagnifyWindow {}
 CaptureWindow {
  id:editor
  visible:CaptureState.mode!=="magnify" && CaptureState.opened && editor.frameReady
  onChosenChanged:if(chosen && CaptureState.instant)Qt.callLater(()=>editor.finish('copy'))
 }
 Variants {model:CaptureState.pins;PinWindow {required property var modelData;shot:modelData}}
 PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

  visible:CaptureState.flash
  screen:Quickshell.screens.find(s=>s.name===CaptureState.flashMonitor) || Quickshell.screens[0]
  anchors{top:true;bottom:true;left:true;right:true}
  color:'#22ffffff';exclusiveZone:-1
  mask:Region{}
  WlrLayershell.namespace:'quickintosh:capture-flash';WlrLayershell.layer:WlrLayer.Overlay;WlrLayershell.keyboardFocus:WlrKeyboardFocus.None
 }
 IpcHandler {
  target:'capture'
  function hub():void {CaptureState.open('region')}
  function colorPicker():void {CaptureState.launch('color')}
  function palette():void {CaptureState.launch('palette')}
  function qr():void {CaptureState.launch('qr')}
  function lens():void {CaptureState.launch('lens')}
  function measure():void {CaptureState.launch('measure')}
  function record():void {if(CaptureState.recording)CaptureState.send({action:'stopRecord'});else CaptureState.launch('record')}
  function recordAudio():void {if(CaptureState.recording)CaptureState.send({action:'stopRecord'});else {CaptureState.options.recordSystemAudio=true;CaptureState.launch('record')}}
  function magnify():void {CaptureState.open("magnify")}
  function textCapture():void {CaptureState.open("ocrReview")}
  function region():void {CaptureState.open('region')}
  function fullscreen():void {CaptureState.open('fullscreen')}
  function save():void {CaptureState.open('fullscreen','save')}
  function saveArea():void {CaptureState.open('region','save')}
  function annotate():void {CaptureState.open('annotate')}
  function ocr():void {CaptureState.open('ocr')}
  function cancel():void {CaptureState.cancel()}
  function status():string {return JSON.stringify({opened:CaptureState.opened,busy:CaptureState.busy,ready:CaptureState.workerReady,pins:CaptureState.pins.length,monitor:CaptureState.frame.monitor || ''})}
 }
}
