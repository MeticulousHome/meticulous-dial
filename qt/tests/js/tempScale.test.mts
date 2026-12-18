// Classic <-> Precise pure display unit conversion matching EspressoFirmware NeonTempScale.h.
//
// Regression a user at the machine would see without it: switching Temperature Mode between
// Classic and Precise would either alter the actual physical brew temperature of existing
// profiles, drift stored profile JSON on round-trip edits, or show mismatched units between
// live water temperature and target temperature on the heating screen.
// Expected values come directly from NeonTempScale.h piecewise-linear bijection constants
// (crossover 95.4 C, keep slope 0.44, knee 84.0 C Classic <-> 69.4909 C Precise, identity <= 20 C).
// The suite missed it: no JS test previously covered TempScale.js conversion or stepping.
import assert from 'node:assert/strict';
import test from 'node:test';

import {
  classicToPrecise,
  preciseToClassic,
  isPrecise,
  toDisplayTemp,
  stepDisplayTemp,
} from '../../qml/Dial/Core/TempScale.js';

test('matches NeonTempScale.h anchors and round-trips to machine precision', () => {
  assert.ok(Math.abs(preciseToClassic(20.0) - 20.0) < 1e-12);
  assert.ok(Math.abs(classicToPrecise(20.0) - 20.0) < 1e-12);
  assert.ok(Math.abs(preciseToClassic(80.0) - 88.624) < 1e-6);
  assert.ok(Math.abs(preciseToClassic(88.0) - 92.144) < 1e-6);
  assert.ok(Math.abs(preciseToClassic(92.0) - 93.904) < 1e-6);
  assert.ok(Math.abs(preciseToClassic(95.4) - 95.4) < 1e-12);
  assert.ok(Math.abs(preciseToClassic(98.0) - 98.0) < 1e-12);

  // Concrete Dial UI notice example: 92.0 C Classic <-> 87.7 C Precise
  assert.equal(toDisplayTemp(92.0, false), 92.0);
  assert.equal(toDisplayTemp(92.0, true), 87.7);
  assert.equal(toDisplayTemp(94.0, true), 92.2);

  let prevClassic = -1e9;
  for (let p = 10.0; p <= 100.0; p += 0.25) {
    const c = preciseToClassic(p);
    assert.ok(c > prevClassic, `strict monotonicity failed at ${p}`);
    prevClassic = c;
    const rt = classicToPrecise(c);
    assert.ok(Math.abs(rt - p) < 1e-11, `round-trip failed at ${p}: got ${rt}`);
  }
});

test('steps cleanly in 0.5 C display increments and round-trips stored Classic value', () => {
  assert.equal(isPrecise({ temperature_scale: 'precise' }), true);
  assert.equal(isPrecise({ temperature_scale: 'classic' }), false);
  assert.equal(isPrecise(null), false);

  // Classic mode: unchanged direct 0.5 C stepping
  assert.equal(stepDisplayTemp(92.0, 1, 0.5, 0, 99, false), 92.5);
  assert.equal(stepDisplayTemp(92.0, -1, 0.5, 0, 99, false), 91.5);
  assert.equal(stepDisplayTemp(99.0, 1, 0.5, 0, 99, false), null);

  // Precise mode starting from stored 92.0 Classic (displays 87.7 C):
  // Step right snaps cleanly to 88.0 C, then 88.5 C; step left snaps to 87.5 C.
  const sUp1 = stepDisplayTemp(92.0, 1, 0.5, 0, 99, true);
  assert.equal(toDisplayTemp(sUp1, true), 88.0);
  const sUp2 = stepDisplayTemp(sUp1, 1, 0.5, 0, 99, true);
  assert.equal(toDisplayTemp(sUp2, true), 88.5);
  const sDown = stepDisplayTemp(92.0, -1, 0.5, 0, 99, true);
  assert.equal(toDisplayTemp(sDown, true), 87.5);
  assert.equal(stepDisplayTemp(99.0, 1, 0.5, 0, 99, true), null);
});
