// Community (src/components/Settings/Community/Community.tsx, Community.css), in the bubble: the automatic
// shot backup to Community, driven by the C++ uploader (Dial.Native's Community singleton; the Tauri
// commands community_* in the React Dial).
//   - not connected: a pairing QR code is requested once (with the machine's serial) and shown with its
//     countdown; "Try again" after a failure or when it expired. Becoming connected while pairing shows
//     "Connected to Community" (Done returns to the settings).
//   - connected: status, last upload, pending shots, retry state; Back, Pause / Resume uploads, Disconnect
//     (with a confirmation: Cancel / Disconnect).
//   - unavailable (and while the uploader does not exist in this build): "Community Unavailable".
// Layout: covers the full 480 x 480 circular display (shifted -60 px when inside Bubble's 420 px panel) so
// the heading, subtitle, QR code, expiry countdown, and action pills sit dead-center at (240, 240) with
// generous bezel clearance on all four corners.
import QtQuick
import Dial
import Dial.Native

Item {
    id: screen
    anchors.fill: parent
    property bool inBubble: false

    // The uploader (SettingsStore.community: Dial.Native's Community, or the tests' stand-in).
    readonly property var uploader: SettingsStore.community
    readonly property bool communityAvailable: !!uploader
    readonly property var status: communityAvailable ? uploader.status : null
    readonly property bool statusPending: communityAvailable && !status
    readonly property bool connected: !!status && status.connected === true
    // Without the uploader the React hook's query fails: shown here as the unavailable state.
    readonly property bool unavailable: !communityAvailable || (!!status && status.state === "unavailable")

    property string mode: "overview"           // overview | connected-success | disconnect
    property int activeAction: 0
    property string pairingUrl: ""
    property double pairingExpiresAt: 0         // s since the epoch, 0 = none
    property double now: Math.floor(Date.now() / 1000)
    property bool enrollmentAttempted: false
    property bool enrollmentInFlight: false
    property bool pairingWasActive: false
    property string enrollmentError: ""        // beginEnrollment.error
    property bool enrollmentPending: false
    property string operationPending: ""       // "paused" | "disconnect" while one runs
    property string operationError: ""

    readonly property bool pairingExpired: pairingExpiresAt > 0 && now >= pairingExpiresAt
    readonly property bool busy: enrollmentPending || operationPending !== ""
    readonly property string error: enrollmentError || operationError

    readonly property var actions: {
        if (!connected) {
            if (unavailable) return ["Back"]
            return enrollmentError || pairingExpired ? ["Try again", "Back"] : ["Back"]
        }
        return ["Back", status && status.paused ? "Resume uploads" : "Pause uploads", "Disconnect"]
    }
    readonly property var shownActions: mode === "disconnect" ? ["Cancel", "Disconnect"]
                                       : mode === "connected-success" ? ["Done"] : actions
    readonly property string dialFocusedLabel: shownActions[Math.min(activeAction, shownActions.length - 1)] || ""

    // ---- the uploader's answers
    Connections {
        target: screen.uploader
        ignoreUnknownSignals: true
        function onEnrollmentResult(result) {
            if (!screen.enrollmentPending) return
            screen.enrollmentPending = false
            screen.enrollmentInFlight = false
            if (!result || result.error) {
                screen.enrollmentError = String(result && result.error ? result.error : "Could not create a secure code")
                return
            }
            screen.pairingUrl = String(result.qrUrl || "")
            screen.pairingExpiresAt = Number(result.expiresAt || 0)
            screen.now = Math.floor(Date.now() / 1000)
        }
        function onOperationFinished(op, error) {
            const pending = screen.operationPending
            screen.operationPending = ""
            if (error) {
                screen.operationError = error
                return
            }
            screen.operationError = ""
            if (pending === "disconnect" || op === "disconnect") {
                screen.mode = "overview"
                screen.activeAction = 0
            }
        }
    }

    function startEnrollment() {
        if (enrollmentInFlight || connected || !communityAvailable) return
        enrollmentAttempted = true
        enrollmentInFlight = true
        pairingWasActive = true
        enrollmentError = ""
        pairingUrl = ""
        pairingExpiresAt = 0
        enrollmentPending = true
        uploader.beginEnrollment(Device.info && Device.info.serial ? String(Device.info.serial) : "")
    }
    // The first enrollment starts once the status and the device info are known.
    function maybeStartEnrollment() {
        if (!communityAvailable || statusPending || Device.infoPending || connected || unavailable || pairingUrl
                || enrollmentPending || enrollmentAttempted)
            return
        startEnrollment()
    }
    // As the React effect, after the bindings that depend on the change have settled.
    Component.onCompleted: Qt.callLater(maybeStartEnrollment)
    onStatusChanged: Qt.callLater(maybeStartEnrollment)
    onEnrollmentAttemptedChanged: Qt.callLater(maybeStartEnrollment)
    Connections {
        target: Device
        function onInfoChanged() { Qt.callLater(screen.maybeStartEnrollment) }
    }

    onConnectedChanged: {
        if (connected && pairingWasActive) {
            pairingWasActive = false
            mode = "connected-success"
            pairingUrl = ""
            pairingExpiresAt = 0
            activeAction = 0
        }
    }

    // The countdown, while a code is out.
    Timer {
        interval: 1000
        repeat: true
        running: screen.pairingExpiresAt > 0
        onTriggered: screen.now = Math.floor(Date.now() / 1000)
    }

    function goBack() { Nav.openBubble("settings") }

    GestureHandler {
        // useHandleGestures without an ignore condition (inside the bubble).
        enabled: screen.inBubble || !Nav.bubbleInterceptsGesture
        onTurnLeft: {
            if (screen.mode === "connected-success") return
            screen.activeAction = Math.max(screen.activeAction - 1, 0)
        }
        onTurnRight: {
            if (screen.mode === "connected-success") return
            const max = screen.mode === "disconnect" ? 1 : screen.actions.length - 1
            screen.activeAction = Math.min(screen.activeAction + 1, max)
        }
        onPressDown: {
            if (screen.busy) return
            if (screen.mode === "connected-success") {
                screen.mode = "overview"
                screen.activeAction = 0
                screen.goBack()
                return
            }
            if (screen.mode === "disconnect") {
                if (screen.activeAction === 0) {
                    screen.mode = "overview"
                    return
                }
                screen.operationError = ""
                screen.operationPending = "disconnect"
                screen.uploader.disconnect()
                return
            }
            const action = screen.actions[screen.activeAction]
            if (action === "Try again") {
                screen.pairingUrl = ""
                screen.pairingExpiresAt = 0
                screen.enrollmentError = ""
                screen.enrollmentAttempted = false
            } else if (action === "Pause uploads" || action === "Resume uploads") {
                screen.operationError = ""
                screen.operationPending = "paused"
                screen.uploader.setUploadPaused(action === "Pause uploads")
            } else if (action === "Disconnect") {
                screen.mode = "disconnect"
                screen.activeAction = 0
            } else if (action === "Back") {
                screen.goBack()
            }
        }
    }

    // toLocaleString([], { hour: "2-digit", minute: "2-digit" }) in the Dial's en-US webview: "02:05 PM".
    function formatTimestamp(value) {
        if (!value) return "Not yet"
        return Qt.formatTime(new Date(value * 1000), "hh:mm AP")
    }
    function readableError(value) {
        if (!value) return "None"
        return String(value).replace(/_/g, " ")
    }

    // ---- what each state shows: [{ kind, text }] laid out in one column
    readonly property bool connecting: mode === "overview" && !connected && !unavailable
    readonly property int secondsLeft: Math.max((pairingExpiresAt > 0 ? pairingExpiresAt : now) - now, 0)
    readonly property string title: mode === "disconnect" ? "Disconnect Community?"
                                  : mode === "connected-success" ? "Connected to Community"
                                  : unavailable && !connected ? "Community Unavailable"
                                  : !connected ? "Connect to Community" : "Community"
    readonly property string copy: mode === "disconnect" ? "Future uploads will stop. Shots already stored in Community will remain in your account."
                                 : mode === "connected-success" ? "New shots will be uploaded privately to your account."
                                 : unavailable && !connected ? "Automatic backup could not access its storage. Brewing and Espresso remain available. Restart the Dial after checking machine storage."
                                 : !connected ? "Cloud Sync. Brew Profiles. Friends."
                                 : ""
    readonly property string placeholderText: pairingExpired ? "Secure code expired"
                                            : enrollmentError ? "Could not create a secure code" : "Creating secure code..."
    readonly property string connectHint: pairingExpired ? "Choose Try again to create a new secure code."
                                        : pairingUrl ? "Expires in: "
                                                       + Math.floor(secondsLeft / 60) + ":" + String(secondsLeft % 60).padStart(2, "0")
                                        : "Keep this screen open while Community prepares the connection."
    readonly property string errorText: mode === "connected-success" ? ""
                                      : unavailable && !connected && mode === "overview" ? readableError(status ? status.lastError : null)
                                      : error ? error : ""
    readonly property bool showQr: connecting && pairingUrl !== "" && !pairingExpired

    readonly property string dialProbe_communityMode: mode === "overview" ? (connected ? "connected" : unavailable ? "unavailable" : "connect") : mode
    function dialProbe_qrGeometry() {
        if (!qrCard.visible) return null
        const p = qrCard.mapToItem(null, 0, 0)
        return { x: p.x, y: p.y, width: qrCard.width, height: qrCard.height }
    }

    // Cover the full 480x480 circular display even when mounted inside Bubble's
    // 420 px panel (offset +60 px), on true #000000 OLED black with standard NavTitle
    // clearance so nothing ever collides with the top capsule or round bezel.
    Rectangle {
        id: backdrop
        x: screen.inBubble ? -60 : 0
        y: 0
        width: Theme.viewport
        height: Theme.viewport
        color: Theme.black

        // Signature NavTitle hairline capsule when opened inside the Quick Settings bubble
        // (full-screen route already renders NavTitle at y = 60).
        Rectangle {
            visible: screen.inBubble
            anchors.horizontalCenter: parent.horizontalCenter
            y: 56
            width: 240
            height: 28
            radius: 14
            color: "transparent"
            border.color: Theme.pillBorder
            border.width: 1

            Text {
                anchors.centerIn: parent
                text: "COMMUNITY"
                color: Theme.white
                font.family: Theme.fontMono
                font.weight: Font.Light
                font.pixelSize: 16
                font.letterSpacing: 3.0
            }
        }

        Item {
            id: box
            anchors.horizontalCenter: parent.horizontalCenter
            y: 96
            width: 340
            height: parent.height - 136

            Column {
                id: column
                width: box.width
                anchors.verticalCenter: parent.verticalCenter
                spacing: screen.connecting ? 10 : 12

                Column {
                    width: parent.width
                    spacing: screen.connecting ? 4 : 8

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: screen.connecting ? 280 : parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: screen.title
                        color: Theme.cream
                        font.family: Theme.fontRegular
                        font.weight: Font.Light
                        font.pixelSize: screen.connecting ? 20 : 22
                    }
                    Text {
                        visible: text.length > 0 && !screen.connecting
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Math.min(parent.width, 310)
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: screen.copy
                        color: Theme.gray7
                        font.family: Theme.fontRegular
                        font.pixelSize: 18
                        lineHeight: 22
                        lineHeightMode: Text.FixedHeight
                    }
                }

                // Centered 184 px QR code inside a 208 x 208 white card (12 px quiet zone).
                Rectangle {
                    id: qrCard
                    visible: screen.showQr
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 208
                    height: 208
                    radius: 8
                    color: Theme.white
                    QrCode {
                        x: 12
                        y: 12
                        width: 184
                        height: 184
                        value: screen.pairingUrl
                        level: "L"
                    }
                }
                // Compact QR placeholder while preparing code
                Rectangle {
                    visible: screen.connecting && !screen.showQr
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 164
                    height: 164
                    radius: 8
                    color: "transparent"
                    border.width: 1
                    border.color: Theme.pillBorder
                    Text {
                        x: 14
                        y: 14
                        width: parent.width - 28
                        height: parent.height - 28
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        wrapMode: Text.WordWrap
                        text: screen.placeholderText
                        color: Theme.gray7
                        font.family: Theme.fontRegular
                        font.pixelSize: 18
                        lineHeight: 22
                        lineHeightMode: Text.FixedHeight
                    }
                }
                Text {
                    visible: screen.connecting
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 300
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: screen.pairingUrl ? screen.connectHint : "PROFILES · SHOTS · LIVE"
                    color: Theme.gray7
                    font.family: Theme.fontMono
                    font.pixelSize: 16
                    font.letterSpacing: 1.2
                }

                // Status key/value grid when connected
                Item {
                    id: grid
                    visible: screen.mode === "overview" && screen.connected
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 300
                    height: 4 * rowHeight + 3 * 8
                    readonly property real rowHeight: statusValue.implicitHeight
                    readonly property real valueX: 300 - Math.max(statusValue.implicitWidth, lastValue.implicitWidth,
                                                                  pendingValue.implicitWidth, retryValue.implicitWidth)
                    component GridLabel: Text {
                        color: Theme.gray7
                        font.family: Theme.fontRegular
                        font.pixelSize: 18
                    }
                    component GridValue: Text {
                        x: grid.valueX
                        color: Theme.cream
                        font.family: Theme.fontMono
                        font.pixelSize: 18
                    }
                    GridLabel { y: 0; text: "Status" }
                    GridValue { id: statusValue; y: 0; text: screen.status && screen.status.paused ? "Paused" : "Connected" }
                    GridLabel { y: grid.rowHeight + 8; text: "Last upload" }
                    GridValue { id: lastValue; y: grid.rowHeight + 8; text: screen.formatTimestamp(screen.status ? screen.status.lastSuccessAt : null) }
                    GridLabel { y: 2 * (grid.rowHeight + 8); text: "Pending" }
                    GridValue { id: pendingValue; y: 2 * (grid.rowHeight + 8); text: screen.status ? String(screen.status.pendingCount) : "" }
                    GridLabel { y: 3 * (grid.rowHeight + 8); text: "Retry" }
                    GridValue { id: retryValue; y: 3 * (grid.rowHeight + 8); text: screen.readableError(screen.status ? screen.status.lastError : null) }
                }

                // Signature Legacy #F5C444 yellow focus bars (4 px radius, ALL CAPS Mono)
                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 10
                    Repeater {
                        model: screen.shownActions.length
                        delegate: Rectangle {
                            required property int index
                            readonly property bool active: screen.mode === "connected-success" || index === screen.activeAction
                            readonly property string label: screen.busy && active && screen.mode === "overview"
                                                            ? "Working..." : screen.shownActions[index]
                            width: Math.max(screen.shownActions.length === 1 ? 200 : 108, pillText.implicitWidth + 28)
                            height: 38
                            radius: 4
                            color: active ? Theme.brandYellow : "transparent"
                            Text {
                                id: pillText
                                anchors.centerIn: parent
                                text: parent.label
                                color: parent.active ? Theme.black : Theme.gray7
                                font.family: Theme.fontMono
                                font.pixelSize: 18
                                font.letterSpacing: 1.6
                                font.capitalization: Font.AllUppercase
                            }
                        }
                    }
                }

                Item {
                    visible: screen.errorText.length > 0
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: errorLabel.width
                    height: errorLabel.height + 12
                    Text {
                        id: errorLabel
                        y: 6
                        width: Math.min(implicitWidth, 280)
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: screen.errorText
                        color: Theme.dataRed
                        font.family: Theme.fontRegular
                        font.pixelSize: 16
                    }
                }
            }
        }
    }
}
