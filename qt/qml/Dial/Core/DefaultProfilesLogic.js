.pragma library
// Pure selection, ordering, formatting, and template-instantiation logic for the Dial's
// "+" (New Profile) picker (qt/qml/Dial/screens/profile/DefaultProfiles.qml) and Profiles.qml.

function _isValidProfile(profile) {
    return !!profile && typeof profile === "object" && typeof profile.name === "string" && profile.name.trim().length > 0
}

// Combines `default` followed by `community` from GET /api/v1/profile/defaults,
// preserving order and deduplicating by id so the user sees every curated profile
// and Simple once.
function buildDefaultProfileList(defaultProfilesPayload) {
    if (!defaultProfilesPayload || typeof defaultProfilesPayload !== "object") return []
    const buckets = [
        Array.isArray(defaultProfilesPayload["default"]) ? defaultProfilesPayload["default"] : [],
        Array.isArray(defaultProfilesPayload["community"]) ? defaultProfilesPayload["community"] : []
    ]
    const seen = {}
    const out = []
    for (let b = 0; b < buckets.length; b++) {
        const list = buckets[b]
        for (let i = 0; i < list.length; i++) {
            const profile = list[i]
            if (!_isValidProfile(profile)) continue
            const id = profile.id ? String(profile.id) : ""
            if (id && seen[id]) continue
            if (id) seen[id] = true
            out.push(profile)
        }
    }
    return out
}

// Finds the backend-owned "Simple" template even when curated defaults precede it
// in GET /api/v1/profile/defaults. Falls back to the first entry if Simple is absent.
function findSimpleProfile(defaultProfilesPayload) {
    const list = buildDefaultProfileList(defaultProfilesPayload)
    if (!list.length) return null
    for (let i = 0; i < list.length; i++) {
        const name = String(list[i].name || "").trim().toLowerCase()
        if (name === "simple") return list[i]
    }
    for (let i = 0; i < list.length; i++) {
        const id = String(list[i].id || "").trim().toLowerCase()
        if (id === "simple") return list[i]
    }
    return list[0]
}

// Compact one-line / two-line summary for a row in the 480x480 picker.
function formatProfileSummary(profile) {
    if (!profile || typeof profile !== "object") return ""
    const shortDesc = profile.display && typeof profile.display.shortDescription === "string"
        ? profile.display.shortDescription.trim() : ""
    if (shortDesc.length > 0 && shortDesc.length <= 72) return shortDesc
    const parts = []
    if (typeof profile.temperature === "number" && isFinite(profile.temperature)) {
        parts.push(Math.round(profile.temperature * 10) / 10 + "°C")
    }
    if (typeof profile.final_weight === "number" && isFinite(profile.final_weight)) {
        parts.push(Math.round(profile.final_weight * 10) / 10 + "g")
    }
    if (String(profile.name || "").trim().toLowerCase() === "simple") {
        parts.push("Custom template")
    }
    if (parts.length > 0) return parts.join(" · ")
    return shortDesc.length > 72 ? shortDesc.slice(0, 71).trim() + "…" : shortDesc
}

// Builds the full list of rows shown in DefaultProfiles.qml: every curated/default
// profile followed by Back.
function pickerEntries(defaultProfilesPayload) {
    const profiles = buildDefaultProfileList(defaultProfilesPayload)
    const entries = profiles.map(function (profile) {
        const display = profile.display && typeof profile.display === "object" ? profile.display : {}
        return {
            kind: "profile",
            name: String(profile.name).trim(),
            summary: formatProfileSummary(profile),
            image: typeof display.image === "string" ? display.image : "",
            accentColor: typeof display.accentColor === "string" && display.accentColor.length > 0
                ? display.accentColor : "#e0dcd0",
            profile: profile
        }
    })
    entries.push({
        kind: "back",
        name: "Back",
        summary: "",
        image: "",
        accentColor: "#e0dcd0",
        profile: null
    })
    return entries
}

// Creates a fresh editable profile copy from a chosen curated or Simple template,
// preserving its name (instead of overwriting every curated template with "Simple").
function newProfileFromTemplate(template, fallbackName, freshId) {
    const base = template && typeof template === "object" ? template : {}
    const display = Object.assign({}, base.display || {})
    display.image = (base.display && base.display.image) || ""
    const templateName = typeof base.name === "string" && base.name.trim().length > 0
        ? base.name.trim() : (fallbackName || "Simple")
    return Object.assign({}, base, {
        id: freshId,
        name: templateName,
        previous_authors: [],
        variables: Array.isArray(base.variables) ? base.variables.slice() : [],
        display: display
    })
}
