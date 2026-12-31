import qs.startup as Startup
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components
Scope {
 PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

  id:win
  // Light glass with dark ink in the light look, and the other way round.
  readonly property color inkMain:Theme.isLight ? '#1d1d1f':'#f2f2f4'
  readonly property color inkQuiet:Theme.isLight ? '#5b5b60':'#b9bec1'
  function wash(alpha){return Theme.isLight ? Qt.rgba(0,0,0,alpha*.6):Qt.rgba(1,1,1,alpha)}
  screen:Quickshell.screens.find(s=>s.name===EmojiState.screenName) || Quickshell.screens[0]
  visible:EmojiState.opened || appearance.running
  onVisibleChanged:if(!visible)EmojiState.finishPaste()
  color:'transparent'
  anchors{top:true;bottom:true;left:true;right:true}
  exclusionMode:ExclusionMode.Ignore
  WlrLayershell.layer:WlrLayer.Overlay
  WlrLayershell.namespace:'quickintosh-emoji-picker'
  // Exclusive, or the shortcuts (macos-keys.lua) take the keys for the window behind: Cmd+Q quit that.
  WlrLayershell.keyboardFocus:EmojiState.opened ? WlrKeyboardFocus.Exclusive:WlrKeyboardFocus.None
  mask:EmojiState.opened ? null:emptyMask
  Region{id:emptyMask}
  TypeAhead{namespace:'quickintosh-emoji-picker'}
  property real progress:EmojiState.opened ? 1:0
  Behavior on progress{NumberAnimation{id:appearance;duration:ShellMotion.duration(100);easing.type:Easing.OutCubic}}
  Connections{target:EmojiState
   function onOpenedChanged(){if(EmojiState.opened){grid.currentIndex=0;search.text=Qt.binding(()=>EmojiState.query);Qt.callLater(()=>search.forceActiveFocus())}else {tones.close();aliasPopup.close()}}
   function onFilteredChanged(){grid.currentIndex=0;grid.positionViewAtBeginning()}
  }
  Shortcut{sequence:'Escape';enabled:EmojiState.opened;onActivated:EmojiState.close()}
  MouseArea{anchors.fill:parent;enabled:EmojiState.opened;onClicked:EmojiState.close()}
  Item {
   id:card
   width:Math.min(384,win.width-24);height:EmojiState.centered ? Math.min(552,win.height-24) : Math.min(552,Math.max(180,(above ? EmojiState.pointer.y:win.height-EmojiState.pointer.y)-24))
   x:EmojiState.centered ? (win.width-width)/2 : Math.max(12,Math.min(win.width-width-12,EmojiState.pointer.x-45))
   readonly property bool above:EmojiState.pointer.y>win.height/2
   y:EmojiState.centered ? (win.height-height)/2 : Math.max(14,Math.min(win.height-height-14,above ? EmojiState.pointer.y-height-14:EmojiState.pointer.y+14))
   scale:.96+.04*win.progress
   transformOrigin:EmojiState.centered ? Item.Center : above ? Item.BottomLeft:Item.TopLeft
   readonly property color fill:Theme.isLight ? (Theme.plainSurfaces ? '#f4f4f4':'#c8f6f6f8') : Theme.plainSurfaces ? '#292b2e':'#b8202427'
   // One filled outline: an alpha-blended triangle over the body creates a
   // dark diamond and a visible seam. Keep the arrow in the same path instead.
   readonly property real arrowX:Math.max(24,Math.min(width-24,EmojiState.pointer.x-x))
   readonly property string outline:{
    const w=width,h=height,r=18,t=arrowX
    const top=EmojiState.centered || above ? '' : ' H'+(t-9)+' L'+t+' -10 L'+(t+9)+' 0'
    const bottom=!EmojiState.centered && above ? ' H'+(t+9)+' L'+t+' '+(h+10)+' L'+(t-9)+' '+h:''
    return 'M18 0'+top+' H'+(w-r)+' Q'+w+' 0 '+w+' 18 V'+(h-r)+' Q'+w+' '+h+' '+(w-r)+' '+h+bottom+' H18 Q0 '+h+' 0 '+(h-r)+' V18 Q0 0 18 0 Z'
   }
   Shape {
    anchors.fill:parent
    preferredRendererType:Shape.CurveRenderer
    ShapePath{fillColor:card.fill;strokeColor:Theme.isLight ? '#28000000':'#35ffffff';strokeWidth:1;PathSvg{path:card.outline}}
   }
   MouseArea{anchors.fill:parent}
   ColumnLayout {
    anchors.fill:parent;anchors.margins:12;spacing:8
    RowLayout {
     Layout.fillWidth:true;Layout.preferredHeight:24
     Text{Layout.fillWidth:true;Layout.leftMargin:4;text:I18n.tr('Emoji');elide:Text.ElideRight;font.family:'SF Pro Text';font.pixelSize:13;font.weight:Font.DemiBold;color:win.inkMain}
     Button {
      id:density
      implicitWidth:24;implicitHeight:24;padding:6
      Accessible.name:I18n.tr("Change emoji columns")
      Accessible.description:I18n.tr("%1 columns").arg(EmojiState.columns)
      onClicked:EmojiState.columns=EmojiState.columns===10 ? 6:EmojiState.columns+1
      contentItem:Image{source:Quickshell.shellDir+'/assets/icons/notch/grid.svg';sourceSize:Qt.size(24,24);fillMode:Image.PreserveAspectFit;mipmap:true;layer.enabled:true;layer.effect:MultiEffect{colorization:1;colorizationColor:win.inkMain}}
      background:Rectangle{radius:12;color:win.wash(density.hovered ? .2:.125)}
     }
     Button{implicitWidth:24;implicitHeight:24;Accessible.name:I18n.tr('Close');onClicked:EmojiState.close()
      padding:4
      contentItem:Image{source:Quickshell.shellDir+'/island-shelf/icons/review/close.png';fillMode:Image.PreserveAspectFit;mipmap:true;layer.enabled:Theme.isLight;layer.effect:MultiEffect{colorization:1;colorizationColor:win.inkMain}}
      background:Rectangle{radius:12;color:win.wash(.125)}
     }

    }
    RowLayout {
     Layout.fillWidth:true;spacing:7
     TahoeField {
      id:search;Layout.fillWidth:true;implicitHeight:34;font.pixelSize:14;leftPadding:32;color:win.inkMain;placeholderTextColor:win.inkQuiet
      placeholderText:I18n.tr('Search');text:EmojiState.query
      onTextEdited:EmojiState.query=text
      cursorVisible:EmojiState.opened && activeFocus
      Accessible.name:I18n.tr('Search emojis')
      background:Rectangle{radius:17;color:win.wash(.1);border.width:search.activeFocus ? 2:0;border.color:Qt.rgba(Theme.accent.r,Theme.accent.g,Theme.accent.b,.65)}
      Image{anchors{left:parent.left;leftMargin:10;verticalCenter:parent.verticalCenter}width:15;height:15;source:Quickshell.shellDir+'/assets/icons/search.svg';sourceSize:Qt.size(30,30);layer.enabled:true;layer.effect:MultiEffect{colorization:1;colorizationColor:win.inkQuiet}}
      // As in Spotlight (SpotlightQuery.js, heldLetter).
      Keys.onPressed:event=>{if(event.isAutoRepeat && event.text>=' ' && event.text!=='\x7f')event.accepted=true}
      Keys.onDownPressed:{grid.forceActiveFocus();grid.currentIndex=Math.max(0,grid.currentIndex)}
      function chooseFirst(){EmojiState.settle();if(EmojiState.filtered.length)EmojiState.choose(EmojiState.filtered[Math.max(0,grid.currentIndex)])}
      Keys.onReturnPressed:chooseFirst()
      Keys.onEnterPressed:chooseFirst()
     }
     Button{
      id:toneButton;implicitWidth:30;implicitHeight:32
      Accessible.name:I18n.tr('Skin tone')
      contentItem:Text{text:'✋'+(EmojiState.tone ? String.fromCodePoint(0x1f3fa+EmojiState.tone):'');font.family:'Apple Color Emoji';font.pixelSize:21;horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter}
      background:Rectangle{radius:9;color:toneButton.hovered ? win.wash(.14):'transparent'}
      onClicked:tones.open()
     }
    }
    GridView {
     id:grid
     Layout.fillWidth:true;Layout.fillHeight:true
     clip:true;cellWidth:Math.max(1,(width-6)/EmojiState.columns);cellHeight:Math.max(32,Math.min(50,cellWidth))
     model:EmojiState.filtered
     cacheBuffer:100;reuseItems:true
     boundsBehavior:Flickable.StopAtBounds
     keyNavigationEnabled:true
     ScrollBar.vertical:ScrollBar{width:5;policy:ScrollBar.AsNeeded}
     function chooseCurrent(){if(currentIndex>=0 && currentIndex<count)EmojiState.choose(EmojiState.filtered[currentIndex])}
     Keys.onReturnPressed:chooseCurrent()
     Keys.onEnterPressed:chooseCurrent()
     // Typing goes on in the search field, and Up from the first row leads back to it.
     Keys.onPressed:event=>{
      if(event.key===Qt.Key_Up && currentIndex<EmojiState.columns){search.forceActiveFocus();event.accepted=true;return}
      if(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))return
      if(event.key===Qt.Key_Backspace)EmojiState.query=EmojiState.query.slice(0,-1)
      else if(event.text>' ' && event.text!=='\x7f')EmojiState.query+=event.text
      else return
      search.forceActiveFocus();search.cursorPosition=search.text.length;event.accepted=true
     }
     delegate:Item {
      id:cell
      required property var modelData
      required property int index
      width:grid.cellWidth;height:grid.cellHeight
      Accessible.role:Accessible.Button;Accessible.name:EmojiState.label(modelData)
      Rectangle{anchors.fill:parent;anchors.margins:3;radius:9;color:mouse.containsMouse || (grid.activeFocus && grid.currentIndex===cell.index) ? win.wash(.14):'transparent';border.width:grid.activeFocus && grid.currentIndex===cell.index ? 1:0;border.color:Theme.accent}
      Text{anchors.centerIn:parent;text:EmojiState.glyph(cell.modelData);font.family:'Apple Color Emoji';font.pixelSize:Math.max(12,Math.min(40,Math.floor(grid.cellWidth*.76)));renderType:Text.NativeRendering}
      MouseArea{id:mouse;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;acceptedButtons:Qt.LeftButton | Qt.RightButton
       onClicked:event=>{
        if(event.button===Qt.LeftButton){EmojiState.choose(cell.modelData);return}
        aliasPopup.entry=cell.modelData
        aliasField.text=EmojiState.aliases[cell.modelData.emoji] || ""
        aliasPopup.open()
       }}
      ToolTip.visible:mouse.containsMouse;ToolTip.delay:600;ToolTip.text:EmojiState.label(modelData)
     }
     Text{anchors.centerIn:parent;visible:grid.count===0;text:I18n.tr('No emojis found');color:win.inkQuiet;font.pixelSize:13}
    }
    Rectangle{Layout.fillWidth:true;implicitHeight:1;color:Theme.isLight ? '#14000000':'#18ffffff'}
    RowLayout {
     Layout.fillWidth:true;spacing:0
     Repeater{model:EmojiState.categories
      delegate:Button {
       id:tab
       required property var modelData
       Layout.fillWidth:true;Layout.preferredHeight:30
       Accessible.name:I18n.tr(modelData.name);checkable:true;checked:EmojiState.category===modelData.group && !EmojiState.query
       onClicked:{EmojiState.query='';EmojiState.category=modelData.group;search.forceActiveFocus()}
       contentItem:Image{source:Quickshell.shellDir+'/assets/icons/emoji/'+parent.modelData.icon+'.svg';sourceSize:Qt.size(36,36);fillMode:Image.PreserveAspectFit;mipmap:true;layer.enabled:true;layer.effect:MultiEffect{colorization:1;colorizationColor:tab.checked ? Theme.accent:win.inkQuiet}}
       padding:6
       background:Rectangle{radius:8;color:parent.checked ? Qt.rgba(Theme.accent.r,Theme.accent.g,Theme.accent.b,.12):'transparent'}
       ToolTip.visible:hovered;ToolTip.delay:700;ToolTip.text:I18n.tr(modelData.name)
      }
     }
    }
   }
   Popup {
    id:aliasPopup
    property var entry:null
    anchors.centerIn:parent
    width:Math.min(300,card.width-16);padding:12;modal:true;focus:true
    onOpened:aliasField.forceActiveFocus()
    function commit(){if(entry)EmojiState.setAlias(entry,aliasField.text);close()}
    background:Rectangle{radius:15;color:MenuBarMetrics.submenuFill;border.color:MenuBarMetrics.submenuBorder}
    contentItem:ColumnLayout {
     Text{text:I18n.tr("Search label for %1").arg(aliasPopup.entry?.emoji || "");color:win.inkMain;font.pixelSize:14}
     TahoeField{id:aliasField;Layout.fillWidth:true;maximumLength:80;placeholderText:I18n.tr("Leave blank to remove");onAccepted:aliasPopup.commit()}
     RowLayout {
      Layout.alignment:Qt.AlignRight
      Button{text:I18n.tr("Cancel");onClicked:aliasPopup.close()}
      Button{text:I18n.tr("Save");onClicked:aliasPopup.commit()}
     }
    }
   }
   Popup{
    id:tones;x:card.width-width-8;y:46;padding:6;implicitWidth:6*38+12;implicitHeight:50
    background:Rectangle{radius:12;color:MenuBarMetrics.submenuFill;border.color:MenuBarMetrics.submenuBorder}
    contentItem:Row{
     Repeater{model:6
      delegate:Button {
       required property int index
       width:38;height:38
       contentItem:Text{text:'✋'+(parent.index ? String.fromCodePoint(0x1f3fa+parent.index):'');font.family:'Apple Color Emoji';font.pixelSize:24;horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter}
       background:Rectangle{radius:8;color:parent.index===EmojiState.tone ? win.wash(.14):'transparent'}
       onClicked:{EmojiState.tone=index;tones.close()}
      }
     }
    }
   }
  }
 }
}
