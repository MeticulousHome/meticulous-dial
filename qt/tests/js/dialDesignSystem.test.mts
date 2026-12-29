/**
 * 1. Regression prevented: Utility & Support screens (Community, Factory Reset, Bug Report) drifting
 *    from the Legacy-First Dial design language — bezel-clipped left-aligned prose, NavTitle pill
 *    overlap, off-black #0F0F0F backgrounds, white iOS pills, or non-dial verbs ("Click on").
 * 2. Expected value source: `.agents/skills/meticulous-dial-ui/SKILL.md` and `Core/Theme.qml`.
 * 3. Bug caught: Reintroducing `color: Theme.bubble` full-screen backdrops, `Click on` copy,
 *    `!! Factory reset !!`, or white `#e7e7e7` action buttons instead of `Theme.brandYellow` bars.
 */
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";

const DIAL_QML = path.resolve(process.cwd(), "qt/qml/Dial");

function readQml(relPath: string): string {
  return fs.readFileSync(path.join(DIAL_QML, relPath), "utf8");
}

test("standardized Utility & Support screens follow the Legacy-First Dial design language", () => {
  const community = readQml("screens/settings/Community.qml");
  assert.ok(community.includes("color: Theme.black"), "Community must use pure OLED black (#000000)");
  assert.ok(community.includes("color: active ? Theme.brandYellow"), "Community actions must use Legacy #F5C444 focus bar");
  assert.ok(!community.includes('color: active ? "#e7e7e7"'), "Community must not use white iOS pill buttons");

  const factoryReset = readQml("screens/settings/FactoryReset.qml");
  assert.ok(factoryReset.includes("color: Theme.black"), "FactoryReset must use pure OLED black (#000000)");
  assert.ok(factoryReset.includes("x: screen.inBubble ? -60 : 0"), "FactoryReset must center across full 480px circle");
  assert.ok(!factoryReset.includes("!! Factory reset !!"), "FactoryReset must not use double exclamation marks");
  assert.ok(factoryReset.includes("Theme.brandYellow"), "FactoryReset must use Legacy yellow Back bar");

  const bugReport = readQml("screens/support/BugReport.qml");
  const bugOptions = readQml("screens/support/BugReportOptions.qml");
  assert.ok(bugReport.includes("color: Theme.black"), "BugReport must use pure OLED black (#000000)");
  assert.ok(bugReport.includes("x: report.inBubble ? -60 : 0"), "BugReport must center across full 480px circle");
  assert.ok(!/\bClick on\b/i.test(bugReport), "BugReport must not use mouse verb 'Click on'");
  assert.ok(bugOptions.includes("Theme.brandYellow"), "BugReportOptions must use Legacy #F5C444 yellow focus bars");
  assert.ok(bugOptions.includes("anchors.horizontalCenter: parent.horizontalCenter"), "BugReportOptions must stay centered inside circular safe chord");
});
