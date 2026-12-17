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

    readonly property real bodyW: {
        if (!showText) return 24
        if (pctInt >= 100) return charging ? 33 : 28
        return charging ? 28 : 25
    }
    readonly property real bodyH: 13
    readonly property real nubGap: 1.2
    readonly property real nubW: 1.8
    readonly property real nubH: 4.6

    implicitWidth: Math.ceil(bodyW + nubGap + nubW)
    implicitHeight: 16

    Item {
        id: _pill
        anchors.centerIn: parent
        width: root.implicitWidth
        height: root.bodyH

        Canvas {
            id: _canvas
            readonly property real ss: 2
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

            function drawBolt(ctx, x, y, w, h) {
                ctx.beginPath()
                ctx.moveTo(x + w * 0.64, y)
                ctx.lineTo(x + w * 0.04, y + h * 0.56)
                ctx.lineTo(x + w * 0.48, y + h * 0.56)
                ctx.lineTo(x + w * 0.36, y + h)
                ctx.lineTo(x + w * 0.96, y + h * 0.44)
                ctx.lineTo(x + w * 0.52, y + h * 0.44)
                ctx.closePath()
                ctx.fill()
            }

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.scale(ss, ss)
                ctx.clearRect(0, 0, parent.width, parent.height)

                const bw = root.bodyW
                const bh = root.bodyH
                const r = 3.5
                const pct = root.batPercentage
                const fg = root.fgColor
                const rCol = Math.round(fg.r * 255)
                const gCol = Math.round(fg.g * 255)
                const bCol = Math.round(fg.b * 255)

                // 1. Unfilled translucent capsule body
                drawRoundedRect(ctx, 0, 0, bw, bh, r)
                ctx.fillStyle = "rgba(" + rCol + "," + gCol + "," + bCol + ",0.38)"
                ctx.fill()

                // 2. Battery terminal nub on right
                const nx = bw + root.nubGap
                const ny = (bh - root.nubH) / 2
                const nw = root.nubW
                const nh = root.nubH
                ctx.beginPath()
                ctx.moveTo(nx, ny)
                ctx.lineTo(nx + nw * 0.35, ny)
                ctx.quadraticCurveTo(nx + nw, ny, nx + nw, ny + nh * 0.35)
                ctx.lineTo(nx + nw, ny + nh * 0.65)
                ctx.quadraticCurveTo(nx + nw, ny + nh, nx + nw * 0.35, ny + nh)
                ctx.lineTo(nx, ny + nh)
                ctx.closePath()
                ctx.fillStyle = "rgba(" + rCol + "," + gCol + "," + bCol + "," + (pct >= 0.995 ? "0.85" : "0.42") + ")"
                ctx.fill()

                // 3. Proportional charge fill clipped to capsule
                if (pct > 0.005) {
                    ctx.save()
                    drawRoundedRect(ctx, 0, 0, bw, bh, r)
                    ctx.clip()
                    if (!root.charging && pct <= 0.10) {
                        ctx.fillStyle = "#FF453A"
                    } else if (!root.charging && pct <= 0.20) {
                        ctx.fillStyle = "#FF9F0A"
                    } else {
                        ctx.fillStyle = "rgba(" + rCol + "," + gCol + "," + bCol + ",1.0)"
                    }
                    ctx.fillRect(0, 0, pct * bw, bh)
                    ctx.restore()
                }

                // 4. Cutout percentage digits + Apple bolt inside capsule
                ctx.save()
                ctx.globalCompositeOperation = "destination-out"
                ctx.fillStyle = "rgba(0,0,0,1.0)"

                if (root.showText) {
                    const pctStr = String(root.pctInt)
                    const fontPx = (root.pctInt >= 100 && root.charging) ? 8.6 : (root.pctInt >= 100 ? 9.0 : 9.4)
                    ctx.font = "700 " + fontPx + "px 'SF Pro Text', 'Inter', sans-serif"
                    ctx.textAlign = "left"
                    ctx.textBaseline = "middle"
                    const textW = ctx.measureText(pctStr).width
                    if (root.charging) {
                        const boltH = 8.4
                        const boltW = 5.0
                        const gap = 0.7
                        const contentW = textW + gap + boltW
                        const startX = (bw - contentW) / 2
                        ctx.fillText(pctStr, startX, bh / 2 + 0.45)
                        drawBolt(ctx, startX + textW + gap, (bh - boltH) / 2, boltW, boltH)
                    } else {
                        const startX = (bw - textW) / 2
                        ctx.fillText(pctStr, startX, bh / 2 + 0.45)
                    }
                } else if (root.charging) {
                    const boltH = 8.8
                    const boltW = 5.2
                    drawBolt(ctx, (bw - boltW) / 2, (bh - boltH) / 2, boltW, boltH)
                }

                ctx.restore()
            }

            Component.onCompleted: requestPaint()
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
