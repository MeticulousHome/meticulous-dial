// Full-screen thin-ring editor opened from `ManualSetupMenu` (Temp, Stop, Max press, Max flow).
// Modeled on ManualGauge + PourOverSetupEditorScreen: channel-colored thin outer ring, large clean
// monospace value, single plain bottom label (>= 18 px floor, zero slop), bubble click-through
// guard, and OLED sleep safety.
import QtQuick
import Dial
import "ManualSetup.js" as ManualSetup

Item {
    id: editor
    anchors.fill: parent
    property bool transitioning: false

    readonly property string key: ManualMode.pendingEditorKey || "temperature"
    property real draftValue: 0
    property bool awaitingPressDown: true

    readonly property bool isTemp: key === "temperature"
    readonly property bool isWeight: key === "weight"
    readonly property bool isMaxPressure: key === "max_pressure"
    readonly property bool isMaxFlow: key === "max_flow"
    readonly property bool weightOff: isWeight && ManualSetup.isWeightDisabled(draftValue)

    // Legacy Dial standard: all numerical editors use brandYellow (#F5C444) ring matching SettingNumerical/Gauge.
    readonly property color ringColor: Theme.brandYellow

    readonly property real maxValue: isTemp ? ManualSetup.MANUAL_TEMPERATURE_MAX
                                   : isWeight ? ManualSetup.MANUAL_WEIGHT_MAX
                                   : isMaxPressure ? ManualSetup.MANUAL_PRESSURE_LIMIT_MAX
                                   : ManualSetup.MANUAL_FLOW_LIMIT_MAX

    readonly property string unitText: isTemp ? "°C"
                                     : isWeight ? "g"
                                     : isMaxPressure ? "bar"
                                     : "ml/s"

    readonly property string bottomLabel: isTemp ? "Temperature"
                                        : isWeight ? "Weight Stop"
                                        : isMaxPressure ? "Max Pressure"
                                        : "Max Flow"

    readonly property real sweepRatio: {
        if (weightOff || maxValue <= 0) return 0
        return Math.max(0, Math.min(1, draftValue / maxValue))
    }

    // Test probes
    readonly property string dialProbe_manualEditorKey: key
    readonly property real dialProbe_manualEditorValue: draftValue

    function initDraft() {
        if (isTemp) draftValue = ManualMode.setupTemperature
        else if (isWeight) draftValue = ManualMode.setupFinalWeight
        else if (isMaxPressure) draftValue = ManualMode.setupMaxPressure
        else draftValue = ManualMode.setupMaxFlow
    }

    function returnToMenu() {
        ManualMode.pendingEditorKey = ""
        Nav.setScreen(Nav.prev || "manualSetup")
        Nav.setBubbleDisplay({ visible: true, component: "manualSetupMenu" })
    }

    function saveAndReturn() {
        if (isTemp) ManualMode.saveSetupPatch({ temperature: draftValue })
        else if (isWeight) ManualMode.saveSetupPatch({ finalWeight: draftValue })
        else if (isMaxPressure) ManualMode.saveSetupPatch({ maxPressure: draftValue })
        else if (isMaxFlow) ManualMode.saveSetupPatch({ maxFlow: draftValue })
        returnToMenu()
    }

    function step(direction) {
        if (isTemp) {
            draftValue = ManualSetup.nextTemperature(draftValue, direction)
        } else if (isWeight) {
            draftValue = ManualSetup.nextWeightWithOff(draftValue, direction)
        } else if (isMaxPressure) {
            draftValue = ManualSetup.nextMaxPressure(draftValue, direction)
        } else {
            draftValue = ManualSetup.nextMaxFlow(draftValue, direction)
        }
    }

    function checkIdleExit() {
        if (!Idle.isIdle) return
        ManualMode.pendingEditorKey = ""
        Nav.closeBubble()
        Nav.setScreen("profileHome")
    }

    Connections {
        target: Idle
        function onIsIdleChanged() { editor.checkIdleExit() }
    }

    Component.onCompleted: {
        checkIdleExit()
        initDraft()
    }

    GestureHandler {
        enabled: !editor.transitioning && !Nav.bubbleInterceptsGesture
        onPressDown: editor.awaitingPressDown = false
        onTurnLeft: editor.step("left")
        onTurnRight: editor.step("right")
        onLongEncoder: {
            if (editor.isWeight) editor.draftValue = ManualSetup.MANUAL_WEIGHT_DISABLED
        }
        onClick: {
            if (editor.awaitingPressDown) {
                editor.awaitingPressDown = false
                return
            }
            editor.saveAndReturn()
        }
        onDoubleClick: editor.returnToMenu()
    }

    // Pure black OLED canvas
    Rectangle {
        anchors.fill: parent
        color: Theme.black
    }

    // Thin Legacy Gauge-style 460px track + brandYellow (#F5C444) active arc
    Arc {
        anchors.centerIn: parent
        radius: 228
        lineWidth: 3.5
        color: "#4A4A4A"
        sweep: 1
    }
    Arc {
        anchors.centerIn: parent
        radius: 228
        lineWidth: 3.5
        color: editor.ringColor
        sweep: editor.sweepRatio
    }

    // Signature Legacy NavTitle hairline capsule (230 x 26, y = 58)
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 58
        width: 230
        height: 26
        radius: 13
        color: "transparent"
        border.color: Theme.pillBorder
        border.width: 1

        Text {
            anchors.centerIn: parent
            text: "MANUAL MODE"
            color: Theme.white
            font.family: Theme.fontMono
            font.weight: Font.Light
            font.pixelSize: 16
            font.letterSpacing: 3.0
        }
    }

    // Clean large numeric readout (no dimmed leading zeros)
    Row {
        visible: !editor.weightOff
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -4
        spacing: 8

        Text {
            id: valueText
            text: editor.draftValue.toFixed(1)
            color: Theme.white
            font.family: Theme.fontMono
            font.pixelSize: 104
            font.weight: Font.Light
            font.letterSpacing: -3
        }

        Text {
            anchors.baseline: valueText.baseline
            text: editor.unitText
            color: Theme.gray7
            font.family: Theme.fontMono
            font.pixelSize: 24
            font.weight: Font.Light
        }
    }

    // Weight stop `Off` state (snapped below 10.0 g)
    Text {
        visible: editor.weightOff
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -4
        text: "Off"
        color: Theme.brandYellow
        font.family: Theme.fontMono
        font.pixelSize: 96
        font.weight: Font.Light
    }

    // Single quiet bottom label matching NavTitle bottom position (y = 374, Cream 24px Light)
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 374
        text: editor.bottomLabel
        color: Theme.cream
        font.family: Theme.fontRegular
        font.pixelSize: 24
        font.weight: Font.Light
        font.letterSpacing: 0.5
    }
}
