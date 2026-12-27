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
    property int resultToChartDelayMs: 10000
    property int resultChartCountdownSec: 0

    readonly property var session: PourOverSession.state
    readonly property var highlight: Geo.highlightById(PourOverSession.highlightColorId)
    readonly property string stage: session && session.stage ? String(session.stage) : "waiting_for_rig"
    readonly property bool isGuided: !!(session && session.mode === "profile" && Number(session.targetWaterG) > 0)
    readonly property var ringState: Geo.computeRingState(session)
    readonly property real liveWeightG: Math.max(0, Number(session ? session.weightG : 0))
    readonly property real liveFlowGps: Math.max(0, Number(session ? session.flowGps : 0))
    readonly property real doseG: draftDoseG > 0 ? draftDoseG : Number(session ? session.doseG : 15)
    readonly property real tempC: Math.round(Number(session ? session.temperatureC : 93))
    readonly property var countdown: Geo.prePourCountdownState(session)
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
    readonly property int dialProbe_resultChartCountdownSec: resultChartCountdownSec

    function openResultChart() {
        resultToChartTimer.stop()
        resultCountdownTick.stop()
        resultChartCountdownSec = 0
        if (stage !== "result" || setupMenuOpen) return
        if (Nav.screen !== "freePour" && Nav.screen !== "guidedPourOver") return
        Nav.setScreen("freePourHistory")
    }

    function handleAbort() {
        resultToChartTimer.stop()
        resultCountdownTick.stop()
        resultChartCountdownSec = 0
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

    Timer {
        id: resultToChartTimer
        interval: v2.resultToChartDelayMs
        repeat: false
        onTriggered: v2.openResultChart()
    }

    Timer {
        id: resultCountdownTick
        interval: 1000
        repeat: true
        onTriggered: {
            if (v2.resultChartCountdownSec > 1) {
                v2.resultChartCountdownSec -= 1
            } else {
                v2.resultChartCountdownSec = 0
                stop()
            }
        }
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
        if (stage !== "result") {
            resultToChartTimer.stop()
            resultCountdownTick.stop()
            resultChartCountdownSec = 0
        }
        const wasBrewing = _prevStage === "pouring"
            || _prevStage === "waiting"
            || _prevStage === "drawdown"
            || _prevStage === "paused"
        _prevStage = stage
        // Hold Screen 5 (Brew Complete / Yield summary) for 10s so the user can read
        // their beverage yield & water total, then switch automatically to the chart.
        if (stage === "result" && wasBrewing && !setupMenuOpen) {
            resultChartCountdownSec = Math.max(1, Math.ceil(resultToChartDelayMs / 1000))
            resultToChartTimer.restart()
            resultCountdownTick.restart()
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
                v2.openResultChart()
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
        visible: !v2.setupMenuOpen
        progressFraction: v2.stage === "result"
            ? 1.0
            : v2.countdown.active
                ? v2.countdown.fraction
                : (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee")
                    ? (v2.confirmingPreloadedDose ? v2.confirmRingProgress : v2.prepAutoArmProgress)
                    : v2.ringState.progressFraction
        notches: (v2.stage === "result" || v2.countdown.active) ? [] : v2.ringState.notches
        progressColor: v2.stage === "result" || v2.stage === "paused"
            ? Theme.brandYellow
            : v2.countdown.active
                ? (v2.countdown.dueNow ? "#7BEEBF" : Theme.brandYellow)
                : v2.highlight.color
        passedNotchColor: v2.stage === "result" || v2.stage === "paused"
            ? Theme.brandYellow
            : v2.countdown.active
                ? (v2.countdown.dueNow ? "#7BEEBF" : Theme.brandYellow)
                : v2.highlight.color
        activeNotchColor: v2.highlight.id === "gold" ? "#ffffff" : Theme.brandYellow
    }

    // High-visibility inner halo strictly inside the 222px ring (r=206 -> never clipped by bezel)
    Rectangle {
        visible: v2.countdown.active && !v2.setupMenuOpen
        anchors.centerIn: parent
        width: 412
        height: 412
        radius: 206
        color: "transparent"
        border.color: v2.countdown.dueNow ? "#7BEEBF" : "#FDC352"
        border.width: 4
        opacity: 0.9

        SequentialAnimation on opacity {
            running: v2.countdown.active && !v2.setupMenuOpen
            loops: Animation.Infinite
            NumberAnimation { from: 0.95; to: 0.16; duration: 480; easing.type: Easing.InOutSine }
            NumberAnimation { from: 0.16; to: 0.95; duration: 480; easing.type: Easing.InOutSine }
        }
    }

    // ---- 1. Ultra-Minimal Setup (`waiting_for_rig` | `weigh_coffee`)
    // Every element obeys Geo.safeChordWidth(y, h, true) so nothing ever touches the ring or bezel.
    Item {
        id: unifiedSetupView
        anchors.fill: parent
        visible: (v2.stage === "waiting_for_rig" || v2.stage === "weigh_coffee") && !v2.setupMenuOpen

        readonly property bool hasCoffee: v2.prepRigSettled && v2.prepCoffeeG >= 0.5
        readonly property bool showCoffeeCount: v2.confirmingPreloadedDose || hasCoffee

        // Legacy NavTitle hairline capsule (Profile · Temp) at y=72 (W_safe=212 -> fits cleanly)
        Rectangle {
            id: setupTitlePill
            anchors.horizontalCenter: parent.horizontalCenter
            y: 72
            height: 28
            width: Math.min(220, Geo.safeChordWidth(y, height, true))
            radius: 14
            color: "transparent"
            border.color: Theme.pillBorder
            border.width: 1

            Text {
                anchors.centerIn: parent
                width: parent.width - 20
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                maximumLineCount: 1
                text: v2.isGuided ? String(v2.session.profileName || "POUR OVER").toUpperCase() : "FREE POUR"
                color: Theme.white
                font.family: Theme.fontMono
                font.weight: Font.Light
                font.pixelSize: 18
                font.letterSpacing: 1.2
            }
        }

        // Quiet brewer / auto-detected brewer + water temperature metadata line directly under NavTitle
        Row {
            id: setupBrewerRow
            visible: !v2.prepSuspiciousHardware
            anchors.horizontalCenter: parent.horizontalCenter
            y: 106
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
                width: Math.min(implicitWidth, Geo.safeChordWidth(106, 22, true) - (v2.hasDetectedBrewer ? 18 : 0))
                text: v2.activeBrewerCapsuleText.length > 0
                    ? (v2.activeBrewerCapsuleText + " · " + v2.tempC + "°C")
                    : (v2.tempC + "°C")
                color: v2.hasDetectedBrewer ? "#7BEEBF" : Theme.gray7
                font.family: Theme.fontMono
                font.pixelSize: 18
                font.weight: v2.hasDetectedBrewer ? Font.DemiBold : Font.Normal
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }

        // Hero numeric readout (clean white Mono Light matching SettingNumerical / Legacy Dial)
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 132
            width: Geo.safeChordWidth(y, 88, true)
            horizontalAlignment: Text.AlignHCenter
            text: {
                if (v2.confirmingPreloadedDose) return v2.animatedConfirmDoseG.toFixed(1) + "g"
                if (v2.prepSuspiciousHardware) return "+" + Math.round(v2.prepCoffeeG) + "g"
                if (unifiedSetupView.hasCoffee) return v2.prepCoffeeG.toFixed(1) + "g"
                if (v2.prepRigSettled) return "0.0g"
                return v2.doseShortText
            }
            color: v2.prepSuspiciousHardware ? Theme.brandYellow
                 : (v2.prepRigSettled && !unifiedSetupView.showCoffeeCount) ? Theme.gray7
                 : Theme.white
            font.family: Theme.fontMono
            font.pixelSize: 82
            font.weight: Font.Light
            font.letterSpacing: -3
        }

        // Scaled ratio / target line (always Water Blue; hidden on anomaly so amber warning stands alone)
        Text {
            visible: !v2.prepSuspiciousHardware
            anchors.horizontalCenter: parent.horizontalCenter
            y: 222
            width: Geo.safeChordWidth(y, 26, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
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
            y: 250
            width: 96
            height: 56
            mode: v2.hasDetectedBrewer ? "detected" : "setup"
        }

        // Single calm action prompt
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: v2.prepSuspiciousHardware ? 256 : (setupGlyph.visible ? 310 : 282)
            width: Geo.safeChordWidth(y, 28, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: {
                if (v2.prepSuspiciousHardware) return "Brewer? Press Tare"
                if (v2.confirmingPreloadedDose || v2.prepAutoArmProgress > 0.05) return "Starting brew…"
                if (v2.prepRigSettled) return "Add coffee"
                return "Place Brewer + Server"
            }
            color: v2.prepSuspiciousHardware ? "#FDC352"
                 : (v2.confirmingPreloadedDose || v2.prepAutoArmProgress > 0.05) ? v2.highlight.color
                 : "#E0DCD0"
            font.family: Theme.fontRegular
            font.pixelSize: 24
            font.weight: v2.prepSuspiciousHardware ? Font.Bold : Font.Medium
            font.letterSpacing: 0.3
        }

        // Contextual bottom cue
        Text {
            visible: !v2.prepRigSettled && !v2.confirmingPreloadedDose
            anchors.horizontalCenter: parent.horizontalCenter
            y: 348
            width: Geo.safeChordWidth(y, 22, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: "Context · Settings"
            color: "#A1A09E"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
        }

        Text {
            visible: !v2.prepRigSettled && !v2.confirmingPreloadedDose
            anchors.horizontalCenter: parent.horizontalCenter
            y: 374
            width: Geo.safeChordWidth(y, 22, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: "2× PRESS · EXIT"
            color: "#898886"
            font.family: Theme.fontMono
            font.pixelSize: 18
            font.weight: Font.Medium
        }

        Text {
            visible: v2.prepRigSettled && !unifiedSetupView.showCoffeeCount && !v2.prepSuspiciousHardware
            anchors.horizontalCenter: parent.horizontalCenter
            y: 356
            width: Geo.safeChordWidth(y, 24, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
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
            width: Geo.safeChordWidth(y, 24, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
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
            y: 66
            width: Geo.safeChordWidth(y, 26, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: "START BREW"
            color: v2.highlight.color
            font.family: Theme.fontRegular
            font.pixelSize: 22
            font.weight: Font.Bold
            font.letterSpacing: 1.8
        }

        // Detected brewer confirmation capsule (when auto-detected via sequential drop or pair match)
        Rectangle {
            id: readyBrewerPill
            visible: v2.hasDetectedBrewer
            anchors.horizontalCenter: parent.horizontalCenter
            y: 96
            height: 30
            readonly property int maxPillWidth: Geo.safeChordWidth(y, height, true)
            width: Math.min(maxPillWidth, readyBrewerText.implicitWidth + 38)
            radius: 15
            color: "#0D1A15"
            border.color: "#5D5D5D"
            border.width: 1

            Row {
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
                    id: readyBrewerText
                    width: Math.min(implicitWidth, readyBrewerPill.width - 34)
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
            y: v2.hasDetectedBrewer ? 132 : 104
            width: Geo.safeChordWidth(y, 24, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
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
            y: v2.hasDetectedBrewer ? 168 : 158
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
            width: Geo.safeChordWidth(y, 28, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: "Pour to start"
            color: "#E0DCD0"
            font.family: Theme.fontRegular
            font.pixelSize: 24
            font.weight: Font.Medium
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 356
            width: Geo.safeChordWidth(y, 22, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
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

        // 3A. Unmistakable Full-Center 5-Second Pre-Pour Countdown (`5..4..3..2..1 -> POUR`)
        Item {
            id: countdownTakeover
            anchors.fill: parent
            visible: v2.countdown.active

            readonly property int activeSec: v2.countdown.secondsLeft
            onActiveSecChanged: {
                if (visible && activeSec > 0) {
                    countdownPopAnim.restart()
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 68
                width: Geo.safeChordWidth(y, 26, true)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: v2.countdown.dueNow
                    ? ("POUR " + v2.countdown.pourNumber + " NOW")
                    : ("POUR " + v2.countdown.pourNumber + " IN")
                color: v2.countdown.dueNow ? "#7BEEBF" : "#FDC352"
                font.family: Theme.fontRegular
                font.pixelSize: 22
                font.weight: Font.Bold
                font.letterSpacing: 1.8
            }

            // Giant center countdown digit (5, 4, 3, 2, 1) or POUR!
            Text {
                id: countdownHero
                anchors.horizontalCenter: parent.horizontalCenter
                y: v2.countdown.dueNow ? 140 : 104
                width: Geo.safeChordWidth(y, 132, true)
                horizontalAlignment: Text.AlignHCenter
                text: v2.countdown.dueNow ? "POUR" : String(v2.countdown.secondsLeft)
                color: v2.countdown.dueNow ? "#7BEEBF" : "#FDC352"
                font.family: v2.countdown.dueNow ? Theme.fontRegular : Theme.fontMono
                font.pixelSize: v2.countdown.dueNow ? 76 : 124
                font.weight: Font.Bold
                font.letterSpacing: v2.countdown.dueNow ? 3 : -2
                transformOrigin: Item.Center

                NumberAnimation on scale {
                    id: countdownPopAnim
                    from: 1.16
                    to: 1.0
                    duration: 240
                    easing.type: Easing.OutCubic
                }
            }

            // Target weight for the upcoming pour in crisp Water Blue
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 254
                width: Geo.safeChordWidth(y, 34, true)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: v2.countdown.waterG > 0
                    ? ("+" + v2.countdown.waterG + "g → " + v2.countdown.stopWeightG + "g")
                    : ("→ " + v2.countdown.stopWeightG + "g")
                color: Geo.WATER_BLUE
                font.family: Theme.fontMono
                font.pixelSize: 28
                font.weight: Font.DemiBold
            }

            // Live weight & brew clock so user never loses time context
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 302
                width: Geo.safeChordWidth(y, 26, true)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: Math.round(v2.liveWeightG) + "g · " + Geo.formatBrewClock(v2.session ? v2.session.elapsedMs : 0)
                color: "#E0DCD0"
                font.family: Theme.fontMono
                font.pixelSize: 22
                font.weight: Font.Normal
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 344
                width: Geo.safeChordWidth(y, 22, true)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: v2.countdown.dueNow ? "Start pouring now" : "Get kettle ready"
                color: "#A1A09E"
                font.family: Theme.fontRegular
                font.pixelSize: 18
                font.weight: Font.Medium
            }
        }

        // 3B. Normal Active Pour / Waiting / Drawdown Telemetry
        Item {
            anchors.fill: parent
            visible: !v2.countdown.active

            // Single command slot (POUR N OF M | EASE OFF | STOP POURING | WAIT | DRAWDOWN)
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 66
                width: Geo.safeChordWidth(y, 26, true)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: Geo.stageHeadline(v2.session)
                color: v2.approachState === "stop" || v2.approachState === "ease_off" ? "#FDC352"
                     : v2.highlight.color
                font.family: Theme.fontRegular
                font.pixelSize: 22
                font.weight: Font.Bold
                font.letterSpacing: 1.6
            }

            // Brew timer directly below command
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 98
                width: Geo.safeChordWidth(y, 38, true)
                horizontalAlignment: Text.AlignHCenter
                text: Geo.formatBrewClock(v2.session ? v2.session.elapsedMs : 0)
                color: "#E0DCD0"
                font.family: Theme.fontMono
                font.pixelSize: 34
                font.weight: Font.Normal
            }

            // Oversized Hero Weight ALWAYS counting UP (`108 / 120g`) — Weight Orange / Water Blue
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 158
                spacing: 8

                Text {
                    id: heroWeightNum
                    text: Math.round(v2.liveWeightG) + (v2.isGuided && v2.session && v2.session.activeTarget ? "" : "g")
                    color: Geo.WEIGHT_ORANGE
                    font.family: Theme.fontMono
                    font.pixelSize: (v2.isGuided && v2.session && v2.session.activeTarget) ? 74 : 90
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
                y: 280
                flowGps: v2.liveFlowGps
                activeTarget: v2.session ? v2.session.activeTarget : null
                highlightColor: v2.highlight.color
                highlightTint: v2.highlight.tint
            }

            // Between-pour / Drawdown cue (ratio & target water always Water Blue)
            Column {
                visible: v2.stage === "waiting" || v2.stage === "drawdown"
                anchors.horizontalCenter: parent.horizontalCenter
                y: (v2.stage === "drawdown" && v2.session && Number(v2.session.brewerWeightG) > 0) ? 250 : 284
                spacing: 4

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Geo.safeChordWidth(260, 26, true)
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: !v2.isGuided ? ("RATIO " + v2.ringState.ratioLabel)
                        : (v2.session && v2.session.activeTarget
                            ? ("NEXT TARGET " + Math.round(Number(v2.session.activeTarget.stopWeightG)) + "g")
                            : ("TARGET " + v2.targetWaterG + "g REACHED"))
                    color: Geo.WATER_BLUE
                    font.family: Theme.fontMono
                    font.pixelSize: 22
                    font.weight: Font.DemiBold
                }

                // Minimal animated lift-only-dripper cue over honey-gold coffee during drawdown (56px tall -> zero clipping)
                PourOverGlyph {
                    visible: v2.stage === "drawdown" && !!(v2.session && Number(v2.session.brewerWeightG) > 0)
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 96
                    height: 56
                    mode: "lift_brewer"
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Geo.safeChordWidth(342, 22, true)
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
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
    }

    // ---- 4. Paused (`paused`): Legacy NavTitle + #F5C444 yellow focus bar + honey-gold full-cup yield cue
    Item {
        id: pausedView
        anchors.fill: parent
        visible: v2.stage === "paused" && !v2.setupMenuOpen

        readonly property bool hasLiveYield: !!(v2.session && v2.session.beverageG !== null && v2.session.beverageG !== undefined && Number(v2.session.beverageG) > 0)

        // Legacy NavTitle hairline capsule at y=72 (W_safe=212 -> never elides!)
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 72
            height: 28
            width: Math.min(220, Geo.safeChordWidth(y, height, true))
            radius: 14
            color: "transparent"
            border.color: Theme.pillBorder
            border.width: 1

            Text {
                anchors.centerIn: parent
                width: parent.width - 18
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: (pausedView.hasLiveYield ? "YIELD · " : "PAUSED · ") + Geo.formatBrewClock(v2.session ? v2.session.elapsedMs : 0)
                color: Theme.white
                font.family: Theme.fontMono
                font.weight: Font.Light
                font.pixelSize: 18
                font.letterSpacing: 1.4
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 108
            width: Geo.safeChordWidth(y, 78, true)
            horizontalAlignment: Text.AlignHCenter
            text: pausedView.hasLiveYield
                ? (Math.round(Number(v2.session.beverageG)) + "g")
                : (Math.round(Number(v2.session ? v2.session.waterPouredG : 0)) + "g")
            color: Theme.white
            font.family: Theme.fontMono
            font.pixelSize: 72
            font.weight: Font.Light
            font.letterSpacing: -2
        }

        // Honey-gold full cup glyph: clarifies leaving/placing the FULL cup/server on scale for yield
        PourOverGlyph {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 190
            width: 96
            height: 56
            mode: pausedView.hasLiveYield ? "yield_cup" : "place_full_cup"
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 252
            width: Geo.safeChordWidth(y, 24, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: pausedView.hasLiveYield
                ? ("YIELD · " + Math.round(Number(v2.session ? v2.session.waterPouredG : 0)) + "g POURED")
                : v2.pauseAutoSaveSec > 0
                    ? ("PLACE FULL CUP · " + v2.pauseAutoSaveSec + "s")
                    : ((v2.session && Number(v2.session.brewerWeightG) > 0) ? "PLACE FULL CUP FOR YIELD" : "WATER POURED")
            color: Theme.cream
            font.family: Theme.fontMono
            font.pixelSize: 18
            font.weight: Font.Medium
        }

        // Signature Legacy #F5C444 yellow focus bar (replaces bright cyan iOS pill!)
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 288
            width: Math.min(280, Geo.safeChordWidth(y, 42, true))
            height: 42
            radius: 4
            color: pausedView.hasLiveYield ? "transparent" : Theme.brandYellow
            border.color: pausedView.hasLiveYield ? Theme.brandYellow : "transparent"
            border.width: pausedView.hasLiveYield ? 1.5 : 0

            Text {
                anchors.centerIn: parent
                width: parent.width - 20
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: pausedView.hasLiveYield ? "SAVING…" : "FINISH BREW"
                color: pausedView.hasLiveYield ? Theme.brandYellow : Theme.black
                font.family: Theme.fontMono
                font.pixelSize: 20
                font.weight: Font.Medium
                font.letterSpacing: 2.0
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 346
            width: Geo.safeChordWidth(y, 22, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: "SET BACK TO CONTINUE"
            color: Theme.gray7
            font.family: Theme.fontMono
            font.pixelSize: 18
            font.weight: Font.Normal
        }

        Text {
            visible: !pausedView.hasLiveYield && v2.dialProbe_freePourPours === 0
            anchors.horizontalCenter: parent.horizontalCenter
            y: 374
            width: Geo.safeChordWidth(y, 22, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: "TARE · BACK TO SETUP"
            color: Theme.cream
            font.family: Theme.fontMono
            font.pixelSize: 18
            font.weight: Font.Medium
        }
    }

    // ---- 5. Brew Complete / Yield Captured (Screen 5 — Legacy NavTitle + #F5C444 ring, 10s hold -> chart)
    Item {
        id: resultCard
        anchors.fill: parent
        visible: v2.stage === "result" && !v2.setupMenuOpen

        readonly property bool hasBeverage: !!(v2.session && v2.session.beverageG !== null && v2.session.beverageG !== undefined && Number(v2.session.beverageG) > 0)
        readonly property int waterInt: Math.round(Number(v2.session ? v2.session.waterPouredG : 0))
        readonly property int beverageInt: hasBeverage ? Math.round(Number(v2.session.beverageG)) : 0
        readonly property int retainedInt: (v2.session && v2.session.retainedG !== null && v2.session.retainedG !== undefined)
            ? Math.max(0, Math.round(Number(v2.session.retainedG)))
            : (hasBeverage ? Math.max(0, waterInt - beverageInt) : 0)

        // Legacy NavTitle hairline capsule at y=72 (W_safe=212 -> "BREW COMPLETE" never elides!)
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 72
            height: 28
            width: Math.min(220, Geo.safeChordWidth(y, height, true))
            radius: 14
            color: "transparent"
            border.color: Theme.pillBorder
            border.width: 1

            Text {
                anchors.centerIn: parent
                width: parent.width - 18
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: "BREW COMPLETE"
                color: Theme.white
                font.family: Theme.fontMono
                font.weight: Font.Light
                font.pixelSize: 18
                font.letterSpacing: 1.4
            }
        }

        // Honey-gold full coffee vessel glyph
        PourOverGlyph {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 104
            width: 96
            height: 54
            mode: "yield_cup"
            animated: false
        }

        // Crisp white Mono Light hero (matches Legacy Gauge numerals)
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 156
            width: Geo.safeChordWidth(y, 84, true)
            horizontalAlignment: Text.AlignHCenter
            text: resultCard.hasBeverage
                ? (resultCard.beverageInt + "g")
                : (resultCard.waterInt + "g")
            color: Theme.white
            font.family: Theme.fontMono
            font.pixelSize: 78
            font.weight: Font.Light
            font.letterSpacing: -3
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 242
            spacing: 6

            Text {
                visible: resultCard.hasBeverage
                text: "BEVERAGE"
                color: Theme.brandYellow
                font.family: Theme.fontMono
                font.pixelSize: 20
                font.weight: Font.Medium
            }
            Text {
                visible: resultCard.hasBeverage
                text: "·"
                color: Theme.menuGray
                font.family: Theme.fontMono
                font.pixelSize: 20
            }
            Text {
                text: resultCard.hasBeverage ? (resultCard.waterInt + "g WATER") : "WATER POURED"
                color: Geo.WATER_BLUE
                font.family: Theme.fontMono
                font.pixelSize: 20
                font.weight: Font.Medium
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 274
            width: Geo.safeChordWidth(y, 24, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: resultCard.hasBeverage && resultCard.retainedInt > 0
                ? (resultCard.retainedInt + "g RETAINED · " + Geo.formatBrewClock(v2.session ? v2.session.elapsedMs : 0))
                : (Geo.formatBrewClock(v2.session ? v2.session.elapsedMs : 0)
                    + (v2.dialProbe_freePourPours > 0 ? (" · " + v2.dialProbe_freePourPours + " POURS") : ""))
            color: Theme.gray7
            font.family: Theme.fontMono
            font.pixelSize: 18
            font.weight: Font.Normal
        }

        Text {
            visible: v2.activeBrewerCapsuleText.length > 0
            anchors.horizontalCenter: parent.horizontalCenter
            y: 302
            width: Geo.safeChordWidth(y, 24, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: v2.activeBrewerCapsuleText
            color: Theme.gray6
            font.family: Theme.fontMono
            font.pixelSize: 18
            font.weight: Font.Normal
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 346
            width: Geo.safeChordWidth(y, 24, true)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: v2.resultChartCountdownSec > 0
                ? ("CHART IN " + v2.resultChartCountdownSec + "s · PRESS")
                : "PRESS FOR CHART"
            color: Theme.cream
            font.family: Theme.fontMono
            font.pixelSize: 18
            font.weight: Font.Medium
            font.letterSpacing: 1.0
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
