pragma Singleton
// The profiles and the home's selection: the React ProfileContext (src/context/ProfileContext.tsx) with the
// queries it uses (useProfiles, useLastProfile, useDefaultProfiles, useProfileDefaultImages,
// usePourOverProfiles). The effects of the React provider are the _on* functions below, run in the same
// order on the same changes.
import QtQuick
import Dial.Native
import "Constants.js" as Constants
import "HomeSelection.js" as HomeSelection
import "DefaultProfilesLogic.js" as DefaultProfilesLogic

QtObject {
    id: ctx

    // ---- queries
    property var profiles: []                 // useProfiles().data: Profile[] (full)
    property bool profilesLoaded: false       // !isPending
    property var lastProfile: null            // LastProfileIdent: { profile, load_time } | null
    property var defaultProfiles: null        // DefaultProfiles: { default: [Profile], community: [...] }
    property var defaultImages: []            // string[]
    property var pourOverProfiles: []         // PourOverProfile[] (installed)
    property bool pourOverLoaded: false       // usePourOverProfiles().isSuccess / !isPending

    // ---- local state (ProfileContextType)
    property var mergedProfiles: []           // ExtendedProfile[] (isLast, temporary)
    property int localProfileIndex: 0
    property var localProfile: null
    property bool localHoverState: false
    property bool homeCardSelected: false
    property var detailProfileSelected: null
    property bool isCreatingProfile: false
    property int settingsIndex: 0
    property var settingsProfile: null        // ExtendedProfile & { settings: IPresetSetting[] }
    property bool profileStarting: false
    property string homeMode: "espresso"      // espresso | pour_over_profile | free_pour | new
    property var selectedPourOverProfileId: null

    property var _pendingProfileTarget: null
    property bool _hasJustHandledProfileEvent: false
    property string _mergedJson: "[]"

    // The template of a new profile (useSimpleProfile): the backend-owned "simple" default.
    readonly property var simpleProfile: DefaultProfilesLogic.findSimpleProfile(defaultProfiles)

    Component.onCompleted: {
        refetch()
        refetchLast()
        refetchDefaults()
        refetchDefaultImages()
        refetchPourOver()
    }

    // ---- fetching (react-query: retry 3 with backoff, keep the previous data on errors)
    function _retry(fn, attempt) {
        attempt = attempt || 0
        return fn().catch(error => {
            if (attempt >= 3) throw error
            return new Promise(resolve => {
                const t = Qt.createQmlObject("import QtQml; Timer { repeat: false }", ctx)
                t.interval = Math.min(1000 * Math.pow(2, attempt), 30000)
                t.triggered.connect(() => { t.destroy(); resolve() })
                t.start()
            }).then(() => _retry(fn, attempt + 1))
        })
    }

    property bool _fetchingProfiles: false
    property bool _refetchQueued: false
    function refetch() {
        if (_fetchingProfiles) { _refetchQueued = true; return }
        _fetchingProfiles = true
        _retry(() => Api.fetchAllProfiles()).then(list => {
            if (list && list.error) throw new Error(list.error)
            profiles = list || []
            profilesLoaded = true
            _recomputeMerged()
        }).catch(error => {
            console.error("Error fetching profiles:", error && error.message ? error.message : error)
            _profilesRetry.start()
        }).then(() => {
            _fetchingProfiles = false
            if (_refetchQueued) { _refetchQueued = false; refetch() }
        })
    }
    property Timer _profilesRetry: Timer { interval: 5000; repeat: false; onTriggered: ctx.refetch() }

    function refetchLast() {
        _retry(() => Api.getLastProfile()).then(last => {
            if (last && last.error) throw new Error(last.error)
            lastProfile = last || null
            _recomputeMerged()
        }).catch(error => console.error("Error fetching last profile:", error && error.message ? error.message : error))
    }
    function refetchDefaults() {
        return _retry(() => Api.getDefaultProfiles()).then(data => {
            if (data && data.error) throw new Error(data.error)
            defaultProfiles = data
            return data
        }).catch(error => console.error("GetDefaultProfiles error:", error && error.message ? error.message : error))
    }
    // react-query's refetchOnReconnect "always": every profile query again once the backend answers. The
    // queries at start give up after ~15 s, and the nightly restart starts the Dial before the backend.
    function refetchAll() {
        refetch()
        refetchLast()
        refetchDefaults()
        refetchDefaultImages()
        refetchPourOver()
    }
    function refetchDefaultImages() {
        _retry(() => Api.getProfileDefaultImages()).then(data => {
            if (data && data.error) throw new Error(data.error)
            defaultImages = data || []
        }).catch(error => console.error("getDefaultProfileImages error:", error && error.message ? error.message : error))
    }

    // Installed Pour Over profiles (features/freePour/profileApi.ts). parsePourOverProfile, when the Free Pour
    // feature provides one, validates each entry; the rest are dropped as the React code does.
    property var parsePourOverProfile: null
    function refetchPourOver() {
        _retry(() => Api.get("/api/v1/pour-over/profile/list", { timeout: 5000 })).then(body => {
            if (!body || !Array.isArray(body.profiles)) throw new Error("Machine returned an invalid Pour Over profile list")
            const parsed = body.profiles.map(p => {
                if (!parsePourOverProfile) return p
                const result = parsePourOverProfile(p)
                if (result && result.success) return result.dialProfile
                console.error("Rejected installed Pour Over profile " + ((p && p.id) || "<unknown>"))
                return null
            }).filter(p => p !== null)
            if (JSON.stringify(parsed) !== JSON.stringify(pourOverProfiles)) pourOverProfiles = parsed
            pourOverLoaded = true
            _reconcilePourOver()
        }).catch(error => {
            pourOverLoaded = true
            console.error("Pour Over profiles:", error && error.message ? error.message : error)
        })
    }
    function deletePourOverProfile(profileId) {
        const previous = pourOverProfiles
        pourOverProfiles = pourOverProfiles.filter(p => p.id !== profileId)
        return Api.del("/api/v1/pour-over/profile/delete/" + encodeURIComponent(profileId), { timeout: 5000 })
            .catch(error => {
                pourOverProfiles = previous
                console.error("Error deleting Pour Over profile:", error && error.message ? error.message : error)
                throw error
            }).then(() => refetchPourOver(), () => { refetchPourOver(); throw new Error("delete failed") })
    }
    function pourOverImageUrl(profileId) {
        return Api.base + "/api/v1/pour-over/profile/image/" + encodeURIComponent(profileId)
    }

    // ---- profile mutations (useSavePreset / useDeletePreset)
    function saveProfile(profile, options) {
        const selectOnCreate = !!(options && options.selectOnCreate)
        return Api.saveProfile(profile).then(data => {
            console.log("Profile added successfully.")
            if (selectOnCreate) {
                const savedId = (data && data.profile && data.profile.id) || (profile && profile.id) || ""
                if (savedId) focusCreatedProfile(savedId)
            }
            return data
        }).catch(error => { console.error("Error adding profile:", error && error.message ? error.message : error); throw error })
    }
    // The backend refused the profile and says why (HTTP 400): show it, the changes are not saved.
    // Owned by the Profiles singleton so it still fires after PressetSettings unmounts.
    function showSaveRejection(error) {
        if (!error || error.status !== 400) return
        Notifications.addOne({
            id: "profile-save-rejected",
            message: "Profile not saved\n\n" + error.message,
            responses: ["Ok"],
            timestamp: new Date().toISOString()
        })
    }
    function deleteProfile(id) {
        return Api.deleteProfile(id).then(data => { console.log("Profile deleted successfully."); return data })
            .catch(error => { console.error("Error deleting profile:", error && error.message ? error.message : error) })
    }

    // ---- mergedProfiles (useMemo): the list with the last loaded profile marked isLast
    function _recomputeMerged() {
        let merged
        if (!profiles) merged = []
        else {
            const last = lastProfile ? lastProfile.profile : null
            if (!last) merged = profiles
            else {
                const existingIndex = profiles.findIndex(p => p.id === last.id)
                merged = profiles.map(p => Object.assign({}, p, { isLast: false, temporary: false }))
                if (existingIndex !== -1) merged[existingIndex] = Object.assign({}, merged[existingIndex], { isLast: true })
            }
        }
        // React keeps the same array when the data did not change (structural sharing): no effects then.
        const json = JSON.stringify(merged)
        if (json === _mergedJson) return
        _mergedJson = json
        mergedProfiles = merged
        _onMergedProfilesChanged()
        _onIndexOrProfilesChanged()
    }

    function clearPendingProfileTarget() {
        _pendingProfileTarget = null
    }

    function _applyResolvedSelection(result) {
        _pendingProfileTarget = result.pendingTarget
        if (!result.matched) return false
        // Update index and profile before homeMode so activeOption moves directly to the target card
        // without a transient jump to the previous espresso index, and switch homeMode before clearing
        // selectedPourOverProfileId so _reconcilePourOver() sees espresso mode.
        localProfileIndex = result.localProfileIndex
        localProfile = mergedProfiles[result.localProfileIndex] || null
        homeMode = result.homeMode
        selectedPourOverProfileId = result.selectedPourOverProfileId
        localHoverState = result.localHoverState
        return true
    }

    function _focusEspressoProfile(profileId, hover) {
        if (!profileId) return
        const result = HomeSelection.resolvePendingProfileSelection(
            mergedProfiles || [],
            {
                homeMode: homeMode,
                localProfileIndex: localProfileIndex,
                localHoverState: localHoverState,
                selectedPourOverProfileId: selectedPourOverProfileId
            },
            { id: profileId, hover: hover || "keep" }
        )
        _applyResolvedSelection(result)
    }

    function focusCreatedProfile(profileId) {
        if (!profileId) return
        _hasJustHandledProfileEvent = true
        _focusEspressoProfile(profileId, "focus")
        refetch()
    }

    // "If the last profile changes scroll to the last profile"
    function _onMergedProfilesChanged() {
        if (_hasJustHandledProfileEvent) {
            _hasJustHandledProfileEvent = false
            return
        }
        if (_pendingProfileTarget && mergedProfiles && mergedProfiles.some(p => p && p.id === _pendingProfileTarget.id)) {
            return
        }
        if (!mergedProfiles || mergedProfiles.length === 0) return
        const profileIndex = mergedProfiles.findIndex(p => p.isLast)
        if (profileIndex !== -1) {
            localProfileIndex = profileIndex
            localProfile = mergedProfiles[profileIndex]
        } else {
            localProfileIndex = 0
            localProfile = mergedProfiles[0]
        }
        localHoverState = true
    }

    // "If the profile index changes, update the local profile"
    function _onIndexOrProfilesChanged() {
        if (!mergedProfiles) return
        if (_pendingProfileTarget) {
            const result = HomeSelection.resolvePendingProfileSelection(
                mergedProfiles,
                {
                    homeMode: homeMode,
                    localProfileIndex: localProfileIndex,
                    localHoverState: localHoverState,
                    selectedPourOverProfileId: selectedPourOverProfileId
                },
                _pendingProfileTarget
            )
            if (_applyResolvedSelection(result)) return
        }
        if (localProfileIndex > mergedProfiles.length) {
            localProfileIndex = mergedProfiles.length
            localProfile = null
        } else if (localProfileIndex < mergedProfiles.length) {
            localProfile = mergedProfiles[localProfileIndex]
        }
    }
    onLocalProfileIndexChanged: _onIndexOrProfilesChanged()

    function setLocalProfileIndex(index) { localProfileIndex = index }

    // Emitted when a Community remote sync create/update lands on the machine
    // so the top-level SyncStatusToast confirms it.
    signal communityProfileUpdated(string profileName)

    // The backend's "profile" event (ProfileUpdate: { change: update | delete | create | load, profile_id }).
    // The list is fetched again at once and once more 400 ms later: the backend can emit the event a few
    // milliseconds before its list endpoint has the change (a fetch right on the event saw the old list).
    property Timer _eventRefetch: Timer { interval: 400; repeat: false; onTriggered: ctx.refetch() }
    function onProfileEvent(event) {
        refetch()
        _eventRefetch.restart()
        _hasJustHandledProfileEvent = event.change !== "load"
        const profileId = event.profile_id || ""
        const list = mergedProfiles || []
        const index = list.findIndex(p => p.id === profileId)
        // Community remote sync: never interrupt an active brew or non-home
        // screen, but when idle on the home carousel glide cleanly to the
        // updated profile so the user sees what changed right under the toast.
        const isCommunitySync = typeof event.change_id === "string" && event.change_id.indexOf("community-sync:") === 0
        if (isCommunitySync) {
            if (event.change === "delete") {
                if (index !== -1 && index < localProfileIndex) {
                    localProfileIndex = Math.max(localProfileIndex - 1, 0)
                }
                return
            }
            if (event.change === "update" || event.change === "create") {
                const isIdleHome = (Nav.screen === "profileHome" || Nav.screen === "idle")
                    && !Stats.extracting
                    && Stats.machineState === "idle"
                const isPourOver = event.brew_type === "pour_over"
                let updatedName = (typeof event.profile_name === "string" && event.profile_name.length > 0)
                    ? event.profile_name
                    : (typeof event.name === "string" && event.name.length > 0 ? event.name : "")
                if (isPourOver) {
                    const po = pourOverProfiles.find(p => p.id === profileId)
                    if (!updatedName && po && po.name) updatedName = po.name
                    if (isIdleHome && profileId) {
                        _pendingProfileTarget = null
                        localHoverState = false
                        homeMode = "pour_over_profile"
                        selectedPourOverProfileId = profileId
                    }
                } else {
                    if (!updatedName && index !== -1 && list[index] && list[index].name) {
                        updatedName = list[index].name
                    }
                    if (isIdleHome && profileId) {
                        _focusEspressoProfile(profileId, "scroll")
                    }
                }
                if (isIdleHome) communityProfileUpdated(updatedName)
            }
            return
        }
        const isBrewingScreen = Stats.extracting
            || Nav.screen === "heating"
            || Nav.screen === "barometer"
            || Nav.screen === "brewComplete"
        switch (event.change) {
        case "create":
            if (!isBrewingScreen && profileId) _focusEspressoProfile(profileId, "focus")
            break
        case "update":
            if (!isBrewingScreen) {
                if (index !== -1) localProfileIndex = index
                else if (profileId) _focusEspressoProfile(profileId, "keep")
            }
            break
        case "delete":
            if (index !== -1 && index < localProfileIndex) localProfileIndex = Math.max(localProfileIndex - 1, 0)
            break
        }
    }

    // The backend's "profileHover" event from the app ({ type: focus | scroll, id, from }).
    function onProfileHover(type, profileId) {
        const result = HomeSelection.resolveProfileHover(
            mergedProfiles || [],
            pourOverProfiles || [],
            {
                homeMode: homeMode,
                localProfileIndex: localProfileIndex,
                localHoverState: localHoverState,
                selectedPourOverProfileId: selectedPourOverProfileId
            },
            { id: profileId, type: type },
            Constants.MANUAL_MODE_PROFILE_ID
        )
        _pendingProfileTarget = result.pendingTarget
        if (result.homeMode === "pour_over_profile") {
            localHoverState = result.localHoverState
            selectedPourOverProfileId = result.selectedPourOverProfileId
            homeMode = result.homeMode
            return
        }
        if (result.matched) {
            localProfileIndex = result.localProfileIndex
            localProfile = mergedProfiles[result.localProfileIndex] || null
        }
        homeMode = result.homeMode
        selectedPourOverProfileId = result.selectedPourOverProfileId
        localHoverState = result.localHoverState
    }

    // reconcilePourOverCatalogSelection (homeSelection.ts), run by the home on catalog changes.
    function _reconcilePourOver() {
        const selection = HomeSelection.reconcilePourOverCatalogSelection({
            mode: homeMode, selectedProfileId: selectedPourOverProfileId,
            installedProfileIds: pourOverProfiles.map(p => p.id), catalogResolved: pourOverLoaded
        })
        if (selection.selectedProfileId !== selectedPourOverProfileId) selectedPourOverProfileId = selection.selectedProfileId
        if (selection.mode !== homeMode) homeMode = selection.mode
    }
    onHomeModeChanged: _reconcilePourOver()
    onSelectedPourOverProfileIdChanged: _reconcilePourOver()

    // ---- the home carousel's layout (homeSelection.ts, in HomeSelection.js)
    readonly property int profileCount: mergedProfiles.length
    readonly property int pourOverProfileCount: pourOverProfiles.length
    readonly property var homeLayout: ({ profileCount: profileCount, pourOverProfileCount: pourOverProfileCount })
    readonly property int freePourOptionIndex: HomeSelection.getFreePourOptionIndex(homeLayout)
    readonly property int newOptionIndex: HomeSelection.getNewOptionIndex(homeLayout)
    readonly property int selectedPourOverProfileIndex: Math.max(pourOverProfiles.findIndex(p => p.id === selectedPourOverProfileId), 0)
    readonly property int activeOption: activeHomeOption(homeMode, localProfileIndex, selectedPourOverProfileIndex)

    function pourOverProfileOptionIndex(pourOverProfileIndex) {
        return HomeSelection.getPourOverProfileOptionIndex(pourOverProfileIndex, homeLayout)
    }
    function activeHomeOption(mode, profileIndex, pourOverProfileIndex) {
        return HomeSelection.getActiveHomeOption({ mode: mode, profileIndex: profileIndex, pourOverProfileIndex: pourOverProfileIndex,
                                                   profileCount: profileCount, pourOverProfileCount: pourOverProfileCount })
    }
    // getHomeSelection(option) -> { mode, profileIndex, pourOverProfileIndex }
    function homeSelection(option) { return HomeSelection.getHomeSelection(option, homeLayout) }
    // createDialProfileHover: the event the Dial sends when an espresso or pour-over card is focused or scrolled to.
    function dialProfileHover(option, type) {
        const espressoHover = HomeSelection.createDialProfileHover(option, mergedProfiles, pourOverProfileCount, type)
        if (espressoHover) return espressoHover
        const selection = homeSelection(option)
        if (selection.mode === "pour_over_profile" && selection.pourOverProfileIndex !== null) {
            const profile = pourOverProfiles[selection.pourOverProfileIndex]
            if (profile && profile.id) return { id: profile.id, from: "dial", type: type }
        }
        return null
    }

    // ---- profile editing helpers (src/utils/profiles.ts)
    readonly property string newProfileName: "Simple"
    function uuid() {
        // RFC 4122 version 4
        return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, c => {
            const r = Math.random() * 16 | 0
            return (c === "x" ? r : (r & 0x3 | 0x8)).toString(16)
        })
    }
    function newProfileFromTemplate(template) {
        return DefaultProfilesLogic.newProfileFromTemplate(template, newProfileName, uuid())
    }
    function addVariablesToSettings(variables, nextId) {
        if (!variables || !variables.length) return []
        return variables.map((variable, index) => ({
            id: index + nextId, type: "numerical", isInternal: false, externalType: variable.type,
            key: variable.key, label: variable.name, value: variable.value
        }))
    }
    function addSettingsToProfile(profile) {
        const image = ((profile.display && profile.display.image) || "").replace("/api/v1/profile/image/", "")
        const settings = [
            { id: 1, type: "text", key: "name", label: "name", value: profile.name, isInternal: true },
            { id: 2, type: "numerical", key: "temperature", label: "temperature", value: profile.temperature || 85, unit: "°c", isInternal: true },
            { id: 3, type: "numerical", key: "output", label: "output", value: profile.final_weight || 36, unit: "g", isInternal: true },
            { id: 4, type: "image", key: "image", label: "Select image", value: image, isInternal: true }
        ].concat(addVariablesToSettings(profile.variables, 5))
        return Object.assign({}, profile, { settings: settings })
    }
    function applySettingsToProfile(profile, settings) {
        const find = key => settings.find(s => s.key === key && s.isInternal)
        const out = Object.assign({}, profile)
        delete out.settings
        out.name = find("name").value
        out.display = Object.assign({}, profile.display || {}, { image: find("image").value })
        out.temperature = find("temperature").value
        out.final_weight = find("output").value
        out.variables = settings.filter(s => !s.isInternal).map(p => ({ name: p.label, key: p.key, type: p.externalType, value: p.value }))
        return out
    }
}
