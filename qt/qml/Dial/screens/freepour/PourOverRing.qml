// Outer 300-degree progress ring (Refined Approach A): hardware-accelerated Arc shader + crisp radial
// stop/ratio notches only (zero perimeter text so every label stays inside the 480x480 safe core).
import QtQuick
import Dial
import "DialRingGeometry.js" as Geo

Item {
    id: ring
    width: 480
    height: 480

    property real progressFraction: 0
    property var notches: []
    property color trackColor: "#24282b"
    property color progressColor: Geo.WATER_BLUE
    property color activeNotchColor: "#f59e0b"
    property color passedNotchColor: Geo.WATER_BLUE
    property color upcomingNotchColor: Theme.gray9
    property real ringRadius: 222
    property real trackWidth: 10

    readonly property real fullSweep: Geo.RING_SWEEP_DEG / 360

    // Background 300-degree track (7 o'clock clockwise around top to 5 o'clock)
    Arc {
        anchors.centerIn: parent
        radius: ring.ringRadius
        lineWidth: ring.trackWidth
        color: ring.trackColor
        startAngle: Geo.RING_START_ANGLE_DEG
        sweep: ring.fullSweep
    }

    // Active progress arc
    Arc {
        anchors.centerIn: parent
        radius: ring.ringRadius
        lineWidth: ring.trackWidth
        color: ring.progressColor
        startAngle: Geo.RING_START_ANGLE_DEG
        sweep: ring.fullSweep * Math.min(1, Math.max(0, ring.progressFraction))
    }

    // Radial notches only — zero perimeter text
    Repeater {
        model: ring.notches || []
        Item {
            required property var modelData
            width: 480
            height: 480
            // Arc.startAngle 0 is 6 o'clock (bottom), increasing clockwise.
            // A rectangle centered at (240, 240 + ringRadius) sits at 6 o'clock; rotating by angleDeg places it cleanly.
            rotation: modelData.angleDeg
            Rectangle {
                readonly property bool isActive: !!parent.modelData.active
                readonly property bool isPassed: !!parent.modelData.passed
                width: isActive ? 5 : 3
                height: isActive ? 22 : 16
                radius: width / 2
                x: 240 - width / 2
                y: 240 + ring.ringRadius - height / 2
                color: isActive ? ring.activeNotchColor
                     : isPassed ? ring.passedNotchColor
                     : ring.upcomingNotchColor
            }
        }
    }
}
