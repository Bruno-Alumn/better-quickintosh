import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import qs.services
RowLayout {
 id: root
 property string value: '08:00'
 property string label: ''
 signal edited(string time)
 spacing: 9
 implicitHeight: 30
 Repeater {
  model: 2
  SpinBox {
   id: control
   required property int index
   property bool hours: index===0
   Layout.preferredWidth: 76
   Layout.preferredHeight: 30
   implicitHeight: 30
   leftPadding: 8; rightPadding: 25; topPadding: 0; bottomPadding: 0
   editable: true
   Accessible.name: root.label+' '+(hours ? I18n.tr('Hours'):I18n.tr('Minutes'))
   palette.text:Theme.textPrimary
   palette.buttonText:Theme.textPrimary
   palette.button:Theme.fillHover
   palette.highlight:Theme.accent
   from: 0
   to: hours ? 23 : 59
   value: Number(root.value.split(':')[index]) || 0
   textFromValue: value => String(value).padStart(2,'0')
   onValueModified: {
    const values=root.value.split(':');values[index]=String(value).padStart(2,'0');root.edited(values.join(':'))
   }
   Text { visible:control.index===0;x:control.width+1;width:7;height:control.height;text:I18n.tr(':');font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textPrimary;horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter }
   up.indicator: Rectangle {
    x:control.width-width;y:0;width:22;height:15;radius:4
    color:control.up.pressed || control.up.hovered ? Theme.fillHover:'transparent'
    Text { anchors.centerIn:parent;text:'▴';font.pixelSize:11;color:Theme.textPrimary }
   }
   down.indicator: Rectangle {
    x:control.width-width;y:control.height-height;width:22;height:15;radius:4
    color:control.down.pressed || control.down.hovered ? Theme.fillHover:'transparent'
    Text { anchors.centerIn:parent;text:'▾';font.pixelSize:11;color:Theme.textPrimary }
   }
   background: Rectangle { radius: 7; color: Theme.fillHover; border.width: 1; border.color: control.activeFocus ? Theme.accent : Theme.panelRim }
   contentItem: TextInput {
    text: control.textFromValue(control.value,control.locale)
    font.family: 'SF Pro Text';font.pixelSize: 13
    color: Theme.textPrimary
    horizontalAlignment: Text.AlignHCenter;verticalAlignment: Text.AlignVCenter
    readOnly: !control.editable
    validator: IntValidator { bottom:control.from;top:control.to }
    inputMethodHints: Qt.ImhDigitsOnly
   }
  }
 }
}
