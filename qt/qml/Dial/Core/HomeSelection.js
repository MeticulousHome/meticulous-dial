.pragma library
// The home carousel's order and selection: src/components/ProfileHomeScreen/homeSelection.ts, function for
// function (same names, same arguments), so the React unit test runs against it (qt/tests/js).
// Order: espresso profiles, installed pour-over profiles, Free Pour, Manual, new.
//   mode: espresso | pour_over_profile | free_pour | manual | new
//   layout: { profileCount, pourOverProfileCount }

function removePourOverProfileFromCatalog(profiles, deletedProfileId) {
    return profiles.filter(profile => profile.id !== deletedProfileId)
}

function reconcilePourOverCatalogSelection(o) {
    const mode = o.mode, selectedProfileId = o.selectedProfileId
    if (mode !== "pour_over_profile" || !o.catalogResolved) return { mode: mode, selectedProfileId: selectedProfileId }
    if (selectedProfileId && o.installedProfileIds.indexOf(selectedProfileId) >= 0)
        return { mode: mode, selectedProfileId: selectedProfileId }
    if (o.installedProfileIds.length > 0)
        return { mode: "pour_over_profile", selectedProfileId: o.installedProfileIds[0] }
    return { mode: "free_pour", selectedProfileId: null }
}

function getPourOverProfileOptionIndex(pourOverProfileIndex, layout) {
    if (layout.pourOverProfileCount <= 0) return layout.profileCount
    return layout.profileCount + Math.min(Math.max(pourOverProfileIndex, 0), layout.pourOverProfileCount - 1)
}

function getFreePourOptionIndex(layout) {
    return layout.profileCount + layout.pourOverProfileCount
}

function getManualOptionIndex(layout) {
    return getFreePourOptionIndex(layout) + 1
}

function getNewOptionIndex(layout) {
    return getManualOptionIndex(layout) + 1
}

// { mode, profileIndex, pourOverProfileIndex, profileCount, pourOverProfileCount }
function getActiveHomeOption(o) {
    const layout = { profileCount: o.profileCount, pourOverProfileCount: o.pourOverProfileCount }
    if (o.mode === "pour_over_profile" && o.pourOverProfileCount > 0)
        return getPourOverProfileOptionIndex(o.pourOverProfileIndex === null || o.pourOverProfileIndex === undefined ? 0 : o.pourOverProfileIndex, layout)
    if (o.mode === "free_pour") return getFreePourOptionIndex(layout)
    if (o.mode === "manual") return getManualOptionIndex(layout)
    if (o.mode === "new") return getNewOptionIndex(layout)
    if (o.profileCount === 0) {
        if (o.pourOverProfileCount > 0) return getPourOverProfileOptionIndex(0, layout)
        return getFreePourOptionIndex(layout)
    }
    const index = o.profileIndex === null || o.profileIndex === undefined ? 0 : o.profileIndex
    return Math.min(Math.max(index, 0), o.profileCount - 1)
}

function getHomeSelection(option, layout) {
    const newOptionIndex = getNewOptionIndex(layout)
    const manualOptionIndex = getManualOptionIndex(layout)
    const freePourOptionIndex = getFreePourOptionIndex(layout)
    const bounded = Math.min(Math.max(option, 0), newOptionIndex)
    if (bounded < layout.profileCount) return { mode: "espresso", profileIndex: bounded, pourOverProfileIndex: null }
    const pourOverProfileIndex = bounded - layout.profileCount
    if (pourOverProfileIndex >= 0 && pourOverProfileIndex < layout.pourOverProfileCount)
        return { mode: "pour_over_profile", profileIndex: null, pourOverProfileIndex: pourOverProfileIndex }
    if (bounded === freePourOptionIndex) return { mode: "free_pour", profileIndex: null, pourOverProfileIndex: null }
    if (bounded === manualOptionIndex) return { mode: "manual", profileIndex: null, pourOverProfileIndex: null }
    if (bounded === newOptionIndex) return { mode: "new", profileIndex: null, pourOverProfileIndex: null }
    return { mode: "free_pour", profileIndex: null, pourOverProfileIndex: null }
}

function createDialProfileHover(option, profiles, pourOverProfileCount, type) {
    const selection = getHomeSelection(option, { profileCount: profiles.length, pourOverProfileCount: pourOverProfileCount })
    if (selection.mode !== "espresso" || selection.profileIndex === null) return null
    const profile = profiles[selection.profileIndex]
    const id = profile ? profile.id : undefined
    return id ? { id: id, from: "dial", type: type } : null
}

const MANUAL_MODE_PROFILE_ID = "4d616e75-616c-4d6f-8465-000000000001"

// Resolves a pending espresso profile selection once its id appears in `profiles`.
// While waiting, currentState stays untouched so the home carousel does not flash to a
// stale espresso card before a newly created or synced profile arrives from refetch().
//   currentState: { homeMode, localProfileIndex, localHoverState, selectedPourOverProfileId }
//   pendingTarget: { id, hover } | null  (hover: "focus" | "scroll" | "keep")
function resolvePendingProfileSelection(profiles, currentState, pendingTarget) {
    const state = {
        homeMode: currentState && currentState.homeMode ? currentState.homeMode : "espresso",
        localProfileIndex: currentState && typeof currentState.localProfileIndex === "number" ? currentState.localProfileIndex : 0,
        localHoverState: !!(currentState && currentState.localHoverState),
        selectedPourOverProfileId: currentState && currentState.selectedPourOverProfileId ? currentState.selectedPourOverProfileId : null
    }
    if (!pendingTarget || !pendingTarget.id) {
        return Object.assign({ matched: false, pendingTarget: null }, state)
    }
    const list = Array.isArray(profiles) ? profiles : []
    const targetId = String(pendingTarget.id)
    const hover = pendingTarget.hover || "keep"
    const profileIndex = list.findIndex(profile => profile && profile.id === targetId)
    if (profileIndex === -1) {
        return Object.assign({ matched: false, pendingTarget: { id: targetId, hover: hover } }, state)
    }
    let nextHover = state.localHoverState
    if (hover === "focus") nextHover = true
    else if (hover === "scroll") nextHover = false
    return {
        matched: true,
        pendingTarget: null,
        homeMode: "espresso",
        localProfileIndex: profileIndex,
        localHoverState: nextHover,
        selectedPourOverProfileId: null
    }
}

// Applies an incoming backend/app `profileHover` ({ id, type: "focus" | "scroll" }).
// A hidden profile (such as `MANUAL_MODE_PROFILE_ID` on a fresh machine or after a manual shot)
// never enters `profiles`, so the home keeps its current card, switches to espresso mode (which
// displays Free Pour when `profiles` is empty via `getActiveHomeOption`), applies `localHoverState`
// right away, and leaves no dangling pending target. For a regular espresso id not yet in `profiles`,
// defer switching away from `"new"` so a newly created profile does not flash a stale card, while
// on any other mode apply `homeMode` and `localHoverState` immediately and remember `pendingTarget`
// so `localProfileIndex` updates once `refetch()` delivers it.
function resolveProfileHover(profiles, pourOverProfiles, currentState, event, hiddenProfileId) {
    const state = {
        homeMode: currentState && currentState.homeMode ? currentState.homeMode : "espresso",
        localProfileIndex: currentState && typeof currentState.localProfileIndex === "number" ? currentState.localProfileIndex : 0,
        localHoverState: !!(currentState && currentState.localHoverState),
        selectedPourOverProfileId: currentState && currentState.selectedPourOverProfileId ? currentState.selectedPourOverProfileId : null
    }
    const profileId = event && event.id ? String(event.id) : ""
    const isFocus = !!(event && event.type === "focus")
    const poList = Array.isArray(pourOverProfiles) ? pourOverProfiles : []
    if (profileId && poList.some(profile => profile && profile.id === profileId)) {
        return {
            matched: true,
            pendingTarget: null,
            homeMode: "pour_over_profile",
            localProfileIndex: state.localProfileIndex,
            localHoverState: false,
            selectedPourOverProfileId: profileId
        }
    }
    const manualId = hiddenProfileId || MANUAL_MODE_PROFILE_ID
    if (!profileId || profileId === manualId) {
        return {
            matched: false,
            pendingTarget: null,
            homeMode: "espresso",
            localProfileIndex: state.localProfileIndex,
            localHoverState: isFocus,
            selectedPourOverProfileId: null
        }
    }
    const resolved = resolvePendingProfileSelection(
        profiles,
        state,
        { id: profileId, hover: isFocus ? "focus" : "scroll" }
    )
    if (resolved.matched || state.homeMode === "new") {
        return resolved
    }
    return {
        matched: false,
        pendingTarget: resolved.pendingTarget,
        homeMode: "espresso",
        localProfileIndex: state.localProfileIndex,
        localHoverState: isFocus,
        selectedPourOverProfileId: null
    }
}

// Split a multi-word title into two balanced lines with similar character counts so
// wrapped titles avoid single-word widows and keep a narrower top line inside the round bezel.
function balanceTitleTwoLines(text, maxLineChars) {
    const words = String(text || "").trim().split(/\s+/).filter(w => w.length > 0)
    if (words.length <= 1) return words.join(" ")
    const normalized = words.join(" ")
    if (normalized.length <= maxLineChars) return normalized
    let bestSplit = -1
    let bestScore = Infinity
    for (let i = 1; i < words.length; i += 1) {
        const line1 = words.slice(0, i).join(" ")
        const line2 = words.slice(i).join(" ")
        const maxLen = Math.max(line1.length, line2.length)
        const overflow = Math.max(0, maxLen - maxLineChars)
        const diff = Math.abs(line1.length - line2.length)
        const score = overflow * 1000 + diff + (line1.length > line2.length ? 0.5 : 0)
        if (score < bestScore) {
            bestScore = score
            bestSplit = i
        }
    }
    if (bestSplit === -1) return normalized
    return words.slice(0, bestSplit).join(" ") + "\n" + words.slice(bestSplit).join(" ")
}

// Pick typography and balanced line breaks for a ProfileHome card title so it fits cleanly
// inside the 67 px gap between the CATALOG pill (y=60..84) and the card (y=151).
function formatHomeCardTitle(rawName) {
    const trimmed = String(rawName || "").trim()
    const full = trimmed.length > 70 ? trimmed.substring(0, 70) + "..." : trimmed
    if (full.length <= 15) {
        return { text: full, fontSize: 30, lineHeight: 1.1 }
    }
    if (full.length <= 21) {
        return { text: full, fontSize: 23, lineHeight: 1.04 }
    }
    if (full.length <= 36) {
        return { text: balanceTitleTwoLines(full, 20), fontSize: 22, lineHeight: 1.04 }
    }
    if (full.length <= 46) {
        return { text: balanceTitleTwoLines(full, 24), fontSize: 20, lineHeight: 1.04 }
    }
    return { text: full, fontSize: 17, lineHeight: 1.02 }
}
