// The barometer (src/components/Barometer): the screen of a running shot.
// - Standard espresso profiles keep the classic 300° ring (0..21 bar), yellow needle, and 4-cell grid.
// - Manual Mode V2 (Variation 2: Pure Spatial Lock) renders a calm, dedicated dual-channel instrument:
//     * Outer 300° ring + top slot: ALWAYS Pressure (Green #4ADE80, 0..maxPressure)
//     * Middle horizontal flow bar: ALWAYS Flow (Blue #78D6FF, 0..maxFlow)
//     * Bottom row: quiet red recording dot + elapsed time + weight/stop
//   Clicking switches active control in-place by scale, brightness, and moving the target/comet
//   between the outer Pressure ring and the middle Flow bar — zero spatial jumping, >= 18 px floor.
import QtQuick
import Dial
import "BrewLogic.js" as Logic
import "BarometerLogic.js" as Geo
import "../manual/ManualSetup.js" as ManualSetup

Item {
    id: barometer
    anchors.fill: parent
    property bool transitioning: false

    // The socket "action" events this screen sent (a test probe).
    property var sentActions: []
    readonly property var dialProbe_sent: sentActions
    function send(name) {
        sentActions = sentActions.concat([name])
        Backend.action(name)
    }
    property real maxValue: 21

    // ---- manual brew (useManualBrew + useManualTarget)
    readonly property bool isManualBrew: ManualMode.isManualBrew
    readonly property string activeControl: ManualMode.activeControl
    readonly property var streamedTarget: ManualMode.streamedTarget
    readonly property real manualMaxPressure: ManualMode.liveMaxPressure
    readonly property real manualMaxFlow: ManualMode.liveMaxFlow
    readonly property real manualFinalWeight: ManualMode.liveFinalWeight
    readonly property bool manualPressureActive: isManualBrew && activeControl === "pressure"
    readonly property bool manualFlowActive: isManualBrew && activeControl === "flow"
    readonly property real activeMaxLimit: manualFlowActive ? manualMaxFlow : manualMaxPressure
    readonly property int activeMaxTenths: Geo.toTenths(activeMaxLimit)

    property int tenths: 0
    property var trail: null
    property var history: []

    readonly property bool flowRing: isManualBrew && activeControl === "flow"
    readonly property real ringValue: isManualBrew ? Stats.sensors.p : Stats.sensors.p
    readonly property string ringUnit: flowRing ? "ml/s" : "bar"
    readonly property bool showTarget: isManualBrew && activeControl !== ""
    readonly property color targetColor: Constants.MANUAL_TARGET_COLORS[activeControl] || "white"
    readonly property color pressureColor: Constants.MANUAL_TARGET_COLORS.pressure
    readonly property color flowColor: Constants.MANUAL_TARGET_COLORS.flow

    // Test probes
    readonly property string dialProbe_ringValue: Logic.formatStatValue(flowRing ? Stats.sensors.f : Stats.sensors.p, 1)
    readonly property real dialProbe_needleDeg: isManualBrew ? manualPressureNeedleDeg : needleDeg
    readonly property int dialProbe_targetTenths: tenths
    readonly property bool dialProbe_targetShown: showTarget
    readonly property bool dialProbe_trail: trail !== null
    readonly property bool dialProbe_flowRing: flowRing
    readonly property real dialProbe_maxPressure: manualMaxPressure
    readonly property real dialProbe_maxFlow: manualMaxFlow

    // Seed on entering a manual brew or switching control, drop everything on leaving one.
    function seedEffect() {
        trailLoop.running = false
        history = []
        trail = null
        const target = streamedTarget === undefined || streamedTarget === null ? 0 : streamedTarget
        tenths = isManualBrew ? Geo.clampTenths(Geo.toTenths(target), activeMaxTenths) : 0
    }
    // Follow the streamed setpoint.
    function streamEffect() {
        if (!isManualBrew || typeof streamedTarget !== "number") return
        const next = Geo.clampTenths(Geo.toTenths(streamedTarget), activeMaxTenths)
        if (next === tenths) return
        history = Geo.pushSample(history, next, Date.now())
        tenths = next
        trailLoop.running = true
    }
    onIsManualBrewChanged: { seedEffect(); streamEffect() }
    onActiveControlChanged: seedEffect()
    onStreamedTargetChanged: streamEffect()
    onActiveMaxTenthsChanged: {
        if (isManualBrew) tenths = Geo.clampTenths(tenths, activeMaxTenths)
    }

    // requestAnimationFrame loop while there is a trail.
    FrameAnimation {
        id: trailLoop
        running: false
        onTriggered: {
            const next = Geo.computeTrail(barometer.history, Date.now())
            barometer.trail = next
            if (!next) running = false
        }
    }

    // ---- the screen's effects
    function idleEffect() {
        if (Stats.name === "idle" && !Stats.waitingForActionAlreadySent && !Notifications.hasNotifications) Nav.setScreen("profileHome")
    }
    function waitingEffect() {
        if (Stats.name !== "idle") Stats.setWaitingForAction(false)
    }
    Connections {
        target: Stats
        function onNameChanged() { barometer.idleEffect(); barometer.waitingEffect() }
        function onWaitingForActionAlreadySentChanged() { barometer.idleEffect() }
    }
    Component.onCompleted: {
        idleEffect()
        waitingEffect()
        seedEffect()
        streamEffect()
    }

    function brewDoubleClick() {
        const decision = Logic.decideDoubleClick({ name: Stats.name, extracting: Stats.extracting }, { allowFinish: true })
        console.log("doubleClick decision", JSON.stringify({ screen: Nav.screen, decision: decision, name: Stats.name, extracting: Stats.extracting }))
        if (decision) send(decision)
    }
    // The click that switches control and the long press that ends a manual shot are the machine's own.
    GestureHandler {
        enabled: !Nav.bubbleInterceptsGesture
        onDoubleClick: barometer.brewDoubleClick()
    }

    // =========================================================================
    // STANDARD ESPRESSO BAROMETER (unchanged when !isManualBrew)
    // =========================================================================
    readonly property int contentX: 95
    readonly property color cream: "#e0dcd0"
    readonly property color labelGray: "#808080"
    function capitalizeFirst(s) { return s.length ? s.charAt(0).toUpperCase() + s.slice(1) : s }

    readonly property real needleDeg: {
        const a = Math.round(Geo.toDeg(Geo.valueToAngleRad(Stats.sensors.p, 0, maxValue)))
        return isNaN(a) ? 0 : a
    }

    Item {
        id: standardView
        anchors.fill: parent
        visible: !barometer.isManualBrew

        Text {
            x: barometer.contentX
            y: 120
            width: 290
            height: 14
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: "Pressure"
            color: barometer.labelGray
            font.family: Theme.fontRegular
            font.pixelSize: 14
            font.letterSpacing: 1.125
        }

        Text {
            id: bigValue
            x: barometer.contentX + (290 - (implicitWidth - 1)) / 2
            y: 141
            height: 50
            verticalAlignment: Text.AlignVCenter
            text: Logic.formatStatValue(Stats.sensors.p, 1)
            color: barometer.cream
            font.family: Theme.fontMono
            font.pixelSize: 50
            font.letterSpacing: -1.5
        }
        Text {
            x: bigValue.x + bigValue.implicitWidth + 8
            y: 144
            height: 11
            verticalAlignment: Text.AlignVCenter
            text: "bar"
            color: barometer.labelGray
            font.family: Theme.fontRegular
            font.pixelSize: 11
            font.letterSpacing: 1.125
        }

        readonly property int gridY: 205
        readonly property var cells: [
            { label: "Time", value: Logic.formatStatValue(Stats.profileTime, 1, 1000), unit: "sec" },
            { label: "Flow", value: Logic.formatStatValue(Stats.sensors.f, 1), unit: "ml/s" },
            { label: "Weight", value: Logic.formatStatValue(Stats.sensors.w, 1), unit: "gr" },
            { label: "Grav. Flow", value: Logic.formatStatValue(Stats.sensors.g, 1), unit: "g/s" }
        ]
        Repeater {
            model: 4
            delegate: Item {
                id: cell
                required property int index
                readonly property var cellData: standardView.cells[index]
                x: barometer.contentX + (index % 2) * 170
                y: standardView.gridY + Math.floor(index / 2) * 80
                width: 120
                height: 47
                Text {
                    width: 120
                    height: 14
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: barometer.capitalizeFirst(cell.cellData.label)
                    color: barometer.labelGray
                    font.family: Theme.fontRegular
                    font.pixelSize: 14
                    font.letterSpacing: 1.125
                }
                Text {
                    id: cellValue
                    x: (120 - (implicitWidth - 3)) / 2
                    y: 14
                    height: 33
                    verticalAlignment: Text.AlignVCenter
                    text: cell.cellData.value
                    color: barometer.cream
                    font.family: Theme.fontMono
                    font.pixelSize: 33
                    font.letterSpacing: -0.75
                }
                Text {
                    x: cellValue.x + cellValue.implicitWidth + 5
                    y: 16
                    height: 11
                    verticalAlignment: Text.AlignVCenter
                    text: cell.cellData.unit
                    color: "#4d4d4d"
                    font.family: Theme.fontRegular
                    font.pixelSize: 11
                    font.letterSpacing: 1.125
                }
            }
        }

        Text {
            x: barometer.contentX
            y: 205 + 127 + 20
            width: 290
            height: 24
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: barometer.capitalizeFirst(Stats.name)
            color: barometer.cream
            font.family: Theme.fontRegular
            font.pixelSize: 24
            font.letterSpacing: -0.5
        }

        Image {
            width: Geo.ARC_SIZE
            height: Geo.ARC_SIZE
            sourceSize: Qt.size(Geo.ARC_SIZE, Geo.ARC_SIZE)
            source: Theme.asset("icons/brew-barometer-steps.svg")
        }

        Rectangle {
            x: Geo.ARC_RADIUS
            y: Geo.ARC_RADIUS
            width: Geo.NEEDLE_LENGTH
            height: 4
            color: Theme.brandYellow
            antialiasing: true
            transformOrigin: Item.Left
            rotation: barometer.needleDeg
            Behavior on rotation {
                NumberAnimation { duration: 200 }
            }
        }
    }

    // =========================================================================
    // MANUAL MODE V2 — VARIATION 2 (PURE SPATIAL LOCK)
    // =========================================================================
    readonly property real manualPressureVal: isFinite(Stats.sensors.p) ? Math.max(0, Stats.sensors.p) : 0
    readonly property real manualFlowVal: isFinite(Stats.sensors.f) ? Math.max(0, Stats.sensors.f) : 0
    readonly property real manualPressureFrac: Geo.normalizeFraction(manualPressureVal, manualMaxPressure)
    readonly property real manualFlowFrac: Geo.normalizeFraction(manualFlowVal, manualMaxFlow)
    readonly property real manualTargetVal: Geo.toBar(tenths)
    readonly property real manualTargetAngle: Geo.valueToAngleRad(manualTargetVal, 0, manualMaxPressure)
    readonly property real manualPressureNeedleDeg: {
        const a = Math.round(Geo.toDeg(Geo.valueToAngleRad(manualPressureVal, 0, manualMaxPressure)))
        return isNaN(a) ? 120 : a
    }
    readonly property var manualFlowTrail: manualFlowActive ? Geo.computeHorizontalTrail(trail, manualMaxFlow) : null
    readonly property string manualWeightSummary: {
        const w = Logic.formatStatValue(Stats.sensors.w, 1)
        if (ManualSetup.isWeightDisabled(manualFinalWeight)) return w + "g"
        return w + "/" + ManualSetup.formatCompactNumber(manualFinalWeight) + "g"
    }

    Item {
        id: manualView
        anchors.fill: parent
        visible: barometer.isManualBrew

        // Pure black OLED canvas
        Rectangle {
            anchors.fill: parent
            color: Theme.black
        }

        // Outer 300° Pressure Tick Ring (ALWAYS Pressure, Green #4ADE80, 0..maxPressure)
        Item {
            id: pressureRing
            width: Geo.ARC_SIZE
            height: Geo.ARC_SIZE
            opacity: barometer.manualPressureActive ? 1.0 : 0.42
            Behavior on opacity { NumberAnimation { duration: 180 } }

            readonly property int tickCount: 19

            Repeater {
                model: pressureRing.tickCount
                delegate: Item {
                    required property int index
                    readonly property real tickFrac: index / (pressureRing.tickCount - 1)
                    readonly property real deg: 120 + tickFrac * 300
                    readonly property bool filled: tickFrac <= barometer.manualPressureFrac + 0.005
                    width: Geo.ARC_SIZE
                    height: Geo.ARC_SIZE
                    rotation: deg

                    Rectangle {
                        x: Geo.ARC_RADIUS + (Geo.ARC_RADIUS - Geo.STEP_EDGE_OFFSET - Geo.STEP_LENGTH)
                        y: Geo.ARC_RADIUS - 1.5
                        width: Geo.STEP_LENGTH
                        height: 3
                        radius: 1.5
                        color: filled ? barometer.pressureColor : "#2e2e2c"
                        antialiasing: true
                    }
                }
            }

            // Live Pressure Radial Needle (shortened to inner rim so it never collides with text)
            Item {
                width: Geo.ARC_SIZE
                height: Geo.ARC_SIZE
                rotation: barometer.manualPressureNeedleDeg
                Behavior on rotation { NumberAnimation { duration: 200 } }

                Rectangle {
                    x: Geo.ARC_RADIUS + Geo.NEEDLE_LENGTH - 24
                    y: Geo.ARC_RADIUS - 2
                    width: 24
                    height: 4
                    radius: 2
                    color: barometer.pressureColor
                    antialiasing: true
                }
            }
        }

        // Active Pressure Target Tick + Comet Trail (only when driving Pressure)
        Item {
            visible: barometer.manualPressureActive
            width: Geo.ARC_SIZE
            height: Geo.ARC_SIZE
            rotation: Geo.toDeg(barometer.manualTargetAngle)
            Behavior on rotation { NumberAnimation { duration: 150 } }

            TrailArc {
                visible: barometer.trail !== null
                color: barometer.pressureColor
                delta: barometer.trail
                    ? barometer.manualTargetAngle - Geo.valueToAngleRad(Geo.toBar(barometer.trail.fromTenths), 0, barometer.manualMaxPressure)
                    : 0
            }

            Rectangle {
                x: Geo.ARC_RADIUS + Geo.TARGET_TICK_INNER_RADIUS
                y: Geo.ARC_RADIUS - 2
                width: Geo.TARGET_TICK_LENGTH
                height: 4
                radius: 2
                color: barometer.pressureColor
                antialiasing: true
            }
        }

        // ---- TOP SLOT: ALWAYS PRESSURE ----
        Item {
            anchors.horizontalCenter: parent.horizontalCenter
            y: barometer.manualPressureActive ? 74 : 78
            width: 300
            height: 120

            // Active expanded Pressure hero
            Column {
                visible: barometer.manualPressureActive
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 4

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 6

                    Text {
                        id: manualPressHero
                        text: Logic.formatStatValue(barometer.manualPressureVal, 1)
                        color: Theme.white
                        font.family: Theme.fontMono
                        font.pixelSize: 78
                        font.weight: Font.Light
                        font.letterSpacing: -2.5
                    }

                    Text {
                        anchors.baseline: manualPressHero.baseline
                        text: "bar"
                        color: barometer.pressureColor
                        font.family: Theme.fontRegular
                        font.pixelSize: 22
                        font.weight: Font.Normal
                    }
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: barometer.tenths === 0
                        ? "↻ Turn"
                        : ("→ " + barometer.manualTargetVal.toFixed(1))
                    color: barometer.pressureColor
                    font.family: Theme.fontMono
                    font.pixelSize: 24
                    font.weight: Font.Medium
                }
            }

            // Passive dimmed Pressure readout (same top slot — zero jumping!)
            Row {
                visible: barometer.manualFlowActive
                anchors.horizontalCenter: parent.horizontalCenter
                y: 12
                spacing: 6
                opacity: 0.68

                Text {
                    text: Logic.formatStatValue(barometer.manualPressureVal, 1)
                    color: barometer.pressureColor
                    font.family: Theme.fontMono
                    font.pixelSize: 28
                    font.weight: Font.Normal
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "bar"
                    color: barometer.pressureColor
                    font.family: Theme.fontRegular
                    font.pixelSize: 20
                }
            }
        }

        // ---- MIDDLE SLOT: ALWAYS FLOW (Pour-Over-style horizontal FlowPaceBar) ----
        Item {
            id: flowSection
            anchors.horizontalCenter: parent.horizontalCenter
            y: barometer.manualFlowActive ? 142 : 232
            width: 320
            height: 190

            // Active expanded Flow hero + target
            Column {
                visible: barometer.manualFlowActive
                anchors.horizontalCenter: parent.horizontalCenter
                y: 0
                spacing: 2

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 6

                    Text {
                        id: manualFlowHero
                        text: Logic.formatStatValue(barometer.manualFlowVal, 1)
                        color: Theme.white
                        font.family: Theme.fontMono
                        font.pixelSize: 76
                        font.weight: Font.Light
                        font.letterSpacing: -2.5
                    }

                    Text {
                        anchors.baseline: manualFlowHero.baseline
                        text: "ml/s"
                        color: barometer.flowColor
                        font.family: Theme.fontRegular
                        font.pixelSize: 22
                        font.weight: Font.Normal
                    }
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: barometer.tenths === 0
                        ? "↻ Turn"
                        : ("→ " + barometer.manualTargetVal.toFixed(1))
                    color: barometer.flowColor
                    font.family: Theme.fontMono
                    font.pixelSize: 24
                    font.weight: Font.Medium
                }
            }

            // Passive compact Flow readout when driving Pressure
            Row {
                visible: barometer.manualPressureActive
                anchors.horizontalCenter: parent.horizontalCenter
                y: 0
                spacing: 6
                opacity: 0.72

                Text {
                    text: Logic.formatStatValue(barometer.manualFlowVal, 1)
                    color: barometer.flowColor
                    font.family: Theme.fontMono
                    font.pixelSize: 26
                    font.weight: Font.Normal
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "ml/s"
                    color: barometer.flowColor
                    font.family: Theme.fontRegular
                    font.pixelSize: 20
                }
            }

            // Horizontal Flow Meter Bar (`0 .. manualMaxFlow`)
            Item {
                id: flowBarWrap
                anchors.horizontalCenter: parent.horizontalCenter
                y: barometer.manualFlowActive ? 136 : 42
                width: barometer.manualFlowActive ? 284 : 244
                height: 30
                Behavior on width { NumberAnimation { duration: 180 } }

                // Track
                Rectangle {
                    id: flowTrack
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    height: barometer.manualFlowActive ? 20 : 12
                    radius: height / 2
                    color: "#151a1f"
                    border.color: barometer.manualFlowActive ? "#2a3c4d" : "#222930"
                    border.width: 1
                    Behavior on height { NumberAnimation { duration: 180 } }

                    // Live flow fill
                    Rectangle {
                        x: 1
                        y: 1
                        width: Math.max(0, Math.round((flowTrack.width - 2) * barometer.manualFlowFrac))
                        height: flowTrack.height - 2
                        radius: Math.max(2, height / 2)
                        color: barometer.flowColor
                        opacity: barometer.manualFlowActive ? 0.36 : 0.45
                    }

                    // Horizontal Blue comet trail behind target pin while twisting
                    Rectangle {
                        visible: barometer.manualFlowTrail !== null
                        x: barometer.manualFlowTrail ? Math.round(flowTrack.width * barometer.manualFlowTrail.left) : 0
                        y: 2
                        width: barometer.manualFlowTrail ? Math.max(4, Math.round(flowTrack.width * barometer.manualFlowTrail.width)) : 0
                        height: flowTrack.height - 4
                        radius: Math.max(2, height / 2)
                        color: barometer.flowColor
                        opacity: 0.55
                    }
                }

                // Crisp live flow indicator pill
                Rectangle {
                    width: barometer.manualFlowActive ? 6 : 5
                    height: barometer.manualFlowActive ? 24 : 16
                    radius: width / 2
                    x: Math.max(0, Math.min(flowTrack.width - width, Math.round(flowTrack.width * barometer.manualFlowFrac) - width / 2))
                    anchors.verticalCenter: flowTrack.verticalCenter
                    color: Theme.white
                    opacity: barometer.manualFlowActive ? 0.95 : 0.72
                    Behavior on x { NumberAnimation { duration: 180 } }
                }

                // Luminous Blue target pin (only when driving Flow)
                Rectangle {
                    visible: barometer.manualFlowActive
                    width: 4
                    height: 30
                    radius: 2
                    x: Math.max(0, Math.min(flowTrack.width - width, Math.round(flowTrack.width * Geo.normalizeFraction(barometer.manualTargetVal, barometer.manualMaxFlow)) - width / 2))
                    anchors.verticalCenter: flowTrack.verticalCenter
                    color: barometer.flowColor
                    Behavior on x { NumberAnimation { duration: 150 } }
                }
            }
        }

        // ---- BOTTOM SLOT: ALWAYS RECORDING DOT + TIME + WEIGHT ----
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 356
            spacing: 10

            // Quiet red dot implies recording without "Recording shot" text
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 9
                height: 9
                radius: 4.5
                color: Theme.dataRed
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Logic.formatTime(Stats.profileTime / 1000)
                color: Theme.cream
                font.family: Theme.fontMono
                font.pixelSize: 22
                font.weight: Font.Normal
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "·"
                color: Theme.gray5
                font.family: Theme.fontMono
                font.pixelSize: 22
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: barometer.manualWeightSummary
                color: Theme.dataYellow
                font.family: Theme.fontMono
                font.pixelSize: 22
                font.weight: Font.Normal
            }
        }
    }
}
