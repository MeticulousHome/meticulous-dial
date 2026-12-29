// Minimal 1-stroke OLED vector glyphs for Pour Over V2 (480x480 circular display).
// Pure black background, warm cream (#E0DCD0) vessel strokes, light-roast honey-gold
// (#D8A148 / #F2CB7C) coffee fill, mint (#7BEEBF) detected dripper, amber (#FDC352) lift cue.
// Zero text inside so the >= 18px Dial typography floor is always preserved.
import QtQuick

Item {
    id: glyph
    width: 96
    height: 58

    // "setup" | "detected" | "lift_brewer" | "place_full_cup" | "yield_cup"
    property string mode: "setup"
    property bool animated: true

    // Smooth 0..1 animation phase; only ticks when visible and animated.
    property real phase: 0

    readonly property bool _animActive: visible && animated && (mode === "setup" || mode === "lift_brewer" || mode === "place_full_cup")

    SequentialAnimation on phase {
        running: glyph._animActive
        loops: Animation.Infinite
        NumberAnimation { from: 0; to: 1; duration: 1150; easing.type: Easing.InOutSine }
        NumberAnimation { from: 1; to: 0; duration: 1150; easing.type: Easing.InOutSine }
    }

    onPhaseChanged: canvas.requestPaint()
    onModeChanged: {
        phase = 0
        canvas.requestPaint()
    }
    onVisibleChanged: {
        if (visible) canvas.requestPaint()
    }

    Canvas {
        id: canvas
        anchors.fill: parent
        renderStrategy: Canvas.Cooperative

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.lineCap = "round"
            ctx.lineJoin = "round"

            const w = width
            const h = height
            const cx = w / 2
            const scaleY = h - 4

            // Palette: Meticulous warm cream, honey-gold light-roast coffee, mint detect, amber lift.
            const CREAM = "#E0DCD0"
            const SCALE_LINE = "#5D5D5D"
            const COFFEE_FILL = "#D8A148"
            const COFFEE_TOP = "#F2CB7C"
            const MINT = "#7BEEBF"
            const AMBER = "#FDC352"

            function drawScalePlatter() {
                ctx.strokeStyle = SCALE_LINE
                ctx.lineWidth = 2
                ctx.beginPath()
                ctx.moveTo(cx - 32, scaleY)
                ctx.lineTo(cx + 32, scaleY)
                ctx.stroke()
            }

            function drawVessel(bottomY, withCoffee) {
                const vesselH = 20
                const topY = bottomY - vesselH
                const rimHalfW = 14
                const baseHalfW = 18

                if (withCoffee) {
                    const liqTopY = topY + 6
                    const liqHalfW = rimHalfW + (baseHalfW - rimHalfW) * (6 / vesselH) - 1.5
                    ctx.fillStyle = COFFEE_FILL
                    ctx.beginPath()
                    ctx.moveTo(cx - liqHalfW, liqTopY)
                    ctx.lineTo(cx + liqHalfW, liqTopY)
                    ctx.lineTo(cx + baseHalfW - 2, bottomY - 2)
                    ctx.lineTo(cx - baseHalfW + 2, bottomY - 2)
                    ctx.closePath()
                    ctx.fill()

                    // Warm honey-gold liquid meniscus highlight
                    ctx.strokeStyle = COFFEE_TOP
                    ctx.lineWidth = 1.6
                    ctx.beginPath()
                    ctx.moveTo(cx - liqHalfW + 1, liqTopY)
                    ctx.lineTo(cx + liqHalfW - 1, liqTopY)
                    ctx.stroke()
                }

                // Vessel silhouette (1-stroke rounded carafe/cup)
                ctx.strokeStyle = CREAM
                ctx.lineWidth = 2
                ctx.beginPath()
                ctx.moveTo(cx - rimHalfW, topY)
                ctx.lineTo(cx - baseHalfW, bottomY - 3)
                ctx.quadraticCurveTo(cx - baseHalfW, bottomY, cx - baseHalfW + 3, bottomY)
                ctx.lineTo(cx + baseHalfW - 3, bottomY)
                ctx.quadraticCurveTo(cx + baseHalfW, bottomY, cx + baseHalfW, bottomY - 3)
                ctx.lineTo(cx + rimHalfW, topY)
                ctx.stroke()

                // Rim lip
                ctx.beginPath()
                ctx.moveTo(cx - rimHalfW - 2, topY)
                ctx.lineTo(cx + rimHalfW + 2, topY)
                ctx.stroke()

                // Minimal handle on right side
                ctx.beginPath()
                ctx.moveTo(cx + rimHalfW + 2, topY + 4)
                ctx.quadraticCurveTo(cx + baseHalfW + 8, topY + 7, cx + baseHalfW + 2, bottomY - 5)
                ctx.stroke()
            }

            function drawDripper(seatY, strokeColor) {
                const topY = seatY - 13
                ctx.strokeStyle = strokeColor
                ctx.lineWidth = 2
                ctx.beginPath()
                ctx.moveTo(cx - 15, topY)
                ctx.lineTo(cx - 5, seatY)
                ctx.lineTo(cx + 5, seatY)
                ctx.lineTo(cx + 15, topY)
                ctx.closePath()
                ctx.stroke()

                // Dripper base ring
                ctx.beginPath()
                ctx.moveTo(cx - 12, seatY)
                ctx.lineTo(cx + 12, seatY)
                ctx.stroke()
            }

            function drawChevron(x, y, up, color) {
                const dir = up ? 1 : -1
                ctx.strokeStyle = color
                ctx.lineWidth = 2
                ctx.beginPath()
                ctx.moveTo(x - 4, y + 3 * dir)
                ctx.lineTo(x, y - 1 * dir)
                ctx.lineTo(x + 4, y + 3 * dir)
                ctx.stroke()
            }

            drawScalePlatter()

            if (glyph.mode === "setup") {
                const vesselBottom = scaleY - 3
                const vesselTop = vesselBottom - 20
                const dropOffset = (1 - glyph.phase) * 5
                drawVessel(vesselBottom, false)
                drawDripper(vesselTop - 2 - dropOffset, CREAM)
            } else if (glyph.mode === "detected") {
                const vesselBottom = scaleY - 3
                const vesselTop = vesselBottom - 20
                drawVessel(vesselBottom, false)
                drawDripper(vesselTop - 1, MINT)
                // Crisp mint checkmark to right of dripper
                ctx.strokeStyle = MINT
                ctx.lineWidth = 2.2
                ctx.beginPath()
                ctx.moveTo(cx + 21, vesselTop - 8)
                ctx.lineTo(cx + 25, vesselTop - 4)
                ctx.lineTo(cx + 32, vesselTop - 12)
                ctx.stroke()
            } else if (glyph.mode === "lift_brewer") {
                const vesselBottom = scaleY - 3
                const vesselTop = vesselBottom - 20
                const liftOffset = 2 + glyph.phase * 6
                drawVessel(vesselBottom, true)
                drawDripper(vesselTop - liftOffset, AMBER)
                drawChevron(cx + 25, vesselTop - liftOffset - 4, true, AMBER)
            } else if (glyph.mode === "place_full_cup") {
                const hoverOffset = (1 - glyph.phase) * 7
                const vesselBottom = scaleY - 3 - hoverOffset
                drawVessel(vesselBottom, true)
                drawChevron(cx + 26, scaleY - 17 + glyph.phase * 4, false, COFFEE_TOP)
            } else {
                // "yield_cup"
                const vesselBottom = scaleY - 3
                drawVessel(vesselBottom, true)
            }
        }
    }
}
