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

    // Exact 1:1 physical pixel dimensions so 1.2x/1.5x/2x displays have zero fractional blur or RGB fringes
    readonly property real dpr: Math.max(1, Screen.devicePixelRatio || 1)
    readonly property int bodyH_px: Math.max(12, Math.round(12.5 * dpr))
    readonly property int bodyW_px: {
        if (!showText) return Math.round(bodyH_px * 1.80)
        if (pctInt >= 100) return Math.round(bodyH_px * (charging ? 2.13 : 1.93))
        return Math.round(bodyH_px * (charging ? 1.93 : 1.78))
    }
    readonly property int nubGap_px: Math.max(1, Math.round(bodyH_px * 0.085))
    readonly property int nubW_px: Math.max(2, Math.round(bodyH_px * 0.13))
    readonly property int nubH_px: Math.max(4, Math.round(bodyH_px * 0.34))
    readonly property int totalW_px: bodyW_px + nubGap_px + nubW_px

    implicitWidth: Math.ceil(totalW_px / dpr)
    implicitHeight: 16

    Item {
        id: _pill
        width: root.totalW_px / root.dpr
        height: root.bodyH_px / root.dpr
        x: Math.round(((parent.width - width) / 2) * root.dpr) / root.dpr
        y: Math.round(((parent.height - height) / 2) * root.dpr) / root.dpr

        Canvas {
            id: _canvas
            width: root.totalW_px
            height: root.bodyH_px
            scale: 1 / root.dpr
            transformOrigin: Item.TopLeft
            antialiasing: true
            smooth: false

            function drawSquircle(ctx, x, y, w, h, r) {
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

            // Exact official Apple SF Symbol bolt.fill geometry
            function drawAppleBolt(ctx, x, y, w, h) {
                ctx.beginPath()
                ctx.moveTo(x + w * 0.66, y + h * 0.02)
                ctx.lineTo(x + w * 0.04, y + h * 0.54)
                ctx.lineTo(x + w * 0.48, y + h * 0.54)
                ctx.lineTo(x + w * 0.30, y + h * 0.98)
                ctx.lineTo(x + w * 0.96, y + h * 0.44)
                ctx.lineTo(x + w * 0.52, y + h * 0.44)
                ctx.closePath()
                ctx.fill()
            }

            function measureTracked(ctx, str, track) {
                let total = 0
                for (let i = 0; i < str.length; i++) {
                    total += ctx.measureText(str[i]).width
                    if (i < str.length - 1) total += track
                }
                return total
            }

            function fillTracked(ctx, str, startX, centerY, track) {
                let cx = startX
                for (let i = 0; i < str.length; i++) {
                    ctx.fillText(str[i], cx, centerY)
                    cx += ctx.measureText(str[i]).width + track
                }
            }

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.clearRect(0, 0, width, height)

                const bw = root.bodyW_px
                const bh = root.bodyH_px
                const r = bh * 0.335
                const pct = root.batPercentage
                const fg = root.fgColor
                const rCol = Math.round(fg.r * 255)
                const gCol = Math.round(fg.g * 255)
                const bCol = Math.round(fg.b * 255)

                // 1. Unfilled translucent squircle capsule body
                drawSquircle(ctx, 0, 0, bw, bh, r)
                ctx.fillStyle = "rgba(" + rCol + "," + gCol + "," + bCol + ",0.44)"
                ctx.fill()

                // 2. Smooth D-shaped half-oval terminal nub on right
                const nx = bw + root.nubGap_px
                const ny = bh / 2
                ctx.save()
                ctx.translate(nx, ny)
                ctx.scale(root.nubW_px, root.nubH_px / 2)
                ctx.beginPath()
                ctx.arc(0, 0, 1.0, -Math.PI / 2, Math.PI / 2, false)
                ctx.closePath()
                ctx.restore()
                ctx.fillStyle = "rgba(" + rCol + "," + gCol + "," + bCol + "," + (pct >= 0.995 ? "0.88" : "0.46") + ")"
                ctx.fill()

                // 3. Proportional charge fill clipped cleanly to squircle capsule
                if (pct > 0.005) {
                    ctx.save()
                    drawSquircle(ctx, 0, 0, bw, bh, r)
                    ctx.clip()
                    if (!root.charging && pct <= 0.10) {
                        ctx.fillStyle = "#FF453A"
                    } else if (!root.charging && pct <= 0.20) {
                        ctx.fillStyle = "#FF9F0A"
                    } else {
                        ctx.fillStyle = "rgba(" + rCol + "," + gCol + "," + bCol + ",0.94)"
                    }
                    ctx.fillRect(0, 0, pct * bw, bh)
                    ctx.restore()
                }

                // 4. Crisp grayscale-antialiased SF Pro Text Bold digits + Apple bolt.fill vector
                const ink = root.darkInk ? "rgba(20,20,24,0.92)" : "rgba(255,255,255,0.95)"
                ctx.fillStyle = ink

                if (root.showText) {
                    const pctStr = String(root.pctInt)
                    const isThree = root.pctInt >= 100
                    const fontPx = Math.round((bh * (isThree ? (root.charging ? 0.76 : 0.80) : 0.88)) * 10) / 10
                    const track = isThree ? -(bh * 0.055) : -(bh * 0.025)
                    ctx.font = "700 " + fontPx + "px 'SF Pro Text', 'Inter', sans-serif"
                    ctx.textAlign = "left"
                    ctx.textBaseline = "middle"

                    const textW = measureTracked(ctx, pctStr, track)
                    const textY = bh / 2 + bh * 0.045

                    if (root.charging) {
                        const boltH = bh * (isThree ? 0.64 : 0.67)
                        const boltW = boltH * 0.64
                        const gap = bh * (isThree ? 0.03 : 0.05)
                        const totalW = textW + gap + boltW
                        const startX = (bw - totalW) / 2
                        fillTracked(ctx, pctStr, startX, textY, track)
                        drawAppleBolt(ctx, startX + textW + gap, (bh - boltH) / 2, boltW, boltH)
                    } else {
                        const startX = (bw - textW) / 2
                        fillTracked(ctx, pctStr, startX, textY, track)
                    }
                } else if (root.charging) {
                    const boltH = bh * 0.70
                    const boltW = boltH * 0.64
                    drawAppleBolt(ctx, (bw - boltW) / 2, (bh - boltH) / 2, boltW, boltH)
                }
            }

            Component.onCompleted: requestPaint()
        }
    }

    onPctIntChanged: _canvas.requestPaint()
    onChargingChanged: _canvas.requestPaint()
    onFgColorChanged: _canvas.requestPaint()
    onShowTextChanged: _canvas.requestPaint()
    onBodyW_pxChanged: _canvas.requestPaint()
    onBodyH_pxChanged: _canvas.requestPaint()

    MouseArea {
        anchors.fill: parent
        anchors.margins: -4
        cursorShape: Qt.PointingHandCursor
        onClicked: root.toggleBattery(root.mapToItem(null, root.width / 2, 0).x)
    }
}
