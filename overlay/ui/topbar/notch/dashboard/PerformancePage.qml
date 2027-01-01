import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower
import qs.services

Item {
    id: root
    property bool isSnapshot:false

    QtObject{
        id:resourceWatch
        readonly property bool active:root.visible && (!!root.Window.window?.visible && root.Window.window.contentItem.opacity>0) && !root.isSnapshot && true
        property bool held:false
        function sync(){if(active===held)return;held=active;ResourcesState.watch(held)}
        onActiveChanged:sync()
        Component.onCompleted:sync()
        Component.onDestruction:if(held)ResourcesState.watch(false)
    }


    function fmtSpeed(bps) {
        if (bps > 1048576) return (bps / 1048576).toFixed(1) + " MB/s"
        if (bps > 1024) return (bps / 1024).toFixed(0) + " KB/s"
        return Math.round(bps) + " B/s"
    }

    component Divider: Rectangle {
        Layout.preferredWidth: 1
        Layout.fillHeight: true
        Layout.topMargin: 4
        Layout.bottomMargin: 4
        color: "#262626"
    }

    component Caption: Text {
        Layout.alignment: Qt.AlignHCenter
        Layout.maximumWidth: 150
        color: "#8A8A8A"
        font.pixelSize: 11
        font.family: "SF Pro Text"
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
    }

    component Section: Item {
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.fillHeight: true
    }

    component Metric: Section {
        id: metric

        property string title: I18n.tr("")
        property var history: []
        property color accent: Theme.accent
        property real percent: 0
        property string detail: ""

        ColumnLayout {
            anchors.centerIn: parent
            width: parent.width - 8
            spacing: 5

            RowLayout {
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true
                    text: metric.title
                    color: "#8A8A8A"
                    font.pixelSize: 11
                    font.family: "SF Pro Text"
                }
                Text {
                    text: Math.round(metric.percent) + "%"
                    color: "#FFFFFF"
                    font.pixelSize: 15
                    font.bold: true
                    font.family: "SF Pro Text"
                }
            }

            Sparkline {
                Layout.fillWidth: true
                Layout.preferredHeight: 56
                values: metric.history
                lineColor: metric.accent
            }

            Caption { color: "#B0B0B0"; text: metric.detail }
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.margins: 8
        spacing: 12

        Metric {
            title: I18n.tr("CPU")
            history: ResourcesState.cpuHistory
            accent: Theme.accent
            percent: ResourcesState.cpuPercent
            detail: ResourcesState.cpuTempAvailable ? Math.round(ResourcesState.cpuTempC) + "°C" : (ResourcesState.cpuName || I18n.tr("Processor"))
        }

        Divider {}

        Metric {
            title: I18n.tr("Mémoire")
            history: ResourcesState.memoryHistory
            accent: "#EC4899"
            percent: ResourcesState.memoryPercent
            detail: ResourcesState.memoryUsedGb.toFixed(1) + " / " + ResourcesState.memoryTotalGb.toFixed(1) + " GB"
        }

        Divider {}

        Metric {
            title: I18n.tr("Stockage")
            history: ResourcesState.storageHistory
            accent: "#4ADE80"
            percent: ResourcesState.storagePercent
            detail: ResourcesState.storageUsedGb.toFixed(0) + " / " + ResourcesState.storageTotalGb.toFixed(0) + " GB"
        }

        Divider {}

        Section {
            ColumnLayout {
                anchors.centerIn: parent
                spacing: 6

                Caption { text: I18n.tr("Réseau") }

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: I18n.tr("↓  ") + root.fmtSpeed(ResourcesState.netDownBps)
                    color: "#4ADE80"
                    font.pixelSize: 14
                    font.bold: true
                    font.family: "SF Pro Text"
                }
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: I18n.tr("↑  ") + root.fmtSpeed(ResourcesState.netUpBps)
                    color: "#FBBF24"
                    font.pixelSize: 14
                    font.bold: true
                    font.family: "SF Pro Text"
                }
                Caption {
                    color: "#6A6A6A"
                    text: I18n.tr("Session ↓") + ResourcesState.netTotalDownGb.toFixed(2) + " ↑" + ResourcesState.netTotalUpGb.toFixed(2) + " GB"
                }
            }
        }

        Divider {}

        Metric {
            title: I18n.tr("Batterie")
            history: ResourcesState.batteryHistory
            accent: NotchState.batteryPercent > 20 ? "#4ADE80" : "#FF6B6B"
            percent: NotchState.batteryPercent
            detail: NotchState.batteryCharging ? I18n.tr("En charge") : UPower.onBattery ? I18n.tr("Sur batterie")
                : UPower.displayDevice?.state === UPowerDeviceState.FullyCharged ? I18n.tr("Fully Charged") : I18n.tr("Not Charging")
        }

        Divider {}

        Section {
            Component.onCompleted: ResourcesState.topMemoryWatchers++
            Component.onDestruction: ResourcesState.topMemoryWatchers--

            ColumnLayout {
                anchors.centerIn: parent
                width: parent.width - 8
                spacing: 4

                Caption { text: I18n.tr("Processus (mémoire)") }

                Repeater {
                    model: ResourcesState.topMemory.slice(0, 4)

                    delegate: RowLayout {
                        id: proc
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            Layout.fillWidth: true
                            text: proc.modelData.name
                            color: "#E6E6E6"
                            font.pixelSize: 11
                            font.family: "SF Pro Text"
                            elide: Text.ElideRight
                        }
                        Text {
                            text: proc.modelData.mb >= 1024 ? (proc.modelData.mb / 1024).toFixed(1) + " GB" : Math.round(proc.modelData.mb) + " MB"
                            color: "#8A8A8A"
                            font.pixelSize: 11
                            font.family: "SF Mono"
                        }
                    }
                }
            }
        }
    }
}
