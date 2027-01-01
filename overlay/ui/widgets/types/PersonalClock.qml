import qs.services as RenderPolicy
import QtQuick
import QtQuick.Window
import QtQuick.Effects
import Quickshell
import qs.services
import qs.components.glass
import "../../lockscreen/mac" as LockMac
WidgetBase {
 id:root
 size:'m'
 fullBleed:true
 readonly property string composition:widgetData?.variant || 'classic'
 readonly property bool stacked:composition==='stacked'
 readonly property real weight:widgetData?.clockWeight ?? (composition==='minimal' ? .25:stacked ? .4:.6)
 readonly property bool showDate:widgetData?.clockDate ?? (composition!=='minimal')
 readonly property bool dateBelow:(widgetData?.clockDatePosition || (stacked ? 'below':'above'))==='below'
 readonly property var style:LockClockStyle.styleAt(widgetData?.clockStyle ?? (composition==='minimal' ? 3:stacked ? 1:0))
 readonly property bool automatic:widgetData?.clockAutoSize ?? (widgetData?.clockSize===undefined)
 readonly property real basePixelSize:automatic ? Math.max(24,Math.min((width-32)*(stacked ? .60:.34),(height-24)*(stacked ? .30:.56))):widgetData?.clockSize || 76
 readonly property bool twelve:widgetData?.clock12Hour ?? !ShellConfig.timeFormat.startsWith('H') // as in the menu bar, until told otherwise
 readonly property string timeFormat:widgetData?.clockFormat || (twelve ? (widgetData?.clockSeconds ? 'h:mm:ss AP':'h:mm AP'):(widgetData?.clockSeconds ? 'HH:mm:ss':'HH:mm'))
 // Qt's 'hh' counts to 23 where the format has no AM or PM.
 function hourText(date){return twelve ? String(date.getHours()%12 || 12).padStart(2,'0'):I18n.date(date,'HH')}
 readonly property string timeText:stacked ? hourText(clock.date)+'\n'+I18n.date(clock.date,widgetData?.clockSeconds ? 'mm:ss':'mm'):I18n.date(clock.date,timeFormat)
 readonly property string family:widgetData?.clockFont || style.family
 readonly property color ink:widgetData?.clockColorMode==='accent' ? Theme.accent:widgetData?.clockColor || look?.primary || Theme.textPrimary
 readonly property string effect:widgetData?.clockEffect || (composition==='glass' ? 'glass':'solid')
 readonly property string colorLayout:widgetData?.clockColorLayout || 'single'
 readonly property bool colorParts:colorLayout!=='single'
 readonly property var colorPalette:AppearanceState.palette[Theme.isLight ? 'light':'dark'] || ({})
 readonly property color partFirst:widgetData?.clockPartPalette!==false ? colorPalette.primary || Theme.accent:widgetData?.clockPartFirst || '#ffb6ce'
 readonly property color partSecond:widgetData?.clockPartPalette!==false ? colorPalette.tertiary || Theme.textPrimary:widgetData?.clockPartSecond || '#89cfff'
 readonly property color partThird:widgetData?.clockPartPalette!==false ? colorPalette.secondary || Theme.accent:widgetData?.clockPartThird || '#e6caff'

 readonly property int alignment:widgetData?.clockAlign==='left' ? Text.AlignLeft:widgetData?.clockAlign==='right' ? Text.AlignRight:Text.AlignHCenter
 // Reserve the widest time for this format, independent of the live digits.
 // Custom fonts without tabular figures still receive a stable fitting size.
 readonly property var measuredTime:{
  let widest='0',digitWidth=0,result=1,columns=1
  for(let n=0;n<10;n++){
   const digit=String(n),w=Math.max(measure.advanceWidth(digit),measure.boundingRect(digit).width)
   if(w>digitWidth){digitWidth=w;widest=digit}
  }
  for(let h=0;h<24;h++){
   const date=new Date(2000,10,28,h,58,58)
   const value=stacked ? hourText(date)+'\n'+I18n.date(date,widgetData?.clockSeconds ? 'mm:ss':'mm'):I18n.date(date,timeFormat)
   for(const line of value.replace(/[0-9]/g,widest).split('\n')){result=Math.max(result,measure.advanceWidth(line),measure.boundingRect(line).width);columns=Math.max(columns,line.length)}
  }
  return {width:result,columns:columns}
 }
 readonly property real reservedTextWidth:root.measuredTime.width
 readonly property real fittedSize:Math.min(basePixelSize,100*Math.max(1,width-40-(root.widgetData?.clockSpacing ?? root.style.spacing)*(root.measuredTime.columns-1))/reservedTextWidth)
 readonly property var hostBackdrop:GlassRegistry.lookup(QsWindow.window)
 readonly property var backdrop:{
  if(root.isSnapshot)return null
  const shared=WidgetState.desktopBackdrop
  if(shared && shared.win===QsWindow.window)return shared
  return root.isSnapshot ? null:root.hostBackdrop
 }
 readonly property bool glassReady:!Theme.plainSurfaces && effect==='glass' && !!backdrop?.captureSettled
 SystemClock{id:clock;precision:widgetData?.clockSeconds ? SystemClock.Seconds:SystemClock.Minutes}
 FontMetrics{id:measure;font:Qt.font({family:root.family,pixelSize:100,weight:LockClockStyle.weightFor(root.weight,root.family),italic:root.widgetData?.clockItalic ?? root.style.italic,letterSpacing:0,features:{tnum:1}})}
 Column {
  id:stack;anchors.centerIn:parent;width:parent.width-24;spacing:root.widgetData?.clockDateGap ?? 6
  component DateLine:Text{
   width:stack.width;horizontalAlignment:root.alignment;color:root.ink
   text:I18n.date(clock.date,root.widgetData?.clockDateFormat || I18n.tr('dddd d MMMM'))
   layer.enabled:root.effect==='glass';layer.effect:MultiEffect{shadowEnabled:RenderPolicy.RenderingState.shadows && (true);shadowColor:'#80000000';shadowBlur:.4;shadowVerticalOffset:1;autoPaddingEnabled:true}
   font.family:root.widgetData?.clockDateFont || root.family;font.pixelSize:Math.round(root.widgetData?.clockDateSize || Math.max(11,Math.min(28,root.fittedSize*.17)));elide:Text.ElideRight
  }
  DateLine{visible:root.showDate && !root.dateBelow}
  Item{
   width:parent.width;height:digits.implicitHeight
   LockMac.MorphText{
    id:digits;anchors.fill:parent;renderType:Text.CurveRendering
    layer.smooth:true
    layer.textureSize:Qt.size(Math.max(1,Math.ceil(width*2*Math.max(1,QsWindow.window?.screen?.devicePixelRatio || 1))),Math.max(1,Math.ceil(height*2*Math.max(1,QsWindow.window?.screen?.devicePixelRatio || 1))));text:root.timeText;horizontalAlignment:root.alignment;color:root.ink
    font:Qt.font({family:root.family,pixelSize:root.fittedSize,weight:LockClockStyle.weightFor(root.weight,root.family),italic:root.widgetData?.clockItalic ?? root.style.italic,letterSpacing:root.widgetData?.clockSpacing ?? root.style.spacing,features:{tnum:1}})
    duration:root.widgetData?.clockAnimate && !SettingsPreferences.accessibility.reduceMotion ? 420:0
    useBlur:duration>0;animateWidth:false;stretch:false;scaleIn:1;scaleOut:1;layer.enabled:true
    layer.effect:MultiEffect{shadowEnabled:RenderPolicy.RenderingState.shadows && (root.effect==='shadow');shadowColor:'#90000000';shadowBlur:.65;shadowVerticalOffset:2;autoPaddingEnabled:true}
   }
   ShaderEffectSource{id:mask;anchors.fill:parent;textureSize:root.glassReady ? Qt.size(Math.max(1,Math.ceil(width*2*Math.max(1,Screen.devicePixelRatio))),Math.max(1,Math.ceil(height*2*Math.max(1,Screen.devicePixelRatio)))):Qt.size(0,0);sourceItem:digits;hideSource:root.glassReady || root.effect==='gradient' || root.colorParts;live:root.visible && !root.interactionPaused && (root.glassReady || root.effect==='gradient' || root.colorParts);visible:false}
   Rectangle{
    anchors.fill:parent;visible:root.effect==='gradient' && !root.colorParts
    gradient:Gradient{GradientStop{position:0;color:root.ink}GradientStop{position:1;color:root.widgetData?.clockGradientColor || Theme.accent}}
    layer.enabled:visible;layer.effect:MultiEffect{maskEnabled:true;maskSource:mask;maskThresholdMin:.5;maskSpreadAtMin:1.0}
   }
   ShaderEffectSource{id:glassMaterial;sourceItem:glyphGlass;hideSource:root.colorParts && root.glassReady;live:root.colorParts && root.glassReady && root.visible && !root.interactionPaused;visible:false}
   ShaderEffect{
    anchors.fill:parent;visible:root.colorParts;blending:true
    property variant maskTex:mask
    property variant glassTex:root.glassReady ? glassMaterial:mask
    property color firstColor:root.partFirst
    property color secondColor:root.partSecond
    property color thirdColor:root.partThird
    property real mode:Math.max(1,['single','horizontal','vertical','diagonal','stripes','trio'].indexOf(root.colorLayout))
    property real split:root.widgetData?.clockPartSplit ?? .5
    property real softness:root.widgetData?.clockPartSoftness ?? 0
    property real glass:root.glassReady ? 1:0
    fragmentShader:Qt.resolvedUrl(Quickshell.shellDir+'/assets/shaders/liquidglass/ClockColors.frag.qsb')
   }
   ShaderEffect{
    id:glyphGlass;anchors.fill:parent;visible:root.glassReady;blending:true
    property variant maskTex:mask
    property vector2d maskSize:Qt.vector2d(Math.max(1,mask.textureSize.width),Math.max(1,mask.textureSize.height))
    property variant backTex:root.backdrop?.glyphSource || root.backdrop?.blurSource || null
    property vector2d size:Qt.vector2d(width,height)
    property vector2d screenOrigin:Qt.vector2d(0,0)
   property vector2d sceneAxisX:Qt.vector2d(width,0)
   property vector2d sceneAxisY:Qt.vector2d(0,height)
    property vector2d backgroundSize:root.backdrop ? Qt.vector2d(root.backdrop.screenSize.width,root.backdrop.screenSize.height):Qt.vector2d(1,1)
    property real ringRadius:Math.max(.75,Math.min(4,root.fittedSize*.025))
    property real thickness:Math.max(.5,Math.min(6,root.fittedSize*(root.widgetData?.clockGlassDepth ?? .028)))
    property real highlightStrength:root.widgetData?.clockGlassHighlight ?? .55
    property real highlightWidth:Math.max(1.5,root.fittedSize*.033)
    property real saturation:1.08
    property real lift:.02
    function syncOrigin(){
     const p=mapToItem(null,0,0),o=root.isSnapshot ? Qt.point(0,0):root.hostBackdrop?.windowPosition || Qt.point(0,0)
     const next=Qt.vector2d(p.x+o.x,p.y+o.y),rx=mapToItem(null,width,0),ry=mapToItem(null,0,height)
     if(next.x!==screenOrigin.x || next.y!==screenOrigin.y)screenOrigin=next
     const ax=Qt.vector2d(rx.x-p.x,rx.y-p.y),ay=Qt.vector2d(ry.x-p.x,ry.y-p.y)
     if(ax.x!==sceneAxisX.x || ax.y!==sceneAxisX.y)sceneAxisX=ax
     if(ay.x!==sceneAxisY.x || ay.y!==sceneAxisY.y)sceneAxisY=ay
    }
    Component.onCompleted:syncOrigin()
    Connections{target:glyphGlass.Window.window;enabled:root.visible && !root.isSnapshot && !root.interactionPaused;ignoreUnknownSignals:true;function onAfterAnimating(){if(glyphGlass.visible)glyphGlass.syncOrigin()}}
    vertexShader:Qt.resolvedUrl(Quickshell.shellDir+'/assets/shaders/liquidglass/GlyphGlass.vert.qsb')
    fragmentShader:Qt.resolvedUrl(Quickshell.shellDir+'/assets/shaders/liquidglass/WidgetGlyphGlass.frag.qsb')
   }
  }
  DateLine{visible:root.showDate && root.dateBelow}
 }
}
