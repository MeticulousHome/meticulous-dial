.pragma library
// Pure geometry, pace-bar classification, dose/temp stepping, and 4-card setup picker rules for
// the 480x480 OLED Refined Approach A Pour Over V2 view (PourOverV2Screen.qml).

const MIN_FONT_PX = 18
const DIAL_DIAMETER_PX = 480
const DIAL_CENTER_PX = 240
// Safe circular radii inside the 480x480 round bezel:
// - With PourOverRing (ringRadius=222, trackWidth=10, notch inner tip=211): 198px leaves >=13px margin.
// - Without outer ring (history/setup overlays): 216px leaves >=24px inside the 240px bezel chamfer.
const DIAL_SAFE_RADIUS_WITH_RING = 198
const DIAL_SAFE_RADIUS_NO_RING = 216
const RING_START_ANGLE_DEG = 30
const RING_SWEEP_DEG = 300
const FREE_POUR_MAX_RATIO = 20
const FREE_POUR_LANDMARK_RATIOS = [15, 16, 17]
const FLOW_BAR_MAX_GPS = 10
const DOSE_STEP_G = 0.5
const DOSE_MIN_G = 5
const DOSE_MAX_G = 60
const TEMP_MIN_C = 70
const TEMP_MAX_C = 100

// Fixed semantic colors: water (ratio & target water) is always Blue; live weight is always Orange.
const WATER_BLUE = "#38bdf8"
const WEIGHT_ORANGE = "#fb923c"
const DEFAULT_HIGHLIGHT_ID = "blue"

// User-selectable OLED highlight palette (default: Water Blue so it feels like pouring water).
const HIGHLIGHT_COLORS = [
    { id: "blue",    label: "Water Blue", color: "#38bdf8", tint: "#0c2d42", onColor: "#04131c" },
    { id: "emerald", label: "Emerald",    color: "#34d399", tint: "#113328", onColor: "#06140f" },
    { id: "violet",  label: "Violet",     color: "#a78bfa", tint: "#241a42", onColor: "#0f0921" },
    { id: "magenta", label: "Magenta",    color: "#f472b6", tint: "#3d142b", onColor: "#1c0713" },
    { id: "coral",   label: "Coral",      color: "#fb7185", tint: "#3d141d", onColor: "#1f070c" },
    { id: "gold",    label: "Gold",       color: "#facc15", tint: "#362c07", onColor: "#171202" },
    { id: "white",   label: "Pure White", color: "#f8fafc", tint: "#1e293b", onColor: "#090b0c" }
]

const SETUP_MENU_ITEMS = [
    { key: "brewer", label: "BREWER" },
    { key: "temperature", label: "WATER TEMP" },
    { key: "server", label: "SERVER" },
    { key: "highlight", label: "HIGHLIGHT" },
    { key: "done", label: "DONE" },
    { key: "exit", label: "EXIT TO HOME" }
]

function highlightById(id) {
    const target = typeof id === "string" ? id.toLowerCase() : DEFAULT_HIGHLIGHT_ID
    for (let i = 0; i < HIGHLIGHT_COLORS.length; i++) {
        if (HIGHLIGHT_COLORS[i].id === target) return HIGHLIGHT_COLORS[i]
    }
    return HIGHLIGHT_COLORS[0]
}

function cycleHighlightIndex(currentId, direction) {
    const idx = HIGHLIGHT_COLORS.findIndex(c => c.id === currentId)
    const start = idx >= 0 ? idx : 0
    const step = direction === "left" ? -1 : 1
    return (start + step + HIGHLIGHT_COLORS.length) % HIGHLIGHT_COLORS.length
}

function clamp(value, lo, hi) {
    if (!Number.isFinite(value)) return lo
    return Math.min(hi, Math.max(lo, value))
}

function roundTenth(value) {
    if (!Number.isFinite(value)) return 0
    return Math.round(value * 10) / 10
}

// Maximum safe horizontal width for a centered element occupying vertical band [y, y + height]
// inside the 480x480 circular OLED display (either inside PourOverRing or bare bezel).
function safeChordWidth(y, height, withRing) {
    const radius = withRing ? DIAL_SAFE_RADIUS_WITH_RING : DIAL_SAFE_RADIUS_NO_RING
    const top = Number.isFinite(y) ? y : 0
    const h = Number.isFinite(height) ? Math.max(0, height) : 0
    const dy = Math.max(Math.abs(top - DIAL_CENTER_PX), Math.abs(top + h - DIAL_CENTER_PX))
    if (dy >= radius) return 0
    return Math.floor(2 * Math.sqrt(radius * radius - dy * dy))
}

function shouldFallbackToLegacy(error) {
    return !!(error && (error.status === 404 || error.status === 501))
}

function stepDoseG(currentDoseG, direction) {
    const base = Number.isFinite(currentDoseG) ? currentDoseG : 15
    const delta = direction === "left" ? -DOSE_STEP_G : DOSE_STEP_G
    return roundTenth(clamp(base + delta, DOSE_MIN_G, DOSE_MAX_G))
}

function stepTemperatureC(currentTempC, direction) {
    const base = Number.isFinite(currentTempC) ? Math.round(currentTempC) : 93
    const delta = direction === "left" ? -1 : 1
    return Math.round(clamp(base + delta, TEMP_MIN_C, TEMP_MAX_C))
}

function cycleEquipmentIndex(items, currentId, direction) {
    if (!Array.isArray(items) || items.length === 0) return -1
    const idx = items.findIndex(item => item && item.id === currentId)
    const start = idx >= 0 ? idx : 0
    const step = direction === "left" ? -1 : 1
    return (start + step + items.length) % items.length
}

function angleForFraction(fraction) {
    return RING_START_ANGLE_DEG + clamp(fraction, 0, 1) * RING_SWEEP_DEG
}

function computeRingState(session) {
    if (!session || typeof session !== "object") {
        return {
            progressFraction: 0,
            notches: [],
            ratioLabel: "",
            isGuided: false
        }
    }
    const isGuided = session.mode === "profile" && Number(session.targetWaterG) > 0
    const weightG = Math.max(0, Number(session.weightG) || 0)
    const doseG = Math.max(1, Number(session.doseG) || 15)

    if (isGuided) {
        const targetWaterG = Math.max(1, Number(session.targetWaterG) || 1)
        const progressFraction = clamp(weightG / targetWaterG, 0, 1)
        const activeStop = session.activeTarget ? Number(session.activeTarget.number) : -1
        const targets = Array.isArray(session.pourTargets) ? session.pourTargets : []
        const notches = targets.map(t => {
            const frac = clamp((Number(t.stopWeightG) || 0) / targetWaterG, 0, 1)
            const num = Number(t.number) || 0
            return {
                fraction: frac,
                angleDeg: angleForFraction(frac),
                active: num === activeStop,
                passed: weightG >= (Number(t.stopWeightG) || 0) - 0.5 && num !== activeStop,
                kind: "stop"
            }
        })
        return {
            progressFraction: progressFraction,
            notches: notches,
            ratioLabel: "1:" + roundTenth(targetWaterG / doseG),
            isGuided: true
        }
    }

    // Free Pour mode: outer ring maps live brew ratio 1:0 -> 1:20 with crisp landmark notches at 1:15, 1:16, 1:17.
    const ratio = weightG / doseG
    const progressFraction = clamp(ratio / FREE_POUR_MAX_RATIO, 0, 1)
    const notches = FREE_POUR_LANDMARK_RATIOS.map(r => {
        const frac = clamp(r / FREE_POUR_MAX_RATIO, 0, 1)
        return {
            fraction: frac,
            angleDeg: angleForFraction(frac),
            active: Math.abs(ratio - r) <= 0.45,
            passed: ratio >= r + 0.45,
            kind: "ratio"
        }
    })
    return {
        progressFraction: progressFraction,
        notches: notches,
        ratioLabel: ratio > 0.05 ? ("1:" + ratio.toFixed(1)) : ("1:0"),
        isGuided: false
    }
}

function computeFlowBarState(flowGps, activeTarget) {
    const flow = Math.max(0, Number(flowGps) || 0)
    const valueFraction = clamp(flow / FLOW_BAR_MAX_GPS, 0, 1)

    let minGps = null
    let maxGps = null
    if (activeTarget && Array.isArray(activeTarget.flowRangeGps) && activeTarget.flowRangeGps.length === 2) {
        const lo = Number(activeTarget.flowRangeGps[0])
        const hi = Number(activeTarget.flowRangeGps[1])
        if (Number.isFinite(lo) && Number.isFinite(hi) && hi > lo && hi > 0) {
            minGps = lo
            maxGps = hi
        }
    } else if (activeTarget && Number(activeTarget.flowGps) > 0) {
        const mid = Number(activeTarget.flowGps)
        minGps = Math.max(0.5, roundTenth(mid - 0.8))
        maxGps = roundTenth(mid + 0.8)
    }

    if (minGps === null || maxGps === null) {
        return {
            valueFraction: valueFraction,
            hasTarget: false,
            targetMinFraction: 0,
            targetMaxFraction: 0,
            paceState: "neutral",
            flowText: flow.toFixed(1) + " g/s",
            rangeText: ""
        }
    }

    let paceState = "in_zone"
    if (flow < minGps - 0.15) paceState = "slow"
    else if (flow > maxGps + 0.15) paceState = "fast"

    return {
        valueFraction: valueFraction,
        hasTarget: true,
        targetMinFraction: clamp(minGps / FLOW_BAR_MAX_GPS, 0, 1),
        targetMaxFraction: clamp(maxGps / FLOW_BAR_MAX_GPS, 0, 1),
        paceState: paceState,
        flowText: flow.toFixed(1) + " g/s",
        rangeText: roundTenth(minGps) + "–" + roundTenth(maxGps) + " g/s"
    }
}

function formatBrewClock(ms) {
    const totalSec = Math.max(0, Math.floor((Number(ms) || 0) / 1000))
    const mins = Math.floor(totalSec / 60)
    const secs = totalSec % 60
    return mins + ":" + (secs < 10 ? "0" + secs : String(secs))
}

function isPrePourFlashing(session) {
    if (!session || typeof session !== "object") return false
    if (String(session.stage || "") !== "waiting") return false
    if (!session.activeTarget) return false
    const remMs = Number(session.activeTarget.startTimeMs) - Number(session.elapsedMs || 0)
    return remMs > 0 && remMs <= 5000
}

function prePourCountdownState(session) {
    const inactive = {
        active: false,
        dueNow: false,
        secondsLeft: 0,
        fraction: 0,
        pourNumber: 0,
        stopWeightG: 0,
        waterG: 0
    }
    if (!session || typeof session !== "object") return inactive
    if (String(session.stage || "") !== "waiting") return inactive
    if (!session.activeTarget) return inactive
    // Compatibility guard with older backends whose fixed 3g stop tolerance could leave
    // activeTarget pointing at an already-completed pour (e.g. 244.8g / 250g): do not trap
    // the Dial on flashing "POUR N NOW" once that pour has already landed within tolerance.
    const pours = Array.isArray(session.pours) ? session.pours : []
    const targetNum = Number(session.activeTarget.number) || 0
    const stopG = Number(session.activeTarget.stopWeightG) || 0
    const pourWaterG = Number(session.activeTarget.waterG) || 0
    const weightG = Math.max(0, Number(session.weightG) || 0)
    const toleranceG = clamp(pourWaterG * 0.15, 3, 12)
    if (targetNum > 0 && pours.length >= targetNum && stopG > 0 && weightG >= stopG - toleranceG) {
        return inactive
    }
    const startMs = Number(session.activeTarget.startTimeMs)
    const elapsedMs = Number(session.elapsedMs || 0)
    if (!Number.isFinite(startMs)) return inactive
    const remMs = startMs - elapsedMs
    if (remMs > 5000) return inactive
    const dueNow = remMs <= 0
    const secondsLeft = dueNow ? 0 : Math.max(1, Math.min(5, Math.ceil(remMs / 1000)))
    const fraction = dueNow ? 1 : clamp(remMs / 5000, 0, 1)
    return {
        active: true,
        dueNow: dueNow,
        secondsLeft: secondsLeft,
        fraction: fraction,
        pourNumber: Number(session.activeTarget.number) || 2,
        stopWeightG: Math.round(Number(session.activeTarget.stopWeightG) || 0),
        waterG: Math.round(Number(session.activeTarget.waterG) || 0)
    }
}

function pourApproachState(session) {
    if (!session || typeof session !== "object") return "none"
    if (String(session.stage || "") !== "pouring" || !session.activeTarget) return "none"
    const stopG = Number(session.activeTarget.stopWeightG || 0)
    if (stopG <= 0) return "none"
    const weightG = Math.max(0, Number(session.weightG || 0))
    const flowGps = Math.max(0, Number(session.flowGps || 0))
    const remainingG = stopG - weightG
    // Account for kettle stream cutoff + display lag (~0.5s stop lead, ~1.5s ease-off lead)
    const stopLeadG = Math.max(2.0, Math.min(8.0, flowGps * 0.55))
    const easeLeadG = Math.max(5.0, Math.min(14.0, flowGps * 1.4))
    if (remainingG <= stopLeadG) return "stop"
    if (remainingG <= easeLeadG) return "ease_off"
    return "none"
}

function stageHeadline(session) {
    if (!session || typeof session !== "object") return "POUR OVER"
    const stage = String(session.stage || "idle")
    const isGuided = session.mode === "profile"
    const targets = Array.isArray(session.pourTargets) ? session.pourTargets : []
    const pours = Array.isArray(session.pours) ? session.pours : []

    if (stage === "waiting_for_rig") return "SET UP"
    if (stage === "weigh_coffee") return "ADD COFFEE"
    if (stage === "ready") return "START BREW"
    if (stage === "pouring") {
        const approach = pourApproachState(session)
        if (approach === "stop") return "STOP POURING"
        if (approach === "ease_off") return "EASE OFF"
        const num = Number(session.activeTarget ? session.activeTarget.number : (session.activePourNumber || (pours.length + 1)))
        return isGuided && targets.length > 0 ? ("POUR " + num + " OF " + targets.length) : ("POUR " + num)
    }
    if (stage === "waiting") {
        if (isGuided && !session.activeTarget) return "DRAWDOWN"
        if (session.activeTarget) {
            const remMs = Number(session.activeTarget.startTimeMs) - Number(session.elapsedMs || 0)
            if (remMs <= 0) return "POUR " + session.activeTarget.number + " NOW"
            if (remMs <= 10000) return "NEXT IN " + Math.ceil(remMs / 1000) + "s"
            return "WAIT · " + formatBrewClock(session.activeTarget.startTimeMs)
        }
        return "WAITING"
    }
    if (stage === "drawdown") return "DRAWDOWN"
    if (stage === "paused") return "BREWING PAUSED"
    if (stage === "result") return "BREW SAVED"
    return isGuided ? String(session.profileName || "POUR OVER").toUpperCase() : "FREE POUR"
}
