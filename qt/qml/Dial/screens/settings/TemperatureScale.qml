// Temperature mode (Classic / Precise), a full-screen route opened from Brew Settings.
// Canonical stored profile temperatures are ALWAYS in the Classic (legacy) scale for full
// compatibility; this setting switches the display & editing unit only.
// Switching Classic -> Precise opens a circular confirmation notice matching Notification.qml.
import QtQuick
import Dial

Item {
    id: screen
    anchors.fill: parent
    property bool transitioning: false

    readonly property var settings: BackendSettings.data
    readonly property string current: settings && settings.temperature_scale !== undefined
        ? String(settings.temperature_scale) : "classic"

    property bool confirmPreciseOpen: false
    property int confirmChoice: 0   // 0 = Use Precise, 1 = Cancel

    readonly property var choices: [
        { key: "classic", label: "Classic" },
        { key: "precise", label: "Precise" },
        { key: "back", label: "Back" }
    ]
    readonly property var options: choices.map(c => ({ key: c.key, label: c.label,
                                                       annotation: c.key === current ? "current" : "" }))

    readonly property string dialFocusedLabel: confirmPreciseOpen
        ? (confirmChoice === 0 ? "Use Precise" : "Cancel")
        : choices[menu.activeIndex].label
    readonly property bool dialProbe_confirmPreciseOpen: confirmPreciseOpen

    function selectedIndex() {
        const i = choices.findIndex(c => settings && c.key === settings.temperature_scale)
        return i >= 0 ? i : 0
    }
    property bool initializedFromSettings: false
    Component.onCompleted: {
        menu.activeIndex = selectedIndex()
        initializedFromSettings = !!settings
    }
    onSettingsChanged: {
        if (!initializedFromSettings && settings) {
            menu.activeIndex = selectedIndex()
            initializedFromSettings = true
        }
    }

    GestureHandler {
        enabled: !(Nav.bubbleInterceptsGesture || !screen.settings)
        onTurnLeft: {
            if (screen.confirmPreciseOpen) {
                screen.confirmChoice = Math.max(0, screen.confirmChoice - 1)
                return
            }
            menu.previous()
        }
        onTurnRight: {
            if (screen.confirmPreciseOpen) {
                screen.confirmChoice = Math.min(1, screen.confirmChoice + 1)
                return
            }
            menu.next()
        }
        onPressDown: {
            if (screen.confirmPreciseOpen) {
                const confirmed = screen.confirmChoice === 0
                screen.confirmPreciseOpen = false
                if (confirmed) {
                    BackendSettings.update({ temperature_scale: "precise" }).catch(() => {})
                }
                return
            }
            const selected = screen.choices[menu.activeIndex].key
            if (selected === "back") {
                Nav.setScreen(Nav.prev || "profileHome")
                Nav.setBubbleDisplay({ visible: true, component: "brewSettings" })
                return
            }
            if (selected === "precise" && screen.current !== "precise") {
                screen.confirmChoice = 0
                screen.confirmPreciseOpen = true
                return
            }
            BackendSettings.update({ temperature_scale: selected }).catch(() => {})
        }
    }

    OptionsMenu {
        id: menu
        visible: !screen.confirmPreciseOpen
        options: screen.options
        marqueeMinTextLength: 100000
    }

    // ---- Circular confirmation notice when switching Classic -> Precise (matches Notification.qml)
    Item {
        id: confirmOverlay
        anchors.fill: parent
        visible: screen.confirmPreciseOpen

        Rectangle {
            anchors.fill: parent
            radius: 240
            color: Qt.rgba(0, 0, 0, 0.92)
        }

        Column {
            x: 68
            y: 66
            width: 344
            spacing: 14

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: "PRECISE MODE"
                color: Theme.brandYellow
                font.family: Theme.fontMono
                font.pixelSize: 22
                font.weight: Font.Bold
                font.letterSpacing: 1.5
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: "Shows true calibrated brew temperatures."
                color: "#f3f4f6"
                font.family: Theme.fontRegular
                font.pixelSize: 20
                lineHeight: 1.25
            }

            // Concrete conversion example pill: 92.0°C CLASSIC -> 87.7°C PRECISE
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 288
                height: 56
                radius: 12
                color: "#1a1c20"
                border.width: 1
                border.color: "#374151"

                Row {
                    anchors.centerIn: parent
                    spacing: 18

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "92.0°C"
                            color: "#9ca3af"
                            font.family: Theme.fontMono
                            font.pixelSize: 20
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "CLASSIC"
                            color: "#6b7280"
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.letterSpacing: 1.0
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "→"
                        color: Theme.brandYellow
                        font.family: Theme.fontMono
                        font.pixelSize: 22
                        font.weight: Font.Bold
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "87.7°C"
                            color: "white"
                            font.family: Theme.fontMono
                            font.pixelSize: 20
                            font.weight: Font.Bold
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "PRECISE"
                            color: Theme.brandYellow
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.letterSpacing: 1.0
                        }
                    }
                }
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: "Profiles will now show lower numbers that match what you were actually brewing at."
                color: "#d1d5db"
                font.family: Theme.fontRegular
                font.pixelSize: 18
                lineHeight: 1.25
            }
        }

        // Two sliding yellow pill buttons matching Notification.qml (focused centered, neighbor dimmed)
        component NoticePill: Item {
            id: pill
            property string label: ""
            property bool selected: false
            property real targetCenterX: 240
            width: Math.min(180, Math.max(116, labelText.implicitWidth + 48))
            height: 48
            x: targetCenterX - width / 2
            y: 368
            scale: selected ? 1.0 : 0.8
            opacity: selected ? 1.0 : 0.45
            z: selected ? 2 : 0
            Behavior on x { NumberAnimation { duration: 250; easing.type: Easing.Bezier; easing.bezierCurve: Motion.EASE } }
            Behavior on scale { NumberAnimation { duration: 250; easing.type: Easing.Bezier; easing.bezierCurve: Motion.EASE } }
            Behavior on opacity { NumberAnimation { duration: 250; easing.type: Easing.Bezier; easing.bezierCurve: Motion.EASE } }

            // Soft yellow glow behind selected pill
            Repeater {
                model: 4
                Rectangle {
                    required property int index
                    readonly property real grow: 2 * (index + 1)
                    x: -grow; y: -grow
                    width: pill.width + 2 * grow
                    height: pill.height + 2 * grow
                    radius: 24 + grow
                    color: Qt.rgba(224 / 255, 176 / 255, 48 / 255, 0.06)
                    opacity: pill.selected ? 1 : 0
                }
            }
            Rectangle {
                anchors.fill: parent
                radius: 24
                color: pill.selected ? "#e0b030" : "#f5c444"
            }
            Text {
                id: labelText
                anchors.centerIn: parent
                text: pill.label
                color: "#0a0a0a"
                font.family: Theme.fontRegular
                font.pixelSize: 19
                font.weight: pill.selected ? Font.DemiBold : Font.Normal
            }
        }

        NoticePill {
            label: "Use Precise"
            selected: screen.confirmChoice === 0
            targetCenterX: screen.confirmChoice === 0 ? 240 : 122
        }
        NoticePill {
            label: "Cancel"
            selected: screen.confirmChoice === 1
            targetCenterX: screen.confirmChoice === 1 ? 240 : 358
        }
    }
}
