pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.UPower
import "battery/estimate.js" as Estimate

// Time to empty or full, averaged (see battery/estimate.js). Fed by UPower's own change
// signals, so it costs no polling; it lives here and not in the panel because the panel
// can be unloaded while the readings go on.
Singleton {
    id: root

    readonly property var device: UPower.displayDevice
    // UPowerDeviceState: 1 charging, 2 discharging.
    readonly property int direction: !device.ready || !device.isLaptopBattery ? 0
        : device.state === 2 ? -1 : device.state === 1 ? 1 : 0
    property var average: Estimate.start()
    property bool settling: false
    // Seconds to show. 0: nothing to say.
    property real seconds: 0

    function now() { return Date.now() / 1000 }
    function read() {
        const energy = Number(root.device.energy) || 0, full = Number(root.device.energyCapacity) || 0
        root.average = Estimate.sample(root.average, root.now(), root.direction, Math.abs(Number(root.device.changeRate) || 0),
                                     root.direction > 0 ? full - energy : energy)
        root.publish()
    }
    function publish() {
        root.settling = Estimate.settling(root.average, root.now())
        root.seconds = Estimate.seconds(root.average, root.now())
        if (root.settling) settled.restart()
    }

    onDirectionChanged: Qt.callLater(root.read)
    Component.onCompleted: Qt.callLater(root.read)
    Connections {
        target: root.device
        function onChangeRateChanged() { Qt.callLater(root.read) }
        function onEnergyChanged() { Qt.callLater(root.read) }
        function onReadyChanged() { Qt.callLater(root.read) }
    }
    Timer { id: settled; interval: Math.max(1000, (root.average.settledAt - root.now()) * 1000 + 200); onTriggered: root.publish() }
}
