// Thin backend-driven Pour Over V2 screen for the 480x480 OLED Dial.
// Physical controls:
//   - Twist Dial: set dose in Setup (15g · 1:16 default, scales Guided stops)
//   - Press Dial: Coffee is in -> Ready (Setup/Weigh Coffee) | Finish brew (Brewing/Paused) | History Chart (Complete)
//   - Tare button (onSingleTare): Weigh Coffee / Re-zero (Setup) | Back to Setup (Ready)
//   - Hold Dial (onLongEncoder) or Quick Settings (Context): Brew Settings (Brewer, Server, Water Temp, Highlight)
// Enforces a hard >= 18px typography floor everywhere and always counts UP to target.
import QtQuick
import Dial
import Dial.Native
import "DialRingGeometry.js" as Geo
import "../../Core/PourOverIdle.js" as PourOverIdle

Item {
    id: v2
    anchors.fill: parent

    property bool transitioning: false
    property bool setupMenuOpen: false
    property bool confirmingPreloadedDose: false
    property real animatedConfirmDoseG: 0
    property real confirmRingProgress: 0
    property real draftDoseG: -1
    property int _doseSeq: 0
    property int postBrewExitTimeoutMs: PourOverIdle.POST_BREW_EXIT_TIMEOUT_MS

    readonly property var session: PourOverSession.state
    readonly property var highlight: Geo.highlightById(PourOverSession.highlightColorId)
    readonly property string stage: session && session.stage ? String(session.stage) : "waiting_for_rig"
    readonly property bool isGuided: !!(session && session.mode === "profile" && Number(session.targetWaterG) > 0)
    readonly property var ringState: Geo.computeRingState(session)
    readonly property real liveWeightG: Math.max(0, Number(session ? session.weightG : 0))
    readonly property real liveFlowGps: Math.max(0, Number(session ? session.flowGps : 0))
    readonly property real doseG: draftDoseG > 0 ? draftDoseG : Number(session ? session.doseG : 15)
    readonly property real tempC: Math.round(Number(session ? session.temperatureC : 93))
    readonly property bool prePourFlashing: Geo.isPrePourFlashing(session)
    readonly property string approachState: Geo.pourApproachState(session)
    readonly property real targetWaterG: {
        if (!isGuided) return Math.round(doseG * 16)
        const baseTarget = Number(session ? session.targetWaterG : 0)
        const baseDose = Number(session ? session.doseG : 0)
        if (draftDoseG > 0 && baseDose > 0) return Math.round(baseTarget * (draftDoseG / baseDose))
        return Math.round(baseTarget)
    }
    readonly property string ratioText: isGuided && ringState.ratioLabel ? ringState.ratioLabel : "1:16"
    readonly property bool prepRigSettled: !!(session && (session.prepRigSettled || stage === "weigh_coffee"))
    readonly property real prepCoffeeG: (session && session.prepCoffeeG !== null && session.prepCoffeeG !== undefined)
        ? Math.max(0, Number(session.prepCoffeeG))
        : (stage === "weigh_coffee" ? liveWeightG : 0)
    readonly property bool prepSuspiciousHardware: !!(session && session.prepSuspiciousHardware)
    readonly property real prepAutoArmProgress: (session && Number(session.prepAutoArmProgress) > 0)
        ? Math.min(1, Number(session.prepAutoArmProgress))
        : 0
    readonly property int pauseAutoSaveSec: (session && session.pauseAutoSaveSec !== null && session.pauseAutoSaveSec !== undefined)
        ? Math.max(0, Math.round(Number(session.pauseAutoSaveSec)))
        : 0
    readonly property string prepDetectedBrewerLabel: (session && session.prepDetectedBrewerLabel)
        ? String(session.prepDetectedBrewerLabel)
        : ""
    readonly property real prepDetectedBrewerWeightG: (session && session.prepDetectedBrewerWeightG !== null && session.prepDetectedBrewerWeightG !== undefined)
        ? Math.max(0, Math.round(Number(session.prepDetectedBrewerWeightG)))
        : 0
    readonly property bool hasDetectedBrewer: prepDetectedBrewerLabel.length > 0 && prepDetectedBrewerWeightG > 0
    readonly property string activeBrewerCapsuleText: {
        if (hasDetectedBrewer) return prepDetectedBrewerLabel + " · " + prepDetectedBrewerWeightG + "g"
        if (session && session.brewerLabel) {
            const bw = Math.round(Number(session.brewerWeightG || 0))
            return bw > 0 ? (String(session.brewerLabel) + " · " + bw + "g") : String(session.brewerLabel)
        }
        return ""
    }
    readonly property string doseShortText: (Math.abs(doseG - Math.round(doseG)) < 0.05 ? Math.round(doseG) : doseG.toFixed(1)) + "g"

    ParallelAnimation {
        id: confirmDoseAnim
        NumberAnimation {
            target: v2
            property: "animatedConfirmDoseG"
            from: 0
            to: v2.doseG
            duration: 420
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: v2
            property: "confirmRingProgress"
            from: 0
            to: 1
            duration: 420
            easing.type: Easing.OutCubic
        }
        onFinished: {
            v2.confirmingPreloadedDose = false
            v2.confirmRingProgress = 0
            doseUpdateTimer.stop()
            v2._doseSeq += 1
            const payload = { armReady: true }
            if (v2.draftDoseG > 0) {
                payload.doseG = v2.draftDoseG
                v2.draftDoseG = -1
            }
            PourOverSession.update(payload)
        }
    }

    Timer {
        id: doseUpdateTimer
        interval: 600
        repeat: false
        onTriggered: v2.flushDraftDose()
    }

    function stepDose(direction) {
        _doseSeq += 1
        draftDoseG = Geo.stepDoseG(doseG, direction)
        doseUpdateTimer.restart()
    }

    function flushDraftDose() {
        if (draftDoseG <= 0) return
        const seq = _doseSeq
        const target = draftDoseG
        PourOverSession.update({ doseG: target }).then(() => {
            if (!doseUpdateTimer.running && v2._doseSeq === seq) {
                v2.draftDoseG = -1
            }
        })
    }

    readonly property string dialProbe_freePourStage: stage
    readonly property int dialProbe_freePourPours: session && Array.isArray(session.pours) ? session.pours.length : 0
    readonly property int dialProbe_freePourExitTimeoutMs: postBrewExitTimeoutMs

    function handleAbort() {
        setupMenuOpen = false
        Nav.setBubbleDisplay({ visible: false, component: "" })
        PourOverSession.abort().then(() => Nav.setScreen("profileHome"))
    }

    // Only a finished brew leaves on its own. The backend ends an untouched setup and an abandoned
    // brew, whoever started them, and the stage it reports brings the Dial home (PourOverSession).
    function leaveResult() {
        if (!PourOverIdle.isPostBrewStage(stage)) return
        if (Nav.screen !== "freePour" && Nav.screen !== "guidedPourOver") return
        Nav.closeBubble()
        Nav.setScreen("profileHome")
    }

    function checkIdleExit() {
        if (Idle.isIdle) leaveResult()
    }

    function markPostBrewActivity() {
        if (postBrewExitTimeout.running) postBrewExitTimeout.restart()
    }

    property string _prevStage: ""

    Component.onCompleted: {
        PourOverSession.v2ScreenActive = true
        _prevStage = stage
        checkIdleExit()
    }

    Component.onDestruction: {
        PourOverSession.v2ScreenActive = false
    }

    Timer {
        id: postBrewExitTimeout
        interval: v2.postBrewExitTimeoutMs
        running: PourOverIdle.isPostBrewStage(v2.stage) && !Nav.bubbleInterceptsGesture
        repeat: false
        onTriggered: v2.leaveResult()
    }

    Connections {
        target: Idle
        function onIsIdleChanged() { v2.checkIdleExit() }
    }

    onStageChanged: {
        if (stage !== "waiting_for_rig" && stage !== "weigh_coffee") {
            doseUpdateTimer.stop()
            _doseSeq += 1
            draftDoseG = -1
        }
        const wasBrewing = _prevStage === "pouring"
            || _prevStage === "waiting"
            || _prevStage === "drawdown"
            || _prevStage === "paused"
        _prevStage = stage
        // Automatically open the scrubbable Summary & Overview Chart only on a fresh brew finish.
        if (stage === "result" && wasBrewing && !setupMenuOpen) {
            Nav.setScreen("freePourHistory")
            return
        }
        checkIdleExit()
    }

    Connections {
        target: PourOverSession
        function onSetupEditorRequested(editorKey) {
            if (v2.stage !== "waiting_for_rig" && v2.stage !== "weigh_coffee") return
            setupOverlay.open(editorKey, true)
            v2.setupMenuOpen = true
        }
    }

    GestureHandler {
        enabled: !v2.transitioning && !Nav.bubbleInterceptsGesture

        onPressDown: {
            if (v2.setupMenuOpen) {
                setupOverlay.handlePressDown()
            }
        }

        onTurnLeft: {
            v2.markPostBrewActivity()
            if (v2.setupMenuOpen) {
                setupOverlay.handleTurn("left")
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee") {
                v2.stepDose("left")
            }
        }

        onTurnRight: {
            v2.markPostBrewActivity()
            if (v2.setupMenuOpen) {
                setupOverlay.handleTurn("right")
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee") {
                v2.stepDose("right")
            }
        }

        onClick: {
            if (v2.setupMenuOpen) {
                setupOverlay.handleClick()
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee") {
                if (v2.confirmingPreloadedDose) return
                // If coffee was pre-loaded off-scale (settled rig with 0g delta), animate 0.0g -> dose
                // so confirming feels identical to pouring the coffee dose on-scale!
                if (v2.prepRigSettled && v2.prepCoffeeG < 0.5 && !v2.prepSuspiciousHardware) {
                    doseUpdateTimer.stop()
                    v2.confirmingPreloadedDose = true
                    v2.animatedConfirmDoseG = 0
                    v2.confirmRingProgress = 0
                    confirmDoseAnim.restart()
                    return
                }
                doseUpdateTimer.stop()
                v2._doseSeq += 1
                const armPayload = { armReady: true }
                if (v2.draftDoseG > 0) {
                    armPayload.doseG = v2.draftDoseG
                    v2.draftDoseG = -1
                }
                PourOverSession.update(armPayload)
                return
            }
            // Step 2 (ready): pour-only start — no press needed.
            // Only finish on press when not actively pouring (waiting / drawdown / paused),
            // where the "PRESS DIAL TO FINISH" hint is shown.
            if (v2.stage === "waiting" || v2.stage === "drawdown" || v2.stage === "paused") {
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

        onLongEncoder: {
            if (!v2.setupMenuOpen && (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee")) {
                setupOverlay.open("")
                v2.setupMenuOpen = true
            }
        }
    }

    // ---- Background OLED canvas + outer 300-degree notch-only ring
    Rectangle {
        anchors.fill: parent
        color: "#000000"
    }

    PourOverRing {
        id: outerRing
        visible: v2.stage !== "result" && !v2.setupMenuOpen
        progressFraction: (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee")
            ? (v2.confirmingPreloadedDose ? v2.confirmRingProgress : v2.prepAutoArmProgress)
            : v2.ringState.progressFraction
        notches: v2.ringState.notches
        progressColor: v2.highlight.color
        passedNotchColor: v2.highlight.color
        activeNotchColor: v2.highlight.id === "gold" ? "#ffffff" : "#f59e0b"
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

    // ---- 1. Ultra-Minimal Setup (`waiting_for_rig` | `weigh_coffee`)
    // Zero boxes, zero colored borders, max 4 elements per OLED screen.
    // Empty scale -> shows target dose (twist adjusts) + Context/Exit cues.
    // Rig settled -> shows 0.0g · Add coffee · Press to confirm 15g (animates 0.0g -> 15g!).
    // Coffee poured -> counts up live and auto-arms START BREW after 2s steady.
    Item {
        id: unifiedSetupView
        anchors.fill: parent
        visible: (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee") && !v2.setupMenuOpen

        readonly property bool hasCoffee: v2.prepRigSettled && v2.prepCoffeeG >= 0.5
        readonly property bool showCoffeeCount: v2.confirmingPreloadedDose || hasCoffee

        // Single clean eyebrow (Profile · Temp)
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 54
            width: 320
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: (v2.isGuided ? String(v2.session.profileName || "POUR OVER").toUpperCase() : "FREE POUR") + " · " + v2.tempC + "°C"
            color: "#A1A09E"
            font.family: Theme.fontRegular
            font.pixelSize: 20
            font.weight: Font.DemiBold
            font.letterSpacing: 1.6
        }

        // Quiet hairline active-brewer / auto-detected-brewer capsule (NavTitle DNA)
        Rectangle {
            visible: v2.activeBrewerCapsuleText.length > 0 && !v2.prepSuspiciousHardware
            anchors.horizontalCenter: parent.horizontalCenter
            y: 86
            height: 32
            width: Math.min(310, setupBrewerRow.implicitWidth + 28)
            radius: 16
            color: v2.hasDetectedBrewer ? "#0D1A15" : "#000000"
            border.color: "#5D5D5D"
            border.width: 1

            Row {
                id: setupBrewerRow
                anchors.centerIn: parent
                spacing: 7

                Rectangle {
                    visible: v2.hasDetectedBrewer
                    anchors.verticalCenter: parent.verticalCenter
                    width: 7
                    height: 7
                    radius: 3.5
                    color: "#7BEEBF"
                }

                Text {
                    text: v2.activeBrewerCapsuleText
                    color: v2.hasDetectedBrewer ? "#7BEEBF" : "#A1A09E"
                    font.family: Theme.fontRegular
                    font.pixelSize: 18
                    font.weight: v2.hasDetectedBrewer ? Font.DemiBold : Font.Medium
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }
        }

        // Hero numeric readout (target dose when empty; 0.0g when settled; live/animated coffee weight when added)
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 126
            text: {
                if (v2.confirmingPreloadedDose) return v2.animatedConfirmDoseG.toFixed(1) + "g"
                if (v2.prepSuspiciousHardware) return "+" + Math.round(v2.prepCoffeeG) + "g"
                if (unifiedSetupView.hasCoffee) return v2.prepCoffeeG.toFixed(1) + "g"
                if (v2.prepRigSettled) return "0.0g"
                return v2.doseShortText
            }
            color: v2.prepSuspiciousHardware ? "#FDC352"
                 : (v2.prepRigSettled && !unifiedSetupView.showCoffeeCount) ? "#A1A09E"
                 : Geo.WEIGHT_ORANGE
            font.family: Theme.fontMono
            font.pixelSize: 84
            font.weight: Font.Light
            font.letterSpacing: -3
        }

        // Scaled ratio / target line (always Water Blue; hidden on anomaly so amber warning stands alone)
        Text {
            visible: !v2.prepSuspiciousHardware
            anchors.horizontalCenter: parent.horizontalCenter
            y: 224
            text: (v2.prepRigSettled && !unifiedSetupView.showCoffeeCount)
                ? ("Target " + v2.doseShortText + " → " + v2.targetWaterG + "g")
                : (v2.ratioText + " → " + v2.targetWaterG + "g")
            color: Geo.WATER_BLUE
            font.family: Theme.fontMono
            font.pixelSize: 22
            font.weight: Font.Medium
        }

        // Minimal 1-stroke OLED glyph showing dripper settling / confirmed on server
        PourOverGlyph {
            id: setupGlyph
            visible: !v2.prepSuspiciousHardware && !unifiedSetupView.showCoffeeCount
            anchors.horizontalCenter: parent.horizontalCenter
            y: 256
            width: 88
            height: 46
            mode: v2.hasDetectedBrewer ? "detected" : "setup"
        }

        // Single calm action prompt
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: v2.prepSuspiciousHardware ? 256 : (setupGlyph.visible ? 308 : 280)
            text: {
                if (v2.prepSuspiciousHardware) return "Brewer? Press Tare"
                if (v2.confirmingPreloadedDose || v2.prepAutoArmProgress > 0.05) return "Starting brew…"
                if (v2.prepRigSettled) return "Add coffee"
                return "Place Brewer + Server"
            }
            color: v2.prepSuspiciousHardware ? "#FDC352"
                 : (v2.confirmingPreloadedDose || v2.prepAutoArmProgress > 0.05) ? v2.highlight.color
                 : v2.prepRigSettled ? "#E0DCD0"
                 : "#E0DCD0"
            font.family: Theme.fontRegular
            font.pixelSize: 24
            font.weight: v2.prepSuspiciousHardware ? Font.Bold : Font.Medium
            font.letterSpacing: 0.3
        }

        // Contextual bottom cue:
        // - Empty screen ONLY: Context · Settings + 2× press to exit
        // - Settled waiting for coffee: Press to confirm 15g (animates 0.0g -> 15g!)
        // - Anomaly ONLY: Press Dial to use 48g
        // - Coffee pouring/confirming: pure black OLED (zero clutter!)
        Text {
            visible: !v2.prepRigSettled && !v2.confirmingPreloadedDose
            anchors.horizontalCenter: parent.horizontalCenter
            y: 350
            text: "Context · Settings"
            color: "#A1A09E"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
        }

        Text {
            visible: !v2.prepRigSettled && !v2.confirmingPreloadedDose
            anchors.horizontalCenter: parent.horizontalCenter
            y: 378
            text: "2× press to exit"
            color: "#898886"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
        }

        Text {
            visible: v2.prepRigSettled && !unifiedSetupView.showCoffeeCount && !v2.prepSuspiciousHardware
            anchors.horizontalCenter: parent.horizontalCenter
            y: 358
            text: "Press to confirm " + v2.doseShortText
            color: "#A1A09E"
            font.family: Theme.fontRegular
            font.pixelSize: 19
            font.weight: Font.Medium
        }

        Text {
            visible: v2.prepSuspiciousHardware
            anchors.horizontalCenter: parent.horizontalCenter
            y: 344
            text: "Press Dial to use " + Math.round(v2.prepCoffeeG) + "g"
            color: "#A1A09E"
            font.family: Theme.fontRegular
            font.pixelSize: 19
            font.weight: Font.Medium
        }
    }

    // ---- 2. Ready (`ready`): Pour-only auto-start (no Press needed!)
    Item {
        anchors.fill: parent
        visible: v2.stage === "ready" && !v2.setupMenuOpen

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 56
            text: "START BREW"
            color: v2.highlight.color
            font.family: Theme.fontRegular
            font.pixelSize: 22
            font.weight: Font.Bold
            font.letterSpacing: 2
        }

        // Detected brewer confirmation capsule (when auto-detected via sequential drop or pair match)
        Rectangle {
            visible: v2.hasDetectedBrewer
            anchors.horizontalCenter: parent.horizontalCenter
            y: 88
            height: 32
            width: Math.min(310, readyBrewerRow.implicitWidth + 28)
            radius: 16
            color: "#0D1A15"
            border.color: "#5D5D5D"
            border.width: 1

            Row {
                id: readyBrewerRow
                anchors.centerIn: parent
                spacing: 7

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 7
                    height: 7
                    radius: 3.5
                    color: "#7BEEBF"
                }

                Text {
                    text: v2.prepDetectedBrewerLabel + " · " + v2.prepDetectedBrewerWeightG + "g"
                    color: "#7BEEBF"
                    font.family: Theme.fontRegular
                    font.pixelSize: 18
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: v2.hasDetectedBrewer ? 128 : 100
            text: v2.isGuided && v2.session && v2.session.activeTarget
                ? ("Pour 1 · " + Math.round(Number(v2.session.activeTarget.stopWeightG)) + "g")
                : (v2.doseShortText + " · " + v2.ratioText)
            color: Geo.WATER_BLUE
            font.family: Theme.fontMono
            font.pixelSize: 20
            font.weight: Font.Medium
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            y: v2.hasDetectedBrewer ? 166 : 158
            spacing: 8

            Text {
                id: readyHeroNum
                text: (v2.isGuided && v2.session && v2.session.activeTarget) ? "0" : "0.0g"
                color: Geo.WEIGHT_ORANGE
                font.family: Theme.fontMono
                font.pixelSize: 72
                font.weight: Font.Light
                font.letterSpacing: -2
            }

            Text {
                visible: !!(v2.isGuided && v2.session && v2.session.activeTarget)
                anchors.baseline: readyHeroNum.baseline
                text: "/ " + Math.round(Number(v2.session && v2.session.activeTarget ? v2.session.activeTarget.stopWeightG : 0)) + "g"
                color: Geo.WATER_BLUE
                font.family: Theme.fontMono
                font.pixelSize: 34
                font.weight: Font.Normal
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 274
            text: "Pour to start"
            color: "#E0DCD0"
            font.family: Theme.fontRegular
            font.pixelSize: 24
            font.weight: Font.Medium
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 356
            text: "Tare · Back"
            color: "#898886"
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
                 : v2.highlight.color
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

        // Oversized Hero Weight ALWAYS counting UP (`108 / 120g`) — Weight Orange / Water Blue
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 162
            spacing: 8

            Text {
                id: heroWeightNum
                text: Math.round(v2.liveWeightG) + (v2.isGuided && v2.session && v2.session.activeTarget ? "" : "g")
                color: Geo.WEIGHT_ORANGE
                font.family: Theme.fontMono
                font.pixelSize: (v2.isGuided && v2.session && v2.session.activeTarget) ? 74 : 92
                font.weight: Font.Light
                font.letterSpacing: -4
            }

            Text {
                visible: !!(v2.isGuided && v2.session && v2.session.activeTarget)
                anchors.baseline: heroWeightNum.baseline
                text: "/ " + Math.round(Number(v2.session && v2.session.activeTarget ? v2.session.activeTarget.stopWeightG : 0)) + "g"
                color: Geo.WATER_BLUE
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
            highlightColor: v2.highlight.color
            highlightTint: v2.highlight.tint
        }

        // Between-pour / Drawdown cue (ratio & target water always Water Blue)
        Column {
            visible: v2.stage === "waiting" || v2.stage === "drawdown"
            anchors.horizontalCenter: parent.horizontalCenter
            y: (v2.stage === "drawdown" && v2.session && Number(v2.session.brewerWeightG) > 0) ? 256 : 286
            spacing: 6

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: !v2.isGuided ? ("RATIO " + v2.ringState.ratioLabel)
                    : (v2.session && v2.session.activeTarget
                        ? ("NEXT TARGET " + Math.round(Number(v2.session.activeTarget.stopWeightG)) + "g")
                        : ("TARGET " + v2.targetWaterG + "g REACHED"))
                color: Geo.WATER_BLUE
                font.family: Theme.fontMono
                font.pixelSize: 22
                font.weight: Font.DemiBold
            }

            // Minimal animated lift-only-dripper cue over honey-gold coffee during drawdown
            PourOverGlyph {
                visible: v2.stage === "drawdown" && !!(v2.session && Number(v2.session.brewerWeightG) > 0)
                anchors.horizontalCenter: parent.horizontalCenter
                width: 88
                height: 46
                mode: "lift_brewer"
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: (v2.session && Number(v2.session.brewerWeightG) > 0)
                    ? "LIFT BREWER TO FINISH"
                    : "PRESS DIAL TO FINISH"
                color: "#A1A09E"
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
        visible: v2.stage === "paused" && !v2.setupMenuOpen

        readonly property bool hasLiveYield: !!(v2.session && v2.session.beverageG !== null && v2.session.beverageG !== undefined && Number(v2.session.beverageG) > 0)

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 56
            text: pausedView.hasLiveYield ? "MEASURING YIELD" : "BREWING PAUSED"
            color: pausedView.hasLiveYield ? v2.highlight.color : "#FDC352"
            font.family: Theme.fontRegular
            font.pixelSize: 22
            font.weight: Font.Bold
            font.letterSpacing: 2
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 88
            text: Geo.formatBrewClock(v2.session ? v2.session.elapsedMs : 0)
            color: "#E0DCD0"
            font.family: Theme.fontMono
            font.pixelSize: 26
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 120
            text: pausedView.hasLiveYield
                ? (Math.round(Number(v2.session.beverageG)) + "g")
                : (Math.round(Number(v2.session ? v2.session.waterPouredG : 0)) + "g")
            color: Geo.WEIGHT_ORANGE
            font.family: Theme.fontMono
            font.pixelSize: 66
            font.weight: Font.Light
        }

        // Honey-gold full cup glyph: clarifies leaving/placing the FULL cup/server on scale for yield
        PourOverGlyph {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 196
            width: 88
            height: 46
            mode: pausedView.hasLiveYield ? "yield_cup" : "place_full_cup"
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 250
            text: pausedView.hasLiveYield
                ? ("YIELD · " + Math.round(Number(v2.session ? v2.session.waterPouredG : 0)) + "g POURED")
                : v2.pauseAutoSaveSec > 0
                    ? ("PLACE FULL CUP · " + v2.pauseAutoSaveSec + "s")
                    : ((v2.session && Number(v2.session.brewerWeightG) > 0) ? "PLACE FULL CUP FOR YIELD" : "WATER POURED")
            color: "#E0DCD0"
            font.family: Theme.fontMono
            font.pixelSize: 18
            font.weight: Font.Medium
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 286
            width: 316
            height: 44
            radius: 22
            color: pausedView.hasLiveYield ? v2.highlight.tint : v2.highlight.color
            border.color: pausedView.hasLiveYield ? v2.highlight.color : "transparent"
            border.width: pausedView.hasLiveYield ? 2 : 0

            Text {
                anchors.centerIn: parent
                text: pausedView.hasLiveYield ? "SAVING AUTOMATICALLY…" : "PRESS DIAL TO FINISH"
                color: pausedView.hasLiveYield ? v2.highlight.color : v2.highlight.onColor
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
            color: "#A1A09E"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
        }

        Text {
            visible: !pausedView.hasLiveYield && v2.dialProbe_freePourPours === 0
            anchors.horizontalCenter: parent.horizontalCenter
            y: 374
            text: "TARE · BACK TO SETUP"
            color: "#E0DCD0"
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
            color: v2.highlight.color
            font.family: Theme.fontRegular
            font.pixelSize: 22
            font.weight: Font.Bold
            font.letterSpacing: 2
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 152
            text: Math.round(Number(v2.session ? v2.session.waterPouredG : 0)) + "g"
            color: Geo.WEIGHT_ORANGE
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

    // ---- Brew Settings rotary overlay (opened by Pour Over Setup submenu or Hold Dial)
    SetupMenuOverlay {
        id: setupOverlay
        visible: v2.setupMenuOpen
        session: v2.session
        equipment: PourOverSession.equipment
        highlightColorId: PourOverSession.highlightColorId
        onCloseRequested: {
            const reopenBubble = setupOverlay.returnToBubbleOnClose
            setupOverlay.returnToBubbleOnClose = false
            v2.setupMenuOpen = false
            if (reopenBubble) {
                Nav.openBubble("pourOverSetup")
            }
        }
        onAbortRequested: v2.handleAbort()
        onApplyUpdate: payload => {
            PourOverSession.update(payload)
            PourOverSession.saveDefaults(v2.isGuided ? {
                brewerId: payload.brewerId,
                brewerLabel: payload.brewerLabel,
                brewerWeightG: payload.brewerWeightG,
                vesselName: payload.vesselName,
                serverWeightG: payload.serverWeightG
            } : payload)
        }
        onSelectHighlightColor: colorId => PourOverSession.setHighlightColor(colorId)
    }
}
