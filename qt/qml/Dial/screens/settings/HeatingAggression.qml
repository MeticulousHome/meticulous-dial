// Heating speed (Gentle / Fast / Turbo), a full-screen route opened from Brew Settings:
// the stored choice is marked "current" and focused when the screen opens (once the settings arrive).
// A push stores the focused one; Back returns to the previous screen and reopens Brew Settings.
import QtQuick
import Dial

Item {
    id: screen
    anchors.fill: parent
    property bool transitioning: false

    readonly property var settings: BackendSettings.data
    readonly property string current: settings && settings.heating_aggression !== undefined
        ? String(settings.heating_aggression) : ""

    readonly property var choices: [
        { key: "gentle", label: "Gentle" },
        { key: "fast", label: "Fast" },
        { key: "turbo", label: "Turbo" },
        { key: "back", label: "Back" }
    ]
    readonly property var options: choices.map(c => ({ key: c.key, label: c.label,
                                                       annotation: c.key === current ? "current" : "" }))

    function selectedIndex() {
        const i = choices.findIndex(c => settings && c.key === settings.heating_aggression)
        return i >= 0 ? i : 2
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
            BackendSettings.update({ heating_aggression: selected }).catch(() => {})
        }
    }

    OptionsMenu {
        id: menu
        options: screen.options
        marqueeMinTextLength: 100000
    }
}
