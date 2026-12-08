// Thin backend-driven Refined Approach A Pour Over V2 screen for the 480x480 OLED Dial.
// Consumes PourOverSession.state (pushed over Socket.IO `pour_over` from meticulous-backend)
// and dispatches rotary / press gestures via /api/v2/pour-over/session/*.
// Enforces a hard >= 18px typography floor everywhere, notch-only outer ring (zero perimeter text),
// and unified flow number + horizontal pace bar directly beneath the hero weight.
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

    readonly property string dialProbe_freePourStage: stage
    readonly property int dialProbe_freePourPours: session && Array.isArray(session.pours) ? session.pours.length : 0

    function handleAbort() {
        setupMenuOpen = false
        Nav.setBubbleDisplay({ visible: false, component: "" })
        PourOverSession.abort().then(() => Nav.setScreen("profileHome"))
    }

    GestureHandler {
        enabled: !v2.transitioning && !Nav.bubbleInterceptsGesture

        onTurnLeft: {
            if (v2.setupMenuOpen) {
                setupOverlay.handleTurn("left")
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "ready") {
                const nextDose = Geo.stepDoseG(v2.doseG, "left")
                PourOverSession.update({ doseG: nextDose })
            }
        }

        onTurnRight: {
            if (v2.setupMenuOpen) {
                setupOverlay.handleTurn("right")
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "ready") {
                const nextDose = Geo.stepDoseG(v2.doseG, "right")
                PourOverSession.update({ doseG: nextDose })
            }
        }

        onClick: {
            if (v2.setupMenuOpen) {
                setupOverlay.handleClick()
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "ready") {
                setupOverlay.open()
                v2.setupMenuOpen = true
                return
            }
            if (v2.stage === "pouring" || v2.stage === "waiting") {
                PourOverSession.finish({})
                return
            }
            if (v2.stage === "replace_server") {
                PourOverSession.finish({ skipBeverage: true })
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

        onContext: {
            if (v2.setupMenuOpen) {
                v2.setupMenuOpen = false
                return
            }
            if (v2.stage === "waiting_for_rig" || v2.stage === "ready") {
                PourOverSession.update({ tareNow: true })
            }
        }
    }

    // ---- Background OLED canvas + outer 300-degree notch-only ring
    Rectangle {
        anchors.fill: parent
        color: "#090b0c"
    }

    PourOverRing {
        visible: v2.stage !== "result" && !v2.setupMenuOpen
        progressFraction: v2.ringState.progressFraction
        notches: v2.ringState.notches
    }

    // ---- 1. Pre-Brew (waiting_for_rig | ready): 0-click auto-tare + Twist Dose / Press Setup
    Item {
        anchors.fill: parent
        visible: (v2.stage === "waiting_for_rig" || v2.stage === "ready") && !v2.setupMenuOpen

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 66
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

        // Equipment + Water Temp pill (>= 18px)
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 102
            width: Math.min(340, pillText.implicitWidth + 28)
            height: 36
            radius: 18
            color: "#141a1e"
            border.color: "#2a353d"
            border.width: 1

            Text {
                id: pillText
                anchors.centerIn: parent
                width: Math.min(312, implicitWidth)
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignHCenter
                text: {
                    const brewer = v2.session && v2.session.brewerLabel ? v2.session.brewerLabel : "Brewer"
                    const server = v2.session && v2.session.vesselName ? (" · " + v2.session.vesselName) : ""
                    return brewer + server + " · " + v2.tempC + "°C"
                }
                color: "#cbd5e1"
                font.family: Theme.fontRegular
                font.pixelSize: 18
                font.weight: Font.Medium
            }
        }

        // Oversized Hero Dose (+ scaled Target Water in Guided mode)
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 162
            spacing: 12

            Text {
                text: (Math.abs(v2.doseG - Math.round(v2.doseG)) < 0.05 ? Math.round(v2.doseG) : v2.doseG.toFixed(1)) + "g"
                color: "#ffffff"
                font.family: Theme.fontMono
                font.pixelSize: v2.isGuided ? 76 : 92
                font.weight: Font.Light
                font.letterSpacing: -3
            }

            Text {
                visible: v2.isGuided
                anchors.baseline: parent.children[0].baseline
                text: "→ " + Math.round(Number(v2.session ? v2.session.targetWaterG : 0)) + "g"
                color: "#94a3b8"
                font.family: Theme.fontMono
                font.pixelSize: 34
                font.weight: Font.Normal
            }
        }

        // Primary ready callout (>= 22px)
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 282
            text: v2.stage === "ready" ? "START POURING" : "PLACE RIG ON SCALE"
            color: v2.stage === "ready" ? "#34d399" : "#fbbf24"
            font.family: Theme.fontRegular
            font.pixelSize: 24
            font.weight: Font.Bold
            font.letterSpacing: 1.5
        }

        // Concise gesture hint (>= 18px)
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 332
            text: "TWIST DOSE · PRESS SETUP"
            color: "#94a3b8"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
            font.letterSpacing: 1.2
        }
    }

    // ---- 2. Active Brew (pouring | waiting): Top-to-Bottom Rhythm
    // Stage + Timer at top -> Oversized Hero Weight in center -> Unified Flow Number + Pace Bar below
    Item {
        anchors.fill: parent
        visible: (v2.stage === "pouring" || v2.stage === "waiting") && !v2.setupMenuOpen

        // Stage headline (>= 20px)
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 62
            text: Geo.stageHeadline(v2.session)
            color: v2.stage === "pouring" ? "#34d399" : "#fbbf24"
            font.family: Theme.fontRegular
            font.pixelSize: 22
            font.weight: Font.Bold
            font.letterSpacing: 2
        }

        // Brew timer directly below stage headline
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 94
            text: Geo.formatBrewClock(v2.session ? v2.session.elapsedMs : 0)
            color: "#e7e3da"
            font.family: Theme.fontMono
            font.pixelSize: 36
            font.weight: Font.Normal
        }

        // Oversized Hero Weight (Guided: `124 / 150g` | Free Pour: `136g` + ratio pill)
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 164
            spacing: 8

            Text {
                id: heroWeightNum
                text: Math.round(v2.liveWeightG) + (v2.isGuided && v2.session && v2.session.activeTarget ? "" : "g")
                color: "#ffffff"
                font.family: Theme.fontMono
                font.pixelSize: (v2.isGuided && v2.session && v2.session.activeTarget) ? 74 : 96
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

        // Unified Flow Number + Horizontal Pace Bar right beneath hero weight
        FlowPaceBar {
            visible: v2.stage === "pouring"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 288
            flowGps: v2.liveFlowGps
            activeTarget: v2.session ? v2.session.activeTarget : null
        }

        // Between-pour cue (ratio in Free Pour or Lift Brewer / Next Pour prompt, >= 18px)
        Column {
            visible: v2.stage === "waiting"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 292
            spacing: 8

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: !v2.isGuided ? ("RATIO " + v2.ringState.ratioLabel)
                    : (v2.session && v2.session.activeTarget
                        ? ("NEXT TARGET " + Math.round(Number(v2.session.activeTarget.stopWeightG)) + "g")
                        : "LIFT BREWER TO FINISH")
                color: "#e7e3da"
                font.family: Theme.fontMono
                font.pixelSize: 22
                font.weight: Font.DemiBold
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "LIFT BREWER OR PRESS TO END"
                color: "#94a3b8"
                font.family: Theme.fontRegular
                font.pixelSize: 18
                font.weight: Font.Medium
            }
        }
    }

    // ---- 3. Finishing / Measuring / Replace Server
    Item {
        anchors.fill: parent
        visible: (v2.stage === "finish_requested" || v2.stage === "measuring" || v2.stage === "replace_server") && !v2.setupMenuOpen

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 158
            width: 340
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: v2.stage === "measuring" ? "MEASURING BREW"
                : v2.stage === "replace_server" ? "SERVER REMOVED"
                : "LIFT BREWER"
            color: "#ffffff"
            font.family: Theme.fontRegular
            font.pixelSize: 32
            font.weight: Font.Bold
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 226
            width: 340
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: v2.stage === "replace_server" ? "PUT SERVER BACK ON SCALE" : "KEEP SERVER ON SCALE"
            color: "#94a3b8"
            font.family: Theme.fontRegular
            font.pixelSize: 20
            font.weight: Font.Medium
        }

        Text {
            visible: v2.stage === "replace_server"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 340
            text: "PRESS DIAL TO SKIP"
            color: "#fbbf24"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.DemiBold
        }
    }

    // ---- 4. Result Summary (>= 18px everywhere)
    Item {
        anchors.fill: parent
        visible: v2.stage === "result" && !v2.setupMenuOpen

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 58
            text: "BREW COMPLETE"
            color: "#34d399"
            font.family: Theme.fontRegular
            font.pixelSize: 20
            font.weight: Font.Bold
            font.letterSpacing: 2
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 94
            text: v2.session && v2.session.beverageG !== null && v2.session.beverageG !== undefined
                ? (Math.round(Number(v2.session.beverageG)) + "g")
                : (Math.round(Number(v2.session ? v2.session.waterPouredG : 0)) + "g")
            color: "#ffffff"
            font.family: Theme.fontMono
            font.pixelSize: 92
            font.weight: Font.Light
            font.letterSpacing: -4
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 196
            text: v2.session && v2.session.beverageG !== null && v2.session.beverageG !== undefined ? "BREWED YIELD" : "WATER POURED"
            color: "#94a3b8"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
            font.letterSpacing: 1.5
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 256
            spacing: 24

            Column {
                spacing: 4
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "POURED"
                    color: "#94a3b8"
                    font.family: Theme.fontRegular
                    font.pixelSize: 18
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Math.round(Number(v2.session ? v2.session.waterPouredG : 0)) + "g"
                    color: "#ffffff"
                    font.family: Theme.fontMono
                    font.pixelSize: 26
                }
            }

            Column {
                spacing: 4
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "RETAINED"
                    color: "#94a3b8"
                    font.family: Theme.fontRegular
                    font.pixelSize: 18
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: v2.session && v2.session.retainedG !== null && v2.session.retainedG !== undefined
                        ? (Math.round(Number(v2.session.retainedG)) + "g") : "—"
                    color: "#ffffff"
                    font.family: Theme.fontMono
                    font.pixelSize: 26
                }
            }

            Column {
                spacing: 4
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "TIME"
                    color: "#94a3b8"
                    font.family: Theme.fontRegular
                    font.pixelSize: 18
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Geo.formatBrewClock(v2.session ? v2.session.elapsedMs : 0)
                    color: "#ffffff"
                    font.family: Theme.fontMono
                    font.pixelSize: 26
                }
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 372
            text: "PRESS FOR HISTORY"
            color: "#e7e3da"
            font.family: Theme.fontRegular
            font.pixelSize: 19
            font.weight: Font.DemiBold
            font.letterSpacing: 1.5
        }
    }

    // ---- Press Setup 4-card rotary overlay
    SetupMenuOverlay {
        id: setupOverlay
        visible: v2.setupMenuOpen
        session: v2.session
        equipment: PourOverSession.equipment
        onCloseRequested: v2.setupMenuOpen = false
        onApplyUpdate: payload => PourOverSession.update(payload)
    }
}
