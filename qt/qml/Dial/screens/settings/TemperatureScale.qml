// Temperature mode (Classic / Precise), a full-screen route opened from Brew Settings:
// Classic maps profile targets and displayed temperatures to the legacy 4-sensor-average scale while
// controlling Precise internally; Precise shows and controls true brew temperature directly.
// A push stores the focused one; Back returns to the previous screen and reopens Brew Settings.
import QtQuick
import Dial

Item {
    id: screen
    anchors.fill: parent
    property bool transitioning: false

    readonly property var settings: BackendSettings.data
    readonly property string current: settings && settings.temperature_scale !== undefined
        ? String(settings.temperature_scale) : ""

    readonly property var choices: [
        { key: "classic", label: "Classic" },
        { key: "precise", label: "Precise" },
        { key: "back", label: "Back" }
    ]
    readonly property var options: choices.map(c => ({ key: c.key, label: c.label,
                                                       annotation: c.key === current ? "current" : "" }))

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
        onTurnLeft: menu.previous()
        onTurnRight: menu.next()
        onPressDown: {
            const selected = screen.choices[menu.activeIndex].key
            if (selected === "back") {
                Nav.setScreen(Nav.prev || "profileHome")
                Nav.setBubbleDisplay({ visible: true, component: "brewSettings" })
                return
            }
            BackendSettings.update({ temperature_scale: selected }).catch(() => {})
        }
    }

    OptionsMenu {
        id: menu
        options: screen.options
        marqueeMinTextLength: 100000
    }
}
