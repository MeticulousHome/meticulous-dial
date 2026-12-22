/**
 * When the Pour Over screens let the Dial leave and sleep (qt/qml/Dial/Core/PourOverIdle.js).
 *
 * 1. Which regression would a user at the machine see without it? The Dial's screen stays on for
 *    good after someone walks away from a Pour Over screen, or it goes dark while a brew that has
 *    no backend session is running.
 * 2. Where does its expected value come from? The stages of FreePourScreen.qml and of the backend's
 *    `pour_over` event, and the constants of PourOverIdle.js.
 * 3. Which bug does it catch that the suite misses today? The 60 s keep-awake timer running in
 *    every stage, which is what kept the screen on. The end-to-end tests drive one stage of each kind.
 *
 * When a setup is discarded or a brew is finished is the backend's rule, tested there.
 */
import assert from "node:assert/strict";
import test from "node:test";
import {
  IDLE_ACTIVITY_DELTA_G,
  POST_BREW_EXIT_TIMEOUT_MS,
  canLeaveLegacyOnIdle,
  isLegacySetupStage,
  isPostBrewStage,
  shouldKeepLegacyScreenAwake,
} from "../../qml/Dial/Core/PourOverIdle";

const setup = ["temperature", "server", "brewer", "coffee", "setup-review", "ready"];
const brewing = ["pouring", "waiting", "finish-requested", "measuring"];

test("the constants the screens use", () => {
  assert.equal(IDLE_ACTIVITY_DELTA_G, 1.5);
  assert.equal(POST_BREW_EXIT_TIMEOUT_MS, 2 * 60 * 1000);
});

test("without a backend session, only a running brew keeps the screen awake", () => {
  for (const stage of brewing) {
    assert.equal(shouldKeepLegacyScreenAwake(false, stage), true, stage);
    assert.equal(canLeaveLegacyOnIdle(stage), false, stage);
  }
  for (const stage of [...setup, "replace-server", "result"]) {
    assert.equal(shouldKeepLegacyScreenAwake(false, stage), false, stage);
    assert.equal(canLeaveLegacyOnIdle(stage), true, stage);
  }
  for (const stage of setup) assert.equal(isLegacySetupStage(stage), true, stage);
  assert.equal(isPostBrewStage("result"), true);
});

test("with a backend session the legacy timer never runs", () => {
  for (const stage of ["waiting_for_rig", "weigh_coffee", "ready", "pouring", "waiting", "drawdown", "paused", "result"]) {
    assert.equal(shouldKeepLegacyScreenAwake(true, stage), false, stage);
  }
});
