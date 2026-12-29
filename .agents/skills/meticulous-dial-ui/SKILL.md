---
name: meticulous-dial-ui
description: >-
  Design, iterate, and build 480x480 circular OLED user interfaces for the
  Meticulous Dial (Qt Quick 6.4 / QML) following Meticulous's authentic Legacy-First
  Dial Design Language. Use when designing, redesigning, prototyping, auditing,
  or polishing any screen, gauge, ring, menu, setup view, live brew telemetry,
  post-brew screen, or utility/settings screen in meticulous-dial.
---

# Meticulous Dial UI Design & Implementation (Legacy-First Standard)

Build calm, architectural, circular-native interfaces for the Meticulous
espresso machine's **480×480 round OLED display** driven by a physical rotary
encoder (`turn`, `press`, `2× press`, `hold`), a **Context** button, and a
**Tare** button.

**Core Principle:** The original Meticulous Dial ("Legacy") design language —
seen in `NavTitle`, `OptionsMenu`, `SettingNumerical`/`Gauge`, `Barometer`,
and `ProfileHome` — **is the canonical standard**. Every new feature (Pour Over,
Manual Mode, Settings, Utility, Support) must feel like it was designed by the
exact same Swiss industrial designer, never like an iOS/web app grafted onto a
round screen.

For concrete lessons from Pour Over V2, see
[references/pour-over-v2-lessons.md](./references/pour-over-v2-lessons.md).

---

## 1. Architecture & Boundaries First

Before sketching or editing UI, check `meticulous-dial/AGENTS.md` and the
backend contract:

- **Logic goes in `meticulous-backend`; the Dial stays thin.** Session rules,
  timeouts, thresholds, calculations, defaults, and persistence belong in Rust
  (`meticulous-backend`). The Dial owns layout, animation, formatting, local
  editing drafts, gestures, and screen/sleep navigation.
- **One-step rollback compatibility.** A Dial update must degrade gracefully
  when paired with the previous backend build.
- **No duplicate primitives.** Reuse `NavTitle`, `OptionsMenu`, `Gauge`/`Arc`,
  `QuickSettings` bubble submenus, `Theme` tokens, and `Idle` timer rather than
  inventing one-off pills, rings, or button styles.

---

## 2. Design Process (Design & Compare Before Coding)

For any new screen or major redesign:

1. **Show circular 480×480 OLED mockups first** inside realistic dark circular
   bezels (HTML/PNG, never ASCII art) covering the full journey (Setup, Active,
   Complete, Error/Edge).
2. **Enforce Legacy-First visual parity** with existing Dial screens (`NavTitle`,
   `#F5C444` focus bar, `460 px` thin `#F5C444` ring, `ABC Diatype Mono/Light`).
3. **Verify against the real circular bezel mask** (`R = 240 px`) before coding
   — never design inside a square 480×480 box without checking chord widths.

---

## 3. Canonical Legacy-First Dial Visual Grammar

### 3.1 Canvas & Surface
- **Pure OLED Black `#000000` (`Theme.black`) everywhere** on full-screen views
  (including `Community`, `FactoryReset`, `BugReport`, `PourOver`, `Manual`).
  Never use `#0F0F0F` (`Theme.bubble`) for full-screen backdrops — it glows grey
  against the anodized aluminum bezel. Reserve `#0F0F0F` strictly for the
  Quick Settings overlay panel.
- **Zero rectangular card borders or colored outline boxes** around readouts.
  Use `1 px` warm graphite hairlines (`Theme.pillBorder` `#5D5D5D`) and calm
  whitespace.

### 3.2 Canonical Color Palette (Zero Cold Slate, Zero Ad-Hoc Hexes)
Always import from `Theme.qml` (never hardcode `#94A3B8`, `#CBD5E1`, `#64748B`,
`#334155`, `#E6E6E6`, `#38BDF8`, or duplicate off-whites):

- **Brand Yellow — Active Focus & Primary Ring:** `#F5C444` (`Theme.brandYellow`)
  - The **only** standard selection/focus bar and primary gauge ring color.
  - Never use bright cyan, mint-filled iOS pills, or solid white pills as
    generic action buttons.
- **Ink & Neutrals:**
  - `#FFFFFF` (`Theme.white`) — crisp hero numerals & active `NavTitle` text
  - `#E0DCD0` (`Theme.cream`) — primary prompts, bottom gauge labels, status
  - `#A1A09E` (`Theme.gray7`) — secondary metadata & captions
  - `#6A6A68` / `#565656` (`Theme.menuGray`) — unfocused menu items & subtle cues
  - `#5D5D5D` (`Theme.pillBorder`) — `NavTitle` hairline & subtle dividers
- **Semantic Telemetry Channels (DATA ONLY — never generic UI buttons):**
  - **Pressure:** `#7BEEBF` (`Theme.dataGreenLight`) / `#4ADE80`
  - **Flow / Water / Ratio:** `#78D6FF` (`Theme.dataBlueLight`)
  - **Weight / Yield:** `#FDC352` (`Theme.dataYellow`), honey-gold coffee glyph `#D8A148` / `#F2CB7C`
  - **Temperature / Destructive Hold:** `#FF5844` (`Theme.dataRed`) / `#F0380F` (Meticulous Vivid Red used as a scalpel for scrubber needles & destructive reset confirmation)

### 3.3 Unified Chrome Primitives
1. **Top Header — Always `NavTitle` Hairline Capsule (`y = 56–60`):**
   - `230–240 × 26–28 px`, `1 px #5D5D5D` border, `16 px` `ABC Diatype Mono Light`,
     `ALL CAPS`, `2.8–3.2 px` letter-spacing, marquee-capable.
   - Keep every screen's first body element at **`y >= 100`** so nothing ever
     collides with `NavTitle`.
   - Never place wide un-elided eyebrows at `y = 66` inside a ring (they elide
     into `BREWING PAU...` / `BREW COMPLE...`). Use the centered `NavTitle`
     capsule instead.
2. **Active Focus & Primary Action — Signature `#F5C444` Yellow Focus Bar:**
   - `4 px` corner radius (`radius: 4`), `40–45 px` height, `#F5C444` fill,
     `#000000` `ABC Diatype Mono` `20–22 px`, `ALL CAPS`, `2.0–2.2 px` tracking.
   - Unfocused options: transparent background, `#6A6A68` / `#A1A09E` `ALL CAPS`
     Mono (`20–22 px`).
   - Destructive focused action (e.g. `Factory Reset`): surgical `#FF5844` /
     `#F0380F` fill with `#000000` or `#FFFFFF` text and hold-to-confirm.
   - Always clamp bar width strictly inside `safeChordWidth(y, h, withRing)` so
     corners never clip against the round bezel.
3. **Ring & Numerical Editor — Earned Rings Only (`460 px` Thin `#F5C444` Gauge):**
   - **Earned Rings Only:** An outer perimeter arc must ONLY appear when it
     encodes a **live radial value or progress** (continuous value gauge sweep,
     heating progress, live extraction barometer, pour progress, or hold-to-start
     confirmation). **Never draw a static decorative 360° ring** around choice,
     ready, or utility screens — let pure `#000000` OLED black bleed cleanly
     into the physical circular bezel.
   - Diameter `456–460 px` (`r = 228`), `3.5 px` stroke, `#F5C444` progress on
     `#4A4A4A`/`#676767` track starting at 6 o'clock clockwise (optional subtle
     interior radial notches for staged brews like Pour Over).
   - Clean centered `ABC Diatype Mono Light` hero numerals (`84–112 px`) — avoid
     dimmed `20%`-opacity leading zeros (`092.0`) on new/refactored screens.
   - Warm cream `#E0DCD0` `ABC Diatype Light` bottom label (`22–24 px`) around
     `y = 375–388`.
4. **Illustrations & Glyphs — Minimal 1-Stroke Hardware Line Art:**
   - `2 px` rounded-cap `#E0DCD0` warm cream vector strokes matching the
     physical machine iconography, with subtle semantic accent fills (e.g.
     honey-gold `#D8A148` coffee). Never mix neon-blue 3D perspective art or
     cartoon icons.

### 3.4 Typography Scale & Readability Floor
Use `Theme.fontMono` (`ABC Diatype Mono`) and `Theme.fontRegular` (`ABC Diatype`):

- **Hero Readout:** `80–112 px` Mono Light (weight, temp, countdown)
- **Secondary Value:** `24–40 px` Mono Regular (brew clock, targets, limits)
- **Action / Focus Bar:** `20–22 px` Mono Regular/Medium `ALL CAPS`
- **Body / Prompt:** `20–22 px` Sans Light/Regular (`#E0DCD0`, max 2 short lines, centered)
- **Caption / Secondary Cue:** `16–18 px` Mono (`16 px` reserved strictly for
  `NavTitle` and compact mono footer cues; **`>= 18 px` floor** for all body
  prose, prompts, telemetry, and status lines). Never use `11–15 px` prose!

### 3.5 Mathematical Circular Safe-Chord Law (`480×480`, Center `(240, 240)`)
- With outer ring (`r = 228`): safe inner radius **`R_WITH_RING = 198 px`**.
- Without outer ring: safe glass radius **`R_NO_RING = 216 px`** (`24 px` bezel margin).
- For any centered block spanning `[y, y + h]`:
  - `dy = max(|y - 240|, |y + h - 240|)`
  - `W_safe = floor(2 * sqrt(R^2 - dy^2))`
- **Never left-align multi-line text** on the round display (especially inside
  the `+60 px`-offset Quick Settings bubble). Full-screen bubble views (`Community`,
  `FactoryReset`, `BugReport`) must use `x: inBubble ? -60 : 0; width: 480` and
  center all text within `W_safe`.

---

## 4. Standardized Physical Interaction Vocabulary & Flows

One consistent dialect across the entire machine:

- **Press** — never `"Push"`, `"Click"`, or `"Tap"` (no mouse, no touchscreen).
- **Turn** — never `"Rotate"` or `"Scroll"`.
- **Hold** — long press for start or destructive confirmation.
- **2× Press** — exit/abort (`"2× PRESS · EXIT"` on entry screens only; never
  repeat on every subsequent screen).
- **Zero prose walls:** Cap utility/warning screens at 2 short centered lines
  (e.g., `"Profiles and logs will be permanently removed."`). Move long
  explanations to the Companion App or QR page.
- **Bubble click-through guard & OLED sleep safety:** Always guard delayed
  bubble `click` events when opening editors, debounce rapid encoder turns, and
  never suppress `Idle` sleep indefinitely on setup, paused, or finished screens.

---

## 5. Verification Gates (`meticulous-dial`)

Before opening a PR (always targeting `beta`):

1. `node --experimental-strip-types --disable-warning=ExperimentalWarning qt/tests/js/run.mjs` (must include circular safe-chord & design-system checks)
2. `node scripts/check-backend-contract.mjs --backend <meticulous-backend>`
3. Build `arm64` (`bash qt/scripts/build.sh arm64`) and run the full **75-route QML smoke test** (`visit_routes.py`, 0 problems)
4. Capture real **480×480 circular-bezel Before/After screenshots** via `dialctl.py` for any visual change and attach them to the PR description.
