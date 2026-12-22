// Full-screen Pour Over Setup sub-editor route opened from PourOverSetup when no V2
// session is active (e.g. from Profile Home). Reuses SetupMenuOverlay so Brewer, Server,
// Water Temp, and Highlight keep the exact same visual editors and controls, persists
// changes to PourOverSession defaults, and returns to the PourOverSetup bubble on exit.
import QtQuick
import Dial

Item {
    id: screen
    anchors.fill: parent
    property bool transitioning: false

    function checkIdleExit() {
        if (!Idle.isIdle) return
        PourOverSession.pendingEditorKey = ""
        Nav.closeBubble()
        Nav.setScreen("profileHome")
    }

    Connections {
        target: Idle
        function onIsIdleChanged() { screen.checkIdleExit() }
    }

    Component.onCompleted: {
        checkIdleExit()
        PourOverSession.refreshEquipment()
        overlay.open(PourOverSession.pendingEditorKey || "brewer", true)
    }

    GestureHandler {
        enabled: !screen.transitioning && !Nav.bubbleInterceptsGesture
        onTurnLeft: overlay.handleTurn("left")
        onTurnRight: overlay.handleTurn("right")
        onPressDown: overlay.handlePressDown()
        onClick: overlay.handleClick()
        onSingleTare: overlay.handleTare()
    }

    SetupMenuOverlay {
        id: overlay
        visible: true
        session: PourOverSession.active ? PourOverSession.state : null
        equipment: PourOverSession.equipment
        highlightColorId: PourOverSession.highlightColorId
        onCloseRequested: {
            PourOverSession.pendingEditorKey = ""
            Nav.setScreen(Nav.prev || "profileHome")
            Nav.setBubbleDisplay({ visible: true, component: "pourOverSetup" })
        }
        onAbortRequested: {
            PourOverSession.pendingEditorKey = ""
            Nav.setScreen("profileHome")
        }
        onApplyUpdate: payload => {
            PourOverSession.saveDefaults(payload)
            if (PourOverSession.active) {
                PourOverSession.update(payload)
            }
        }
        onSelectHighlightColor: colorId => PourOverSession.setHighlightColor(colorId)
    }
}
