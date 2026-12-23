.pragma library
// The least value the knob gives a numerical setting of the profile being edited (SettingNumerical.qml).
// A pressure or flow stage over the piston position needs 0.1 at every point: at 0 the piston stops, and the
// target, which follows its position, stops with it. The rule is the backend's, which refuses to save or
// start such a profile (PISTON_POSITION_MINIMUM_SETPOINT); here the knob only stops before it.
// Tested by qt/tests/js/settingMinimum.test.mts.

const PISTON_POSITION_MIN_SETPOINT = 0.1

// Whether the curve of one of those stages takes a value from this setting (a variable of the profile).
function drivesPistonPositionCurve(setting, stages) {
    if (!setting || setting.isInternal) return false
    const reference = "$" + setting.key
    return (stages || []).some(stage => (stage.type === "pressure" || stage.type === "flow")
        && !!stage.dynamics && stage.dynamics.over === "piston_position"
        && (stage.dynamics.points || []).some(point => point[1] === reference))
}

// rangeMinimum: the least value of the setting's type.
function settingMinimum(setting, stages, rangeMinimum) {
    return drivesPistonPositionCurve(setting, stages) ? Math.max(rangeMinimum, PISTON_POSITION_MIN_SETPOINT)
                                                      : rangeMinimum
}
