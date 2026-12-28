// Manual mode V2 Ready screen: 1 press starts immediately with remembered defaults (temperature,
// weight stop, max pressure, max flow, starting control). Twisting toggles starting control
// between Pressure (Green) and Flow (Blue); pressing Context opens QuickSettings with Manual Setup
// at the top; double-pressing returns to Home.
import QtQuick
import Dial
import "ManualSetup.js" as ManualSetup

Item {
    id: setup
    anchors.fill: parent
    property bool transitioning: false

    // Value from ComplexProfileConverter.head_template on 'prepare' stage.
    readonly property int pistonOnPurgePosition: 73

    property bool starting: false
    property bool requiresPurge: false
    property bool awaitingPressDown: true
    property bool _alive: true

    readonly property bool isFlow: ManualMode.setupStart === "flow"
    readonly property color channelColor: isFlow
        ? Constants.MANUAL_TARGET_COLORS.flow
        : Constants.MANUAL_TARGET_COLORS.pressure
    readonly property string pillText: ManualSetup.formatReadyPill(ManualMode.setupTemperature, ManualMode.setupFinalWeight)
    readonly property string maxPressureText: ManualSetup.formatCompactNumber(ManualMode.setupMaxPressure) + " bar"
    readonly property string maxFlowText: ManualSetup.formatCompactNumber(ManualMode.setupMaxFlow) + " ml/s"

    // Test probes
    readonly property string dialProbe_manualStep: "ready"
    readonly property real dialProbe_manualTemperature: ManualMode.setupTemperature
    readonly property real dialProbe_manualWeight: ManualMode.setupFinalWeight
    readonly property real dialProbe_manualMaxPressure: ManualMode.setupMaxPressure
    readonly property real dialProbe_manualMaxFlow: ManualMode.setupMaxFlow
    readonly property string dialProbe_manualStart: ManualMode.setupStart

    function syncPurge() {
        const pos = Stats.sensorData.m_pos
        requiresPurge = !!pos && pos < pistonOnPurgePosition
    }
    Connections {
        target: Stats
        function onSensorDataChanged() { setup.syncPurge() }
    }

    // OLED burn-in & sleep safety: unattended Ready screen returns to idle sleep.
    function checkIdle() {
        if (!Idle.isIdle || starting) return
        Nav.closeBubble()
        Nav.setScreen("idle")
    }
    Connections {
        target: Idle
        function onIsIdleChanged() { setup.checkIdle() }
    }

    Component.onCompleted: {
        syncPurge()
        checkIdle()
        ManualMode.loadSetupProfile(!ManualMode.setupLoaded)
    }
    Component.onDestruction: _alive = false

    function exitToHome() {
        Nav.closeBubble()
        Nav.setScreen("profileHome")
    }

    function isError(data) { return !!(data && typeof data === "object" && "error" in data) }
    function message(error) { return error && error.message ? error.message : String(error) }

    function confirm() {
        if (starting) return
        starting = true
        const applied = ManualMode.buildAppliedSetupProfile()
        ManualMode.setupProfile = applied
        const fail = () => {
            if (!setup._alive) return
            setup.starting = false
        }
        Api.saveProfile(applied).catch(error => {
            console.error("SaveProfile error: ", message(error))
            return undefined
        }).then(saved => {
            if (!saved || isError(saved)) {
                console.error("Failed saving the manual profile")
                fail()
                return
            }
            return Api.loadProfileFromJSON(applied).catch(error => {
                console.error("LoadProfileData error: ", message(error))
                return undefined
            }).then(loaded => {
                if (!(typeof loaded === "object" && loaded && "name" in loaded)) {
                    console.error("Failed loading the manual profile")
                    fail()
                    return
                }
                Profiles.lastProfile = { profile: applied, load_time: Date.now() / 1000 }
                Profiles.profileStarting = true
                return Api.executeAction("start").catch(error => {
                    console.error("Start profile error: ", message(error))
                    return undefined
                }).then(response => {
                    if (response && !isError(response)) {
                        Nav.setScreen(setup.requiresPurge ? "manual-purge" : "heating")
                        return
                    }
                    Profiles.profileStarting = false
                    console.error("Failed starting the manual profile")
                    fail()
                })
            })
        })
    }

    function toggleStartControl() {
        const next = ManualMode.setupStart === "flow" ? "pressure" : "flow"
        ManualMode.setupStart = next
    }

    GestureHandler {
        enabled: !Nav.bubbleInterceptsGesture && !setup.starting
        onPressDown: setup.awaitingPressDown = false
        onTurnLeft: setup.toggleStartControl()
        onTurnRight: setup.toggleStartControl()
        onClick: {
            if (setup.awaitingPressDown) {
                setup.awaitingPressDown = false
                return
            }
            setup.confirm()
        }
        onDoubleClick: setup.exitToHome()
    }

    // Pure black OLED canvas (Earned Rings Only: no decorative ring on static mode-choice screens)
    Rectangle {
        anchors.fill: parent
        color: Theme.black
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

    // Remembered temperature + weight stop cleanly below NavTitle
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 114
        text: setup.pillText
        color: Theme.gray7
        font.family: Theme.fontMono
        font.pixelSize: 18
        font.letterSpacing: 1.4
    }

    // Center focal control selector: `‹ PRESSURE ›` (Green) ↔ `‹ FLOW ›` (Blue)
    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 196
        spacing: 20

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "‹"
            color: Theme.menuGray
            font.family: Theme.fontRegular
            font.pixelSize: 30
            font.weight: Font.Light
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: setup.isFlow ? "FLOW" : "PRESSURE"
            color: setup.channelColor
            font.family: Theme.fontMono
            font.pixelSize: 44
            font.weight: Font.Light
            font.letterSpacing: 2.4
            Behavior on color { ColorAnimation { duration: 180 } }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "›"
            color: Theme.menuGray
            font.family: Theme.fontRegular
            font.pixelSize: 30
            font.weight: Font.Light
        }
    }

    // Quiet limits readout directly below: `9 bar · 10 ml/s` in canonical telemetry colors
    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 278
        spacing: 10

        Text {
            text: setup.maxPressureText
            color: Constants.MANUAL_TARGET_COLORS.pressure
            opacity: setup.isFlow ? 0.65 : 0.92
            font.family: Theme.fontMono
            font.pixelSize: 20
            font.weight: Font.Normal
            Behavior on opacity { NumberAnimation { duration: 180 } }
        }

        Text {
            text: "·"
            color: Theme.menuGray
            font.family: Theme.fontMono
            font.pixelSize: 20
        }

        Text {
            text: setup.maxFlowText
            color: Constants.MANUAL_TARGET_COLORS.flow
            opacity: setup.isFlow ? 0.92 : 0.65
            font.family: Theme.fontMono
            font.pixelSize: 20
            font.weight: Font.Normal
            Behavior on opacity { NumberAnimation { duration: 180 } }
        }
    }

    // Calm bottom cream prompt + standardized exit cue
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 356
        text: "Press to start"
        color: Theme.cream
        font.family: Theme.fontRegular
        font.pixelSize: 22
        font.weight: Font.Light
    }

    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 392
        text: "2× PRESS · EXIT"
        color: Theme.menuGray
        font.family: Theme.fontMono
        font.pixelSize: 16
        font.letterSpacing: 1.4
    }
}
