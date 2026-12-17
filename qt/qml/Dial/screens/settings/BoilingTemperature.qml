// Boiling point (85.0 to 102.0 C in 0.5 C steps), a full-screen route opened from Brew Settings:
// lets travelers or high-altitude users set local water boiling temperature manually.
// A push saves it, returns to the previous screen, and reopens Brew Settings.
import QtQuick
import Dial

Item {
    id: screen
    anchors.fill: parent
    property bool transitioning: false

    readonly property real minTemp: 85.0
    readonly property real maxTemp: 102.0
    readonly property real defaultTemp: 100.0
    readonly property real step: 0.5

    readonly property var settings: BackendSettings.data
    function clampHalf(v) {
        const clamped = Math.max(minTemp, Math.min(maxTemp, Number(v)))
        return Math.round(clamped * 2) / 2
    }
    function savedTemp() {
        if (!settings || typeof settings.boiling_temperature !== "number" || !isFinite(settings.boiling_temperature)) {
            return defaultTemp
        }
        return clampHalf(settings.boiling_temperature)
    }

    property real localTemp: defaultTemp
    property bool initializedFromSettings: false
    Component.onCompleted: {
        localTemp = savedTemp()
        initializedFromSettings = !!settings
    }
    onSettingsChanged: {
        if (!initializedFromSettings && settings) {
            localTemp = savedTemp()
            initializedFromSettings = true
        }
    }

    readonly property real dialProbe_boilingTemperature: localTemp

    DimScreen {}

    GestureHandler {
        enabled: !!screen.settings && !Nav.bubbleInterceptsGesture
        onTurnLeft: screen.localTemp = screen.clampHalf(screen.localTemp - screen.step)
        onTurnRight: screen.localTemp = screen.clampHalf(screen.localTemp + screen.step)
        onPressDown: {
            BackendSettings.update({ boiling_temperature: screen.localTemp }).catch(() => {})
            Nav.setScreen(Nav.prev || "profileHome")
            Nav.setBubbleDisplay({ visible: true, component: "brewSettings" })
        }
    }

    LoadingScreen { visible: !screen.settings }

    SettingsGauge {
        visible: !!screen.settings
        value: screen.localTemp
        minValue: screen.minTemp
        maxValue: screen.maxTemp
        precision: 1
        unit: "celcius"
        centered: true
    }
}
