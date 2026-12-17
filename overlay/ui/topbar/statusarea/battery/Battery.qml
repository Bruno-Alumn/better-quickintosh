import QtQuick.Window
import Quickshell
import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower
import qs.services

Item {
    id: root
    visible: ShellConfig.options.topbar.batteryVisible

    signal toggleBattery(int xPos)

    readonly property bool onBattery: UPower.onBattery
    readonly property real batPercentage: {
        const p = UPower.displayDevice.isLaptopBattery ? UPower.displayDevice.percentage : 1
        return isFinite(p) ? Math.max(0, Math.min(1, p)) : 1
    }
    readonly property int pctInt: Math.round(batPercentage * 100)
    readonly property bool charging: onBattery
        ? (UPower.displayDevice.state === 1)
        : (UPower.displayDevice.state !== 2 && UPower.displayDevice.state !== 6)
    readonly property bool showText: ShellConfig.options.topbar.batteryTextVisible
    readonly property color fgColor: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null, "right")
    readonly property bool darkInk: (fgColor.r * 0.299 + fgColor.g * 0.587 + fgColor.b * 0.114) > 0.5
    readonly property string appleIconsDir: "file://" + Quickshell.env("HOME") + "/.local/share/quickintosh/apple-icons/"

    // Matched pixel-for-pixel to real macOS menu bar battery capsule (23x12pt for 2-digit+bolt)
    readonly property real bodyW: {
        if (!showText) return 22.0
        if (pctInt >= 100) return charging ? 27.5 : 24.5
        return charging ? 23.5 : 21.5
    }
    readonly property real bodyH: 12.5
    readonly property real cornerR: 4.0
    readonly property real nubGap: 1.3
    readonly property real nubW: 1.6
    readonly property real nubH: 4.2

    implicitWidth: Math.ceil(bodyW + nubGap + nubW)
    implicitHeight: 16

    Item {
        id: _pill
        anchors.centerIn: parent
        width: root.implicitWidth
        height: root.bodyH

        Canvas {
            id: _canvas
            readonly property real ss: 4
            width: parent.width * ss
            height: parent.height * ss
            scale: 1 / ss
            transformOrigin: Item.TopLeft
            antialiasing: true
            smooth: true

            function drawRoundedRect(ctx, x, y, w, h, r) {
                const rr = Math.min(r, w / 2, h / 2)
                ctx.beginPath()
                ctx.moveTo(x + rr, y)
                ctx.lineTo(x + w - rr, y)
                ctx.arcTo(x + w, y, x + w, y + rr, rr)
                ctx.lineTo(x + w, y + h - rr)
                ctx.arcTo(x + w, y + h, x + w - rr, y + h, rr)
                ctx.lineTo(x + rr, y + h)
                ctx.arcTo(x, y + h, x, y + h - rr, rr)
                ctx.lineTo(x, y + rr)
                ctx.arcTo(x, y, x + rr, y, rr)
                ctx.closePath()
            }

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.scale(ss, ss)
                ctx.clearRect(0, 0, parent.width, parent.height)

                const bw = root.bodyW
                const bh = root.bodyH
                const r = root.cornerR
                const pct = root.batPercentage
                const fg = root.fgColor
                const rCol = Math.round(fg.r * 255)
                const gCol = Math.round(fg.g * 255)
                const bCol = Math.round(fg.b * 255)

                // 1. Unfilled translucent capsule body
                drawRoundedRect(ctx, 0, 0, bw, bh, r)
                ctx.fillStyle = "rgba(" + rCol + "," + gCol + "," + bCol + ",0.44)"
                ctx.fill()

                // 2. Smooth D-shaped half-oval battery terminal nub on right
                const nx = bw + root.nubGap
                const ny = bh / 2
                ctx.save()
                ctx.translate(nx, ny)
                ctx.scale(root.nubW, root.nubH / 2)
                ctx.beginPath()
                ctx.arc(0, 0, 1.0, -Math.PI / 2, Math.PI / 2, false)
                ctx.closePath()
                ctx.restore()
                ctx.fillStyle = "rgba(" + rCol + "," + gCol + "," + bCol + "," + (pct >= 0.995 ? "0.90" : "0.46") + ")"
                ctx.fill()

                // 3. Proportional charge fill clipped cleanly to squircle capsule
                if (pct > 0.005) {
                    ctx.save()
                    drawRoundedRect(ctx, 0, 0, bw, bh, r)
                    ctx.clip()
                    if (!root.charging && pct <= 0.10) {
                        ctx.fillStyle = "#FF453A"
                    } else if (!root.charging && pct <= 0.20) {
                        ctx.fillStyle = "#FF9F0A"
                    } else {
                        ctx.fillStyle = "rgba(" + rCol + "," + gCol + "," + bCol + ",0.98)"
                    }
                    ctx.fillRect(0, 0, pct * bw, bh)
                    ctx.restore()
                }
            }

            Component.onCompleted: requestPaint()
        }

        // Crisp native SF Pro Text digits + official Apple SF Symbol bolt.fill centered inside body
        Item {
            x: 0
            y: 0
            width: root.bodyW
            height: root.bodyH

            Row {
                anchors.centerIn: parent
                spacing: root.pctInt >= 100 ? 0.3 : 0.7

                Text {
                    visible: root.showText
                    text: String(root.pctInt)
                    color: root.darkInk ? Qt.rgba(0.08, 0.08, 0.10, 0.90) : Qt.rgba(1, 1, 1, 0.95)
                    font.family: "SF Pro Text"
                    font.weight: Font.Bold
                    font.pixelSize: root.pctInt >= 100 ? (root.charging ? 9.0 : 9.4) : 10.2
                    font.letterSpacing: root.pctInt >= 100 ? -0.55 : -0.35
                    renderType: Text.QtRendering
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: 0.2
                }

                Image {
                    visible: root.charging
                    source: Qt.url(root.appleIconsDir + (root.darkInk ? "bolt-fill-dark.png" : "bolt-fill.png"))
                    height: root.showText ? (root.pctInt >= 100 ? 8.2 : 8.8) : 9.0
                    width: height * 0.64
                    sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio * 2), Math.ceil(height * Screen.devicePixelRatio * 2))
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    mipmap: true
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }
    }

    onPctIntChanged: _canvas.requestPaint()
    onChargingChanged: _canvas.requestPaint()
    onFgColorChanged: _canvas.requestPaint()
    onShowTextChanged: _canvas.requestPaint()
    onBodyWChanged: _canvas.requestPaint()

    MouseArea {
        anchors.fill: parent
        anchors.margins: -4
        cursorShape: Qt.PointingHandCursor
        onClicked: root.toggleBattery(root.mapToItem(null, root.width / 2, 0).x)
    }
}
