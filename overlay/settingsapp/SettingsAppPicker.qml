import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import qs.components
import qs.services
TahoeButton { settingsAction:true;
 id: root
 property string value: ''
 property var entries: SettingsState.data.apps?.apps || []
 signal edited(string value)
 readonly property var selected: value.split(',').map(v=>v.trim()).filter(Boolean)
 text: selected.length ? I18n.tr('Apps')+' ('+selected.length+')' : I18n.tr('Choose Apps…')
 onClicked: { picker.draft=root.selected.slice(); search.text='';picker.present() }
 SettingsTaskDialog {
  id: picker
  property var draft: []
  owner:root;
  width: Math.min(390,parent ? parent.width-32:390)
  height: Math.min(460,parent ? parent.height-32:460)
  modal: true;focus: true;padding:20;header:null
  background: Rectangle { radius:18;color:Theme.isLight ? '#f2f2f4':'#28282a';border.width:1;border.color:Theme.panelRim }
  contentItem: ColumnLayout {
   spacing:12
   Text { text:I18n.tr('Choose Apps…');font.family:'SF Pro Text';font.pixelSize:17;font.weight:Font.DemiBold;color:Theme.textPrimary }
   TahoeField { id:search;Layout.fillWidth:true;placeholderText:I18n.tr('Search') }
   ListView {
    Layout.fillWidth:true;Layout.fillHeight:true;clip:true
    model: root.entries.filter(app=>!search.text || (app.name+' '+app.id).toLowerCase().includes(search.text.toLowerCase()))
    delegate: CheckDelegate {
     id: option
     required property var modelData
     width:ListView.view.width-12
     height:36
     checked:picker.draft.includes(modelData.id)
     onToggled: { const next=picker.draft.filter(v=>v!==modelData.id);if(checked)next.push(modelData.id);picker.draft=next }
     contentItem:Text { text:option.modelData.name;textFormat:Text.PlainText;font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textPrimary;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight;rightPadding:28 }
     background:Rectangle {radius:7;color:option.hovered ? Theme.fillHover:'transparent'}
     indicator:Rectangle { x:option.width-width-8;y:(option.height-height)/2;width:18;height:18;radius:5;color:option.checked ? Theme.accent:'transparent';border.width:1;border.color:option.checked ? Theme.accent:Theme.textSecondary
      Text {anchors.centerIn:parent;text:I18n.tr('✓');visible:option.checked;color:'white';font.pixelSize:13}
     }
    }
    ScrollBar.vertical: SettingsScrollBar { sidebar: true }
   }
   RowLayout {Layout.alignment:Qt.AlignRight
    TahoeButton { settingsAction:true;text:I18n.tr('Cancel');onClicked:picker.close()}
    TahoeButton { settingsAction:true;text:I18n.tr('Done');highlighted:true;onClicked:{root.edited(picker.draft.join(', '));picker.close()}}
   }
  }
 }
}
