// Thin backend-driven Pour Over V2 screen for the 480x480 OLED Dial.
// Physical controls:
//   - Twist Dial: set dose in Setup (15g · 1:16 default, scales Guided stops)
//   - Press Dial: Coffee is in -> Ready (Setup/Weigh Coffee) | Finish brew (Brewing/Paused) | History Chart (Complete)
//   - Tare button (onSingleTare): Weigh Coffee / Re-zero (Setup) | Back to Setup (Ready)
//   - Context button (onContext) or Hold Dial (onLongEncoder): Brew Settings (Dripper & Water Temp)
// Enforces a hard >= 18px typography floor everywhere and always counts UP to target.
import QtQuick
import Dial
import Dial.Native
import "DialRingGeometry.js" as Geo

Item {
    id: v2
    anchors.fill: parent

    property bool transitioning: false
    property bool setupMenuOpen: false

    readonly property var session: PourOverSession.state
    readonly property string stage: session && session.stage ? String(session.stage) : "waiting_for_rig"
    readonly property bool isGuided: !!(session && session.mode === "profile" && Number(session.targetWaterG) > 0)
    readonly property var ringState: Geo.computeRingState(session)
    readonly property real liveWeightG: Math.max(0, Number(session ? session.weightG : 0))
    readonly property real liveFlowGps: Math.max(0, Number(session ? session.flowGps : 0))
    readonly property real doseG: Number(session ? session.doseG : 15)
    readonly property real tempC: Math.round(Number(session ? session.temperatureC : 93))
    readonly property bool prePourFlashing: Geo.isPrePourFlashing(session)
    readonly property string approachState: Geo.pourApproachState(session)
    readonly property real targetWaterG: isGuided ? Math.round(Number(session ? session.targetWaterG : 0)) : Math.round(doseG * 16)
    readonly property string ratioText: isGuided && ringState.ratioLabel ? ringState.ratioLabel : "1:16"
    readonly property bool prepRigSettled: !!(session && (session.prepRigSettled || stage === "weigh_coffee"))
    readonly property real prepCoffeeG: (session && session.prepCoffeeG !== null && session.prepCoffeeG !== undefined)
        ? Math.max(0, Number(session.prepCoffeeG))
        : (stage === "weigh_coffee" ? liveWeightG : 0)
    readonly property bool prepSuspiciousHardware: !!(session && session.prepSuspiciousHardware)
    readonly property real prepAutoArmProgress: (session && Number(session.prepAutoArmProgress) > 0)
        ? Math.min(1, Number(session.prepAutoArmProgress))
        : 0

    readonly property string dialProbe_freePourStage: stage
    readonly property int dialProbe_freePourPours: session && Array.isArray(session.pours) ? session.pours.length : 0

    function handleAbort() {
        setupMenuOpen = false
        Nav.setBubbleDisplay({ visible: false, component: "" })
        PourOverSession.abort().then(() => Nav.setScreen("profileHome"))
    }

    property string _prevStage: ""

    Component.onCompleted: {
        _prevStage = stage
    }

    onStageChanged: {
        const wasBrewing = _prevStage === "pouring"
            || _prevStage === "waiting"
            || _prevStage === "drawdown"
            || _prevStage === "paused"
            || _prevStage === "finish_requested"
            || _prevStage === "measuring"
        _prevStage = stage
        // Automatically open the scrubbable Summary & Overview Chart only on a fresh brew finish.
        if (stage === "result" && wasBrewing && !setupMenuOpen) {
            Nav.setScreen("freePourHistory")
        }
    }

    GestureHandler {
        enabled: !v2.transitioning && !Nav.bubbleInterceptsGesture

        onTurnLeft: {
            if (v2.setupMenuOpen) {
                setupOverlay.handleTurn("left")
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee") {
                const nextDose = Geo.stepDoseG(v2.doseG, "left")
                PourOverSession.update({ doseG: nextDose })
            }
        }

        onTurnRight: {
            if (v2.setupMenuOpen) {
                setupOverlay.handleTurn("right")
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee") {
                const nextDose = Geo.stepDoseG(v2.doseG, "right")
                PourOverSession.update({ doseG: nextDose })
            }
        }

        onClick: {
            if (v2.setupMenuOpen) {
                setupOverlay.handleClick()
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee") {
                PourOverSession.update({ armReady: true })
                return
            }
            // Step 2 (ready): pour-only start — no press needed.
            if (v2.stage === "pouring" || v2.stage === "waiting" || v2.stage === "drawdown" || v2.stage === "paused") {
                PourOverSession.finish({})
                return
            }
            if (v2.stage === "result") {
                Nav.setScreen("freePourHistory")
                return
            }
        }

        onDoubleClick: {
            if (v2.setupMenuOpen) {
                v2.setupMenuOpen = false
                return
            }
            v2.handleAbort()
        }

        // Physical Tare button (instant on press-down; Scale.qml yields during Pour Over V2).
        onTareDown: {
            if (v2.setupMenuOpen) {
                setupOverlay.handleTare()
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee") {
                PourOverSession.update({ prepZero: true })
                return
            }
            if (v2.stage === "ready" || (v2.stage === "paused" && v2.dialProbe_freePourPours === 0)) {
                PourOverSession.update({ backToPrep: true })
                return
            }
        }

        // Physical Context button (and Hold Dial): opens Brew Settings (Dripper & Temp).
        onContext: {
            if (v2.setupMenuOpen) {
                setupOverlay.handleContext()
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee") {
                setupOverlay.open()
                v2.setupMenuOpen = true
            }
        }

        onLongEncoder: {
            if (!v2.setupMenuOpen && (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee")) {
                setupOverlay.open()
                v2.setupMenuOpen = true
            }
        }
    }

    // ---- Background OLED canvas + outer 300-degree notch-only ring
    Rectangle {
        anchors.fill: parent
        color: "#090b0c"
    }

    PourOverRing {
        id: outerRing
        visible: v2.stage !== "result" && !v2.setupMenuOpen
        progressFraction: v2.ringState.progressFraction
        notches: v2.ringState.notches
    }

    // 5-second bounded 1Hz pre-pour amber visual pulse (only when settled & next pour <= 5s away)
    Rectangle {
        visible: v2.prePourFlashing && !v2.setupMenuOpen
        anchors.centerIn: parent
        width: 458
        height: 458
        radius: 229
        color: "transparent"
        border.color: "#fbbf24"
        border.width: 6
        opacity: 0.9

        SequentialAnimation on opacity {
            running: v2.prePourFlashing && !v2.setupMenuOpen
            loops: Animation.Infinite
            NumberAnimation { from: 0.95; to: 0.22; duration: 500; easing.type: Easing.InOutSine }
            NumberAnimation { from: 0.22; to: 0.95; duration: 500; easing.type: Easing.InOutSine }
        }
    }

    // ---- 1. Unified Set Up & Add Coffee (`waiting_for_rig` | `weigh_coffee`)
    // Auto-latches Brewer + Server on settle -> shows "ADD COFFEE" in center box -> fills live
    // with coffee dose as grounds are added and auto-arms `POUR WATER` after 2s steady in range.
    Item {
        id: unifiedSetupView
        anchors.fill: parent
        visible: (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee") && !v2.setupMenuOpen

        readonly property bool hasCoffee: v2.prepRigSettled && v2.prepCoffeeG >= 0.5
        readonly property bool doseInRange: hasCoffee && !v2.prepSuspiciousHardware && v2.prepCoffeeG >= 5.0

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 42
            width: 310
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: v2.isGuided ? String(v2.session.profileName || "POUR OVER").toUpperCase() : "FREE POUR"
            color: "#94a3b8"
            font.family: Theme.fontRegular
            font.pixelSize: 20
            font.weight: Font.DemiBold
            font.letterSpacing: 2
        }

        // Settings preview pill (Context button edits Brewer, Server & Water Temp)
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 72
            width: Math.min(344, pillText.implicitWidth + 28)
            height: 34
            radius: 17
            color: "#141a1e"
            border.color: "#2a353d"
            border.width: 1

            Text {
                id: pillText
                anchors.centerIn: parent
                width: Math.min(316, implicitWidth)
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignHCenter
                text: {
                    const brewer = v2.session && v2.session.brewerLabel ? v2.session.brewerLabel : "Brewer"
                    return brewer + " · " + v2.tempC + "°C"
                }
                color: "#cbd5e1"
                font.family: Theme.fontRegular
                font.pixelSize: 18
                font.weight: Font.Medium
            }
        }

        // Recipe Dose & Ratio line (scales live when twisting Dial OR adding coffee)
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 116
            text: (Math.abs(v2.doseG - Math.round(v2.doseG)) < 0.05 ? Math.round(v2.doseG) : v2.doseG.toFixed(1)) + "g · " + v2.ratioText + " → " + v2.targetWaterG + "g"
            color: "#34d399"
            font.family: Theme.fontMono
            font.pixelSize: 22
            font.weight: Font.DemiBold
        }

        // Interactive Hero Box: PLACE BREWER + SERVER -> ADD COFFEE -> LIVE DOSE (or amber BREWER? PRESS TARE)
        Rectangle {
            id: coffeeBox
            anchors.horizontalCenter: parent.horizontalCenter
            y: 154
            width: 304
            height: 112
            radius: 20
            clip: true
            color: "#11161b"
            border.color: v2.prepSuspiciousHardware ? "#fbbf24"
                        : unifiedSetupView.doseInRange ? "#34d399"
                        : v2.prepRigSettled ? "#3b82f6"
                        : "#2a353d"
            border.width: 2

            // Subtle 2-second auto-arm progress bar along the bottom inside edge
            Rectangle {
                visible: v2.prepAutoArmProgress > 0 && !v2.prepSuspiciousHardware
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                height: 5
                width: Math.round(parent.width * v2.prepAutoArmProgress)
                color: "#34d399"
            }

            // State 1: Empty / moving scale
            Column {
                visible: !v2.prepRigSettled
                anchors.centerIn: parent
                spacing: 4

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "PLACE BREWER + SERVER"
                    color: "#cbd5e1"
                    font.family: Theme.fontRegular
                    font.pixelSize: 20
                    font.weight: Font.Bold
                    font.letterSpacing: 0.6
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: v2.liveWeightG.toFixed(1) + "g · TWIST DOSE"
                    color: "#64748b"
                    font.family: Theme.fontMono
                    font.pixelSize: 18
                    font.weight: Font.Medium
                }
            }

            // State 2: Brewer + Server settled -> waiting for coffee grounds
            Column {
                visible: v2.prepRigSettled && !unifiedSetupView.hasCoffee
                anchors.centerIn: parent
                spacing: 4

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "ADD COFFEE"
                    color: "#60a5fa"
                    font.family: Theme.fontRegular
                    font.pixelSize: 28
                    font.weight: Font.Bold
                    font.letterSpacing: 1.5
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "OR PRESS DIAL IF IN"
                    color: "#94a3b8"
                    font.family: Theme.fontRegular
                    font.pixelSize: 18
                    font.weight: Font.Medium
                    font.letterSpacing: 0.4
                }
            }

            // State 3: Coffee added (or amber warning for uncalibrated lightweight brewer)
            Column {
                visible: unifiedSetupView.hasCoffee
                anchors.centerIn: parent
                spacing: 2

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: (v2.prepSuspiciousHardware ? "+" : "") + v2.prepCoffeeG.toFixed(1) + "g"
                    color: v2.prepSuspiciousHardware ? "#fbbf24" : "#ffffff"
                    font.family: Theme.fontMono
                    font.pixelSize: 54
                    font.weight: Font.Light
                    font.letterSpacing: -2
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: v2.prepSuspiciousHardware
                        ? "BREWER? PRESS TARE"
                        : (v2.prepAutoArmProgress > 0.05 ? "STARTING BREW…" : "COFFEE DOSE")
                    color: v2.prepSuspiciousHardware ? "#fbbf24"
                         : unifiedSetupView.doseInRange ? "#34d399"
                         : "#94a3b8"
                    font.family: Theme.fontRegular
                    font.pixelSize: 18
                    font.weight: v2.prepSuspiciousHardware ? Font.Bold : Font.Medium
                    font.letterSpacing: 0.6
                }
            }
        }

        // Primary CTA pill: Start Brew -> Ready (works immediately whether coffee was weighed or pre-loaded)
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 282
            width: 316
            height: 46
            radius: 23
            color: v2.prepSuspiciousHardware ? "#243038" : "#34d399"

            Text {
                anchors.centerIn: parent
                text: v2.prepSuspiciousHardware
                    ? ("PRESS DIAL · USE " + Math.round(v2.prepCoffeeG) + "g")
                    : "PRESS DIAL · START BREW"
                color: v2.prepSuspiciousHardware ? "#cbd5e1" : "#06140f"
                font.family: Theme.fontRegular
                font.pixelSize: 19
                font.weight: Font.Bold
                font.letterSpacing: 0.8
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 344
            text: "TARE BUTTON · ZERO"
            color: v2.prepSuspiciousHardware ? "#fbbf24" : "#cbd5e1"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: v2.prepSuspiciousHardware ? Font.Bold : Font.Medium
            font.letterSpacing: 0.6
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 374
            text: "CONTEXT · BREW SETUP"
            color: "#94a3b8"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
            font.letterSpacing: 0.6
        }
    }

    // ---- 2. Ready (`ready`): Pour-only auto-start (no Press needed!)
    Item {
        anchors.fill: parent
        visible: v2.stage === "ready" && !v2.setupMenuOpen

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 66
            text: "START BREW"
            color: "#34d399"
            font.family: Theme.fontRegular
            font.pixelSize: 24
            font.weight: Font.Bold
            font.letterSpacing: 2
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 108
            width: Math.min(330, readyTargetText.implicitWidth + 28)
            height: 36
            radius: 18
            color: "#141a1e"
            border.color: "#2a353d"
            border.width: 1

            Text {
                id: readyTargetText
                anchors.centerIn: parent
                text: v2.isGuided && v2.session && v2.session.activeTarget
                    ? ("POUR 1 · " + Math.round(Number(v2.session.activeTarget.stopWeightG)) + "g")
                    : (v2.doseG.toFixed(1) + "g · " + v2.ratioText)
                color: "#cbd5e1"
                font.family: Theme.fontMono
                font.pixelSize: 18
                font.weight: Font.Medium
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 164
            text: v2.isGuided && v2.session && v2.session.activeTarget
                ? ("0 / " + Math.round(Number(v2.session.activeTarget.stopWeightG)) + "g")
                : "0.0g"
            color: "#ffffff"
            font.family: Theme.fontMono
            font.pixelSize: 64
            font.weight: Font.Light
            font.letterSpacing: -2
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 266
            text: "TIMER STARTS WHEN YOU POUR"
            color: "#e7e3da"
            font.family: Theme.fontRegular
            font.pixelSize: 19
            font.weight: Font.DemiBold
            font.letterSpacing: 0.6
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 344
            text: "TARE BUTTON · BACK"
            color: "#94a3b8"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
        }
    }

    // ---- 3. Active Brew (`pouring` | `waiting` | `drawdown`): Always counts UP!
    Item {
        anchors.fill: parent
        visible: (v2.stage === "pouring" || v2.stage === "waiting" || v2.stage === "drawdown") && !v2.setupMenuOpen

        // Single command slot (POUR N OF M | EASE OFF | STOP POURING | NEXT IN 5s | POUR N NOW | DRAWDOWN)
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 62
            text: Geo.stageHeadline(v2.session)
            color: v2.approachState === "stop" || v2.approachState === "ease_off" || v2.prePourFlashing ? "#fbbf24"
                 : v2.stage === "pouring" || v2.stage === "drawdown" ? "#34d399"
                 : "#60a5fa"
            font.family: Theme.fontRegular
            font.pixelSize: 22
            font.weight: Font.Bold
            font.letterSpacing: 2
        }

        // Brew timer directly below command
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 96
            text: Geo.formatBrewClock(v2.session ? v2.session.elapsedMs : 0)
            color: "#e7e3da"
            font.family: Theme.fontMono
            font.pixelSize: 34
            font.weight: Font.Normal
        }

        // Oversized Hero Weight ALWAYS counting UP (`108 / 120g`)
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 162
            spacing: 8

            Text {
                id: heroWeightNum
                text: Math.round(v2.liveWeightG) + (v2.isGuided && v2.session && v2.session.activeTarget ? "" : "g")
                color: "#ffffff"
                font.family: Theme.fontMono
                font.pixelSize: (v2.isGuided && v2.session && v2.session.activeTarget) ? 74 : 92
                font.weight: Font.Light
                font.letterSpacing: -4
            }

            Text {
                visible: !!(v2.isGuided && v2.session && v2.session.activeTarget)
                anchors.baseline: heroWeightNum.baseline
                text: "/ " + Math.round(Number(v2.session && v2.session.activeTarget ? v2.session.activeTarget.stopWeightG : 0)) + "g"
                color: "#94a3b8"
                font.family: Theme.fontMono
                font.pixelSize: 34
                font.weight: Font.Normal
            }
        }

        // Unified Flow Number + Horizontal Pace Bar while pouring
        FlowPaceBar {
            visible: v2.stage === "pouring"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 282
            flowGps: v2.liveFlowGps
            activeTarget: v2.session ? v2.session.activeTarget : null
        }

        // Between-pour / Drawdown cue
        Column {
            visible: v2.stage === "waiting" || v2.stage === "drawdown"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 286
            spacing: 8

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: !v2.isGuided ? ("RATIO " + v2.ringState.ratioLabel)
                    : (v2.session && v2.session.activeTarget
                        ? ("NEXT TARGET " + Math.round(Number(v2.session.activeTarget.stopWeightG)) + "g")
                        : ("TARGET " + v2.targetWaterG + "g REACHED"))
                color: "#e7e3da"
                font.family: Theme.fontMono
                font.pixelSize: 22
                font.weight: Font.DemiBold
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: (v2.session && Number(v2.session.brewerWeightG) > 0)
                    ? "LIFT BREWER TO FINISH"
                    : "PRESS DIAL TO FINISH"
                color: "#94a3b8"
                font.family: Theme.fontRegular
                font.pixelSize: 18
                font.weight: Font.Medium
            }
        }
    }

    // ---- 4. Paused (`paused`): Unambiguous Finish Rule + Live Beverage Yield when dripper removed
    Item {
        id: pausedView
        anchors.fill: parent
        visible: (v2.stage === "paused" || v2.stage === "finish_requested" || v2.stage === "measuring" || v2.stage === "replace_server") && !v2.setupMenuOpen

        readonly property bool hasLiveYield: !!(v2.session && v2.session.beverageG !== null && v2.session.beverageG !== undefined && Number(v2.session.beverageG) > 0)

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 66
            text: pausedView.hasLiveYield ? "MEASURING YIELD" : "BREWING PAUSED"
            color: pausedView.hasLiveYield ? "#34d399" : "#fbbf24"
            font.family: Theme.fontRegular
            font.pixelSize: 23
            font.weight: Font.Bold
            font.letterSpacing: 2
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 102
            text: Geo.formatBrewClock(v2.session ? v2.session.elapsedMs : 0)
            color: "#e7e3da"
            font.family: Theme.fontMono
            font.pixelSize: 30
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 144
            text: pausedView.hasLiveYield
                ? (Math.round(Number(v2.session.beverageG)) + "g")
                : (Math.round(Number(v2.session ? v2.session.waterPouredG : 0)) + "g")
            color: pausedView.hasLiveYield ? "#34d399" : "#ffffff"
            font.family: Theme.fontMono
            font.pixelSize: 72
            font.weight: Font.Light
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 232
            text: pausedView.hasLiveYield
                ? ("YIELD · " + Math.round(Number(v2.session ? v2.session.waterPouredG : 0)) + "g POURED")
                : ((v2.session && Number(v2.session.brewerWeightG) > 0) ? "LEAVE SERVER FOR YIELD" : "WATER POURED")
            color: "#cbd5e1"
            font.family: Theme.fontMono
            font.pixelSize: 18
            font.weight: Font.Medium
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 278
            width: 316
            height: 46
            radius: 23
            color: pausedView.hasLiveYield ? "#14382c" : "#34d399"
            border.color: pausedView.hasLiveYield ? "#34d399" : "transparent"
            border.width: pausedView.hasLiveYield ? 2 : 0

            Text {
                anchors.centerIn: parent
                text: pausedView.hasLiveYield ? "SAVING AUTOMATICALLY…" : "PRESS DIAL TO FINISH"
                color: pausedView.hasLiveYield ? "#34d399" : "#06140f"
                font.family: Theme.fontRegular
                font.pixelSize: 19
                font.weight: Font.Bold
                font.letterSpacing: 0.6
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 344
            text: "SET BACK TO CONTINUE"
            color: "#94a3b8"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
        }

        Text {
            visible: !pausedView.hasLiveYield && v2.dialProbe_freePourPours === 0
            anchors.horizontalCenter: parent.horizontalCenter
            y: 374
            text: "TARE BUTTON · BACK TO SETUP"
            color: "#cbd5e1"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
        }
    }

    // ---- 5. Fallback Result Card (normally navigates straight to FreePourHistoryScreen scrub chart)
    Item {
        anchors.fill: parent
        visible: v2.stage === "result" && !v2.setupMenuOpen

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 100
            text: "BREW SAVED"
            color: "#34d399"
            font.family: Theme.fontRegular
            font.pixelSize: 22
            font.weight: Font.Bold
            font.letterSpacing: 2
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 152
            text: Math.round(Number(v2.session ? v2.session.waterPouredG : 0)) + "g"
            color: "#ffffff"
            font.family: Theme.fontMono
            font.pixelSize: 84
            font.weight: Font.Light
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 310
            text: "PRESS FOR OVERVIEW CHART"
            color: "#e7e3da"
            font.family: Theme.fontRegular
            font.pixelSize: 19
            font.weight: Font.DemiBold
        }
    }

    // ---- Brew Settings rotary overlay (opened by Context button or Hold Dial)
    SetupMenuOverlay {
        id: setupOverlay
        visible: v2.setupMenuOpen
        session: v2.session
        equipment: PourOverSession.equipment
        onCloseRequested: v2.setupMenuOpen = false
        onAbortRequested: v2.handleAbort()
        onApplyUpdate: payload => PourOverSession.update(payload)
    }
}
