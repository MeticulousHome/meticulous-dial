.pragma library
// src/components/ManualModeSetup/manualSetup.ts: the pure editing rules of the manual profile.
//
// The setup flow edits temperature, final weight, starting control order, and optional per-stage
// max pressure / max flow limits (plus non-zero post-retraction start defaults) on the seeded
// manual profile document, while keeping everything else untouched so the backend converts that
// same document into the node program the machine runs.
// Self-contained (qt/tests/js loads it alone): the two constants of src/constants/manualMode.ts are
// repeated here with the values Core/Constants.js has.

// The backend seeds and owns the single "Manual mode" profile; the dial mirrors only its id.
const MANUAL_MODE_PROFILE_ID = "4d616e75-616c-4d6f-8465-000000000001"
// A final_weight at or above this is "no weight stop" (the profile schema's maximum).
const MANUAL_WEIGHT_DISABLED = 2000

const MANUAL_TEMPERATURE_MIN = 0
const MANUAL_TEMPERATURE_MAX = 99
const MANUAL_TEMPERATURE_STEP = 0.5
const MANUAL_TEMPERATURE_DEFAULT = 90

const MANUAL_WEIGHT_MIN = 0
const MANUAL_WEIGHT_MAX = 100
const MANUAL_WEIGHT_STEP = 0.5
// Lowest enabled weight stop in the V2 setup editor before snapping left to Off.
const MANUAL_WEIGHT_MIN_ENABLED = 10

// Where the gauge resumes when a disabled weight is turned back on.
const MANUAL_WEIGHT_RESUME = 36

// Per-stage safety/ergonomic limits persisted in `stage.limits` and enforced by the backend's
// ManualController `max` bound.
const MANUAL_PRESSURE_LIMIT_MIN = 1.0
const MANUAL_PRESSURE_LIMIT_MAX = 12.0
const MANUAL_PRESSURE_LIMIT_STEP = 0.5
const MANUAL_PRESSURE_LIMIT_DEFAULT = 9.0

const MANUAL_FLOW_LIMIT_MIN = 1.0
const MANUAL_FLOW_LIMIT_MAX = 15.0
const MANUAL_FLOW_LIMIT_STEP = 0.5
const MANUAL_FLOW_LIMIT_DEFAULT = 10.0

// Backend legacy fallback when a manual stage carries an empty `limits` list.
const MANUAL_LEGACY_CONTROLLER_MAX = 12.0

// Default starting targets immediately after piston retraction so water begins moving gently
// instead of stalling at 0.0 (2.0 bar matches Traditional Lever fill; 3.0 ml/s fills ~12 ml in ~4 s).
const MANUAL_PRESSURE_START_DEFAULT = 2.0
const MANUAL_FLOW_START_DEFAULT = 3.0

function round1(value) { return Math.round(value * 10) / 10 }

function clamp(value, min, max) { return Math.max(min, Math.min(max, value)) }

// final_weight >= 2000 is the "no weight stop" convention: the machine can never reach it, so the shot ends
// on the long press instead.
function isWeightDisabled(value) { return value >= MANUAL_WEIGHT_DISABLED }

function nextTemperature(current, direction) {
    return clamp(round1(current + (direction === "left" ? -MANUAL_TEMPERATURE_STEP : MANUAL_TEMPERATURE_STEP)),
                 MANUAL_TEMPERATURE_MIN, MANUAL_TEMPERATURE_MAX)
}

// Steps the final weight. A disabled weight sits far outside the 0-100 gauge, so the first detent out of
// `Off` puts the gauge back where the user left it rather than one step below an unreachable 2000 g;
// further detents step from there.
function nextWeight(current, previousEnabled, direction) {
    if (isWeightDisabled(current)) {
        const resume = previousEnabled === null || previousEnabled === undefined ? MANUAL_WEIGHT_RESUME : previousEnabled
        return clamp(round1(resume), MANUAL_WEIGHT_MIN, MANUAL_WEIGHT_MAX)
    }
    return clamp(round1(current + (direction === "left" ? -MANUAL_WEIGHT_STEP : MANUAL_WEIGHT_STEP)),
                 MANUAL_WEIGHT_MIN, MANUAL_WEIGHT_MAX)
}

// Continuous weight-stop stepping for the V2 setup editor: turning left below 10.0 g snaps cleanly
// to Off (MANUAL_WEIGHT_DISABLED), and turning right from Off re-enables at 10.0 g.
function nextWeightWithOff(current, direction) {
    if (isWeightDisabled(current)) {
        return direction === "right" ? MANUAL_WEIGHT_MIN_ENABLED : MANUAL_WEIGHT_DISABLED
    }
    const candidate = round1(current + (direction === "left" ? -MANUAL_WEIGHT_STEP : MANUAL_WEIGHT_STEP))
    if (direction === "left" && candidate < MANUAL_WEIGHT_MIN_ENABLED) {
        return MANUAL_WEIGHT_DISABLED
    }
    return clamp(candidate, MANUAL_WEIGHT_MIN_ENABLED, MANUAL_WEIGHT_MAX)
}

function nextMaxPressure(current, direction) {
    const base = typeof current === "number" && isFinite(current) ? current : MANUAL_PRESSURE_LIMIT_DEFAULT
    return clamp(round1(base + (direction === "left" ? -MANUAL_PRESSURE_LIMIT_STEP : MANUAL_PRESSURE_LIMIT_STEP)),
                 MANUAL_PRESSURE_LIMIT_MIN, MANUAL_PRESSURE_LIMIT_MAX)
}

function nextMaxFlow(current, direction) {
    const base = typeof current === "number" && isFinite(current) ? current : MANUAL_FLOW_LIMIT_DEFAULT
    return clamp(round1(base + (direction === "left" ? -MANUAL_FLOW_LIMIT_STEP : MANUAL_FLOW_LIMIT_STEP)),
                 MANUAL_FLOW_LIMIT_MIN, MANUAL_FLOW_LIMIT_MAX)
}

function _stageOf(profile, stageType) {
    const stages = profile && Array.isArray(profile.stages) ? profile.stages : []
    for (let i = 0; i < stages.length; i++) {
        if (stages[i] && stages[i].type === stageType) return stages[i]
    }
    return null
}

function _readStageLimit(profile, stageType, fallback, min, max) {
    const stage = _stageOf(profile, stageType)
    const limits = stage && Array.isArray(stage.limits) ? stage.limits : []
    for (let i = 0; i < limits.length; i++) {
        const entry = limits[i]
        if (entry && entry.type === stageType && typeof entry.value === "number" && isFinite(entry.value) && entry.value > 0) {
            return clamp(round1(entry.value), min, max)
        }
    }
    return fallback
}

// Setup UI default when a profile has not persisted limits yet: 9.0 bar pressure, 10.0 ml/s flow.
function maxPressureOf(profile, fallback) {
    const fb = fallback === undefined ? MANUAL_PRESSURE_LIMIT_DEFAULT : fallback
    return _readStageLimit(profile, "pressure", fb, MANUAL_PRESSURE_LIMIT_MIN, MANUAL_PRESSURE_LIMIT_MAX)
}

function maxFlowOf(profile, fallback) {
    const fb = fallback === undefined ? MANUAL_FLOW_LIMIT_DEFAULT : fallback
    return _readStageLimit(profile, "flow", fb, MANUAL_FLOW_LIMIT_MIN, MANUAL_FLOW_LIMIT_MAX)
}

// Live barometer ceiling: honors persisted `stage.limits` when present, else falls back to the
// backend's legacy 12.0 controller ceiling so un-migrated profiles stay 1:1 with the firmware.
function liveMaxPressureOf(profile) {
    return maxPressureOf(profile, MANUAL_LEGACY_CONTROLLER_MAX)
}

function liveMaxFlowOf(profile) {
    return maxFlowOf(profile, MANUAL_LEGACY_CONTROLLER_MAX)
}

// Line 1 of the output step's legend: what the knob does from here. While the weight is off the gauge is
// not on screen at all, so the long-press hint would point at nothing - say how to bring the weight back.
function outputStepHint(finalWeight) {
    return isWeightDisabled(finalWeight) ? "Rotate knob to set weight" : "Long press disables the final weight"
}

// Puts the stage the shot starts in first. The order in the array is the answer to "start on pressure or
// flow": the backend reads stages[0] as the first stage of the program. Throws when the document is not the
// manual pair, because reordering anything else would silently produce a profile the backend cannot convert.
function orderStagesForStart(stages, start) {
    const list = stages || []
    const pressure = list.filter(stage => stage.type === "pressure")
    const flow = list.filter(stage => stage.type === "flow")
    if (list.length !== 2 || pressure.length !== 1 || flow.length !== 1)
        throw new Error("A manual profile must hold exactly one pressure stage and one flow stage")
    return start === "flow" ? [flow[0], pressure[0]] : [pressure[0], flow[0]]
}

// The control the saved document starts in, for pre-selecting the choice.
function startControlOf(profile) {
    return profile && profile.stages && profile.stages[0] && profile.stages[0].type === "flow" ? "flow" : "pressure"
}

function _withStageLimit(stage, limitType, limitValue) {
    const existing = Array.isArray(stage.limits) ? stage.limits : []
    const kept = existing.filter(entry => !(entry && entry.type === limitType))
    return Object.assign({}, stage, {
        limits: kept.concat([{ type: limitType, value: limitValue }])
    })
}

function _withStartDefault(stage, defaultStart, maxValue) {
    const dynamics = stage.dynamics && typeof stage.dynamics === "object"
        ? stage.dynamics
        : { points: [[0, 0]], over: "time", interpolation: "none" }
    const points = Array.isArray(dynamics.points) ? dynamics.points : []
    const current = points.length > 0 && Array.isArray(points[0]) && typeof points[0][1] === "number"
        ? points[0][1]
        : 0
    const nextStart = current > 0
        ? clamp(round1(current), 0, maxValue)
        : clamp(round1(defaultStart), 0, maxValue)
    return Object.assign({}, stage, {
        dynamics: Object.assign({}, dynamics, { points: [[0, nextStart]] })
    })
}

// Applies setup answers to the profile, leaving every other field untouched and keeping `manual: true`.
// Optional V2 fields (`maxPressure`, `maxFlow`, `ensureStartTargets`) update the matching stage's
// `limits` and replace legacy `[[0, 0]]` start points with 2.0 bar / 3.0 ml/s.
function applyManualSetup(profile, setup) {
    const ordered = orderStagesForStart(profile ? profile.stages : undefined, setup.start)
    const hasMaxP = typeof setup.maxPressure === "number" && isFinite(setup.maxPressure)
    const hasMaxF = typeof setup.maxFlow === "number" && isFinite(setup.maxFlow)
    const ensureStarts = !!setup.ensureStartTargets
    const maxP = hasMaxP ? clamp(round1(setup.maxPressure), MANUAL_PRESSURE_LIMIT_MIN, MANUAL_PRESSURE_LIMIT_MAX) : null
    const maxF = hasMaxF ? clamp(round1(setup.maxFlow), MANUAL_FLOW_LIMIT_MIN, MANUAL_FLOW_LIMIT_MAX) : null

    const stages = ordered.map(stage => {
        if (!hasMaxP && !hasMaxF && !ensureStarts) return stage
        let next = stage
        if (stage.type === "pressure") {
            if (maxP !== null) next = _withStageLimit(next, "pressure", maxP)
            if (ensureStarts) next = _withStartDefault(next, MANUAL_PRESSURE_START_DEFAULT, maxP !== null ? maxP : MANUAL_PRESSURE_LIMIT_DEFAULT)
        } else if (stage.type === "flow") {
            if (maxF !== null) next = _withStageLimit(next, "flow", maxF)
            if (ensureStarts) next = _withStartDefault(next, MANUAL_FLOW_START_DEFAULT, maxF !== null ? maxF : MANUAL_FLOW_LIMIT_DEFAULT)
        }
        return next
    })

    return Object.assign({}, profile, {
        temperature: setup.temperature,
        final_weight: setup.finalWeight,
        manual: true,
        stages: stages
    })
}

function formatCompactNumber(value) {
    const n = round1(Number(value) || 0)
    return Math.abs(n - Math.round(n)) < 0.05 ? String(Math.round(n)) : n.toFixed(1)
}

function formatReadyPill(temperature, finalWeight) {
    const temp = formatCompactNumber(temperature) + "°C"
    const stop = isWeightDisabled(finalWeight) ? "Free" : (formatCompactNumber(finalWeight) + "g")
    return temp + " · " + stop
}

// The seeded document, used when the machine has no manual profile yet (the GET answers 404). It mirrors
// the backend's own seed so the first save writes the profile the backend would have written.
function defaultManualProfile() {
    return {
        id: MANUAL_MODE_PROFILE_ID,
        name: "Manual mode",
        author: "Meticulous",
        author_id: "00000000-0000-0000-0000-000000000000",
        previous_authors: [],
        temperature: MANUAL_TEMPERATURE_DEFAULT,
        final_weight: MANUAL_WEIGHT_DISABLED,
        variables: [],
        display: {},
        manual: true,
        stages: [
            {
                name: "Manual pressure",
                key: "manual_pressure",
                type: "pressure",
                dynamics: { points: [[0, 0]], over: "time", interpolation: "none" },
                exit_triggers: [{ type: "user_interaction", value: 1 }],
                limits: []
            },
            {
                name: "Manual flow",
                key: "manual_flow",
                type: "flow",
                dynamics: { points: [[0, 0]], over: "time", interpolation: "none" },
                exit_triggers: [{ type: "user_interaction", value: 1 }],
                limits: []
            }
        ]
    }
}
