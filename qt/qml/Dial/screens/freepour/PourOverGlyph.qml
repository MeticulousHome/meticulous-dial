// Minimal 1-stroke OLED vector glyphs for Pour Over V2 (480x480 circular display).
// Pure black background, warm cream (#E0DCD0) vessel strokes, light-roast honey-gold
// (#D8A148 / #F2CB7C) coffee fill, mint (#7BEEBF) detected dripper, amber (#FDC352) lift cue.
// Drawn strictly with scene-graph PlotLine meshes + Rectangles (never Qt Quick Canvas, whose
// Cooperative FBO texture path can SIGSEGV on Qt 6.4 eglfs_kms and costs ~10ms/frame on CPU).
// Zero text inside so the >= 18px Dial typography floor is always preserved.
import QtQuick
import Dial.Native

Item {
    id: glyph
    width: 96
    height: 58

    // "setup" | "detected" | "lift_brewer" | "place_full_cup" | "yield_cup"
    property string mode: "setup"
    property bool animated: true

    // Smooth 0..1 animation phase; only ticks when visible and animated.
    // Drives pure GPU transform offsets (zero vertex re-uploads or CPU repaints per frame).
    property real phase: 0

    readonly property bool _animActive: visible && animated && (mode === "setup" || mode === "lift_brewer" || mode === "place_full_cup")
    readonly property bool _showDripper: mode === "setup" || mode === "detected" || mode === "lift_brewer"
    readonly property bool _withCoffee: mode === "lift_brewer" || mode === "place_full_cup" || mode === "yield_cup"
    readonly property real _scaleY: height - 4
    readonly property real _vesselBottom: _scaleY - 3
    readonly property real _vesselTop: _vesselBottom - 20
    readonly property real _vesselOffsetY: mode === "place_full_cup" ? -((1 - phase) * 7) : 0
    readonly property real _dripperSeatY: mode === "setup"
        ? (_vesselTop - 2 - (1 - phase) * 5)
        : mode === "lift_brewer"
            ? (_vesselTop - (2 + phase * 6))
            : (_vesselTop - 1)
    readonly property color _dripperColor: mode === "detected"
        ? "#7BEEBF"
        : mode === "lift_brewer"
            ? "#FDC352"
            : "#E0DCD0"

    SequentialAnimation on phase {
        running: glyph._animActive
        loops: Animation.Infinite
        NumberAnimation { from: 0; to: 1; duration: 1150; easing.type: Easing.InOutSine }
        NumberAnimation { from: 1; to: 0; duration: 1150; easing.type: Easing.InOutSine }
    }

    onModeChanged: phase = 0

    // Scale platter line
    Rectangle {
        x: Math.round(glyph.width / 2 - 32)
        y: Math.round(glyph._scaleY - 1)
        width: 64
        height: 2
        radius: 1
        color: "#5D5D5D"
    }

    // Carafe / cup vessel (y-translated cleanly during place_full_cup)
    Item {
        id: vesselGroup
        x: Math.round(glyph.width / 2 - 48)
        y: Math.round(glyph._vesselTop + glyph._vesselOffsetY)
        width: 96
        height: 22

        // Honey-gold coffee fill trapezoid (#D8A148) + warm meniscus highlight (#F2CB7C)
        PlotLine {
            visible: glyph._withCoffee
            anchors.fill: parent
            xMin: 0; xMax: 96
            yMin: 0; yMax: 22
            color: "#D8A148"
            fillColor: "#D8A148"
            lineWidth: 1.5
            points: [
                { x: 32, y: 2 },
                { x: 34.5, y: 14 },
                { x: 61.5, y: 14 },
                { x: 64, y: 2 }
            ]
        }

        Rectangle {
            visible: glyph._withCoffee
            x: 34
            y: 7
            width: 28
            height: 2
            radius: 1
            color: "#F2CB7C"
        }

        // Vessel silhouette (1-stroke rounded carafe/cup)
        PlotLine {
            anchors.fill: parent
            xMin: 0; xMax: 96
            yMin: 0; yMax: 22
            color: "#E0DCD0"
            lineWidth: 2
            points: [
                { x: 34, y: 21 },
                { x: 30, y: 4 },
                { x: 32, y: 1.5 },
                { x: 64, y: 1.5 },
                { x: 66, y: 4 },
                { x: 62, y: 21 }
            ]
        }

        // Vessel rim lip
        Rectangle {
            x: 32
            y: 0
            width: 32
            height: 2
            radius: 1
            color: "#E0DCD0"
        }

        // Minimal handle on right side
        PlotLine {
            anchors.fill: parent
            xMin: 0; xMax: 96
            yMin: 0; yMax: 22
            color: "#E0DCD0"
            lineWidth: 2
            points: [
                { x: 64, y: 17 },
                { x: 69, y: 14.5 },
                { x: 69.5, y: 10 },
                { x: 66, y: 6 }
            ]
        }
    }

    // Dripper cone + base ring (y-translated cleanly during setup / lift_brewer)
    Item {
        id: dripperGroup
        visible: glyph._showDripper
        x: Math.round(glyph.width / 2 - 48)
        y: Math.round(glyph._dripperSeatY - 14)
        width: 96
        height: 16

        PlotLine {
            anchors.fill: parent
            xMin: 0; xMax: 96
            yMin: 0; yMax: 16
            color: glyph._dripperColor
            lineWidth: 2
            points: [
                { x: 33, y: 15 },
                { x: 43, y: 2 },
                { x: 53, y: 2 },
                { x: 63, y: 15 },
                { x: 33, y: 15 }
            ]
        }

        Rectangle {
            x: 36
            y: 13
            width: 24
            height: 2
            radius: 1
            color: glyph._dripperColor
        }
    }

    // Mint checkmark when brewer is auto-detected
    PlotLine {
        visible: glyph.mode === "detected"
        x: Math.round(glyph.width / 2 - 48)
        y: Math.round(glyph._vesselTop - 16)
        width: 96
        height: 16
        xMin: 0; xMax: 96
        yMin: 0; yMax: 16
        color: "#7BEEBF"
        lineWidth: 2.2
        points: [
            { x: 69, y: 8 },
            { x: 73, y: 4 },
            { x: 80, y: 12 }
        ]
    }

    // Upward lift chevron for lift_brewer
    PlotLine {
        visible: glyph.mode === "lift_brewer"
        x: Math.round(glyph.width / 2 - 48)
        y: Math.round(glyph._dripperSeatY - 12)
        width: 96
        height: 12
        xMin: 0; xMax: 96
        yMin: 0; yMax: 12
        color: "#FDC352"
        lineWidth: 2
        points: [
            { x: 69, y: 4 },
            { x: 73, y: 8 },
            { x: 77, y: 4 }
        ]
    }

    // Downward placement chevron for place_full_cup
    PlotLine {
        visible: glyph.mode === "place_full_cup"
        x: Math.round(glyph.width / 2 - 48)
        y: Math.round(glyph._scaleY - 22 + glyph.phase * 4)
        width: 96
        height: 12
        xMin: 0; xMax: 96
        yMin: 0; yMax: 12
        color: "#F2CB7C"
        lineWidth: 2
        points: [
            { x: 70, y: 8 },
            { x: 74, y: 4 },
            { x: 78, y: 8 }
        ]
    }
}
