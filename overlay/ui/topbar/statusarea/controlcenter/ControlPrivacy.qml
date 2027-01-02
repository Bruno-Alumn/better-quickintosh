import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components.glass
BoxGlass{
 id:root
 signal closeRequested()
 readonly property var entry:MediaCaptureState.entries[0] || null
 implicitWidth:contents.implicitWidth+20;implicitHeight:26;radius:13
 RowLayout{id:contents;
  Image{visible:MediaCaptureState.locationShown;source:Quickshell.shellDir+"/assets/icons/location-active.png";sourceSize:Qt.size(64,64);Layout.preferredWidth:11;Layout.preferredHeight:11;mipmap:true}
  Text{visible:MediaCaptureState.locationShown;text:I18n.tr("Location");color:Theme.textPrimary;font.pixelSize:12}
 anchors.fill:parent;anchors.leftMargin:10;anchors.rightMargin:10;spacing:6
  Rectangle{visible:!!root.entry;Layout.preferredWidth:5;Layout.preferredHeight:5;radius:2.5;color:MediaCaptureState.indicatorColor;Layout.alignment:Qt.AlignVCenter}
  Text{Layout.fillWidth:true;elide:Text.ElideRight;text:root.entry ? I18n.tr(root.entry.label):'';color:Theme.textPrimary;font.pixelSize:12;verticalAlignment:Text.AlignVCenter}
 }
 MouseArea{anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:{SettingsLauncher.open('privacy');root.closeRequested()}}
}
