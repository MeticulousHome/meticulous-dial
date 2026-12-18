// The screen brightness, a full-screen route opened from Settings: a gauge of 1 to 100 % in steps of 1,
// from the screen_brightness setting (a fraction of the panel's maximum). Every turn previews the value on
// the panel through the backlight route's screen_brightness, straight to it with no fade, so the knob is
// felt at once; a push saves it (the panel is already there). A double push brings the saved brightness
// back with the one second curve every dim and wake uses. Either way the Dial goes back to the previous
// screen with Settings open. Leaving any other way counts as a cancel. Until the settings arrive it shows
// the loading ring and hears nothing.
import QtQuick
import Dial

Item {
    id: screen
    anchors.fill: parent
    property bool transitioning: false

    readonly property int minPercent: 1
    readonly property int maxPercent: 100
    readonly property int step: 1

    readonly property var settings: BackendSettings.data
    function savedPercent() {
        const saved = settings && typeof settings.screen_brightness === "number" ? settings.screen_brightness : 1
        return Math.max(minPercent, Math.min(maxPercent, Math.round(saved * 100)))
    }

    // Read once: the 2 s settings poll must not move the knob's value.
    property int percent: maxPercent
    property bool initializedFromSettings: false
    // Saved or cancelled: the brightness is settled, leaving restores nothing.
    property bool settled: false
    // A push went down on this screen (see the GestureHandler).
    property bool pressedHere: false
    Component.onCompleted: {
        percent = savedPercent()
        initializedFromSettings = !!settings
    }
    onSettingsChanged: {
        if (!initializedFromSettings && settings) {
            percent = savedPercent()
            initializedFromSettings = true
        }
    }

    // One request at a time, the last one wins: knob ticks arrive faster than the backend answers, and
    // requests that overtake each other would leave the panel at an older value. The queue is a closure,
    // not properties of this item, so what a save or a cancel queues still goes out after the screen is gone.
    readonly property var requests: {
        const state = { busy: false, next: null }
        function pump() {
            if (state.busy || !state.next) return
            const run = state.next
            state.next = null
            state.busy = true
            run().catch(e => console.error("Error setting brightness", e && e.message ? e.message : e))
                 .then(() => { state.busy = false; pump() })
        }
        return { send: run => { state.next = run; pump() } }
    }
    function sendBrightness(request) { requests.send(() => Api.setBrightness(request)) }
    // animation_time 0: the knob's value at once. A wake from idle keeps the fade (fade true).
    function preview(fade) {
        const request = { brightness: 1, screen_brightness: percent / 100 }
        if (!fade) request.animation_time = 0
        sendBrightness(request)
    }
    // Level 1 without screen_brightness: the backend fades back to the saved value.
    function restore() { sendBrightness({ brightness: 1 }) }

    function leave() {
        Nav.setScreen(Nav.prev || "profileHome")
        Nav.setBubbleDisplay({ visible: true, component: "settings" })
    }
    // Saving replaces a preview still waiting: the backend fades to the saved value itself.
    function save() {
        settled = true
        const value = percent / 100
        requests.send(() => BackendSettings.update({ screen_brightness: value }))
        leave()
    }
    function cancel() {
        settled = true
        restore()
        leave()
    }
    Component.onDestruction: if (!settled) restore()

    // useDimScreen, but the wake comes back to the value on the knob, not the saved one.
    Connections {
        target: Idle
        function onIsIdleChanged() {
            if (Idle.isIdle) screen.sendBrightness({ brightness: 0 })
            else screen.preview(true)
        }
    }

    GestureHandler {
        enabled: !!screen.settings && !Nav.bubbleInterceptsGesture
        onTurnLeft: {
            const next = Math.max(screen.percent - screen.step, screen.minPercent)
            if (next === screen.percent) return
            screen.percent = next
            screen.preview()
        }
        onTurnRight: {
            const next = Math.min(screen.percent + screen.step, screen.maxPercent)
            if (next === screen.percent) return
            screen.percent = next
            screen.preview()
        }
        // Saved on click, not pressDown: the firmware sends a click only once no second push followed, so the
        // first push of a double push never saves. The config menu opens this screen on pressDown, so that
        // push's click lands here too; only a push that went down on this screen counts.
        onPressDown: screen.pressedHere = true
        onClick: if (screen.pressedHere) screen.save()
        onDoubleClick: if (screen.pressedHere) screen.cancel()
    }

    LoadingScreen { visible: !screen.settings }

    SettingsGauge {
        visible: !!screen.settings
        value: screen.percent
        minValue: 0
        maxValue: screen.maxPercent
        precision: 0
        unit: "percentage"
        centered: true
    }

    // The gestures, under the gauge's label.
    Text {
        visible: !!screen.settings
        anchors.horizontalCenter: parent.horizontalCenter
        y: 405
        text: "push to save · double push to cancel"
        color: "#8c8c8c"
        font.family: Theme.fontRegular
        font.pixelSize: 15
    }

    readonly property int dialProbe_brightnessPercent: percent
}
