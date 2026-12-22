// The least value the knob gives a variable of the profile being edited
// (qt/qml/Dial/screens/profile/SettingMinimum.js).
//
// Regression a user at the machine would see without it: turning a pressure or flow variable down to 0 when a
// stage uses it over the piston position, then losing the edit because the backend refuses the profile.
// Expected values: 0.1 is the backend's PISTON_POSITION_MINIMUM_SETPOINT; 0 and -99 are the minimums of
// pressure and motor power in SettingNumerical.qml.
// Bug it catches: the minimum applied to a variable used only over time, as the position, or by a power stage,
// or missing when one of several stages needs it.
import assert from 'node:assert/strict';
import test from 'node:test';

import { settingMinimum } from '../../qml/Dial/screens/profile/SettingMinimum.js';

const low = { key: 'pressure_low', type: 'numerical', isInternal: false, externalType: 'pressure', value: 3 };
const stage = (type: string, over: string, points: unknown[]) => ({ type, dynamics: { over, points } });
const curve = [[0, 9], [20, '$pressure_low']];

test('a variable a piston-position curve takes its value from stops at 0.1', () => {
  assert.equal(settingMinimum(low, [stage('pressure', 'piston_position', curve)], 0), 0.1);
  assert.equal(settingMinimum(low, [stage('flow', 'piston_position', curve)], 0), 0.1);
  assert.equal(settingMinimum(low, [stage('pressure', 'time', curve), stage('pressure', 'piston_position', curve)], 0), 0.1);
});

test('any other setting keeps the range of its type', () => {
  assert.equal(settingMinimum(low, [stage('pressure', 'time', curve)], 0), 0);
  assert.equal(settingMinimum(low, [stage('pressure', 'piston_position', [[0, 9], ['$pressure_low', 6]])], 0), 0);
  assert.equal(settingMinimum(low, [stage('power', 'piston_position', curve)], -99), -99);
  assert.equal(settingMinimum({ key: 'temperature', isInternal: true }, [stage('pressure', 'piston_position', [[0, '$temperature']])], 0), 0);
  assert.equal(settingMinimum(low, undefined, 0), 0);
});
