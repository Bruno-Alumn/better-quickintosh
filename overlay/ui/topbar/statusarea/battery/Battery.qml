import QtQuick.Window
import Quickshell
import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower
import qs.services

// macOS 26 menu bar battery: translucent continuous-corner capsule, solid
// level fill, and the percentage + bolt.fill *knocked out* of the capsule
// (the menu bar shows through the glyphs, exactly like the real thing).
// All geometry was measured from a real MacBook menu bar capture and is
// laid out in physical pixels so fractional scales (1.2x, 1.5x) stay crisp.
Item {
    id: root
    visible: ShellConfig.options.topbar.batteryVisible && (showText || ShellConfig.options.topbar.batteryIconVisible)

    signal toggleBattery(int xPos)

    readonly property bool onBattery: UPower.onBattery
    readonly property real batPercentage: {
        const p = UPower.displayDevice.isLaptopBattery ? UPower.displayDevice.percentage : 1
        return isFinite(p) ? Math.max(0, Math.min(1, p)) : 1
    }
    readonly property int pctInt: Math.round(batPercentage * 100)
    readonly property bool charging: {
        const st = UPower.displayDevice.state
        if (onBattery) return st === 1
        if (st === 1) return true
        return st !== 2 && st !== 4 && st !== 5 && st !== 6 && batPercentage < 0.995
    }
    readonly property bool saving: ShellConfig.powerProfile === "power-saver"
    readonly property bool showText: ShellConfig.options.topbar.batteryTextVisible
    // The percentage alone, with "Show icon" off in Settings.
    readonly property bool textOnly: showText && !ShellConfig.options.topbar.batteryIconVisible
    // As text on a light bar these two are hard to read: there it takes the darker ones of macOS.
    readonly property color percentColor: levelColor === "" ? fgColor
        : fgColor.hslLightness > 0.5 ? levelColor : batPercentage <= 0.10 ? "#D70015" : "#C93400"
    readonly property string levelColor: charging ? "" : batPercentage <= 0.10 ? "#FF453A" : batPercentage <= 0.20 ? "#FF9F0A" : ""
    readonly property color fgColor: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null, "right")

    // ---- physical-pixel geometry (ratios measured from the real macOS icon) ----
    readonly property real dpr: {
        const scr = QsWindow.window ? QsWindow.window.screen : null
        const r = (scr && scr.devicePixelRatio) || Screen.devicePixelRatio || 1
        return Math.max(1, r)
    }
    // Capsule height == Wi-Fi glyph height == 1.26x the clock's digit height.
    readonly property int bodyH_px: Math.max(11, Math.round(11.5 * dpr))
    // Fixed capsule width (46:24 on macOS) - it never grows for "100".
    readonly property int bodyW_px: Math.round(bodyH_px * 1.917)
    readonly property int nubGap_px: Math.max(1, Math.round(bodyH_px * 0.075))
    readonly property real nubW_px: Math.max(1.5, bodyH_px * 0.105)
    readonly property int nubH_px: {
        let n = Math.max(3, Math.round(bodyH_px * 0.29))
        if ((n % 2) !== (bodyH_px % 2)) n -= 1
        return n
    }
    readonly property int totalW_px: bodyW_px + nubGap_px + Math.ceil(nubW_px)

    implicitWidth: textOnly ? _percent.implicitWidth : Math.ceil(totalW_px / dpr)
    implicitHeight: 16

    // Snap the drawing onto the physical pixel grid (anchors.centerIn and
    // fractional scales would otherwise put it on half pixels and blur it).
    property real _snapX: 0
    property real _snapY: 0
    function realign() {
        if (!root.visible) return
        const p = root.mapToItem(null, 0, 0)
        const wantX = (root.width - root.totalW_px / root.dpr) / 2
        const wantY = (root.height - root.bodyH_px / root.dpr) / 2
        root._snapX = Math.round((p.x + wantX) * root.dpr) / root.dpr - p.x
        root._snapY = Math.round((p.y + wantY) * root.dpr) / root.dpr - p.y
    }
    onXChanged: Qt.callLater(realign)
    onYChanged: Qt.callLater(realign)
    onWidthChanged: Qt.callLater(realign)
    onHeightChanged: Qt.callLater(realign)
    onVisibleChanged: Qt.callLater(realign)
    onDprChanged: { Qt.callLater(realign); _canvas.requestPaint() }
    // Follow every ancestor: the clock changing width moves the whole status area
    // while this item's own parent stays put.
    readonly property real sceneX: { let v = 0; for (let p = root; p; p = p.parent) v += p.x; return v }
    readonly property real sceneY: { let v = 0; for (let p = root; p; p = p.parent) v += p.y; return v }
    onSceneXChanged: Qt.callLater(realign)
    onSceneYChanged: Qt.callLater(realign)
    Timer { interval: 400; running: true; repeat: false; onTriggered: root.realign() }

    Text {
        id: _percent
        visible: root.textOnly
        anchors.centerIn: parent
        text: root.pctInt + "%"
        color: root.percentColor
        font.family: "SF Pro Text"
        font.pixelSize: 13
        font.weight: Font.Medium
        font.letterSpacing: -0.15
        font.hintingPreference: Font.PreferNoHinting
        renderType: Text.NativeRendering
    }

    Canvas {
        id: _canvas
        visible: !root.textOnly
        x: root._snapX
        y: root._snapY
        width: root.totalW_px / root.dpr
        height: root.bodyH_px / root.dpr
        antialiasing: true
        renderTarget: Canvas.Image
        renderStrategy: Canvas.Immediate

        // SF Pro Text Semibold digit metrics (units per em 2048):
        // [advance, inkMinX, inkMaxX]
        readonly property var digitMetrics: ({
            "0": [1361, 131, 1231], "1": [1012, 128, 762],  "2": [1288, 137, 1153],
            "3": [1339, 130, 1212], "4": [1375, 111, 1258], "5": [1325, 158, 1203],
            "6": [1365, 126, 1238], "7": [1212, 97, 1101],  "8": [1380, 127, 1253],
            "9": [1365, 127, 1239]
        })

        // Continuous-curvature (squircle) capsule. ax/ay are the corner extents.
        function capsulePath(ctx, w, h) {
            const ax = Math.min(w / 2, h * 0.46)
            const ay = h * 0.37
            const k = 0.73
            ctx.beginPath()
            ctx.moveTo(ax, 0)
            ctx.lineTo(w - ax, 0)
            ctx.bezierCurveTo(w - ax * (1 - k), 0, w, ay * (1 - k), w, ay)
            ctx.lineTo(w, h - ay)
            ctx.bezierCurveTo(w, h - ay * (1 - k), w - ax * (1 - k), h, w - ax, h)
            ctx.lineTo(ax, h)
            ctx.bezierCurveTo(ax * (1 - k), h, 0, h - ay * (1 - k), 0, h - ay)
            ctx.lineTo(0, ay)
            ctx.bezierCurveTo(0, ay * (1 - k), ax * (1 - k), 0, ax, 0)
            ctx.closePath()
        }

        // SF Symbol "bolt.fill", traced from the real symbol rendered by AppKit.
        // Coordinates are in units of the glyph's ink height, relative to the
        // ink bounding box (ink width = 0.645 of its height).
        function boltPath(ctx, x, y, h) {
            const P = [[0.541, -0.126], [-0.046, 0.596], [0.285, 0.596],
                       [0.079, 1.148], [0.680, 0.411], [0.353, 0.411]]
            const R = [0.034, 0.036, 0.004, 0.034, 0.034, 0.004]
            const px = i => x + P[(i + 6) % 6][0] * h
            const py = i => y + P[(i + 6) % 6][1] * h
            ctx.beginPath()
            ctx.moveTo((px(5) + px(0)) / 2, (py(5) + py(0)) / 2)
            for (let i = 0; i < 6; i++)
                ctx.arcTo(px(i), py(i), px(i + 1), py(i + 1), R[i] * h)
            ctx.closePath()
        }

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)
            // Draw in physical pixels.
            ctx.scale(1 / root.dpr, 1 / root.dpr)

            const H = root.bodyH_px
            const W = root.bodyW_px
            const pct = root.batPercentage
            const fg = root.fgColor
            const rgba = a => "rgba(" + Math.round(fg.r * 255) + "," + Math.round(fg.g * 255) + ","
                                      + Math.round(fg.b * 255) + "," + a + ")"
            const lowColor = root.levelColor || (!root.charging && root.saving ? "#FFCC00" : "")

            // 1. Translucent capsule (the "empty" part of the battery).
            capsulePath(ctx, W, H)
            ctx.fillStyle = rgba(0.45)
            ctx.fill()

            // 2. Terminal nub: small, translucent, right side rounded.
            const nx = W + root.nubGap_px
            const nw = root.nubW_px
            const nh = root.nubH_px
            const ny = (H - nh) / 2
            ctx.beginPath()
            ctx.moveTo(nx, ny)
            ctx.lineTo(nx + nw * 0.2, ny)
            ctx.bezierCurveTo(nx + nw, ny, nx + nw, ny + nh * 0.12, nx + nw, ny + nh * 0.42)
            ctx.lineTo(nx + nw, ny + nh * 0.58)
            ctx.bezierCurveTo(nx + nw, ny + nh * 0.88, nx + nw, ny + nh, nx + nw * 0.2, ny + nh)
            ctx.lineTo(nx, ny + nh)
            ctx.closePath()
            ctx.fillStyle = rgba(0.6)
            ctx.fill()

            // 3. Level fill: solid, straight vertical edge, clipped to the capsule.
            if (pct > 0.005) {
                ctx.save()
                capsulePath(ctx, W, H)
                ctx.clip()
                ctx.fillStyle = lowColor !== "" ? lowColor : rgba(1.0)
                ctx.fillRect(0, 0, pct * W, H)
                ctx.restore()
            }

            // 4. Knock the percentage and bolt out of the capsule.
            const wantText = root.showText
            const wantBolt = root.charging
            if (!wantText && !wantBolt) return

            const capH = H * 0.625                 // digit height = 15/24 of the capsule
            const em = capH * 2048 / 1443          // SF Pro cap height is 1443/2048 em
            const unit = em / 2048
            const track = -H * 0.02
            const boltH = H * 0.667
            const boltW = boltH * 0.645
            const gap = H * 0.085
            const str = wantText ? String(root.pctInt) : ""

            // Ink extents of the digits at natural size.
            let pen = 0, inkL = 0, inkR = 0
            const pens = []
            for (let i = 0; i < str.length; i++) {
                const m = digitMetrics[str[i]]
                pens.push(pen)
                if (i === 0) inkL = m[1] * unit
                inkR = pen + m[2] * unit
                pen += m[0] * unit + track
            }
            const textInk = str.length ? inkR - inkL : 0
            const groupW = textInk + (wantText && wantBolt ? gap : 0) + (wantBolt ? boltW : 0)

            // Fit inside the fixed capsule (only "100"+bolt needs shrinking).
            const avail = W - H * 0.26
            const s = Math.min(1, avail / groupW)
            const cy = H * 0.48                     // optical centre of the glyph row
            const gx = (W - groupW * s) / 2 + H * 0.02

            ctx.save()
            ctx.globalCompositeOperation = "destination-out"
            ctx.fillStyle = "rgba(0,0,0,1)"
            ctx.translate(gx, cy)
            ctx.scale(s, s)
            // Group-local coordinates: x from 0, y relative to the optical centre.
            const baseline = H * 0.792 - cy
            if (str.length) {
                ctx.font = "600 64px 'SF Pro Text', 'SF Pro Display', 'Inter', sans-serif"
                ctx.textAlign = "left"
                ctx.textBaseline = "alphabetic"
                for (let i = 0; i < str.length; i++) {
                    ctx.save()
                    ctx.translate(pens[i] - inkL, baseline)
                    ctx.scale(em / 64, em / 64)
                    ctx.fillText(str[i], 0, 0)
                    ctx.restore()
                }
            }
            if (wantBolt) {
                const bx = str.length ? textInk + gap : 0
                boltPath(ctx, bx, -boltH / 2 + (H * 0.5 - cy), boltH)
                ctx.fill()
            }
            ctx.restore()
        }

        Component.onCompleted: requestPaint()
    }

    onPctIntChanged: _canvas.requestPaint()
    onChargingChanged: _canvas.requestPaint()
    onSavingChanged: _canvas.requestPaint()
    onFgColorChanged: _canvas.requestPaint()
    onShowTextChanged: _canvas.requestPaint()
    onTextOnlyChanged: { _canvas.requestPaint(); Qt.callLater(realign) }
    onBodyW_pxChanged: _canvas.requestPaint()
    onBodyH_pxChanged: _canvas.requestPaint()

    MouseArea {
        anchors.fill: parent
        anchors.margins: -4
        cursorShape: Qt.PointingHandCursor
        onClicked: root.toggleBattery(root.mapToItem(null, root.width / 2, 0).x)
    }
}
