// Brew complete (src/components/BrewCompleteScreen/BrewCompleteScreen.tsx), "remove cup" / "click to purge"
// and the purge after them: the cup leaving the drip tray, the shot's weight ("Scale not connected"
// without a scale), "Push to purge" / "Remove cup" and the brew time. Once the purge starts the shot's
// graph replaces them (and stays), with the small piston on the left while it purges.
// - Ordinary brews go home when idle unless the knob was turned (reading the graph).
// - Manual brews hold the graph and present a clean inline 2-choice rotary selector (`Save as profile`
//   in Green / `Done`) right under the ShotGraph so saving a great manual pull is effortless and obvious,
//   while still respecting the Idle sleep timer if left unattended.
import QtQuick
import Dial
import "BrewLogic.js" as Logic

Item {
    id: complete
    anchors.fill: parent
    property bool transitioning: false

    // The socket "action" events this screen sent (a test probe).
    property var sentActions: []
    readonly property var dialProbe_sent: sentActions
    function send(name) {
        sentActions = sentActions.concat([name])
        Backend.action(name)
    }

    readonly property int headerTop: 115
    readonly property string statsName: Stats.name
    readonly property real brewTime: Stats.profileTime
    readonly property real lastBrewWeight: Stats.sensors.w
    readonly property string weight: Logic.brewWeight(lastBrewWeight)
    readonly property bool scaleConnected: !isNaN(lastBrewWeight)
    // Frozen final shot weight (from persisted ShotGraph history, falling back to extraction-end reading)
    // so purging into the drip tray or removing the cup never shows live fluctuating scale weight.
    property real frozenBrewWeight: NaN
    readonly property real graphFinalWeight: shotGraphLoader.item && isFinite(shotGraphLoader.item.finalWeight)
        ? shotGraphLoader.item.finalWeight
        : NaN
    readonly property real finalBrewWeight: isFinite(graphFinalWeight)
        ? graphFinalWeight
        : isFinite(frozenBrewWeight)
            ? frozenBrewWeight
            : Stats.lastExtractedWeight
    readonly property bool hasFinalWeight: isFinite(finalBrewWeight)
    readonly property string finalWeightText: Logic.brewWeight(finalBrewWeight)
    readonly property bool isPurging: statsName === "purge"
    readonly property bool isIdle: statsName === "idle" || statsName === "END_STAGE"
    property bool showPlot: false
    property bool keepGraph: false
    property bool manualGraphReleased: false
    property bool wasManualBrew: false

    // Inline manual-brew completion selector: 0 = Save as profile, 1 = Done.
    property int manualActionIndex: 0
    property bool savingProfile: false
    property bool profileSaved: false
    property bool saveFailed: false

    readonly property bool showManualOverlay: wasManualBrew && showPlot

    // Prefer the profile actually loaded/brewed (`Profiles.lastProfile.profile`) over the Home carousel
    // selection (`Profiles.localProfile`), which can drift if profiles are created/deleted mid-brew.
    readonly property var graphProfile: wasManualBrew || ManualMode.isManualProfile
                                        ? ManualMode.activeProfile
                                        : ((Profiles.lastProfile && Profiles.lastProfile.profile) || Profiles.localProfile)
    readonly property string stateLabel: statsName === "click to purge" ? "Push to purge" : statsName === "remove cup" ? "Remove cup" : ""

    // Test probes
    readonly property bool dialProbe_showPlot: showPlot
    readonly property bool dialProbe_keepGraph: keepGraph
    readonly property string dialProbe_weight: scaleConnected ? weight : ""
    readonly property int dialProbe_manualActionIndex: manualActionIndex
    readonly property bool dialProbe_manualProfileSaved: profileSaved

    onGraphProfileChanged: checkProfile()
    function checkProfile() {
        if (!graphProfile) {
            console.error("History was opened without a profile selected")
            Nav.setScreen("profileHome")
        }
    }
    function manualEffect() {
        if (ManualMode.isManualProfile) {
            wasManualBrew = true
            if (ManualMode.savedManualBrewTime === Stats.profileTime && Stats.profileTime > 0) {
                profileSaved = true
                manualActionIndex = 1
            }
        }
    }
    Connections {
        target: ManualMode
        function onIsManualProfileChanged() { complete.manualEffect() }
        function onSavedManualBrewTimeChanged() {
            if (ManualMode.savedManualBrewTime === Stats.profileTime && Stats.profileTime > 0) {
                complete.profileSaved = true
                complete.manualActionIndex = 1
            }
        }
    }
    function idleEffect() {
        if (!isIdle || Notifications.hasNotifications) return
        if (wasManualBrew && !manualGraphReleased) {
            keepGraph = true
            return
        }
        if (!keepGraph) Nav.setScreen("profileHome")
    }
    onIsIdleChanged: idleEffect()
    onKeepGraphChanged: { idleEffect(); idleTimerEffect() }
    Connections {
        target: Notifications
        function onHasNotificationsChanged() { complete.idleEffect() }
    }
    // An unattended machine does not sit on a held manual graph forever.
    function idleTimerEffect() {
        if (!Idle.isIdle || !wasManualBrew || !keepGraph) return
        Nav.closeBubble()
        Nav.setScreen("idle")
    }
    Connections {
        target: Idle
        function onIsIdleChanged() { complete.idleTimerEffect() }
    }
    onIsPurgingChanged: if (isPurging) showPlot = true
    Component.onCompleted: {
        if (isFinite(Stats.lastExtractedWeight)) {
            frozenBrewWeight = Stats.lastExtractedWeight
        } else if (isFinite(Stats.sensors.w) && !isPurging) {
            frozenBrewWeight = Stats.sensors.w
        }
        checkProfile()
        manualEffect()
        idleEffect()
        idleTimerEffect()
        if (isPurging) showPlot = true
    }

    Timer {
        id: savedExitTimer
        interval: 1200
        repeat: false
        onTriggered: {
            complete.manualGraphReleased = true
            complete.keepGraph = false
            Nav.setScreen("profileHome")
        }
    }

    function saveManualProfile() {
        if (savingProfile || profileSaved) return
        savingProfile = true
        saveFailed = false
        ManualMode.savedManualBrewTime = Stats.profileTime
        ManualMode.createProfileFromManualBrew().then(res => {
            if (res && typeof res === "object" && "error" in res) throw new Error(res.error)
            complete.savingProfile = false
            complete.profileSaved = true
            complete.manualActionIndex = 1
            const savedId = res && res.profile && res.profile.id
            if (savedId && typeof Profiles.focusCreatedProfile === "function") Profiles.focusCreatedProfile(savedId)
            else Profiles.refetch()
            savedExitTimer.restart()
        }).catch(error => {
            console.error("Could not save the manual brew as a profile:", error && error.message ? error.message : error)
            ManualMode.savedManualBrewTime = -1
            complete.savingProfile = false
            complete.saveFailed = true
        })
    }

    function finishManualReview() {
        savedExitTimer.stop()
        manualGraphReleased = true
        keepGraph = false
        if (isIdle) Nav.setScreen("profileHome")
    }

    function brewDoubleClick() {
        const decision = Logic.decideDoubleClick({ name: Stats.name, extracting: Stats.extracting }, { allowFinish: false })
        console.log("doubleClick decision", JSON.stringify({ screen: Nav.screen, decision: decision, name: Stats.name, extracting: Stats.extracting }))
        if (decision) send(decision)
    }
    GestureHandler {
        enabled: !Nav.bubbleInterceptsGesture
        onDoubleClick: complete.brewDoubleClick()
        onClick: {
            if (complete.statsName === "click to purge") {
                complete.send("continue")
                return
            }
            if (complete.showManualOverlay && complete.isIdle) {
                if (complete.manualActionIndex === 0 && !complete.profileSaved) {
                    complete.saveManualProfile()
                } else {
                    complete.finishManualReview()
                }
                return
            }
            if (complete.isIdle && complete.keepGraph) {
                complete.manualGraphReleased = true
                complete.keepGraph = false
            }
        }
        onTurnLeft: {
            complete.keepGraph = true
            if (complete.showManualOverlay) complete.manualActionIndex = 0
        }
        onTurnRight: {
            complete.keepGraph = true
            if (complete.showManualOverlay) complete.manualActionIndex = 1
        }
    }

    // ---- Signature Legacy NavTitle hairline capsule (`MANUAL MODE`) + frozen final shot summary
    Rectangle {
        visible: complete.showManualOverlay
        anchors.horizontalCenter: parent.horizontalCenter
        y: 56
        z: 10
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

    // Frozen final shot weight (`36.4g · 0:34`) — never live scale weight during purge.
    Row {
        visible: complete.showManualOverlay
        anchors.horizontalCenter: parent.horizontalCenter
        y: 92
        z: 10
        spacing: 10

        Text {
            visible: complete.hasFinalWeight
            text: complete.finalWeightText + "g"
            color: Theme.brandYellow
            font.family: Theme.fontMono
            font.pixelSize: 22
            font.weight: Font.Medium
        }

        Text {
            visible: complete.hasFinalWeight
            text: "·"
            color: Theme.menuGray
            font.family: Theme.fontMono
            font.pixelSize: 22
        }

        Text {
            text: Logic.formatTime(complete.brewTime / 1000)
            color: Theme.cream
            font.family: Theme.fontMono
            font.pixelSize: 22
            font.weight: Font.Normal
        }
    }

    // ---- ModularLeft moved 22 px right and 18 px up, content to the left: the small piston
    MiniPurgePiston {
        show: complete.isPurging
        x: 22 + 10
        y: complete.headerTop - 18 + 10 + (248 - height) / 2
    }

    // ---- the graph: ModularRight without padding, from the left edge; the 500 px GraphContainer is
    // squeezed to its content (flex-shrink: 20 + 266 px) and centered in the 250 px, so the plot starts at
    // 117 px, where ShotGraph (which centers its content in the full 480) puts it 127 px down.
    Loader {
        id: shotGraphLoader
        active: complete.showPlot
        y: complete.showManualOverlay
            ? (complete.headerTop + (250 - 286) / 2 + 20 - 150)
            : (complete.headerTop + (250 - 286) / 2 + 20 - 127)
        sourceComponent: ShotGraph {
            profile: complete.graphProfile
            isStatic: complete.showManualOverlay
        }
    }

    // ---- Legacy #F5C444 yellow focus bar menu (`SAVE AS PROFILE` / `DO NOT SAVE`)
    // Obeys 480x480 circular safe chord (R_NO_RING = 216): y=314 (w=304<=352), y=366 (w=240<=272).
    Item {
        visible: complete.showManualOverlay && complete.isIdle
        anchors.fill: parent
        z: 10

        // Saved confirmation bar
        Rectangle {
            visible: complete.profileSaved
            anchors.horizontalCenter: parent.horizontalCenter
            y: 334
            width: 280
            height: 44
            radius: 4
            color: "transparent"
            border.color: Theme.brandYellow
            border.width: 1.5

            Text {
                anchors.centerIn: parent
                text: "SAVED TO PROFILES"
                color: Theme.brandYellow
                font.family: Theme.fontMono
                font.pixelSize: 19
                font.weight: Font.Medium
                font.letterSpacing: 1.8
            }
        }

        // Row 1: SAVE AS PROFILE
        Rectangle {
            visible: !complete.profileSaved
            anchors.horizontalCenter: parent.horizontalCenter
            y: 314
            width: 304
            height: 42
            radius: 4
            readonly property bool focused: complete.manualActionIndex === 0
            color: complete.savingProfile ? "transparent"
                 : focused ? Theme.brandYellow
                 : "transparent"
            border.color: complete.savingProfile ? Theme.brandYellow : "transparent"
            border.width: complete.savingProfile ? 1.5 : 0
            Behavior on color { ColorAnimation { duration: 140 } }

            Text {
                anchors.centerIn: parent
                text: complete.savingProfile ? "SAVING…"
                    : complete.saveFailed ? "RETRY SAVE"
                    : "SAVE AS PROFILE"
                color: complete.savingProfile ? Theme.brandYellow
                     : parent.focused ? Theme.black
                     : Theme.gray7
                font.family: Theme.fontMono
                font.pixelSize: 20
                font.weight: Font.Medium
                font.letterSpacing: 2.0
            }
        }

        // Row 2: DO NOT SAVE
        Rectangle {
            visible: !complete.profileSaved
            anchors.horizontalCenter: parent.horizontalCenter
            y: 366
            width: 240
            height: 42
            radius: 4
            readonly property bool focused: complete.manualActionIndex === 1
            color: focused ? Theme.brandYellow : "transparent"
            Behavior on color { ColorAnimation { duration: 140 } }

            Text {
                anchors.centerIn: parent
                text: "DO NOT SAVE"
                color: parent.focused ? Theme.black : Theme.gray7
                font.family: Theme.fontMono
                font.pixelSize: 20
                font.weight: Font.Medium
                font.letterSpacing: 2.0
            }
        }
    }

    // Calm status cue while purging before the Save / Do not save menu activates
    Text {
        visible: complete.showManualOverlay && !complete.isIdle
        anchors.horizontalCenter: parent.horizontalCenter
        y: 348
        z: 10
        text: "PURGING…"
        color: Theme.gray7
        font.family: Theme.fontMono
        font.pixelSize: 18
        font.letterSpacing: 2.0
    }

    // ---- before the purge
    Item {
        anchors.fill: parent
        visible: !complete.showPlot

        RemoveCupAnimation {
            x: 230 - width
            y: complete.headerTop + 10 + (230 - height) / 2
        }

        // ModularRight: WeightContainer (padding 4 / 7, gap 3) and the state label, centered
        readonly property real rightHeight: weightBox.height + (complete.stateLabel.length ? 15 : 0)
        Item {
            id: weightBox
            x: 250
            y: complete.headerTop + 10 + (230 - parent.rightHeight) / 2
            width: 220
            height: 4 + (complete.scaleConnected ? 60 : 15) + 7
            Text {
                id: weightValue
                visible: complete.scaleConnected
                y: 4
                height: 60
                verticalAlignment: Text.AlignVCenter
                text: complete.weight
                color: "white"
                font.family: Theme.fontMono
                font.pixelSize: 60
                font.letterSpacing: -1.2
            }
            Text {
                visible: complete.scaleConnected
                x: weightValue.implicitWidth + 3
                y: 4
                height: 30
                verticalAlignment: Text.AlignVCenter
                text: "g"
                color: "#99e7e7e7"
                font.family: Theme.fontRegular
                font.pixelSize: 25
                font.letterSpacing: -0.25
            }
            Text {
                visible: !complete.scaleConnected
                y: 4
                height: 15
                verticalAlignment: Text.AlignVCenter
                text: "Scale not connected"
                color: "#f44336"
                font.family: Theme.fontRegular
                font.weight: Font.Light
                font.pixelSize: 15
                font.letterSpacing: 3
                font.capitalization: Font.AllUppercase
            }
        }
        Text {
            visible: complete.stateLabel.length > 0
            x: 250
            y: weightBox.y + weightBox.height
            height: 15
            verticalAlignment: Text.AlignVCenter
            text: complete.stateLabel
            color: "#99e7e7e7"
            font.family: Theme.fontRegular
            font.weight: Font.Light
            font.pixelSize: 15
            font.letterSpacing: 3
            font.capitalization: Font.AllUppercase
        }

        // ModularFooter: "Brew time" and the time (Mono 40 px light), 13 px apart
        Text {
            x: 30
            y: complete.headerTop + 250 + 10
            width: 420
            height: 15
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: "Brew time"
            color: "#99e7e7e7"
            font.family: Theme.fontRegular
            font.weight: Font.Light
            font.pixelSize: 15
            font.letterSpacing: 3
            font.capitalization: Font.AllUppercase
        }
        Text {
            x: 30
            y: complete.headerTop + 250 + 10 + 15 + 13
            width: 420
            height: 40
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: Logic.formatTime(complete.brewTime / 1000)
            color: "white"
            font.family: Theme.fontMono
            font.weight: Font.Light
            font.pixelSize: 40
            font.letterSpacing: -0.8
        }
    }
}
