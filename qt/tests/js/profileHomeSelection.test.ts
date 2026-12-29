import { strict as assert } from 'node:assert';

import {
  MANUAL_MODE_PROFILE_ID,
  balanceTitleTwoLines,
  createDialProfileHover,
  formatHomeCardTitle,
  getActiveHomeOption,
  getFreePourOptionIndex,
  getHomeSelection,
  getManualOptionIndex,
  getNewOptionIndex,
  getPourOverProfileOptionIndex,
  reconcilePourOverCatalogSelection,
  removePourOverProfileFromCatalog,
  resolvePendingProfileSelection,
  resolveProfileHover
} from '../src/components/ProfileHomeScreen/homeSelection';
import { isPourOverProfileEvent } from '../src/features/freePour/profileEvents';

const profiles = Array.from({ length: 5 }, (_, index) => ({
  id: `profile-${index}`
}));
const layout = {
  profileCount: profiles.length,
  pourOverProfileCount: 2
};

assert.deepEqual(
  removePourOverProfileFromCatalog(
    [{ id: 'pour-over-1' }, { id: 'pour-over-2' }, { id: 'pour-over-3' }],
    'pour-over-2'
  ),
  [{ id: 'pour-over-1' }, { id: 'pour-over-3' }]
);

assert.equal(
  getActiveHomeOption({
    mode: 'free_pour',
    profileIndex: 0,
    pourOverProfileIndex: null,
    ...layout
  }),
  7
);

// A temporarily unavailable catalog must not switch a selected Pour Over
// profile back to espresso while a long brew causes the query cache to remount.
assert.deepEqual(
  reconcilePourOverCatalogSelection({
    mode: 'pour_over_profile',
    selectedProfileId: 'pour-over-2',
    installedProfileIds: [],
    catalogResolved: false
  }),
  { mode: 'pour_over_profile', selectedProfileId: 'pour-over-2' }
);

assert.deepEqual(
  reconcilePourOverCatalogSelection({
    mode: 'pour_over_profile',
    selectedProfileId: 'deleted-profile',
    installedProfileIds: ['remaining-profile'],
    catalogResolved: true
  }),
  { mode: 'pour_over_profile', selectedProfileId: 'remaining-profile' }
);

assert.deepEqual(
  reconcilePourOverCatalogSelection({
    mode: 'pour_over_profile',
    selectedProfileId: 'deleted-profile',
    installedProfileIds: [],
    catalogResolved: true
  }),
  { mode: 'free_pour', selectedProfileId: null }
);

assert.equal(
  isPourOverProfileEvent({ change: 'create', brew_type: 'pour_over' }),
  true
);
assert.equal(isPourOverProfileEvent({ change: 'create' }), false);
assert.equal(
  isPourOverProfileEvent({ change: 'create', brew_type: 'espresso' }),
  false
);
assert.equal(
  getActiveHomeOption({
    mode: 'espresso',
    profileIndex: 4,
    pourOverProfileIndex: null,
    ...layout
  }),
  4
);
assert.equal(
  getActiveHomeOption({
    mode: 'pour_over_profile',
    profileIndex: null,
    pourOverProfileIndex: 1,
    ...layout
  }),
  6
);
assert.equal(getPourOverProfileOptionIndex(0, layout), 5);
assert.equal(getPourOverProfileOptionIndex(1, layout), 6);
assert.equal(getFreePourOptionIndex(layout), 7);
// Manual mode sits on the Home carousel right beside Free Pour and before New.
// Regression prevented: graduating Manual onto Home without shifting New causes
// turning past Free Pour to open DefaultProfiles or lose Manual entirely.
assert.equal(getManualOptionIndex(layout), 8);
assert.equal(getNewOptionIndex(layout), 9);
assert.equal(
  getActiveHomeOption({
    mode: 'manual',
    profileIndex: null,
    pourOverProfileIndex: null,
    ...layout
  }),
  8
);

assert.deepEqual(getHomeSelection(0, layout), {
  mode: 'espresso',
  profileIndex: 0,
  pourOverProfileIndex: null
});
assert.deepEqual(getHomeSelection(5, layout), {
  mode: 'pour_over_profile',
  profileIndex: null,
  pourOverProfileIndex: 0
});
assert.deepEqual(getHomeSelection(6, layout), {
  mode: 'pour_over_profile',
  profileIndex: null,
  pourOverProfileIndex: 1
});
assert.deepEqual(getHomeSelection(7, layout), {
  mode: 'free_pour',
  profileIndex: null,
  pourOverProfileIndex: null
});
assert.deepEqual(getHomeSelection(8, layout), {
  mode: 'manual',
  profileIndex: null,
  pourOverProfileIndex: null
});
assert.deepEqual(getHomeSelection(9, layout), {
  mode: 'new',
  profileIndex: null,
  pourOverProfileIndex: null
});

assert.deepEqual(createDialProfileHover(0, profiles, 2, 'scroll'), {
  id: 'profile-0',
  from: 'dial',
  type: 'scroll'
});
assert.deepEqual(createDialProfileHover(4, profiles, 2, 'focus'), {
  id: 'profile-4',
  from: 'dial',
  type: 'focus'
});
for (let option = 5; option <= 9; option += 1) {
  assert.equal(createDialProfileHover(option, profiles, 2, 'scroll'), null);
}

// With no espresso profiles, the first installed Pour Over profile is active.
assert.equal(
  getActiveHomeOption({
    mode: 'espresso',
    profileIndex: 0,
    pourOverProfileIndex: null,
    profileCount: 0,
    pourOverProfileCount: 1
  }),
  0
);

// Home card title layout: prevents wrapped profile titles from colliding with the CATALOG pill
// (NavTitle y=60..84) above the 178 px card (y=151) while balancing two-line titles so both lines
// have similar character counts instead of leaving single-word widows.
assert.deepEqual(formatHomeCardTitle('Low Contact'), {
  text: 'Low Contact',
  fontSize: 30,
  lineHeight: 1.1
});
assert.deepEqual(formatHomeCardTitle('Light Roast Espresso'), {
  text: 'Light Roast Espresso',
  fontSize: 23,
  lineHeight: 1.04
});
assert.deepEqual(formatHomeCardTitle('Adaptive Light Roast Espresso v2'), {
  text: 'Adaptive Light\nRoast Espresso v2',
  fontSize: 22,
  lineHeight: 1.04
});
assert.deepEqual(formatHomeCardTitle('Blooming Espresso for Washed Kenyan Coffee'), {
  text: 'Blooming Espresso for\nWashed Kenyan Coffee',
  fontSize: 20,
  lineHeight: 1.04
});
// Very long titles (> 46 chars) step to 17 px and truncate past 70 chars.
const longName = 'A'.repeat(75);
assert.deepEqual(formatHomeCardTitle(longName), {
  text: 'A'.repeat(70) + '...',
  fontSize: 17,
  lineHeight: 1.02
});
// Equal-difference splits prefer a slightly narrower top line for the circular bezel.
assert.equal(balanceTitleTwoLines('Adaptive Light Roast Espresso', 20), 'Adaptive Light\nRoast Espresso');
// Single-word titles stay intact without crashing.
assert.equal(balanceTitleTwoLines('Supercalifragilisticexpialidocious', 20), 'Supercalifragilisticexpialidocious');

// Pending profile selection after creating a new profile on the Dial:
// 1. Regression prevented: after saving a new profile from the "+" ("new") card, the home stayed
//    on "new" (homeMode stayed "new") and left the new card unselected (localHoverState false).
// 2. Expected values come from HomeSelection.js (`homeMode: "espresso"`, `getActiveHomeOption`
//    returning the profile's index) and Profiles.qml / ProfileHome.qml (`localHoverState: true`
//    zooms and selects the card, matching backend `profileHover` `type: "focus"` on create).
// 3. Bug caught: existing tests never exercised transitioning from `homeMode: "new"` (or an empty
//    catalog) onto a newly created profile id once `refetch()` adds it to `mergedProfiles`.
const createdTarget = { id: 'profile-new', hover: 'focus' };
const waitingFromNew = resolvePendingProfileSelection(
  [{ id: 'profile-0', name: 'Simple' }],
  {
    homeMode: 'new',
    localProfileIndex: 0,
    localHoverState: false,
    selectedPourOverProfileId: null
  },
  createdTarget
);
assert.deepEqual(waitingFromNew, {
  matched: false,
  pendingTarget: createdTarget,
  homeMode: 'new',
  localProfileIndex: 0,
  localHoverState: false,
  selectedPourOverProfileId: null
});

// Once the new profile arrives (even sharing a name with an existing profile), switch from "new"
// to "espresso", scroll to its exact id index, and select (zoom) it.
const landedFromNew = resolvePendingProfileSelection(
  [
    { id: 'profile-0', name: 'Simple' },
    { id: 'profile-new', name: 'Simple' }
  ],
  waitingFromNew,
  waitingFromNew.pendingTarget
);
assert.deepEqual(landedFromNew, {
  matched: true,
  pendingTarget: null,
  homeMode: 'espresso',
  localProfileIndex: 1,
  localHoverState: true,
  selectedPourOverProfileId: null
});
assert.equal(
  getActiveHomeOption({
    mode: landedFromNew.homeMode,
    profileIndex: landedFromNew.localProfileIndex,
    pourOverProfileIndex: null,
    profileCount: 2,
    pourOverProfileCount: 1
  }),
  1
);

// Creating the very first espresso profile when the catalog started empty.
const waitingEmpty = resolvePendingProfileSelection(
  [],
  {
    homeMode: 'new',
    localProfileIndex: 0,
    localHoverState: false,
    selectedPourOverProfileId: null
  },
  { id: 'first-profile', hover: 'focus' }
);
assert.equal(waitingEmpty.matched, false);
assert.deepEqual(waitingEmpty.pendingTarget, { id: 'first-profile', hover: 'focus' });
const landedFirst = resolvePendingProfileSelection(
  [{ id: 'first-profile', name: 'Ristretto' }],
  waitingEmpty,
  waitingEmpty.pendingTarget
);
assert.deepEqual(landedFirst, {
  matched: true,
  pendingTarget: null,
  homeMode: 'espresso',
  localProfileIndex: 0,
  localHoverState: true,
  selectedPourOverProfileId: null
});

// Switching from a pour-over card clears selectedPourOverProfileId.
assert.deepEqual(
  resolvePendingProfileSelection(
    profiles,
    {
      homeMode: 'pour_over_profile',
      localProfileIndex: 0,
      localHoverState: false,
      selectedPourOverProfileId: 'pour-over-1'
    },
    { id: 'profile-3', hover: 'focus' }
  ),
  {
    matched: true,
    pendingTarget: null,
    homeMode: 'espresso',
    localProfileIndex: 3,
    localHoverState: true,
    selectedPourOverProfileId: null
  }
);

// Community sync / scroll hover glides to the card without zooming it.
assert.deepEqual(
  resolvePendingProfileSelection(
    profiles,
    {
      homeMode: 'espresso',
      localProfileIndex: 0,
      localHoverState: true,
      selectedPourOverProfileId: null
    },
    { id: 'profile-2', hover: 'scroll' }
  ),
  {
    matched: true,
    pendingTarget: null,
    homeMode: 'espresso',
    localProfileIndex: 2,
    localHoverState: false,
    selectedPourOverProfileId: null
  }
);

// "keep" preserves the existing hover state.
assert.deepEqual(
  resolvePendingProfileSelection(
    profiles,
    {
      homeMode: 'espresso',
      localProfileIndex: 0,
      localHoverState: false,
      selectedPourOverProfileId: null
    },
    { id: 'profile-1', hover: 'keep' }
  ),
  {
    matched: true,
    pendingTarget: null,
    homeMode: 'espresso',
    localProfileIndex: 1,
    localHoverState: false,
    selectedPourOverProfileId: null
  }
);

// Empty pending target is a no-op.
assert.deepEqual(
  resolvePendingProfileSelection(
    profiles,
    {
      homeMode: 'new',
      localProfileIndex: 2,
      localHoverState: false,
      selectedPourOverProfileId: null
    },
    null
  ),
  {
    matched: false,
    pendingTarget: null,
    homeMode: 'new',
    localProfileIndex: 2,
    localHoverState: false,
    selectedPourOverProfileId: null
  }
);

// Incoming `profileHover` for the hidden Manual mode profile (`MANUAL_MODE_PROFILE_ID`):
// 1. Regression prevented: on a new machine with no espresso profiles (or after a manual shot),
//    the backend emits `profileHover` (`type: "focus"`) for the hidden Manual mode profile;
//    deferring `localHoverState` until the id appeared in `mergedProfiles` left the opening card
//    ("Free Pour") unselected and the title pill stuck on "Catalog".
// 2. Expected values come from Constants.js (`MANUAL_MODE_PROFILE_ID`), HomeSelection.js
//    (`homeMode: "espresso"`, `getActiveHomeOption` mapping an empty espresso catalog to Free Pour),
//    and ProfileHome.qml (`localHoverState: true` selects the card so NavTitle scrolls its name in).
// 3. Bug caught: `onProfileHover` delegating unmatched ids solely to `resolvePendingProfileSelection`,
//    which left `localHoverState: false` and a dangling `pendingTarget` for `MANUAL_MODE_PROFILE_ID`.
const manualFocusOnFreshMachine = resolveProfileHover(
  [],
  [],
  {
    homeMode: 'espresso',
    localProfileIndex: 0,
    localHoverState: false,
    selectedPourOverProfileId: null
  },
  { id: MANUAL_MODE_PROFILE_ID, type: 'focus' }
);
assert.deepEqual(manualFocusOnFreshMachine, {
  matched: false,
  pendingTarget: null,
  homeMode: 'espresso',
  localProfileIndex: 0,
  localHoverState: true,
  selectedPourOverProfileId: null
});
assert.equal(
  getActiveHomeOption({
    mode: manualFocusOnFreshMachine.homeMode,
    profileIndex: manualFocusOnFreshMachine.localProfileIndex,
    pourOverProfileIndex: null,
    profileCount: 0,
    pourOverProfileCount: 0
  }),
  0
);

// After a manual shot on a machine with saved profiles, focusing `MANUAL_MODE_PROFILE_ID` keeps
// the current espresso card selected without queuing a pending target that never arrives.
assert.deepEqual(
  resolveProfileHover(
    profiles,
    [{ id: 'pour-over-1' }],
    {
      homeMode: 'pour_over_profile',
      localProfileIndex: 2,
      localHoverState: false,
      selectedPourOverProfileId: 'pour-over-1'
    },
    { id: MANUAL_MODE_PROFILE_ID, type: 'focus' }
  ),
  {
    matched: false,
    pendingTarget: null,
    homeMode: 'espresso',
    localProfileIndex: 2,
    localHoverState: true,
    selectedPourOverProfileId: null
  }
);

// Pour-over `profileHover` switches cleanly to `pour_over_profile` and clears any pending target.
assert.deepEqual(
  resolveProfileHover(
    profiles,
    [{ id: 'pour-over-1' }, { id: 'pour-over-2' }],
    {
      homeMode: 'espresso',
      localProfileIndex: 1,
      localHoverState: true,
      selectedPourOverProfileId: null
    },
    { id: 'pour-over-2', type: 'focus' }
  ),
  {
    matched: true,
    pendingTarget: null,
    homeMode: 'pour_over_profile',
    localProfileIndex: 1,
    localHoverState: false,
    selectedPourOverProfileId: 'pour-over-2'
  }
);

// An initial `profileHover` arriving before `fetchAllProfiles()` resolves applies `localHoverState`
// right away and still records `pendingTarget` so `localProfileIndex` lands once profiles load,
// unless the user is currently on `"new"` waiting for a newly created profile.
assert.deepEqual(
  resolveProfileHover(
    [],
    [],
    {
      homeMode: 'espresso',
      localProfileIndex: 0,
      localHoverState: false,
      selectedPourOverProfileId: null
    },
    { id: 'profile-2', type: 'focus' }
  ),
  {
    matched: false,
    pendingTarget: { id: 'profile-2', hover: 'focus' },
    homeMode: 'espresso',
    localProfileIndex: 0,
    localHoverState: true,
    selectedPourOverProfileId: null
  }
);
assert.deepEqual(
  resolveProfileHover(
    profiles,
    [],
    {
      homeMode: 'new',
      localProfileIndex: 0,
      localHoverState: false,
      selectedPourOverProfileId: null
    },
    { id: 'profile-new', type: 'focus' }
  ),
  {
    matched: false,
    pendingTarget: { id: 'profile-new', hover: 'focus' },
    homeMode: 'new',
    localProfileIndex: 0,
    localHoverState: false,
    selectedPourOverProfileId: null
  }
);

console.log('Profile home selection regression tests passed.');
