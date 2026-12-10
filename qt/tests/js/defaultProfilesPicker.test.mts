// Curated + Simple profile picker logic for the Dial's "+" (New Profile) screen
// (qt/qml/Dial/Core/DefaultProfilesLogic.js).
//
// Regression a user at the machine would see without it: pressing "+" on the Dial
// either skips straight to editing Simple (hiding all curated profiles) or grabs
// defaults[0] ("Ristretto") and overwrites its name with "Simple".
// Expected values come from GET /api/v1/profile/defaults (meticulous-backend
// api/profiles.rs: `default` carries the 5 curated recommended profiles followed by
// Simple, or only Simple on an older backend).
// The suite missed it: before this picker, no JS test exercised multi-entry
// /api/v1/profile/defaults payloads or template-name preservation.
import assert from 'node:assert/strict';
import test from 'node:test';

import {
  buildDefaultProfileList,
  findSimpleProfile,
  formatProfileSummary,
  newProfileFromTemplate,
  pickerEntries,
} from '../../qml/Dial/Core/DefaultProfilesLogic.js';

const RISTRETTO = {
  id: 'b82b16e1-7c6d-4b2a-9a43-1a5f42a01001',
  name: 'Ristretto',
  temperature: 86,
  final_weight: 27,
  display: {
    image: '/api/v1/profile/image/263c941f35af71109fbb89b4d6d6f3f0.png',
    accentColor: '#A85328',
    shortDescription: 'Simple · 1.0 mL/s flow · 86°C · 1:1.5 ratio (27g)',
  },
  variables: [{ key: 'flow_Constant Flow', name: 'Constant Flow', type: 'flow', value: 1.0 }],
};

const DARK_ROAST = {
  id: 'b82b16e1-7c6d-4b2a-9a43-1a5f42a01002',
  name: 'Dark Roast',
  temperature: 88,
  final_weight: 39.6,
  display: {
    image: '/api/v1/profile/image/b1af9122d6e207523dc2b722e21285dd.png',
    accentColor: '#7A553B',
    shortDescription: 'Simple · 1.8 mL/s flow · 88°C · 1:2.2 ratio (39.6g)',
  },
  variables: [],
};

const SIMPLE = {
  id: 'f5db85cc-ab0d-4c81-aee8-bcac7da77141',
  name: 'Simple',
  temperature: 90,
  final_weight: 36,
  display: {
    image: '/api/v1/profile/image/59894b10354b95395b434b49399966f2.png',
  },
  variables: [{ key: 'flow_Constant Flow', name: 'Constant Flow', type: 'flow', value: 1.8 }],
};

test('pickerEntries shows every curated profile, Simple, and a trailing Back row', () => {
  const payload = {
    default: [RISTRETTO, DARK_ROAST, SIMPLE],
    community: [],
  };

  const entries = pickerEntries(payload);
  assert.deepEqual(
    entries.map((e: { kind: string; name: string }) => [e.kind, e.name]),
    [
      ['profile', 'Ristretto'],
      ['profile', 'Dark Roast'],
      ['profile', 'Simple'],
      ['back', 'Back'],
    ],
  );
  assert.equal(entries[0].accentColor, '#A85328');
  assert.equal(entries[0].summary, RISTRETTO.display.shortDescription);
  assert.equal(entries[2].summary, '90°C · 36g · Custom template');
  assert.equal(entries[2].accentColor, '#e0dcd0');
});

test('buildDefaultProfileList stays compatible with older backends returning only Simple and deduplicates ids', () => {
  const olderPayload = { default: [SIMPLE], community: [SIMPLE] };
  const list = buildDefaultProfileList(olderPayload);
  assert.equal(list.length, 1);
  assert.equal(list[0].name, 'Simple');
  assert.deepEqual(buildDefaultProfileList(null), []);
});

test('findSimpleProfile locates Simple even when curated profiles come first', () => {
  const payload = { default: [RISTRETTO, DARK_ROAST, SIMPLE], community: [] };
  assert.equal(findSimpleProfile(payload)?.id, SIMPLE.id);
  // Older backend with only Simple at index 0 still resolves cleanly.
  assert.equal(findSimpleProfile({ default: [SIMPLE], community: [] })?.id, SIMPLE.id);
  assert.equal(findSimpleProfile({ default: [], community: [] }), null);
});

test('newProfileFromTemplate preserves curated profile names and falls back to Simple when nameless', () => {
  const fromRistretto = newProfileFromTemplate(RISTRETTO, 'Simple', 'fresh-uuid-1');
  assert.equal(fromRistretto.id, 'fresh-uuid-1');
  assert.equal(fromRistretto.name, 'Ristretto');
  assert.equal(fromRistretto.temperature, 86);
  assert.equal(fromRistretto.final_weight, 27);
  assert.equal(fromRistretto.display.image, RISTRETTO.display.image);
  assert.deepEqual(fromRistretto.previous_authors, []);

  const fromNameless = newProfileFromTemplate({ temperature: 90, final_weight: 36 }, 'Simple', 'fresh-uuid-2');
  assert.equal(fromNameless.name, 'Simple');
});

test('formatProfileSummary falls back to temperature and yield when shortDescription is absent or overly verbose', () => {
  assert.equal(formatProfileSummary(RISTRETTO), RISTRETTO.display.shortDescription);
  assert.equal(formatProfileSummary({ name: 'Custom', temperature: 92, final_weight: 45 }), '92°C · 45g');
  assert.equal(formatProfileSummary(SIMPLE), '90°C · 36g · Custom template');
  assert.equal(
    formatProfileSummary({
      ...SIMPLE,
      display: {
        shortDescription:
          'A versatile, fast filling profile that builds pressure and transitions to a constant flow until the target weight is reached.',
      },
    }),
    '90°C · 36g · Custom template',
  );
});
