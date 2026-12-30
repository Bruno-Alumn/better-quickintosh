import QtQuick
import QtQuick.Layouts
import qs.services
ColumnLayout{
 id:root

 property bool controllerPage:false
 property bool controllerConsole:false

 readonly property bool controllerPresentation:controllerPage && !Controllers.settingsClient
 readonly property real controllerFont:controllerPage ? SettingsPreferences.accessibility.textScale:1

 property string title:I18n.tr('')
 property string footer:''
 property bool illustrated:false
 property bool compactPreview:false
 default property alias rows:column.data
 function separators(){return column.children.filter(i=>i.visible && i.height>=40 && i.toString().indexOf('QQuickRepeater')<0)}

 Layout.fillWidth:true;spacing:8
 Text{Layout.fillWidth:true;Layout.leftMargin:4;text:I18n.tr(root.title);visible:!!text;font.family:'SF Pro Text';font.pixelSize:Math.round((root.controllerPresentation || root.illustrated ? 13:12)*root.controllerFont);font.weight:Font.DemiBold;color:root.controllerConsole ? 'white':root.controllerPresentation || root.illustrated ? Theme.textPrimary:Theme.textSecondary}
 Rectangle{
  Layout.fillWidth:true;implicitHeight:column.implicitHeight+(root.controllerConsole || root.compactPreview ? 0:root.controllerPresentation ? 24:12);radius:10
  
  color:root.controllerConsole ? 'transparent':root.controllerPresentation && !SettingsPreferences.accessibility.reduceTransparency &&
        !SettingsPreferences.accessibility.increaseContrast ? (Theme.isLight ? '#80ffffff':'#18ffffff') :
        Theme.isLight ? '#f2f2f4':'#28282a';border.width:root.controllerConsole ? 0:SettingsPreferences.accessibility.increaseContrast ? 2:0;border.color:Theme.textSecondary
  Repeater{
   model:root.controllerConsole ? []:root.separators().slice(0,-1).filter(item=>!item.suppressSeparatorAfter)
   delegate:Rectangle{
    required property var modelData
    x:root.illustrated ? 54:16;y:column.y+modelData.y+modelData.height+(root.controllerPresentation ? 5:Math.floor(column.spacing/2));width:parent.width-x-16;height:1
    color:Theme.isLight ? '#10000000':'#18ffffff'
   }
  }
  ColumnLayout{id:column;anchors{left:parent.left;right:parent.right;top:parent.top;topMargin:root.controllerConsole || root.compactPreview ? 0:root.controllerPresentation ? 12:6;leftMargin:root.controllerConsole || root.compactPreview ? 0:16;rightMargin:root.controllerConsole || root.compactPreview ? 0:16}spacing:root.controllerConsole ? 5:root.controllerPresentation ? 12:root.illustrated ? 6:8}
 }
 Text{
  visible:root.controllerPage && root.footer.length>0
  Layout.fillWidth:true;Layout.leftMargin:4;Layout.rightMargin:4
  text:root.footer;textFormat:Text.PlainText;wrapMode:Text.Wrap
  font.family:'SF Pro Text';font.pixelSize:Math.round(12*root.controllerFont)
  color:root.controllerConsole ? '#d2dcf0':SettingsPreferences.accessibility.increaseContrast ? Theme.textPrimary:Theme.textSecondary
 }
}
