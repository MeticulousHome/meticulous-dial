// Factory reset (src/components/Settings/Advanced/FactoryReset.tsx), in the bubble or full-screen:
// centered circular-safe warning, then "Factory reset" (surgical Red) and "Back" (Legacy yellow, focused first).
// Factory reset asks for the machine's serial on the circle keyboard (over the whole screen); a matching serial
// (case and surrounding spaces ignored) wipes the Community uploader's local state (Community.factoryResetLocal,
// when it exists) and calls GET /machine/factory_reset?confirm=true, showing the loading ring while it runs and
// after it succeeded. A wrong serial clears the field and says "Serial does not match"; cancelling returns to
// the warning.
import QtQuick
import Dial
import Dial.Native

Item {
    id: screen
    anchors.fill: parent
    property bool inBubble: false

    property int activeIndex: 1
    property bool serialPromptOpen: false
    property string serialInput: ""
    property bool serialRejected: false
    // useFactoryReset: idle | pending | success | error
    property string resetState: "idle"

    readonly property string deviceSerial: Device.info && Device.info.serial !== undefined && Device.info.serial !== null
                                           ? String(Device.info.serial).trim() : ""
    readonly property bool loading: resetState === "pending" || resetState === "success" || (serialPromptOpen && Device.infoPending)

    readonly property var settings: [
        { key: "factory_reset", label: "Factory reset", danger: true, barWidth: 280 },
        { key: "back3", label: "Back", danger: false, barWidth: 220 }
    ]
    readonly property string dialFocusedLabel: serialPromptOpen || loading ? "" : settings[activeIndex].label
    readonly property string dialProbe_resetState: resetState

    function openSerialPrompt() {
        serialInput = ""
        serialRejected = false
        serialPromptOpen = true
    }
    function closeSerialPrompt() {
        serialInput = ""
        serialRejected = false
        serialPromptOpen = false
    }

    // api.ts factoryReset: the local Community state first (a failure aborts), then the backend.
    function factoryReset() {
        resetState = "pending"
        new Promise((resolve, reject) => {
            const uploader = SettingsStore.community
            if (uploader) {
                const error = uploader.factoryResetLocal()
                if (error) { reject(new Error(error)); return }
            }
            resolve()
        }).then(() => Api.factoryReset()).then(data => {
            if (data && data.error) throw new Error(data.error)
            console.log("Factory Reset successfull.")
            resetState = "success"
        }).catch(error => {
            console.error("Error during factory reset", error && error.message ? error.message : error)
            resetState = "error"
        })
    }

    GestureHandler {
        enabled: !(screen.serialPromptOpen || !Nav.bubbleInterceptsGesture) && !screen.loading
        onTurnLeft: screen.activeIndex = Math.max(screen.activeIndex - 1, 0)
        onTurnRight: screen.activeIndex = Math.min(screen.activeIndex + 1, screen.settings.length - 1)
        onPressDown: {
            if (screen.settings[screen.activeIndex].key === "factory_reset") screen.openSerialPrompt()
            else Nav.openBubble("advancedSettings")
        }
    }

    // .loading-center is position: fixed: the whole display, also in the bubble.
    Item {
        visible: screen.loading
        x: screen.inBubble ? -60 : 0
        width: 480
        height: 480
        LoadingScreen {}
    }

    // ---- Centered circular-safe warning & Legacy #F5C444 / Red focus bars on pure #000000 OLED
    Rectangle {
        visible: !screen.loading && !screen.serialPromptOpen
        x: screen.inBubble ? -60 : 0
        y: 0
        width: Theme.viewport
        height: Theme.viewport
        color: Theme.black

        // Signature NavTitle hairline capsule (y = 56)
        Rectangle {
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
                text: "FACTORY RESET"
                color: Theme.white
                font.family: Theme.fontMono
                font.weight: Font.Light
                font.pixelSize: 16
                font.letterSpacing: 3.0
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 118
            width: 280
            horizontalAlignment: Text.AlignHCenter
            text: "WARNING"
            color: Theme.brandYellow
            font.family: Theme.fontMono
            font.pixelSize: 19
            font.letterSpacing: 1.8
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 154
            width: 340
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: "This operation cannot be undone"
            color: Theme.cream
            font.family: Theme.fontRegular
            font.weight: Font.Light
            font.pixelSize: 20
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 190
            width: 310
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: "Profiles and logs will be permanently removed."
            color: Theme.gray7
            font.family: Theme.fontRegular
            font.pixelSize: 18
            lineHeight: 23
            lineHeightMode: Text.FixedHeight
        }

        // Centered Legacy focus bars strictly inside the 480x480 circular safe chord
        Repeater {
            model: screen.settings.length
            delegate: Rectangle {
                required property int index
                readonly property var entry: screen.settings[index]
                readonly property bool active: index === screen.activeIndex
                anchors.horizontalCenter: parent.horizontalCenter
                y: 274 + index * 52
                width: entry.barWidth
                height: 42
                radius: 4
                color: active ? (entry.danger ? Theme.dataRed : Theme.brandYellow) : "transparent"

                Text {
                    anchors.centerIn: parent
                    text: parent.entry.label
                    color: parent.active ? Theme.black : (parent.entry.danger ? "#C95A49" : Theme.gray7)
                    font.family: Theme.fontMono
                    font.pixelSize: 20
                    font.letterSpacing: 2.0
                    font.capitalization: Font.AllUppercase
                }
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 396
            width: 240
            horizontalAlignment: Text.AlignHCenter
            text: screen.activeIndex === 0 ? "PRESS TO ENTER SERIAL" : "PRESS TO CANCEL"
            color: Theme.menuGray
            font.family: Theme.fontMono
            font.pixelSize: 16
            font.letterSpacing: 1.4
        }
    }

    // ---- the serial prompt: .factory-reset-serial-keyboard covers the whole 480 px screen.
    Rectangle {
        visible: screen.serialPromptOpen && !screen.loading
        x: screen.inBubble ? -60 : 0
        width: 480
        height: 480
        color: Theme.bubble
        Loader {
            anchors.fill: parent
            active: screen.serialPromptOpen
            sourceComponent: CircleKeyboard {
                name: screen.serialRejected ? "Serial does not match" : "Enter Serial Number"
                defaultValue: screen.serialInput
                ignoreGestures: !Nav.bubbleInterceptsGesture || screen.loading
                onSubmitted: (input) => {
                    if (screen.deviceSerial.length > 0 && input.trim().toLowerCase() === screen.deviceSerial.toLowerCase()) {
                        screen.serialRejected = false
                        screen.factoryReset()
                        return
                    }
                    screen.serialRejected = true
                    screen.serialInput = ""
                }
                onCancelled: screen.closeSerialPrompt()
                onEdited: (input) => {
                    screen.serialInput = input
                    screen.serialRejected = false
                }
            }
        }
    }
}
