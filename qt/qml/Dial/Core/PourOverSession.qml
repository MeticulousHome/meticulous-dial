pragma Singleton
// Live Pour Over v2 session store: mirrors meticulous-backend's `pour_over` Socket.IO stream and
// drives `/api/v2/pour-over/*` so the Dial and Phone/Tablet Companion App share one source of truth.
// Falls back cleanly (backendSupported = false) if paired with an older backend returning 404/501.
import QtQuick
import Dial.Native
import "PourOverIdle.js" as PourOverIdle

QtObject {
    id: store

    readonly property string highlightColorStorageKey: "pourOver.highlightColor"
    readonly property string defaultBrewerIdKey: "pourOver.defaultBrewerId"
    readonly property string defaultBrewerLabelKey: "pourOver.defaultBrewerLabel"
    readonly property string defaultBrewerWeightKey: "pourOver.defaultBrewerWeightG"
    readonly property string defaultVesselNameKey: "pourOver.defaultVesselName"
    readonly property string defaultServerWeightKey: "pourOver.defaultServerWeightG"
    readonly property string defaultTempKey: "pourOver.defaultTemperatureC"

    property string highlightColorId: "blue"
    property string defaultBrewerId: ""
    property string defaultBrewerLabel: ""
    property real defaultBrewerWeightG: 0
    property string defaultVesselName: ""
    property real defaultServerWeightG: 0
    property real defaultTemperatureC: 0
    property string pendingEditorKey: ""

    property var state: null
    property var equipment: ({ brewers: [], vessels: [], defaultBrewerId: null })
    property bool backendSupported: true
    property bool v2ScreenActive: false
    property bool busy: false
    property string lastError: ""
    property int inactiveBrewAutoFinishMs: PourOverIdle.INACTIVE_BREW_AUTO_FINISH_MS
    property bool autoFinishTimedOut: false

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
        const savedBrewerId = Native.storageGet(defaultBrewerIdKey, "")
        if (typeof savedBrewerId === "string") defaultBrewerId = savedBrewerId
        const savedBrewerLabel = Native.storageGet(defaultBrewerLabelKey, "")
        if (typeof savedBrewerLabel === "string") defaultBrewerLabel = savedBrewerLabel
        const savedBrewerWeight = Number(Native.storageGet(defaultBrewerWeightKey, "0"))
        if (isFinite(savedBrewerWeight) && savedBrewerWeight > 0) defaultBrewerWeightG = savedBrewerWeight
        const savedVesselName = Native.storageGet(defaultVesselNameKey, "")
        if (typeof savedVesselName === "string") defaultVesselName = savedVesselName
        const savedServerWeight = Number(Native.storageGet(defaultServerWeightKey, "0"))
        if (isFinite(savedServerWeight) && savedServerWeight > 0) defaultServerWeightG = savedServerWeight
        const savedTemp = Number(Native.storageGet(defaultTempKey, "0"))
        if (isFinite(savedTemp) && savedTemp > 0) defaultTemperatureC = savedTemp
    }

    function saveDefaults(payload) {
        if (!payload || typeof payload !== "object") return
        if (payload.brewerId !== undefined) {
            const bid = payload.brewerId ? String(payload.brewerId) : ""
            defaultBrewerId = bid
            Native.storageSet(defaultBrewerIdKey, bid)
        }
        if (payload.brewerLabel !== undefined) {
            const bl = payload.brewerLabel ? String(payload.brewerLabel) : ""
            defaultBrewerLabel = bl
            Native.storageSet(defaultBrewerLabelKey, bl)
        }
        if (payload.brewerWeightG !== undefined) {
            const bw = Number(payload.brewerWeightG)
            const cleanBw = (isFinite(bw) && bw > 0) ? bw : 0
            defaultBrewerWeightG = cleanBw
            Native.storageSet(defaultBrewerWeightKey, String(cleanBw))
        }
        if (payload.vesselName !== undefined) {
            const vn = payload.vesselName ? String(payload.vesselName) : ""
            defaultVesselName = vn
            Native.storageSet(defaultVesselNameKey, vn)
        }
        if (payload.serverWeightG !== undefined) {
            const sw = Number(payload.serverWeightG)
            const cleanSw = (isFinite(sw) && sw > 0) ? sw : 0
            defaultServerWeightG = cleanSw
            Native.storageSet(defaultServerWeightKey, String(cleanSw))
        }
        if (payload.temperatureC !== undefined) {
            const tc = Number(payload.temperatureC)
            if (isFinite(tc) && tc > 0) {
                defaultTemperatureC = Math.round(tc)
                Native.storageSet(defaultTempKey, String(defaultTemperatureC))
            }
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
    property real _lastBrewActivityMs: 0
    property bool _autoFinishRequested: false

    function markBrewActivity() {
        _lastBrewActivityMs = Native.monotonicMs()
        _autoFinishRequested = false
        autoFinishTimedOut = false
    }

    property Connections _inputActivity: Connections {
        target: Input
        function onGesture(type) {
            if (store.active && Input.resetsIdle.indexOf(type) >= 0) {
                store.markBrewActivity()
            }
        }
    }

    property Timer _inactiveBrewTimer: Timer {
        interval: Math.max(100, Math.min(5000, store.inactiveBrewAutoFinishMs))
        repeat: true
        running: store.active && PourOverIdle.isWaitOrPauseBrewStage(store.stage)
        onTriggered: store._checkInactiveBrewTimeout()
    }

    function _triggerInactiveBrewAutoFinish() {
        if (_autoFinishRequested) return
        _autoFinishRequested = true
        autoFinishTimedOut = true
        finish({})
    }

    function _checkInactiveBrewTimeout() {
        if (!active || !PourOverIdle.isWaitOrPauseBrewStage(stage)) return
        const now = Native.monotonicMs()
        const evalResult = PourOverIdle.evaluateLiveSessionActivity({
            stage: stage,
            weightG: _lastIdleWeightG === -999 ? Number(state ? state.weightG : 0) : _lastIdleWeightG,
            lastWeightG: _lastIdleWeightG,
            lastStage: _lastIdleStage,
            nowMs: now,
            lastActivityMs: _lastBrewActivityMs,
            inactiveBrewTimeoutMs: inactiveBrewAutoFinishMs
        })
        _lastBrewActivityMs = evalResult.nextLastActivityMs
        if (evalResult.shouldAutoFinishBrew) {
            _triggerInactiveBrewAutoFinish()
        }
    }

    function applyLiveState(data) {
        if (!data || typeof data !== "object") return
        const wasLive = !!(state && state.active && state.stage !== "result" && state.stage !== "idle")
        state = data
        lastError = ""
        sessionUpdated(data)
        const stageName = data.stage ? String(data.stage) : "idle"
        const isLive = !!(data.active && stageName !== "result" && stageName !== "idle")
        if (isLive) {
            const evalResult = PourOverIdle.evaluateLiveSessionActivity({
                stage: stageName,
                weightG: Number(data.weightG || 0),
                lastWeightG: _lastIdleWeightG,
                lastStage: _lastIdleStage,
                nowMs: Native.monotonicMs(),
                lastActivityMs: _lastBrewActivityMs,
                inactiveBrewTimeoutMs: inactiveBrewAutoFinishMs
            })
            _lastIdleWeightG = evalResult.nextLastWeightG
            _lastIdleStage = evalResult.nextLastStage
            _lastBrewActivityMs = evalResult.nextLastActivityMs
            if (evalResult.activityDetected) {
                _autoFinishRequested = false
                autoFinishTimedOut = false
            }
            if (evalResult.shouldResetIdle) {
                Idle.resetTimer()
            }
            if (evalResult.shouldAutoFinishBrew) {
                _triggerInactiveBrewAutoFinish()
            }
            if (!wasLive && Nav.screen === "profileHome") {
                Nav.setScreen("freePour")
            }
        } else {
            _lastIdleStage = stageName
            _lastIdleWeightG = -999
            _lastBrewActivityMs = 0
            _autoFinishRequested = false
            autoFinishTimedOut = false
            if (wasLive && stageName === "idle" && (Nav.screen === "freePour" || Nav.screen === "guidedPourOver")) {
                Nav.closeBubble()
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
