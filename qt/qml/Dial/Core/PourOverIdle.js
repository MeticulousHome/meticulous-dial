.pragma library
// When the Pour Over screens let the Dial leave and sleep. Only the display's side of it: when an
// untouched setup is discarded or an abandoned brew is finished and saved is the backend's rule
// (meticulous-backend, pour_over_session.rs), and these screens follow the stage it reports.

// Weight delta (g) that counts as someone at the scale in the legacy flow, which runs without a
// backend session (the backend's IDLE_ACTIVITY_DELTA_G).
const IDLE_ACTIVITY_DELTA_G = 1.5

// The brew summary and the history chart go back to the home after 2 minutes without dial input.
const POST_BREW_EXIT_TIMEOUT_MS = 2 * 60 * 1000

// The setup stages of the legacy flow, before any water.
function isLegacySetupStage(stage) {
    const s = String(stage || "")
    return s === "ready"
        || s === "temperature"
        || s === "server"
        || s === "brewer"
        || s === "coffee"
        || s === "setup-review"
}

function isPostBrewStage(stage) {
    return String(stage || "") === "result"
}

// Legacy flow: whether the screen may go home when the idle timer fires.
function canLeaveLegacyOnIdle(stage) {
    const s = String(stage || "")
    return isLegacySetupStage(s) || isPostBrewStage(s) || s === "replace-server"
}

// Legacy flow: the stages that keep the screen awake. With a backend session (V2) PourOverSession
// resets the idle timer from the live state instead.
function shouldKeepLegacyScreenAwake(useV2, stage) {
    if (useV2) return false
    const s = String(stage || "")
    return s === "pouring" || s === "waiting" || s === "finish-requested" || s === "measuring"
}
