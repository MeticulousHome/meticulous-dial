.pragma library
// Pure inactivity and auto-exit policy shared by Pour Over V2, legacy Free Pour,
// the post-brew history chart, and the Pour Over Setup editor so an unattended
// machine always returns to profileHome and allows the Dial to sleep.

// Weight delta (g) treated as meaningful physical activity at the scale (matches
// meticulous-backend's pour_over_session.rs IDLE_ACTIVITY_DELTA_G).
const IDLE_ACTIVITY_DELTA_G = 1.5

// Untouched pre-brew setup/ready sessions abort and allow sleep after 5 minutes
// (matches Idle.defaultTimeout and backend PREP_IDLE_TIMEOUT_MS).
const PRE_BREW_IDLE_TIMEOUT_MS = 5 * 60 * 1000

// Completed brew summary / history chart returns to profileHome after 2 minutes
// without dial input so ProfileHome can put the Dial to sleep.
const POST_BREW_EXIT_TIMEOUT_MS = 2 * 60 * 1000

// A started brew left completely motionless in waiting/drawdown/paused auto-finishes
// after 10 minutes (matches MAX_BREW_DURATION_MS) so it can never strand the OLED.
const INACTIVE_BREW_AUTO_FINISH_MS = 10 * 60 * 1000

function isPreBrewStage(stage) {
    const s = String(stage || "")
    return s === "waiting_for_rig"
        || s === "weigh_coffee"
        || s === "ready"
        || s === "temperature"
        || s === "server"
        || s === "brewer"
        || s === "coffee"
        || s === "setup-review"
}

function isActivePourStage(stage) {
    return String(stage || "") === "pouring"
}

function isWaitOrPauseBrewStage(stage) {
    const s = String(stage || "")
    return s === "waiting" || s === "drawdown" || s === "paused"
}

function isPostBrewStage(stage) {
    return String(stage || "") === "result"
}

function canExitOnIdle(stage) {
    const s = String(stage || "")
    return isPreBrewStage(s) || isPostBrewStage(s) || s === "idle" || s === "replace-server"
}

function shouldKeepLegacyScreenAwake(useV2, stage) {
    if (useV2) return false
    const s = String(stage || "")
    return s === "pouring" || s === "waiting" || s === "finish-requested" || s === "measuring"
}

// Evaluates a live V2 `pour_over` session frame for Dial idle-timer resets and
// abandoned-brew auto-finish.
function evaluateLiveSessionActivity(input) {
    const stage = String((input && input.stage) || "idle")
    const weightG = Number(input && input.weightG) || 0
    const lastWeightG = (input && Number.isFinite(input.lastWeightG)) ? Number(input.lastWeightG) : -999
    const lastStage = String((input && input.lastStage) || "")
    const nowMs = (input && Number.isFinite(input.nowMs)) ? Number(input.nowMs) : 0
    const prevActivityMs = (input && Number.isFinite(input.lastActivityMs) && input.lastActivityMs > 0)
        ? Number(input.lastActivityMs)
        : nowMs
    const timeoutMs = (input && Number.isFinite(input.inactiveBrewTimeoutMs) && input.inactiveBrewTimeoutMs > 0)
        ? Number(input.inactiveBrewTimeoutMs)
        : INACTIVE_BREW_AUTO_FINISH_MS

    const pouring = isActivePourStage(stage)
    const waitOrPause = isWaitOrPauseBrewStage(stage)
    const weightMoved = Math.abs(weightG - lastWeightG) >= IDLE_ACTIVITY_DELTA_G
    const stageChanged = stage !== lastStage
    const activityDetected = pouring || weightMoved || stageChanged

    const nextLastWeightG = activityDetected ? weightG : lastWeightG
    const nextLastStage = stage
    const nextLastActivityMs = activityDetected ? nowMs : prevActivityMs
    const inactiveMs = Math.max(0, nowMs - nextLastActivityMs)

    if (waitOrPause) {
        const timedOut = inactiveMs >= timeoutMs
        return {
            activityDetected: activityDetected,
            nextLastWeightG: nextLastWeightG,
            nextLastStage: nextLastStage,
            nextLastActivityMs: nextLastActivityMs,
            shouldResetIdle: !timedOut,
            shouldAutoFinishBrew: timedOut
        }
    }

    return {
        activityDetected: activityDetected,
        nextLastWeightG: nextLastWeightG,
        nextLastStage: nextLastStage,
        nextLastActivityMs: nextLastActivityMs,
        shouldResetIdle: activityDetected,
        shouldAutoFinishBrew: false
    }
}
