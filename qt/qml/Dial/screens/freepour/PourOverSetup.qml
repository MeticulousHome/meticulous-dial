// Pour Over Setup submenu in the Quick Settings bubble (modeled on BrewSettings.qml):
// Brewer, Server, Water Temp, Highlight, and Back. Works both from Profile Home (saving
// local Dial defaults applied on the next Pour Over start) and during active V2 setup.
import QtQuick
import Dial
import "DialRingGeometry.js" as Geo

Item {
    id: screen
    anchors.fill: parent
    property bool inBubble: false

    readonly property bool inActiveV2Setup: PourOverSession.v2ScreenActive
        && (PourOverSession.stage === "waiting_for_rig" || PourOverSession.stage === "weigh_coffee")
    readonly property var session: inActiveV2Setup ? PourOverSession.state : null

    readonly property var initialSettings: [
        { key: "brewer", label: "Brewer" },
        { key: "server", label: "Server" },
        { key: "temperature", label: "Water Temp" },
        { key: "highlight", label: "Highlight" },
        { key: "back", label: "Back" }
    ]

    function valueOf(key) {
        if (key === "brewer") {
            if (session && session.brewerLabel) {
                return session.brewerLabel + " (" + Math.round(Number(session.brewerWeightG || 0)) + "g)"
            }
            if (!inActiveV2Setup && PourOverSession.defaultBrewerLabel) {
                const w = Math.round(Number(PourOverSession.defaultBrewerWeightG || 0))
                return w > 0
                    ? (PourOverSession.defaultBrewerLabel + " (" + w + "g)")
                    : PourOverSession.defaultBrewerLabel
            }
            return "Select"
        }
        if (key === "server") {
            if (session && session.vesselName) {
                return session.vesselName + " (" + Math.round(Number(session.serverWeightG || 0)) + "g)"
            }
            if (session && session.serverWeightG !== null && session.serverWeightG !== undefined) {
                return "Auto (" + Math.round(Number(session.serverWeightG)) + "g)"
            }
            if (!inActiveV2Setup && PourOverSession.defaultVesselName) {
                const w = Math.round(Number(PourOverSession.defaultServerWeightG || 0))
                return w > 0
                    ? (PourOverSession.defaultVesselName + " (" + w + "g)")
                    : PourOverSession.defaultVesselName
            }
            return "Auto-detect"
        }
        if (key === "temperature") {
            const temp = (session && Number(session.temperatureC) > 0)
                ? Number(session.temperatureC)
                : (PourOverSession.defaultTemperatureC > 0 ? PourOverSession.defaultTemperatureC : 93)
            return Math.round(temp) + "°C"
        }
        if (key === "highlight") {
            return Geo.highlightById(PourOverSession.highlightColorId).label
        }
        return null
    }

    readonly property var options: initialSettings.map(item => {
        const v = valueOf(item.key)
        return { key: item.key, label: v === null ? item.label : item.label + ": " + v }
    })

    Component.onCompleted: {
        PourOverSession.refreshEquipment()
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
            if (screen.inActiveV2Setup) {
                Nav.closeBubble(true)
                PourOverSession.requestSetupEditor(item.key)
                return
            }
            PourOverSession.pendingEditorKey = item.key
            Nav.setScreen("pourOverSetupEditor")
            Nav.closeBubble(true)
        }
    }

    OptionsMenu {
        id: menu
        options: screen.options
    }
}
