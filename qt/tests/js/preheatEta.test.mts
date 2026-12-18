// Progressive shot-ready ETA formatting on the heating screen (qt/qml/Dial/screens/brew/BrewLogic.js).
//
// Regression a user at the machine would see without it: on Brew Temperature v4 firmware (including 120 V
// Gentle/Fast modes), the heating screen would ignore the firmware's live heating_eta_s / heating_eta_conf
// telemetry and fall back to the legacy (target - temp) * 2.5 + 20 s formula (off by minutes), or break
// when older firmware sends "NaN" / null / undefined for heating_eta_s.
// Expected values come from BrewLogic.js preheatTimeLeft() confidence buckets (15 s -> 10 s -> 5 s -> 1 s)
// and the SensorsPayload contract (heating_eta_s: number | "NaN" | null).
// The suite missed it: no JS test previously covered preheatTimeLeft() with or without firmware ETA.
import assert from 'node:assert/strict';
import test from 'node:test';

import { preheatTimeLeft } from '../../qml/Dial/screens/brew/BrewLogic.js';

test('uses firmware progressive ETA rounded by confidence bucket', () => {
  // Low confidence (< 0.35): 15 s ceiling
  assert.deepEqual(preheatTimeLeft(true, 92, 92, 27, 354.5, 0.20), { text: '6:00', big: true });
  // Medium confidence (< 0.60): 10 s ceiling
  assert.deepEqual(preheatTimeLeft(true, 92, 92, 82, 95.0, 0.51), { text: '1:40', big: true });
  // Higher confidence (< 0.80): 5 s ceiling
  assert.deepEqual(preheatTimeLeft(true, 92, 92, 88, 59.9, 0.67), { text: '1:00', big: true });
  // High confidence or <= 30 s: 1 s exact countdown
  assert.deepEqual(preheatTimeLeft(true, 92, 92, 90, 29.2, 0.85), { text: '0:30', big: true });
  // Near ready
  assert.deepEqual(preheatTimeLeft(true, 92, 92, 91, 4.2, 0.95), { text: 'a few seconds', big: false });
  // Low-confidence <= 25 s
  assert.deepEqual(preheatTimeLeft(true, 92, 92, 89, 20.0, 0.50), { text: 'less than 30 seconds', big: false });
});

test('falls back cleanly to legacy estimate on older firmware or NaN telemetry', () => {
  // (92 - 20) * 2.5 + 20 = 200 -> ceil to 15 s = 210 s = 3:30
  assert.deepEqual(preheatTimeLeft(true, 92, 92, 20, undefined, undefined), { text: '3:30', big: true });
  assert.deepEqual(preheatTimeLeft(true, 92, 92, 20, 'NaN', 'NaN'), { text: '3:30', big: true });
  assert.deepEqual(preheatTimeLeft(true, 92, 92, 20, null, null), { text: '3:30', big: true });
  assert.deepEqual(preheatTimeLeft(false, 92, 92, 20, 45, 0.8), { text: 'Tap to retry', big: false });
  assert.deepEqual(preheatTimeLeft(true, 0, 92, 90, 45, 0.8), { text: 'stabilizing...', big: false });
});
