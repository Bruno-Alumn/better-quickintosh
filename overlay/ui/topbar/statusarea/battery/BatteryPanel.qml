pragma ComponentBehavior: Bound

import qs.services as RenderPolicy
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import "BatteryStatus.js" as BatteryStatus
import qs.components
import qs.services
import qs.ui.topbar.statusarea

Item {
    id: root
    readonly property bool energyActive: visible && (QsWindow.window ? QsWindow.window.visible : false)
    onEnergyActiveChanged: { ShellConfig.watchEnergy("battery-panel", energyActive); if (energyActive) BatteryEstimate.publish() }
    Component.onDestruction: ShellConfig.watchEnergy("battery-panel", false)
    signal closeRequested()
    property bool needsKeyboard: false
  
    implicitHeight: content.implicitHeight + 18

    readonly property bool hasBattery: UPower.displayDevice.isLaptopBattery
    readonly property bool onBattery: UPower.onBattery
    readonly property var charge: BatteryStatus.read(UPower.displayDevice, onBattery, ShellConfig.powerProfile === "power-saver")
    readonly property real batPercentage: charge.percent === null ? 0 : charge.percent / 100
    readonly property int batState: UPower.displayDevice.state
    readonly property bool fullyCharged: hasBattery && (batState === 4 || (!onBattery && batState !== 2 && batPercentage >= 0.995))
    readonly property bool charging: hasBattery && (batState === 1 || (!onBattery && !fullyCharged && batState !== 2 && batState !== 5))
    readonly property string powerSourceText: onBattery ? I18n.tr("Battery") : I18n.tr("Power Adapter")
    readonly property string currentProfile: ShellConfig.powerProfile

    readonly property real powerDrawWatts: {
        var rate = UPower.displayDevice.changeRate
        return (typeof rate === "number" && isFinite(rate)) ? Math.abs(rate) : 0
    }

    function formatDuration(seconds) {
        var totalMinutes = Math.round(seconds / 60)
        if (totalMinutes < 1) return "< 1m"
        var hours = Math.floor(totalMinutes / 60)
        var mins = totalMinutes % 60
        if (hours > 0 && mins > 0) return hours + "h " + mins + "m"
        if (hours > 0) return hours + "h"
        return mins + "m"
    }

    readonly property string timeStatusText: {
        if (!hasBattery) return ""
        if (fullyCharged) return I18n.tr("Fully Charged")
        if (charging) {
            if (BatteryEstimate.settling) return I18n.tr("Estimating…")
            var ttf = BatteryEstimate.seconds || UPower.displayDevice.timeToFull
            if (ttf > 0) return formatDuration(ttf) + " " + I18n.tr("until full")
            return I18n.tr("Charging")
        }
        if (onBattery || batState === 2) {
            if (BatteryEstimate.settling) return I18n.tr("Estimating…")
            var tte = BatteryEstimate.seconds || UPower.displayDevice.timeToEmpty
            if (tte > 0) return formatDuration(tte) + " " + I18n.tr("remaining")
            return ""
        }
        if (batState === 5) return I18n.tr("Not Charging")
        return ""
    }

    readonly property bool hasHealthInfo: hasBattery && BatteryHealthState.energyFullDesign > 0 && BatteryHealthState.healthPercent > 0
    readonly property string healthSummary: BatteryHealthState.healthLabel + " (" + BatteryHealthState.healthPercent + "%)"

    readonly property var profiles: [
        { id: "balanced", label: I18n.tr("Automatic"), icon: "battery/battery-100.svg" },
        { id: "power-saver", label: I18n.tr("Low Power"), icon: "battery/battery-010.svg" },
        { id: "performance", label: I18n.tr("High Power"), icon: "battery/battery-100-charging.svg" }
    ]

    function setProfile(profileId) {
        ShellConfig.setPowerProfile(profileId)
    }

    readonly property var topConsumers: ShellConfig.topConsumers
    readonly property bool hasCollectedOnce: ShellConfig.hasCollectedOnce
    function formatMemory(mb) { return ShellConfig.formatMemory(mb) }

    ColumnLayout {
        id: content
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        anchors.topMargin: 10
        spacing: 8

        RowLayout {
            Layout.fillWidth: true

            CFText {
                text: I18n.tr("Battery")
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }

            Item {
                Layout.fillWidth: true
            }

            CFText {
                text: root.charge.label
                font.pixelSize: 12
                font.weight: Font.Medium
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                CFText {
                    text: I18n.tr("Power Source: ") + root.powerSourceText
                    gray: true
                    font.pixelSize: 11
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }

                CFText {
                    visible: root.powerDrawWatts > 0.1
                    text: root.powerDrawWatts.toFixed(1) + " W"
                    gray: true
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }
            }

            CFText {
                visible: root.timeStatusText.length > 0
                text: root.timeStatusText
                gray: true
                font.pixelSize: 11
                elide: Text.ElideRight
                Layout.fillWidth: true
            }

            RowLayout {
                visible: root.hasHealthInfo
                Layout.fillWidth: true
                spacing: 6

                CFText {
                    text: I18n.tr("Battery Health")
                    gray: true
                    font.pixelSize: 11
                }

                Item { Layout.fillWidth: true }

                CFText {
                    text: root.healthSummary
                    gray: true
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: Theme.separator
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4

            CFText {
                text: I18n.tr("Energy Mode")
                gray: true
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Repeater {
                    model: root.profiles

                    Rectangle {
                        id: profileRow
                        required property var modelData
                        readonly property bool isActive: modelData.id === root.currentProfile
                        Layout.fillWidth: true
                        Layout.leftMargin: -6; Layout.rightMargin: -6 // the text is in line with the headings
                        height: 28
                        radius: 6
                        color: rowMouse.containsMouse ? Theme.fillHover : "transparent"

                        Behavior on color {
                            ColorAnimation { duration: RenderPolicy.ShellMotion.duration(150) }
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            spacing: 8

                            Rectangle {
                                width: 22
                                height: 22
                                radius: 11
                                color: profileRow.isActive ? Theme.accent : Theme.fillControl
                                Layout.alignment: Qt.AlignVCenter

                                Behavior on color {
                                    ColorAnimation { duration: RenderPolicy.ShellMotion.duration(200) }
                                }

                                CFVI {
                                    anchors.centerIn: parent
                                    icon: profileRow.modelData.icon
                                    size: 13
                                    color: profileRow.isActive ? Theme.onAccent : Theme.ink(parent, false)
                                }
                            }

                            CFText {
                                text: profileRow.modelData.label
                                font.pixelSize: 12
                                Layout.alignment: Qt.AlignVCenter
                            }

                            Item {
                                Layout.fillWidth: true
                            }
                        }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: padActivate()
                            function padActivate() { root.setProfile(profileRow.modelData.id) }
                        }
                        KeyTarget { name: profileRow.modelData.label; toggles: true; on: profileRow.isActive; radius: 6; onActivated: root.setProfile(profileRow.modelData.id) }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: Theme.separator
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4

            CFText {
                text: I18n.tr("Energy Usage")
                gray: true
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

	    CFText {
                visible: root.topConsumers.length === 0
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: root.hasCollectedOnce ? I18n.tr("No Apps Using Significant Energy") : I18n.tr("Calculating...")
                gray: true
                font.pixelSize: 11
            }

            ColumnLayout {
                visible: root.topConsumers.length > 0
                Layout.fillWidth: true
                spacing: 2

                Repeater {
                    model: root.topConsumers.slice(0, 3)

                    Rectangle {
                        id: usageRow
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.leftMargin: -6; Layout.rightMargin: -6
                        height: 34
                        radius: 6
                        color: usageMouse.containsMouse ? Theme.fillHover : "transparent"

                        Behavior on color {
                            ColorAnimation { duration: RenderPolicy.ShellMotion.duration(150) }
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            spacing: 8

                            Rectangle {
                                width: 22
                                height: 22
                                radius: 11
                                color: Theme.fillControl
                                Layout.alignment: Qt.AlignVCenter
                                clip: true

                                Image {
                                    id: usageIco
                                    anchors.fill: parent
                                    anchors.margins: 3
                                    visible: source !== "" && status === Image.Ready
                                    source: usageRow.modelData.icon || ""
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    mipmap: true
                                    asynchronous: true
                                }

                                CFText {
                                    anchors.centerIn: parent
                                    visible: !usageIco.visible
                                    text: usageRow.modelData.name.length > 0 ? usageRow.modelData.name.charAt(0).toUpperCase() : "?"
                                    font.pixelSize: 11
                                    font.weight: Font.Bold
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                CFText {
                                    text: usageRow.modelData.name
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }

                                CFText {
                                    text: I18n.tr("CPU ") + usageRow.modelData.cpu.toFixed(1) + "% · RAM " + root.formatMemory(usageRow.modelData.rssMb)
                                    gray: true
                                    font.pixelSize: 10
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }

                            }
                        }

                        MouseArea {
                            id: usageMouse
                            anchors.fill: parent
                            hoverEnabled: true
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: Theme.separator
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.leftMargin: -6; Layout.rightMargin: -6
            height: 26
            radius: 6
            color: settingsMouse.containsMouse ? Theme.fillHover : "transparent"

            Behavior on color {
                ColorAnimation { duration: RenderPolicy.ShellMotion.duration(150) }
            }

            CFText {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 6
                anchors.rightMargin: 6
                text: I18n.tr("Battery Settings…")
                font.pixelSize: 12
                elide: Text.ElideRight
            }

            MouseArea {
                id: settingsMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: padActivate()
                function padActivate() {
                    SettingsLauncher.open("BatteryPage")
                    root.closeRequested()
                }
            }
            KeyTarget { name: I18n.tr("Battery Settings…"); radius: 6; onActivated: settingsMouse.padActivate() }
        }
    }
}
