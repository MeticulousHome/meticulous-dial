/**
 * Pour Over V2 Dial geometry, pace-bar, rotary setup, and typography-floor tests.
 *
 * 1. Which regression would a user at the machine see without it?
 *    Outer 300-degree stop or ratio notches landing at the wrong angle on the 480x480 OLED,
 *    the flow pace bar misclassifying target-zone vs. slow/fast pours, rotary dose/temp steps
 *    drifting outside safe bounds, tiny (<18px) labels sneaking back onto the OLED, or an older
 *    backend returning 404/501 failing to fall back to the legacy local Free Pour flow.
 * 2. Where does its expected value come from?
 *    The Arc shader convention in Core/Arc.qml (startAngle 0 at 6 o'clock, clockwise), the
 *    approved Refined Approach A spec (300-degree ring starting at 30 deg, 1:15/1:16/1:17 Free
 *    Pour ratio landmarks, 18px minimum OLED font floor), and the backend contract for
 *    /api/v2/pour-over/session/*.
 * 3. Which bug does it catch that the suite misses today?
 *    Reverting any angle formula, pace classification threshold, 404 rollback guard, or lowering
 *    a font.pixelSize below 18 in the new V2 QML files fails this suite while existing tests stay green.
 */
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import {
  DEFAULT_HIGHLIGHT_ID,
  DIAL_SAFE_RADIUS_NO_RING,
  DIAL_SAFE_RADIUS_WITH_RING,
  HIGHLIGHT_COLORS,
  MIN_FONT_PX,
  RING_START_ANGLE_DEG,
  RING_SWEEP_DEG,
  computeFlowBarState,
  computeRingState,
  cycleEquipmentIndex,
  cycleHighlightIndex,
  formatBrewClock,
  highlightById,
  isPrePourFlashing,
  pourApproachState,
  prePourCountdownState,
  safeChordWidth,
  shouldFallbackToLegacy,
  stageHeadline,
  stepDoseG,
  stepTemperatureC,
} from "../../qml/Dial/screens/freepour/DialRingGeometry";

test("guided profile ring computes progress and stop notches across the 300-degree arc", () => {
  const ring = computeRingState({
    mode: "profile",
    doseG: 15,
    weightG: 124,
    targetWaterG: 225,
    activeTarget: { number: 2, stopWeightG: 150 },
    pourTargets: [
      { number: 1, stopWeightG: 45 },
      { number: 2, stopWeightG: 150 },
      { number: 3, stopWeightG: 225 },
    ],
  });

  assert.equal(ring.isGuided, true);
  assert.ok(Math.abs(ring.progressFraction - 124 / 225) < 1e-6);
  assert.equal(ring.notches.length, 3);
  assert.equal(ring.notches[0].passed, true);
  assert.equal(ring.notches[0].active, false);
  assert.ok(Math.abs(ring.notches[0].angleDeg - (RING_START_ANGLE_DEG + (45 / 225) * RING_SWEEP_DEG)) < 1e-6);
  assert.equal(ring.notches[1].active, true);
  assert.equal(ring.notches[2].angleDeg, RING_START_ANGLE_DEG + RING_SWEEP_DEG);
  assert.equal(ring.ratioLabel, "1:15");
});

test("free pour ring maps live brew ratio 1:0..1:20 with 1:15, 1:16, 1:17 notches", () => {
  const ring = computeRingState({
    mode: "free_pour",
    doseG: 15,
    weightG: 240,
    targetWaterG: null,
    pourTargets: [],
  });

  assert.equal(ring.isGuided, false);
  assert.ok(Math.abs(ring.progressFraction - 16 / 20) < 1e-6);
  assert.equal(ring.notches.length, 3);
  assert.equal(ring.notches[0].passed, true); // 1:15 passed
  assert.equal(ring.notches[1].active, true); // 1:16 active
  assert.equal(ring.notches[2].passed, false); // 1:17 upcoming
  assert.equal(ring.ratioLabel, "1:16.0");
});

test("flow pace bar classifies guided target range and neutral free pour", () => {
  const inZone = computeFlowBarState(3.6, { flowGps: 3.5, flowRangeGps: [3.0, 4.0] });
  assert.equal(inZone.hasTarget, true);
  assert.equal(inZone.paceState, "in_zone");
  assert.equal(inZone.flowText, "3.6 g/s");
  assert.equal(inZone.rangeText, "3–4 g/s");

  const slow = computeFlowBarState(2.1, { flowGps: 3.5, flowRangeGps: [3.0, 4.0] });
  assert.equal(slow.paceState, "slow");

  const fast = computeFlowBarState(5.2, { flowGps: 3.5, flowRangeGps: [3.0, 4.0] });
  assert.equal(fast.paceState, "fast");

  const freePour = computeFlowBarState(4.2, null);
  assert.equal(freePour.hasTarget, false);
  assert.equal(freePour.paceState, "neutral");
});

test("rotary dose, water temp, equipment cycling, and rollback fallback stay within contract bounds", () => {
  assert.equal(stepDoseG(15, "right"), 15.5);
  assert.equal(stepDoseG(5, "left"), 5);
  assert.equal(stepDoseG(60, "right"), 60);

  assert.equal(stepTemperatureC(93, "left"), 92);
  assert.equal(stepTemperatureC(70, "left"), 70);
  assert.equal(stepTemperatureC(100, "right"), 100);

  const items = [{ id: "a" }, { id: "b" }, { id: "c" }];
  assert.equal(cycleEquipmentIndex(items, "a", "left"), 2);
  assert.equal(cycleEquipmentIndex(items, "c", "right"), 0);

  assert.equal(shouldFallbackToLegacy({ status: 404 }), true);
  assert.equal(shouldFallbackToLegacy({ status: 501 }), true);
  assert.equal(shouldFallbackToLegacy({ status: 500 }), false);
  assert.equal(shouldFallbackToLegacy(null), false);

  assert.equal(highlightById("unknown").id, DEFAULT_HIGHLIGHT_ID);
  assert.equal(cycleHighlightIndex("blue", "left"), HIGHLIGHT_COLORS.length - 1);
  assert.equal(cycleHighlightIndex(HIGHLIGHT_COLORS[HIGHLIGHT_COLORS.length - 1].id, "right"), 0);
  assert.equal(formatBrewClock(75000), "1:15");
  assert.equal(
    stageHeadline({ mode: "profile", stage: "pouring", activePourNumber: 2, pourTargets: [{}, {}, {}] }),
    "POUR 2 OF 3",
  );
  assert.equal(
    stageHeadline({
      mode: "profile",
      stage: "waiting",
      elapsedMs: 41000,
      activeTarget: { number: 2, startTimeMs: 45000 },
    }),
    "NEXT IN 4s",
  );

  // 5-second pre-pour flash only fires when settled in waiting with 0 < remMs <= 5000
  assert.equal(
    isPrePourFlashing({ stage: "waiting", elapsedMs: 41000, activeTarget: { number: 2, startTimeMs: 45000 } }),
    true,
  );
  assert.equal(
    isPrePourFlashing({ stage: "waiting", elapsedMs: 38000, activeTarget: { number: 2, startTimeMs: 45000 } }),
    false,
  );
  assert.equal(
    isPrePourFlashing({ stage: "pouring", elapsedMs: 41000, activeTarget: { number: 2, startTimeMs: 45000 } }),
    false,
  );

  // Flow-adaptive approach & stop cues while counting UP to target
  assert.equal(
    pourApproachState({ stage: "pouring", weightG: 108, flowGps: 4.0, activeTarget: { stopWeightG: 120 } }),
    "none",
  );
  assert.equal(
    pourApproachState({ stage: "pouring", weightG: 116, flowGps: 4.0, activeTarget: { stopWeightG: 120 } }),
    "ease_off",
  );
  assert.equal(
    pourApproachState({ stage: "pouring", weightG: 118.5, flowGps: 4.0, activeTarget: { stopWeightG: 120 } }),
    "stop",
  );
  assert.equal(
    stageHeadline({ stage: "pouring", weightG: 118.5, flowGps: 4.0, activeTarget: { number: 2, stopWeightG: 120 } }),
    "STOP POURING",
  );
  assert.equal(stageHeadline({ stage: "weigh_coffee" }), "ADD COFFEE");
  assert.equal(stageHeadline({ stage: "ready" }), "START BREW");
  assert.equal(stageHeadline({ stage: "paused" }), "BREWING PAUSED");
});

test("all Refined Approach A Pour Over V2 QML files enforce the 18px minimum typography floor", () => {
  assert.equal(MIN_FONT_PX, 18);
  const files = [
    "qt/qml/Dial/screens/freepour/PourOverV2Screen.qml",
    "qt/qml/Dial/screens/freepour/PourOverGlyph.qml",
    "qt/qml/Dial/screens/freepour/FlowPaceBar.qml",
    "qt/qml/Dial/screens/freepour/SetupMenuOverlay.qml",
    "qt/qml/Dial/components/SyncStatusToast.qml",
  ];
  for (const rel of files) {
    const src = fs.readFileSync(path.resolve(process.cwd(), rel), "utf8");
    for (const match of src.matchAll(/font\.pixelSize\s*:\s*([0-9]+(?:\.[0-9]+)?)/g)) {
      const px = Number(match[1]);
      assert.ok(px >= MIN_FONT_PX, `${rel} contains font.pixelSize: ${px} (< ${MIN_FONT_PX}px floor)`);
    }
  }

  // Unambiguous full-cup yield copy + light-roast honey-gold coffee glyph (never purple)
  const screenSrc = fs.readFileSync(
    path.resolve(process.cwd(), "qt/qml/Dial/screens/freepour/PourOverV2Screen.qml"),
    "utf8",
  );
  assert.ok(screenSrc.includes("PLACE FULL CUP FOR YIELD"), "paused prompt must clarify placing full cup for yield");
  assert.ok(!screenSrc.includes("LEAVE SERVER FOR YIELD"), "ambiguous 'LEAVE SERVER FOR YIELD' copy must stay removed");
  assert.ok(screenSrc.includes("prepDetectedBrewerLabel"), "screen must surface detected brewer feedback defensively");

  const glyphSrc = fs.readFileSync(
    path.resolve(process.cwd(), "qt/qml/Dial/screens/freepour/PourOverGlyph.qml"),
    "utf8",
  );
  assert.ok(glyphSrc.includes("#D8A148"), "glyph must render light-roast honey-gold coffee");
  assert.ok(!/a78bfa|8b5cf6|c084fc/i.test(glyphSrc), "glyph must never use purple accents");
  assert.ok(
    !/\bCanvas\s*\{/.test(glyphSrc),
    "PourOverGlyph must use scene-graph PlotLine/Rectangle primitives instead of Canvas (prevents Qt 6.4 eglfs_kms SIGSEGV)",
  );
});

test("480x480 circular safe-chord math and 5-second countdown takeover stay inside the round bezel", () => {
  // Exact chord checks inside PourOverRing (r=198) and bare round bezel (r=216)
  assert.equal(DIAL_SAFE_RADIUS_WITH_RING, 198);
  assert.equal(DIAL_SAFE_RADIUS_NO_RING, 216);
  assert.equal(safeChordWidth(220, 40, true), 393); // near vertical center
  assert.equal(safeChordWidth(66, 24, true), 188); // top eyebrow inside ring (previously 320px clipped!)
  assert.equal(safeChordWidth(48, 26, false), 197); // history title without ring (previously 480px clipped!)
  assert.equal(safeChordWidth(10, 20, true), 0); // outside ring completely

  // 5-second countdown takeover triggers at <=5s, counts 5..1 with draining arc, then flips to dueNow POUR
  const early = prePourCountdownState({
    stage: "waiting",
    elapsedMs: 38000,
    activeTarget: { number: 2, startTimeMs: 45000, stopWeightG: 150, waterG: 100 },
  });
  assert.equal(early.active, false);

  const at4s = prePourCountdownState({
    stage: "waiting",
    elapsedMs: 41200,
    activeTarget: { number: 2, startTimeMs: 45000, stopWeightG: 150, waterG: 100 },
  });
  assert.equal(at4s.active, true);
  assert.equal(at4s.dueNow, false);
  assert.equal(at4s.secondsLeft, 4);
  assert.equal(at4s.pourNumber, 2);
  assert.equal(at4s.stopWeightG, 150);
  assert.equal(at4s.waterG, 100);
  assert.ok(Math.abs(at4s.fraction - 3800 / 5000) < 1e-6);

  const due = prePourCountdownState({
    stage: "waiting",
    elapsedMs: 45200,
    activeTarget: { number: 2, startTimeMs: 45000, stopWeightG: 150, waterG: 100 },
  });
  assert.equal(due.active, true);
  assert.equal(due.dueNow, true);
  assert.equal(due.secondsLeft, 0);
  assert.equal(due.fraction, 1);

  // Regression: against an older backend whose 3g stop tolerance left activeTarget on Pour 4
  // after Pour 4 landed at 244.8g / 250g, do not trap the Dial in flashing "POUR 4 NOW".
  const completedWithinTolerance = prePourCountdownState({
    stage: "waiting",
    elapsedMs: 110000,
    weightG: 244.8,
    pours: [{ number: 1 }, { number: 2 }, { number: 3 }, { number: 4 }],
    activeTarget: { number: 4, startTimeMs: 90000, stopWeightG: 250, waterG: 60 },
  });
  assert.equal(completedWithinTolerance.active, false);

  // Genuine split pour (far below stopWeightG - tolerance) still shows POUR NOW if overdue.
  const genuineSplit = prePourCountdownState({
    stage: "waiting",
    elapsedMs: 110000,
    weightG: 205,
    pours: [{ number: 1 }, { number: 2 }, { number: 3 }, { number: 4 }],
    activeTarget: { number: 4, startTimeMs: 90000, stopWeightG: 250, waterG: 60 },
  });
  assert.equal(genuineSplit.active, true);
  assert.equal(genuineSplit.dueNow, true);

  // Guard against un-constrained wide top titles sneaking back onto PourOverV2Screen or FreePourHistoryScreen
  const v2Src = fs.readFileSync(
    path.resolve(process.cwd(), "qt/qml/Dial/screens/freepour/PourOverV2Screen.qml"),
    "utf8",
  );
  assert.ok(v2Src.includes("Geo.safeChordWidth("), "PourOverV2Screen must bind text widths to circular safeChordWidth");
  assert.ok(v2Src.includes("countdownTakeover"), "PourOverV2Screen must include the full-center 5s countdown view");
  assert.ok(v2Src.includes("resultToChartDelayMs: 10000"), "PourOverV2Screen must hold Brew Complete summary for 10s before switching to chart");
  assert.ok(!/width:\s*458/.test(v2Src), "pulse halo must stay inside the 222px ring, never 458px against the bezel");

  const histSrc = fs.readFileSync(
    path.resolve(process.cwd(), "qt/qml/Dial/screens/freepour/FreePourHistoryScreen.qml"),
    "utf8",
  );
  assert.ok(histSrc.includes("Geo.safeChordWidth("), "FreePourHistoryScreen must constrain titles to the circular safe chord");
  assert.ok(histSrc.includes("elide: Text.ElideRight"), "FreePourHistoryScreen must elide long profile names cleanly");
  assert.ok(histSrc.includes("beverageG") && histSrc.includes("BEVERAGE"), "FreePourHistoryScreen must display Beverage Yield alongside Water Poured");

  // Automated numeric bounding-box audit: any literal centered `y: N` + `width: W` block inside
  // PourOverV2Screen (with ring) must fit inside the circular safe chord at that y.
  const blockRe = /\{\s*[^}]*anchors\.horizontalCenter:\s*parent\.horizontalCenter[\s\S]*?\}/g;
  for (const match of v2Src.matchAll(blockRe)) {
    const block = match[0];
    const yMatch = block.match(/\by:\s*([0-9]+)\b/);
    const wMatch = block.match(/\bwidth:\s*([0-9]+)\b/);
    const hMatch = block.match(/\bheight:\s*([0-9]+)\b/);
    if (yMatch && wMatch) {
      const y = Number(yMatch[1]);
      const w = Number(wMatch[1]);
      const h = hMatch ? Number(hMatch[1]) : 24;
      const maxW = safeChordWidth(y, h, true);
      assert.ok(
        w <= maxW,
        `PourOverV2Screen block at y=${y}, h=${h} has literal width=${w} exceeding circular safeChordWidth=${maxW}`,
      );
    }
  }
});
