pragma Singleton
// Manual mode as the rest of the Dial sees it: live brew detection, per-stage max pressure / flow
// limits, shared setup draft persisted on the seeded manual profile, and saving a manual brew as a
// reusable profile (`POST /api/v1/profile/from_manual`).
import QtQuick
import "../screens/manual/ManualSetup.js" as ManualSetup

QtObject {
    id: manual

    readonly property var activeProfile: (Profiles.lastProfile && Profiles.lastProfile.profile) || Profiles.localProfile || null
    readonly property bool isManualProfile: !!(activeProfile && activeProfile.manual === true)
    readonly property string activeControl: {
        const a = Stats.setpoints ? Stats.setpoints.active : undefined
        return a === "pressure" || a === "flow" ? a : ""
    }
    readonly property bool isManualBrew: isManualProfile && Stats.extracting === true && activeControl !== ""
    readonly property var streamedTarget: {
        if (!activeControl) return undefined
        const v = Stats.setpoints[activeControl]
        return typeof v === "number" ? v : undefined
    }

    // Live barometer scales & weight target read from the loaded manual profile.
    readonly property real liveMaxPressure: ManualSetup.liveMaxPressureOf(activeProfile)
    readonly property real liveMaxFlow: ManualSetup.liveMaxFlowOf(activeProfile)
    readonly property real liveFinalWeight: activeProfile && typeof activeProfile.final_weight === "number"
        ? activeProfile.final_weight
        : ManualSetup.MANUAL_WEIGHT_DISABLED

    // Cached setup state shared across Home, Ready (`manualSetup`), `manualSetupMenu` and `manualSetupEditor`.
    property var setupProfile: null
    property bool setupLoaded: false
    property real setupTemperature: ManualSetup.MANUAL_TEMPERATURE_DEFAULT
    property real setupFinalWeight: ManualSetup.MANUAL_WEIGHT_DISABLED
    property real setupMaxPressure: ManualSetup.MANUAL_PRESSURE_LIMIT_DEFAULT
    property real setupMaxFlow: ManualSetup.MANUAL_FLOW_LIMIT_DEFAULT
    property string setupStart: "pressure"
    property string pendingEditorKey: ""

    property bool _loadingSetup: false
    property int _pendingSaves: 0
    property int _editEpoch: 0

    // The quick settings and Brew Complete remember which manual brew was saved, by its brew time.
    property real savedManualBrewTime: -1

    function _hydrateFromProfile(loaded) {
        setupProfile = loaded
        setupTemperature = typeof loaded.temperature === "number" ? loaded.temperature : ManualSetup.MANUAL_TEMPERATURE_DEFAULT
        setupFinalWeight = typeof loaded.final_weight === "number" ? loaded.final_weight : ManualSetup.MANUAL_WEIGHT_DISABLED
        setupMaxPressure = ManualSetup.maxPressureOf(loaded)
        setupMaxFlow = ManualSetup.maxFlowOf(loaded)
        setupStart = ManualSetup.startControlOf(loaded)
        setupLoaded = true
        return loaded
    }

    function loadSetupProfile(force) {
        if (_pendingSaves > 0) return Promise.resolve(setupProfile)
        if (setupLoaded && setupProfile && !force) return Promise.resolve(setupProfile)
        if (_loadingSetup && !force) return Promise.resolve(setupProfile)
        _loadingSetup = true
        const epoch = _editEpoch
        return Api.getProfile(ManualSetup.MANUAL_MODE_PROFILE_ID).then(data => {
            return data && typeof data === "object" && !("error" in data) ? data : ManualSetup.defaultManualProfile()
        }, error => {
            console.error("Could not read the manual profile:", error && error.message ? error.message : error)
            return ManualSetup.defaultManualProfile()
        }).then(loaded => {
            manual._loadingSetup = false
            if (manual._pendingSaves > 0 || manual._editEpoch !== epoch) return manual.setupProfile
            return manual._hydrateFromProfile(loaded)
        })
    }

    function buildAppliedSetupProfile(overrides) {
        const base = setupProfile || ManualSetup.defaultManualProfile()
        const o = overrides || ({})
        const nextTemp = o.temperature !== undefined ? o.temperature : setupTemperature
        const nextWeight = o.finalWeight !== undefined ? o.finalWeight : setupFinalWeight
        const nextMaxP = o.maxPressure !== undefined ? o.maxPressure : setupMaxPressure
        const nextMaxF = o.maxFlow !== undefined ? o.maxFlow : setupMaxFlow
        const nextStart = o.start !== undefined ? o.start : setupStart
        return ManualSetup.applyManualSetup(base, {
            temperature: nextTemp,
            finalWeight: nextWeight,
            maxPressure: nextMaxP,
            maxFlow: nextMaxF,
            start: nextStart,
            ensureStartTargets: true
        })
    }

    function saveSetupPatch(patch) {
        if (patch && patch.temperature !== undefined) setupTemperature = patch.temperature
        if (patch && patch.finalWeight !== undefined) setupFinalWeight = patch.finalWeight
        if (patch && patch.maxPressure !== undefined) setupMaxPressure = patch.maxPressure
        if (patch && patch.maxFlow !== undefined) setupMaxFlow = patch.maxFlow
        if (patch && patch.start !== undefined) setupStart = patch.start
        const applied = buildAppliedSetupProfile()
        setupProfile = applied
        setupLoaded = true
        _editEpoch += 1
        _pendingSaves += 1
        return Api.saveProfile(applied).then(res => {
            manual._pendingSaves = Math.max(0, manual._pendingSaves - 1)
            return res
        }, error => {
            manual._pendingSaves = Math.max(0, manual._pendingSaves - 1)
            console.error("Could not save manual setup:", error && error.message ? error.message : error)
            return undefined
        })
    }

    // POST /api/v1/profile/from_manual: the brew the machine just finished becomes a stored profile.
    function createProfileFromManualBrew(name) {
        return Api.post("/api/v1/profile/from_manual", name ? { name: name } : {})
    }
}
