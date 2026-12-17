pragma Singleton
// Live Pour Over v2 session store: mirrors meticulous-backend's `pour_over` Socket.IO stream and
// drives `/api/v2/pour-over/*` so the Dial and Phone/Tablet Companion App share one source of truth.
// Falls back cleanly (backendSupported = false) if paired with an older backend returning 404/501.
import QtQuick
import Dial.Native

QtObject {
    id: store

    readonly property string highlightColorStorageKey: "pourOver.highlightColor"
    property string highlightColorId: "blue"

    property var state: null
    property var equipment: ({ brewers: [], vessels: [], defaultBrewerId: null })
    property bool backendSupported: true
    property bool v2ScreenActive: false
    property bool busy: false
    property string lastError: ""

    readonly property bool active: !!(state && state.active)
    readonly property string stage: state && state.stage ? String(state.stage) : "idle"

    signal sessionUpdated(var liveState)
    signal setupEditorRequested(string editorKey)

    function requestSetupEditor(editorKey) {
        setupEditorRequested(editorKey || "")
    }

    Component.onCompleted: {
        const saved = Native.storageGet(highlightColorStorageKey, "blue")
        if (typeof saved === "string" && saved.length > 0) {
            highlightColorId = saved
        }
    }

    function setHighlightColor(colorId) {
        const next = (typeof colorId === "string" && colorId.length > 0) ? colorId : "blue"
        highlightColorId = next
        Native.storageSet(highlightColorStorageKey, next)
    }

    function _isUnsupportedError(err) {
        return !!(err && (err.status === 404 || err.status === 501))
    }

    property real _lastIdleWeightG: -999
    property string _lastIdleStage: ""

    function applyLiveState(data) {
        if (!data || typeof data !== "object") return
        const wasLive = !!(state && state.active && state.stage !== "result" && state.stage !== "idle")
        state = data
        lastError = ""
        sessionUpdated(data)
        const stageName = data.stage ? String(data.stage) : "idle"
        const isLive = !!(data.active && stageName !== "result" && stageName !== "idle")
        if (isLive) {
            const isActivelyBrewing = stageName === "pouring"
                || stageName === "waiting"
                || stageName === "drawdown"
                || stageName === "paused"
            const w = Number(data.weightG || 0)
            const weightMoved = Math.abs(w - _lastIdleWeightG) >= 1.5
            const stageChanged = stageName !== _lastIdleStage
            if (isActivelyBrewing || weightMoved || stageChanged) {
                _lastIdleWeightG = w
                _lastIdleStage = stageName
                Idle.resetTimer()
            }
            if (!wasLive && Nav.screen === "profileHome") {
                Nav.setScreen("freePour")
            }
        } else {
            _lastIdleStage = stageName
            if (wasLive && stageName === "idle" && (Nav.screen === "freePour" || Nav.screen === "guidedPourOver")) {
                Nav.setScreen("profileHome")
            }
        }
    }

    function refreshEquipment() {
        return Api.getPourOverEquipment().then(data => {
            store.backendSupported = true
            if (data && typeof data === "object") store.equipment = data
            return data
        }).catch(err => {
            if (store._isUnsupportedError(err)) store.backendSupported = false
            return null
        })
    }

    function refreshSession() {
        return Api.getPourOverSession().then(data => {
            store.backendSupported = true
            store.applyLiveState(data)
            return data
        }).catch(err => {
            if (store._isUnsupportedError(err)) store.backendSupported = false
            return null
        })
    }

    function start(payload) {
        busy = true
        lastError = ""
        return Api.startPourOverSession(payload || {}).then(data => {
            store.busy = false
            store.backendSupported = true
            store.applyLiveState(data)
            return data
        }).catch(err => {
            store.busy = false
            if (store._isUnsupportedError(err)) store.backendSupported = false
            else store.lastError = (err && err.message) ? String(err.message) : "Failed to start session"
            throw err
        })
    }

    function update(payload) {
        return Api.updatePourOverSession(payload || {}).then(data => {
            store.applyLiveState(data)
            return data
        }).catch(err => {
            if (store._isUnsupportedError(err)) store.backendSupported = false
            else store.lastError = (err && err.message) ? String(err.message) : "Failed to update session"
            return null
        })
    }

    function finish(payload) {
        return Api.finishPourOverSession(payload || {}).then(data => {
            store.applyLiveState(data)
            return data
        }).catch(err => {
            store.lastError = (err && err.message) ? String(err.message) : "Failed to finish session"
            return null
        })
    }

    function abort() {
        return Api.abortPourOverSession().then(data => {
            store.applyLiveState(data)
            return data
        }).catch(() => {
            store.state = null
            return null
        })
    }
}
