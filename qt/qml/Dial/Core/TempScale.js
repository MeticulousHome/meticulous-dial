.pragma library
// Stateless 1-to-1 Classic <-> Precise temperature scale conversion matching
// EspressoFirmware `NeonTempScale.h` bit-for-bit.
//
// Canonical storage invariant:
//   - Profile JSON, Backend, Mobile App, and Firmware `model_.temperature` ALWAYS store
//     Classic (legacy) °C so existing profiles never need migration and switching
//     Classic <-> Precise never alters physical brew temperature.
//   - `temperature_scale` ("classic" | "precise") is purely a display & editing unit.

const CLASSIC_SLOPE_GAP = 0.56
const CLASSIC_SLOPE_KEEP = 1.0 - CLASSIC_SLOPE_GAP                 // 0.44
const CLASSIC_CROSS_C = 95.4
const CLASSIC_INTERCEPT_C = CLASSIC_SLOPE_GAP * CLASSIC_CROSS_C    // 53.424
const CLASSIC_ZERO_C = 20.0
const CLASSIC_KNEE_C = 84.0
const PRECISE_KNEE_C = (CLASSIC_KNEE_C - CLASSIC_INTERCEPT_C) / CLASSIC_SLOPE_KEEP // 69.4909090909...
const CLASSIC_RAMP_SLOPE = (CLASSIC_KNEE_C - CLASSIC_ZERO_C) / (PRECISE_KNEE_C - CLASSIC_ZERO_C)

function preciseToClassic(preciseC) {
    const v = Number(preciseC)
    if (!isFinite(v)) return v
    if (v <= CLASSIC_ZERO_C) return v
    if (v < PRECISE_KNEE_C) return CLASSIC_ZERO_C + CLASSIC_RAMP_SLOPE * (v - CLASSIC_ZERO_C)
    if (v <= CLASSIC_CROSS_C) return CLASSIC_SLOPE_KEEP * v + CLASSIC_INTERCEPT_C
    return v
}

function classicToPrecise(classicC) {
    const v = Number(classicC)
    if (!isFinite(v)) return v
    if (v <= CLASSIC_ZERO_C) return v
    if (v < CLASSIC_KNEE_C) return CLASSIC_ZERO_C + (v - CLASSIC_ZERO_C) / CLASSIC_RAMP_SLOPE
    if (v <= CLASSIC_CROSS_C) return (v - CLASSIC_INTERCEPT_C) / CLASSIC_SLOPE_KEEP
    return v
}

function isPrecise(settings) {
    return !!(settings && settings.temperature_scale === "precise")
}

function roundDecimals(v, decimals) {
    const m = Math.pow(10, decimals || 0)
    return Math.round(v * m) / m
}

// Convert a stored canonical Classic temperature to the active display unit (0.1 °C in Precise).
function toDisplayTemp(classicC, precise) {
    const v = Number(classicC)
    if (!isFinite(v)) return 0
    if (!precise) return v
    return roundDecimals(classicToPrecise(v), 1)
}

// Step a stored canonical Classic temperature by `interval` (e.g. 0.5 °C) in the active display unit
// (`direction`: +1 or -1) and return the updated canonical Classic value, or null if already at bound.
function stepDisplayTemp(storedClassicC, direction, interval, minVal, maxVal, precise) {
    const lo = Number(minVal || 0)
    const hi = Number(maxVal)
    const step = Number(interval)
    const dir = direction < 0 ? -1 : 1
    if (!precise) {
        const cur = Number(storedClassicC || 0)
        if ((cur >= hi && dir > 0) || (cur <= lo && dir < 0)) return null
        const next = Math.min(hi, Math.max(lo, cur + dir * step))
        return roundDecimals(next, 1)
    }
    const curDisp = toDisplayTemp(storedClassicC || 0, true)
    if ((curDisp >= hi && dir > 0) || (curDisp <= lo && dir < 0)) return null
    let nextDisp
    if (dir > 0) {
        nextDisp = Math.floor(curDisp / step + 1e-6) * step + step
    } else {
        nextDisp = Math.ceil(curDisp / step - 1e-6) * step - step
    }
    nextDisp = roundDecimals(Math.min(hi, Math.max(lo, nextDisp)), 1)
    // Store to 0.01 °C so toDisplayTemp(stored, true) round-trips back to exact nextDisp (0.1 °C).
    return roundDecimals(preciseToClassic(nextDisp), 2)
}
