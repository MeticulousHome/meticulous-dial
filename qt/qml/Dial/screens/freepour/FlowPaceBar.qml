// Unified Flow Number + Horizontal Pace Bar (Refined Approach A): sits directly below the hero weight.
// Guided mode displays a green target pace band + live needle; Free Pour shows a neutral live flow bar.
// All text honors the >= 18px readability floor on the 480x480 OLED.
import QtQuick
import Dial
import "DialRingGeometry.js" as Geo

Item {
    id: pace
    width: 320
    height: 62

    property real flowGps: 0
    property var activeTarget: null
    property color highlightColor: Geo.WATER_BLUE
    property color highlightTint: "#0c2d42"

    readonly property var bar: Geo.computeFlowBarState(flowGps, activeTarget)
    readonly property color paceColor: bar.paceState === "in_zone" ? highlightColor
                                     : bar.paceState === "slow" ? "#fbbf24"
                                     : bar.paceState === "fast" ? "#f43f5e"
                                     : highlightColor

    Row {
        id: readoutRow
        anchors.horizontalCenter: parent.horizontalCenter
        y: 0
        spacing: 12

        Text {
            text: pace.bar.flowText
            color: pace.paceColor
            font.family: Theme.fontMono
            font.pixelSize: 24
            font.weight: Font.DemiBold
        }

        Text {
            visible: pace.bar.hasTarget && pace.bar.rangeText.length > 0
            anchors.verticalCenter: parent.verticalCenter
            text: "TARGET " + pace.bar.rangeText
            color: Theme.gray7
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
        }
    }

    // Horizontal pace bar track directly beneath the readout
    Rectangle {
        id: track
        anchors.horizontalCenter: parent.horizontalCenter
        y: 36
        width: 280
        height: 16
        radius: 8
        color: "#1e2428"
        border.color: Theme.pillBorder
        border.width: 1

        // Guided target zone band
        Rectangle {
            visible: pace.bar.hasTarget
            x: Math.round(track.width * pace.bar.targetMinFraction)
            y: 1
            width: Math.max(14, Math.round(track.width * (pace.bar.targetMaxFraction - pace.bar.targetMinFraction)))
            height: track.height - 2
            radius: 6
            color: pace.highlightTint
            border.color: pace.highlightColor
            border.width: 1
        }

        // Live fill in Free Pour mode using user highlight color
        Rectangle {
            visible: !pace.bar.hasTarget
            x: 1
            y: 1
            width: Math.max(0, Math.round((track.width - 2) * pace.bar.valueFraction))
            height: track.height - 2
            radius: 6
            color: pace.highlightColor
        }

        // Crisp live needle / indicator dot
        Rectangle {
            width: 12
            height: 22
            radius: 6
            x: Math.max(0, Math.min(track.width - width, Math.round(track.width * pace.bar.valueFraction) - width / 2))
            y: (track.height - height) / 2
            color: pace.paceColor
            border.color: "#090b0c"
            border.width: 2
        }
    }
}
