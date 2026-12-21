---
version: alpha
name: Health Supreme
description: Local-first wearable health app. Calm instrument-panel UI; one warm-paper and one warm-charcoal theme.
colors:
  paper-bg: "#F4F1EC"
  paper-surface: "#FFFFFF"
  paper-ink: "#16130F"
  paper-ink-soft: "#6B6157"
  paper-coral: "#FF5A36"
  paper-brand: "#12879B"
  char-bg: "#0D0F13"
  char-surface: "#161921"
  char-ink: "#F3F5F8"
  char-ink-soft: "#B4BAC7"
  char-coral: "#FF6B47"
  char-brand: "#3FD3E3"
  supreme-health: "#7C5CE6"
  supreme-health-soft: "#EFEAFF"
  supreme-sleep: "#2E6BE6"
  domain-today: "#22C55E"
  domain-sleep: "#6366F1"
  domain-activity: "#8B5CF6"
  domain-health: "#3B82F6"
rounded:
  card-supreme: 28px
---

## Overview

Health Supreme is a personal, local-first fork of OpenStrap Edge (see
PRIVACY.md: no analytics, no cloud features beyond the user-linked companion
server). The interface reads like an instrument: numbers and dials first, copy
second, motion only to explain a change of state. Nothing animates on its own.

## Colors

Two themes, both warm, never cold black or pure white: **Ember on Paper** (day)
and **Ember on Char** (night), declared in `lib/theme/tokens.dart`
(`kLightPalette`, `kDarkPalette`). The `*-soft` tints are pale fills by day and
deep ember/earth fills by night, so ink always sits on them at 4.5:1.

Screens do not read `tokens.dart` for pigment. `lib/ui2/theme.dart` is the
live system (`C` pigments, `P.of(context)` surface roles); the Supreme skin
(`lib/theme/supreme_theme.dart`) adds the lavender health accent and one colour
per measure. Take text and fill colours through `P` (`p.on(accent)`,
`p.fill(accent)`); a raw accent is not AA-safe. `ui2_tokens_test` bans
`Color(0x…)` outside `theme.dart`.

Each shell tab owns one accent (`ShellDomain.accent`): Today green, Sleep
indigo, Activity purple, Health blue. The tab-bar hairline takes the current
tab's accent through `p.on`.

## Themes

Day and night share every role name; only values change. Alternate-theme values
are in `kLightPalette` / `kDarkPalette` and `P.dark`, not duplicated here. Health
visuals from `packages/supreme_visuals` get their colours only from
`HsVisualLook.card` / `HsVisualLook.hero` (`lib/theme/hs_visual_look.dart`);
the kit holds no colour of its own.

## Layout

Four tabs, closed set (`ShellDomain`): Today, Sleep, Activity, Health. A new
destination is a section or pushed screen inside a domain, never a fifth tab.
Tabs are built lazily in an `IndexedStack` and kept alive; any tab-switch effect
must not change that. Hit targets are at least 44 pt (`S.tap`). Layouts are
checked at 1.0 to 3.1x text scale with overflow failing the build.

## Shapes

Radii come from `R` (`R.rSm` to `R.rPill`); no numeric `BorderRadius.circular`.
Supreme cards use `SupremeShapes.rLg`.

## Components

Two layers with a hard seam:

- `lib/ui2` is the shared grammar (`grammar.dart`, `charts.dart`,
  `spiral_ring.dart`, `app_shell.dart`). It knows nothing about Health-specific
  wording or data sources.
- `lib/hs` is Health-specific composition on top (for example
  `HsHealthAgeTile`). Vendored or shared tiles are wrapped, not edited, so Run
  Supreme does not change.

Pressables use `Pressable`, drags use `Scrubber`; raw gesture widgets are banned
outside those files.

## Motion (120 Hz rules)

- Durations exist only as `Motion.*` tokens and pass through
  `motion(context, d)`; under reduced motion (`disableAnimations`) every effect
  is instant and settled frames are identical to the animated end state.
- Move things with paint transforms (`Transform`, `FractionalTranslation`,
  `FadeTransition`) driven by one controller inside a `RepaintBoundary`. Do not
  animate `left/top/width/height` or any property that triggers layout every
  frame.
- One-shot only: an effect plays once per state change and then the widget is
  at rest. No `.repeat()`, no ambient tickers. Ambient phase is owned by the
  screen (see `BreathRing.t`).
- Calm ease-out (`Curves.easeOutCubic`), no overshoot or bounce.
- The first build never animates; only a change after first paint does. Data
  rolls (ring arc, Health Age number) tween from the value on screen to the new
  one, so rapid day-stepping retargets instead of restarting.
- Tokens in use: `Motion.pill` 220 ms (sub-tab pill), `Motion.tab` 150 ms (tab
  reveal and hairline), `Motion.slow` 280 ms (ring arc and number roll).

## Do's and Don'ts

- Don't add an infinite animation in `lib/ui2`; `ui2_tokens_test` fails on
  `.repeat(`.
- Don't write `Duration(...)` outside `theme.dart`.
- Don't add network calls or telemetry for any design feature (PRIVACY.md).
