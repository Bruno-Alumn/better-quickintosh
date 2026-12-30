import qs.components as Tahoe
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import qs.services
import qs.components
ColumnLayout {
 id:root;objectName:'activity-icon-settings';spacing:12
 property bool settingsPage:false
 property bool overridesExpanded:false
 readonly property var iconNames:({"watch":I18n.tr("Watch"),"bluetooth":I18n.tr("Bluetooth"),"bell":I18n.tr("Notification"),"clock":I18n.tr("Clock"),"video":I18n.tr("Video"),"headphones":I18n.tr("Headphones"),"smartphone":I18n.tr("Phone"),"laptop":I18n.tr("Computer"),"keyboard":I18n.tr("Keyboard"),"mouse":I18n.tr("Mouse"),"volume-2":I18n.tr("Speaker"),"volume-x":I18n.tr("Muted speaker"),"mic":I18n.tr("Microphone"),"mic-off":I18n.tr("Muted microphone"),"sun":I18n.tr("Brightness"),"wifi":I18n.tr("Wi-Fi"),"vpn":I18n.tr("VPN"),"file-text":I18n.tr("Document"),"clipboard":I18n.tr("Clipboard"),"command":I18n.tr("Keyboard shortcuts"),"moon":I18n.tr("Focus"),"terminal":I18n.tr("Terminal"),"download":I18n.tr("Download"),"check":I18n.tr("Checkmark"),"x":I18n.tr("Close"),"inbox":I18n.tr("File tray"),"cloud":I18n.tr("Cloud"),"link":I18n.tr("Connection"),"battery":I18n.tr("Battery outline"),"battery-status":I18n.tr("Battery filled"),"battery-charging":I18n.tr("Charging battery"),"pause":I18n.tr("Pause"),"play":I18n.tr("Play"),"camera":I18n.tr("Camera"),"music":I18n.tr("Music"),"grid":I18n.tr("Widgets")})
 readonly property var stateNames:({completed:I18n.tr('Completed'),failed:I18n.tr('Error'),paused:I18n.tr('Paused'),disconnected:I18n.tr('Disconnected')})
 readonly property var names:({osd:I18n.tr('Volume and brightness'),timer:I18n.tr('Timer'),alarm:I18n.tr('Alarm'),vpn:I18n.tr('VPN'),net:I18n.tr('Network'),bt:I18n.tr('Bluetooth'),peri:I18n.tr('Devices'),notif:I18n.tr('Notifications'),cmd:I18n.tr('Commands'),cmdfail:I18n.tr('Command errors'),task:I18n.tr('Tasks'),taskfail:I18n.tr('Task errors'),download:I18n.tr('Downloads'),share:I18n.tr('Sharing'),cloud:I18n.tr('Cloud'),tray:I18n.tr('Files'),done:I18n.tr('Completion'),fail:I18n.tr('Errors'),focus:I18n.tr('Focus'),route:I18n.tr('Audio output'),print:I18n.tr('Printing'),clip:I18n.tr('Clipboard'),keys:I18n.tr('Keyboard'),desk:I18n.tr('Workspace'),remind:I18n.tr('Reminders'),weather:I18n.tr('Weather'),launch:I18n.tr('Applications')})
 readonly property var p:ActivityIconPolicy.preferences
 readonly property color ink:settingsPage ? Theme.textPrimary:ShelfStyle.primary
 function option(key){return p[key]===undefined ? ActivityIconPolicy.spec.defaults[key]:p[key]}
 Text{text:I18n.tr('Activity icons');color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:15;font.weight:Font.DemiBold}
 Rectangle{Layout.fillWidth:true;implicitHeight:rows.implicitHeight+16;radius:12;color:root.settingsPage ? (Theme.isLight ? '#ffffff':'#353538'):ShelfStyle.surface
  ColumnLayout{id:rows;anchors.left:parent.left;anchors.right:parent.right;anchors.margins:12;y:8;spacing:0
   Repeater{model:[{key:'iconPolicySmart',title:I18n.tr('Automatic contextual icons')},{key:'iconPolicyStatus',title:I18n.tr('Prioritize completion, pause and errors')},{key:'iconPolicyDevices',title:I18n.tr('Match the connected device type')},{key:'iconPolicyColors',title:I18n.tr('Use status colors')},{key:'iconPolicyAppBadges',title:I18n.tr('Show notification app badges')}]
    RowLayout{required property var modelData;Layout.fillWidth:true;Layout.preferredHeight:38
     Text{Layout.fillWidth:true;wrapMode:Text.WordWrap;text:modelData.title;color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:13}
     Switch{id:toggle;Accessible.name:modelData.title;enabled:!['iconPolicyStatus','iconPolicyDevices'].includes(modelData.key) || root.option('iconPolicySmart');checked:root.option(modelData.key);onToggled:ActivityIconPolicy.set(modelData.key,checked);padding:0;implicitWidth:40;implicitHeight:24
      indicator:Tahoe.TahoeIndicator{owner:toggle;width:Math.min(46,toggle.width)}
      contentItem:Item{}
     }
    }
   }
   Repeater{model:[{key:'iconPolicyCompactSize',title:I18n.tr('Compact size')},{key:'iconPolicyExpandedSize',title:I18n.tr('Expanded base size')},{key:'iconPolicyMeterSize',title:I18n.tr('Volume and brightness icon size')},{key:'iconPolicySatelliteSize',title:I18n.tr('Side indicator size')}]
    RowLayout{required property var modelData;Layout.fillWidth:true;Layout.preferredHeight:40
     Text{Layout.fillWidth:true;wrapMode:Text.WordWrap;text:modelData.title;color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:13}
     ShelfSlider{settingsPage:root.settingsPage;id:slider;Accessible.name:modelData.title;manageHold:!root.settingsPage;Layout.preferredWidth:150;from:ActivityIconPolicy.spec.sizes[modelData.key][0];to:ActivityIconPolicy.spec.sizes[modelData.key][1];stepSize:1;value:root.option(modelData.key);onPressedChanged:if(!pressed)ActivityIconPolicy.set(modelData.key,value);onMoved:if(!pressed)ActivityIconPolicy.set(modelData.key,value)}
     Text{Layout.preferredWidth:36;text:Math.round(slider.value)+' px';color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:11}
    }
   }
  }
 }
 Text{text:I18n.tr('State icons');color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:15;font.weight:Font.DemiBold}
 Rectangle{Layout.fillWidth:true;implicitHeight:states.implicitHeight+16;radius:12;color:root.settingsPage ? (Theme.isLight ? '#ffffff':'#353538'):ShelfStyle.surface
  ColumnLayout{id:states;anchors.left:parent.left;anchors.right:parent.right;anchors.margins:12;y:8;spacing:6
   Repeater{model:ActivityIconPolicy.spec.statuses
    RowLayout{required property string modelData;Layout.fillWidth:true
     Text{Layout.fillWidth:true;wrapMode:Text.WordWrap;text:root.stateNames[modelData];color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:13}
     ShelfChoice{manageHold:!root.settingsPage;Layout.preferredWidth:180;model:[I18n.tr('Automatic')].concat(ActivityIconPolicy.spec.icons.map(key=>root.iconNames[key] || key));currentIndex:Math.max(0,ActivityIconPolicy.spec.icons.indexOf((root.p.iconPolicyStatusOverrides || {})[modelData])+1);onActivated:index=>ActivityIconPolicy.stateOverride(modelData,index ? ActivityIconPolicy.spec.icons[index-1]:'')}
    }
   }
  }
 }
 Text{Layout.fillWidth:true;wrapMode:Text.WordWrap;text:I18n.tr('Per-event overrides');color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:15;font.weight:Font.DemiBold}
 Row{
  Layout.alignment:Qt.AlignLeft
  spacing:12
  ShelfButton{settingsPage:root.settingsPage;objectName:'icon-policy-customize';text:root.overridesExpanded ? I18n.tr('Hide event icons'):I18n.tr('Customize events');onClicked:root.overridesExpanded=!root.overridesExpanded}
  ShelfButton{settingsPage:root.settingsPage;objectName:'icon-policy-reset';text:I18n.tr('Restore defaults');onClicked:ActivityIconPolicy.reset()}
 }
 Rectangle{visible:root.overridesExpanded;Layout.fillWidth:true;implicitHeight:overrides.implicitHeight+16;radius:12;color:root.settingsPage ? (Theme.isLight ? '#ffffff':'#353538'):ShelfStyle.surface
  ColumnLayout{id:overrides;anchors.left:parent.left;anchors.right:parent.right;anchors.margins:12;y:8;spacing:6
   Repeater{model:root.overridesExpanded ? ActivityIconPolicy.spec.kinds.filter(key=>!['record','power','low'].includes(key)):[]
    RowLayout{required property string modelData;Layout.fillWidth:true
     ShelfIcon{size:16;icon:'notch/'+ActivityIconPolicy.resolve({kind:modelData,icon:(root.p.iconPolicyOverrides || {})[modelData] || ''},'compact').icon+'.svg'}
     Text{Layout.fillWidth:true;wrapMode:Text.WordWrap;text:root.names[modelData] || modelData;color:root.ink;font.family:ShelfStyle.textFamily;font.pixelSize:13}
     ShelfChoice{objectName:'icon-event-'+modelData;manageHold:!root.settingsPage;Layout.preferredWidth:180;model:[I18n.tr('Automatic')].concat(ActivityIconPolicy.spec.icons.map(key=>root.iconNames[key] || key));currentIndex:Math.max(0,ActivityIconPolicy.spec.icons.indexOf((root.p.iconPolicyOverrides || {})[modelData])+1);onActivated:index=>ActivityIconPolicy.override(modelData,index ? ActivityIconPolicy.spec.icons[index-1]:'')}
    }
   }
  }
 }
}
