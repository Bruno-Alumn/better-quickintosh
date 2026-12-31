pragma ComponentBehavior: Bound
import "BatteryBuckets.js" as Buckets
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import Quickshell
import Quickshell.Io
import qs.services
import qs.settingsapp
import qs.ui.settings.widgets

ContentPage {
 id:root
 property bool daily:false
 property var devices:[]
 readonly property var mainBattery:devices.find(d=>d.kind==="laptop") || null
 readonly property var accessories:devices.filter(d=>d.kind!=="laptop")
 readonly property var series:Buckets.series(BatteryHistoryState.rawEntries, Date.now(), daily)
 readonly property bool watching:visible && !!QsWindow.window && QsWindow.window.visible
 readonly property color green:Theme.isLight ? "#248a3d":"#30d158"
 onWatchingChanged:{
  ShellConfig.watchEnergy("battery-settings",watching)
  if(watching && !inventory.running)inventory.running=true
 }
 Component.onDestruction:ShellConfig.watchEnergy("battery-settings",false)
 Timer {interval:30000;repeat:true;running:root.watching;onTriggered:if(!inventory.running)inventory.running=true}
 Process {
  id:inventory
  command:[ShelfRuntime.python,Quickshell.shellPath("island-shelf/battery_backend.py")]
  stdout:StdioCollector {
   onStreamFinished:{
    try {
     const devices=JSON.parse(text).devices.filter(d=>d.connected!==false && d.name)
     if(JSON.stringify(devices)!==JSON.stringify(root.devices))root.devices=devices
    } catch(e){console.warn("Battery inventory:",e)}
   }
  }
 }
 component Caption:Text {
  font.family:"SF Pro Text"
  font.pixelSize:13
  color:Theme.textPrimary
  elide:Text.ElideRight
  verticalAlignment:Text.AlignVCenter
  textFormat:Text.PlainText
 }
 component Secondary:Caption {
  color:Theme.textSecondary
  font.pixelSize:12
 }
 component Meter:Item {
  required property real percent
  implicitWidth:34;implicitHeight:16
  Rectangle {
   width:parent.width-3;height:parent.height;radius:height*.25
   color:"transparent";border.width:1.5;border.color:Theme.textSecondary
   Rectangle {
    x:3;y:3;height:parent.height-6;radius:Math.max(1,parent.radius-2)
    width:Math.max(0,parent.width-6)*Math.min(100,Math.max(0,percent))/100
    color:percent<=10 ? "#ff453a":root.green
   }
  }
  Rectangle {width:2;height:parent.height*.38;radius:1;anchors.right:parent.right;anchors.verticalCenter:parent.verticalCenter;color:Theme.textSecondary}
 }
 component Chart:ColumnLayout {
  id:chart
  required property var bins
  required property string title
  required property string unit
  required property real maximum
  Layout.fillWidth:true
  spacing:6
  Caption {text:chart.title;font.weight:Font.DemiBold}
  Item {
   Layout.fillWidth:true;implicitHeight:110
   Item {
    id:plot
    anchors.fill:parent;anchors.rightMargin:48;anchors.topMargin:8;anchors.bottomMargin:8
    Repeater {
     model:3
     delegate:Rectangle {
      required property int index
      width:plot.width;height:1;y:Math.round(index*plot.height/2)
      color:Theme.isLight ? "#18000000":"#22ffffff"
      Secondary {
       x:parent.width+7;anchors.verticalCenter:parent.verticalCenter;font.pixelSize:10
       text:Math.round(chart.maximum*(2-parent.index)/2)+chart.unit
      }
     }
    }
    Repeater {
     model:chart.visible ? chart.bins : []
     delegate:Item {
      required property int index
      required property var modelData
      width:plot.width/chart.bins.length;height:plot.height;x:index*width
      Rectangle {anchors.fill:parent;visible:!!modelData.charging;color:Qt.alpha(root.green,.14)}
      Rectangle {
       anchors.bottom:parent.bottom;anchors.horizontalCenter:parent.horizontalCenter
       width:parent.width*(chart.bins.length===96 ? .78:.65)
       height:Math.min(1,modelData.value/chart.maximum)*parent.height
       radius:Math.min(3,width/2)
       color:chart.unit==="%" ? root.green:Theme.accent
      }
      Secondary {
       x:root.daily ? (parent.width-width)/2:0;y:parent.height+6 // the first one would leave the chart
       visible:root.daily || index%(chart.bins.length/4)===0
       text:visible ? I18n.date(new Date(modelData.time),root.daily ? "ddd":ShellConfig.timeFormat):""
       font.pixelSize:10
      }
     }
    }
   }
  }
  Item{Layout.preferredHeight:10}
 }
 ContentSection {
  ColumnLayout {
   Layout.fillWidth:true;spacing:0
   RowLayout {
    Layout.fillWidth:true;Layout.minimumHeight:62;spacing:14
    Item {
     Layout.preferredWidth:58;Layout.preferredHeight:42
     Image {
      objectName:"battery-status-icon"
      visible:!root.mainBattery
      anchors.centerIn:parent;width:42;height:42
      source:Quickshell.shellDir+"/assets/icons/settings-png/battery-status.png"
      sourceSize:Qt.size(128,128);fillMode:Image.PreserveAspectFit;smooth:true;mipmap:true
     }
     Meter {anchors.centerIn:parent;width:52;height:25;percent:root.mainBattery?.percent || 0;visible:!!root.mainBattery}
    }
    ColumnLayout {
     Layout.fillWidth:true;spacing:3
     Caption {
      Layout.fillWidth:true;font.weight:Font.DemiBold;font.pixelSize:16
      text:root.mainBattery ? I18n.tr("Battery")+"  "+root.mainBattery.percent+"%":I18n.tr("Power Adapter")
     }
     Secondary {
      Layout.fillWidth:true
      text:!root.mainBattery ? I18n.tr("Connected to Power Adapter")
          :root.mainBattery.state===4 || (root.mainBattery.percent===100 && root.mainBattery.charging) ? I18n.tr("Fully Charged")
          :root.mainBattery.state===5 ? I18n.tr("Not Charging") // a charge limit
          :root.mainBattery.charging ? I18n.tr("Charging"):I18n.tr("On Battery")
     }
    }
   }
   Rectangle {Layout.fillWidth:true;height:1;color:Theme.isLight ? "#14000000":"#20ffffff"}
   SettingsRow {
    objectName:"battery-low-power"
    label:I18n.tr("Low Power Mode")
    description:root.mainBattery ? I18n.tr("Reduce energy use to extend battery life."):I18n.tr("Reduce energy use when connected to power.")
    kind:"choice"
    available:ShellConfig.profileAvailable && !ShellConfig.profileBusy
    choices:[I18n.tr("Never"),I18n.tr("Always"),I18n.tr("Only on Battery"),I18n.tr("Only on Power Adapter")]
    selection:Math.max(0,["never","always","only-battery","only-ac"].indexOf(BatteryHealthState.lowPowerRule))
    onPicked:index=>BatteryHealthState.setLowPowerRule(["never","always","only-battery","only-ac"][index])
    separator:BatteryHealthState.energyFullDesign>0 || BatteryHealthState.chargeLimitSupported
   }
   SettingsRow {
    visible:!ShellConfig.profileAvailable || !!ShellConfig.profileError
    label:ShellConfig.profileError ? I18n.tr(ShellConfig.profileError) : I18n.tr("Power profiles are unavailable.")
    kind:"button";buttonText:I18n.tr("Try Again")
    available:!ShellConfig.profileBusy
    onActivated:ShellConfig.verifyProfile()
   }
   SettingsRow {
    visible:BatteryHealthState.energyFullDesign>0;label:I18n.tr("Battery Health")
    value:I18n.tr(BatteryHealthState.healthLabel)+" · "+BatteryHealthState.healthPercent+"%"
    separator:BatteryHealthState.chargeLimitSupported
   }
   SettingsRow {
    visible:BatteryHealthState.chargeLimitSupported;label:I18n.tr("Charge Limit")
    kind:"slider";minimum:50;maximum:100;number:BatteryHealthState.chargeLimitValue
    value:BatteryHealthState.chargeLimitValue+"%";step:1;separator:false
    onCommitted:value=>BatteryHealthState.setChargeLimit(value)
   }
  }
 }
 ContentSection {
  visible:!!root.mainBattery || root.series.available
  ColumnLayout {
   Layout.fillWidth:true;spacing:14
   Rectangle {
    Layout.alignment:Qt.AlignHCenter;Layout.preferredWidth:Math.min(340,root.width-90);implicitHeight:30
    radius:10;color:Theme.isLight ? "#11000000":"#32ffffff"
    RowLayout {
     anchors.fill:parent;anchors.margins:2;spacing:0
     Repeater {
      model:[I18n.tr("Last 24 Hours"),I18n.tr("Last 10 Days")]
      delegate:AbstractButton {
       id:tab
       required property int index
       required property string modelData
       objectName:"battery-period-"+index
       Layout.fillWidth:true;Layout.preferredWidth:1;Layout.fillHeight:true
       checked:root.daily===(index===1);hoverEnabled:true
       onClicked:root.daily=index===1
       background:Rectangle {
        radius:8
        color:tab.checked ? (Theme.isLight ? "white":"#68686d"):tab.hovered ? Theme.fillHover:"transparent"
        border.width:tab.visualFocus ? 2:0;border.color:Theme.accent
       }
       contentItem:Caption {text:tab.modelData;font.pixelSize:12;font.weight:Font.Medium;horizontalAlignment:Text.AlignHCenter}
      }
     }
    }
   }
   Chart {
    visible:root.series.available
    title:root.daily ? I18n.tr("Battery Usage"):I18n.tr("Battery Level")
    unit:"%";bins:root.series.charge
    maximum:root.daily ? Math.max(100,Math.ceil(Math.max(...bins.map(b=>b.value))/50)*50):100
   }
   Chart {
    visible:root.series.available
    title:I18n.tr("Screen On Usage");unit:root.daily ? " h":" min"
    bins:root.daily ? root.series.screen.map(b=>({time:b.time,value:b.value/60,charging:false})):root.series.screen
    maximum:root.daily ? 24:60
   }
   Secondary {
    visible:!root.series.available;Layout.fillWidth:true;Layout.minimumHeight:58
    text:I18n.tr("Battery history will appear as data is collected.")
    horizontalAlignment:Text.AlignHCenter;wrapMode:Text.WordWrap
   }
  }
 }
 ContentSection {
  title:I18n.tr("Connected Devices");visible:root.accessories.length>0
  Repeater {
   model:root.accessories
   delegate:RowLayout {
    required property var modelData
    Layout.fillWidth:true;Layout.minimumHeight:42;spacing:10
    ColumnLayout {
     Layout.fillWidth:true;spacing:2
     Caption {Layout.fillWidth:true;text:modelData.name;font.weight:Font.Medium}
     Secondary {Layout.fillWidth:true;text:modelData.charging ? I18n.tr("Charging"):modelData.source}
    }
    Caption {text:modelData.percent+"%"}
    Meter {percent:modelData.percent}
   }
  }
 }
 ContentSection {
  title:I18n.tr("Energy Usage")
  ColumnLayout {
   Layout.fillWidth:true;spacing:0
   RowLayout {
    Layout.fillWidth:true;Layout.minimumHeight:26
    Secondary {Layout.fillWidth:true;text:I18n.tr("Application")}
    Secondary {Layout.preferredWidth:82;horizontalAlignment:Text.AlignRight;text:I18n.tr("CPU")}
    Secondary {Layout.preferredWidth:94;horizontalAlignment:Text.AlignRight;text:I18n.tr("Memory")}
   }
   Repeater {
    model:3
    delegate:ColumnLayout {
     id:appRow
     required property int index
     readonly property var entry:ShellConfig.topConsumers[index] || null
     visible:!!entry;Layout.fillWidth:true;spacing:0
     Rectangle {Layout.fillWidth:true;height:1;color:Theme.isLight ? "#12000000":"#17ffffff"}
     RowLayout {
      Layout.fillWidth:true;Layout.minimumHeight:41
      Item {
       Layout.preferredWidth:24;Layout.preferredHeight:24
       Image {id:appIcon;anchors.fill:parent;source:appRow.entry?.icon || "";sourceSize:Qt.size(48,48);asynchronous:true;fillMode:Image.PreserveAspectFit}
       Rectangle {
        visible:appIcon.status!==Image.Ready;anchors.fill:parent;radius:6;color:Theme.fillHover
        Caption {anchors.centerIn:parent;text:(appRow.entry?.name || "").slice(0,1).toUpperCase();font.weight:Font.DemiBold}
       }
      }
      Caption {Layout.fillWidth:true;Layout.leftMargin:4;text:appRow.entry?.name || ""}
      Caption {Layout.preferredWidth:82;horizontalAlignment:Text.AlignRight;text:Number(appRow.entry?.cpu || 0).toFixed(1)+"%"}
      Caption {Layout.preferredWidth:94;horizontalAlignment:Text.AlignRight;text:ShellConfig.formatMemory(appRow.entry?.rssMb || 0)}
     }
    }
   }
   Secondary {
    Layout.fillWidth:true;Layout.minimumHeight:126;horizontalAlignment:Text.AlignHCenter
    visible:!ShellConfig.topConsumers.length
    text:ShellConfig.energyLoading ? I18n.tr("Collecting energy usage…"):I18n.tr("No significant energy usage")
   }
  }
 }
}
