/**
 * Pour Over inactivity, auto-exit, and Dial sleep policy tests.
 *
 * 1. Which regression would a user at the machine see without it?
 *    An unattended Pour Over screen (pre-brew Setup/Ready, a completed brew's history
 *    chart or fallback result card, or a started brew left motionless on the scale)
 *    never exits back to Profile Home and keeps the OLED awake indefinitely instead
 *    of letting the Dial go to sleep.
 * 2. Where does its expected value come from?
 *    The Dial's 5-minute Idle.defaultTimeout, meticulous-backend's pour_over_session.rs
 *    IDLE_ACTIVITY_DELTA_G (1.5 g), PREP_IDLE_TIMEOUT_MS (5 min), and MAX_BREW_DURATION_MS
 *    (10 min), plus the 120-second post-brew review timeout (POST_BREW_EXIT_TIMEOUT_MS).
 * 3. Which bug does it catch that the suite misses today?
 *    Reverting any of the idle-reset guards (such as FreePourScreen's unconditional 60 s
 *    keep-awake timer in V2 mode, PourOverSession resetting Idle forever during
 *    waiting/drawdown/paused, or removing the post-brew exit/idle handlers in
 *    FreePourHistoryScreen, PourOverV2Screen, and PourOverSetupEditorScreen) fails
 *    this suite while existing tests stay green.
 */
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import {
  IDLE_ACTIVITY_DELTA_G,
  INACTIVE_BREW_AUTO_FINISH_MS,
  POST_BREW_EXIT_TIMEOUT_MS,
  PRE_BREW_IDLE_TIMEOUT_MS,
  canExitOnIdle,
  evaluateLiveSessionActivity,
  isActivePourStage,
  isPostBrewStage,
  isPreBrewStage,
  isWaitOrPauseBrewStage,
  shouldKeepLegacyScreenAwake,
} from "../../qml/Dial/Core/PourOverIdle";

test("inactivity timeout constants match backend and Dial sleep contract", () => {
  assert.equal(IDLE_ACTIVITY_DELTA_G, 1.5);
  assert.equal(PRE_BREW_IDLE_TIMEOUT_MS, 5 * 60 * 1000);
  assert.equal(POST_BREW_EXIT_TIMEOUT_MS, 2 * 60 * 1000);
  assert.equal(INACTIVE_BREW_AUTO_FINISH_MS, 10 * 60 * 1000);
});

test("stage classifiers separate pre-brew, pouring, wait/pause, and completed stages", () => {
  for (const s of ["waiting_for_rig", "weigh_coffee", "ready", "temperature", "server", "brewer", "coffee", "setup-review"]) {
    assert.equal(isPreBrewStage(s), true, `${s} should be pre-brew`);
    assert.equal(canExitOnIdle(s), true, `${s} should exit on idle`);
  }

  assert.equal(isActivePourStage("pouring"), true);
  assert.equal(canExitOnIdle("pouring"), false);

  for (const s of ["waiting", "drawdown", "paused"]) {
    assert.equal(isWaitOrPauseBrewStage(s), true, `${s} should be wait/pause`);
    assert.equal(canExitOnIdle(s), false, `${s} should not abruptly abort on idle`);
  }

  assert.equal(isPostBrewStage("result"), true);
  assert.equal(canExitOnIdle("result"), true);
  assert.equal(canExitOnIdle("idle"), true);
  assert.equal(canExitOnIdle("replace-server"), true);
});

test("legacy keep-awake timer never runs in V2 mode or on pre-brew/result screens", () => {
  for (const stage of ["waiting_for_rig", "weigh_coffee", "ready", "pouring", "waiting", "drawdown", "paused", "result"]) {
    assert.equal(shouldKeepLegacyScreenAwake(true, stage), false, `V2 mode must not run legacy keep-awake timer in ${stage}`);
  }

  for (const stage of ["temperature", "server", "brewer", "coffee", "setup-review", "ready", "replace-server", "result"]) {
    assert.equal(shouldKeepLegacyScreenAwake(false, stage), false, `legacy ${stage} should allow idle timeout`);
  }

  for (const stage of ["pouring", "waiting", "finish-requested", "measuring"]) {
    assert.equal(shouldKeepLegacyScreenAwake(false, stage), true, `legacy active brew stage ${stage} stays awake`);
  }
});

test("pre-brew V2 frames only reset Idle on stage change or >= 1.5 g scale motion", () => {
  const entered = evaluateLiveSessionActivity({
    stage: "waiting_for_rig",
    weightG: 0,
    lastWeightG: -999,
    lastStage: "",
    nowMs: 1000,
    lastActivityMs: 0,
  });
  assert.equal(entered.activityDetected, true);
  assert.equal(entered.shouldResetIdle, true);
  assert.equal(entered.shouldAutoFinishBrew, false);

  // Small ADC jitter (< 1.5 g) must not reset the idle timer.
  const steady = evaluateLiveSessionActivity({
    stage: "waiting_for_rig",
    weightG: 0.4,
    lastWeightG: entered.nextLastWeightG,
    lastStage: entered.nextLastStage,
    nowMs: 60_000,
    lastActivityMs: entered.nextLastActivityMs,
  });
  assert.equal(steady.activityDetected, false);
  assert.equal(steady.shouldResetIdle, false);
  assert.equal(steady.shouldAutoFinishBrew, false);

  // Placing a brewer/server (>= 1.5 g) counts as activity and resets Idle.
  const rigPlaced = evaluateLiveSessionActivity({
    stage: "waiting_for_rig",
    weightG: 185,
    lastWeightG: steady.nextLastWeightG,
    lastStage: steady.nextLastStage,
    nowMs: 70_000,
    lastActivityMs: steady.nextLastActivityMs,
  });
  assert.equal(rigPlaced.activityDetected, true);
  assert.equal(rigPlaced.shouldResetIdle, true);
  assert.equal(rigPlaced.shouldAutoFinishBrew, false);
});

test("started brews stay awake during normal drawdown/pause and auto-finish after 10 minutes motionless", () => {
  // Active pouring always resets Idle and never auto-finishes.
  const pouring = evaluateLiveSessionActivity({
    stage: "pouring",
    weightG: 150,
    lastWeightG: 149.8,
    lastStage: "pouring",
    nowMs: 900_000,
    lastActivityMs: 1000,
  });
  assert.equal(pouring.shouldResetIdle, true);
  assert.equal(pouring.shouldAutoFinishBrew, false);

  // Entering drawdown sets the activity baseline.
  const enteredDrawdown = evaluateLiveSessionActivity({
    stage: "drawdown",
    weightG: 250,
    lastWeightG: 150,
    lastStage: "pouring",
    nowMs: 120_000,
    lastActivityMs: 119_000,
  });
  assert.equal(enteredDrawdown.activityDetected, true);
  assert.equal(enteredDrawdown.shouldResetIdle, true);
  assert.equal(enteredDrawdown.shouldAutoFinishBrew, false);

  // 9 minutes into drawdown: still awake, not timed out yet.
  const nineMin = evaluateLiveSessionActivity({
    stage: "drawdown",
    weightG: 250.3,
    lastWeightG: enteredDrawdown.nextLastWeightG,
    lastStage: enteredDrawdown.nextLastStage,
    nowMs: 120_000 + 9 * 60 * 1000,
    lastActivityMs: enteredDrawdown.nextLastActivityMs,
  });
  assert.equal(nineMin.activityDetected, false);
  assert.equal(nineMin.shouldResetIdle, true);
  assert.equal(nineMin.shouldAutoFinishBrew, false);

  // 10 minutes completely motionless: auto-finish and stop resetting Idle.
  const tenMin = evaluateLiveSessionActivity({
    stage: "drawdown",
    weightG: 250.3,
    lastWeightG: nineMin.nextLastWeightG,
    lastStage: nineMin.nextLastStage,
    nowMs: 120_000 + INACTIVE_BREW_AUTO_FINISH_MS,
    lastActivityMs: nineMin.nextLastActivityMs,
  });
  assert.equal(tenMin.activityDetected, false);
  assert.equal(tenMin.shouldResetIdle, false);
  assert.equal(tenMin.shouldAutoFinishBrew, true);
});

test("first motionless frame after reconnect without prior activity timestamp does not prematurely time out", () => {
  const reconnected = evaluateLiveSessionActivity({
    stage: "waiting",
    weightG: 120,
    lastWeightG: 120,
    lastStage: "waiting",
    nowMs: 999_999,
    lastActivityMs: 0,
  });
  assert.equal(reconnected.nextLastActivityMs, 999_999);
  assert.equal(reconnected.shouldResetIdle, true);
  assert.equal(reconnected.shouldAutoFinishBrew, false);
});

test("Pour Over screens wire auto-exit timers and Idle handlers", () => {
  const repoRoot = path.resolve(process.cwd());
  const read = (rel: string) => fs.readFileSync(path.join(repoRoot, rel), "utf8");

  const historySrc = read("qt/qml/Dial/screens/freepour/FreePourHistoryScreen.qml");
  assert.match(historySrc, /POST_BREW_EXIT_TIMEOUT_MS/);
  assert.match(historySrc, /onIsIdleChanged/);

  const v2Src = read("qt/qml/Dial/screens/freepour/PourOverV2Screen.qml");
  assert.match(v2Src, /POST_BREW_EXIT_TIMEOUT_MS/);
  assert.match(v2Src, /onIsIdleChanged/);

  const freePourSrc = read("qt/qml/Dial/screens/freepour/FreePourScreen.qml");
  assert.match(freePourSrc, /shouldKeepLegacyScreenAwake/);
  assert.match(freePourSrc, /POST_BREW_EXIT_TIMEOUT_MS/);
  assert.match(freePourSrc, /onIsIdleChanged/);

  const setupEditorSrc = read("qt/qml/Dial/screens/freepour/PourOverSetupEditorScreen.qml");
  assert.match(setupEditorSrc, /onIsIdleChanged/);
});
