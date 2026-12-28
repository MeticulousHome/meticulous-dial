// Manual Setup submenu in the Quick Settings bubble (modeled on PourOverSetup.qml):
// Temp, Stop (weight), Max press, Max flow, Start (Pressure / Flow), and Back.
// Works both from Profile Home (with the Manual card selected) and from the Manual Ready screen.
import QtQuick
import Dial
import "ManualSetup.js" as ManualSetup

Item {
    id: screen
    anchors.fill: parent
    property bool inBubble: false

    readonly property var initialSettings: [
        { key: "temperature", label: "Temp" },
        { key: "weight", label: "Stop" },
        { key: "max_pressure", label: "Max press" },
        { key: "max_flow", label: "Max flow" },
        { key: "start", label: "Start" },
        { key: "back", label: "Back" }
    ]

    function valueOf(key) {
        if (key === "temperature") {
            return ManualMode.setupTemperature.toFixed(1) + "°C"
        }
        if (key === "weight") {
            return ManualSetup.isWeightDisabled(ManualMode.setupFinalWeight)
                ? "Off"
                : ManualMode.setupFinalWeight.toFixed(1) + "g"
        }
        if (key === "max_pressure") {
            return ManualMode.setupMaxPressure.toFixed(1) + " bar"
        }
        if (key === "max_flow") {
            return ManualMode.setupMaxFlow.toFixed(1) + " ml/s"
        }
        if (key === "start") {
            return ManualMode.setupStart === "flow" ? "Flow" : "Pressure"
        }
        return null
    }

    readonly property var options: initialSettings.map(item => {
        const v = valueOf(item.key)
        return { key: item.key, label: v === null ? item.label : item.label + ": " + v }
    })

    Component.onCompleted: {
        ManualMode.loadSetupProfile(!ManualMode.setupLoaded)
    }

    GestureHandler {
        enabled: Nav.bubbleInterceptsGesture
        onTurnLeft: menu.previous()
        onTurnRight: menu.next()
        onPressDown: {
            const item = screen.options[menu.activeIndex]
            if (!item) return
            if (item.key === "back") {
                Nav.openBubble("quick-settings")
                return
            }
            if (item.key === "start") {
                const next = ManualMode.setupStart === "flow" ? "pressure" : "flow"
                ManualMode.saveSetupPatch({ start: next })
                return
            }
            ManualMode.pendingEditorKey = item.key
            Nav.setScreen("manualSetupEditor")
            Nav.closeBubble(true)
        }
    }

    OptionsMenu {
        id: menu
        options: screen.options
    }
}
