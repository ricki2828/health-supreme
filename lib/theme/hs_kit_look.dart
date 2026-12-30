/// Health's colours and type for the Lanes kit (packages/supreme_kit), which
/// holds none of its own. A function of the theme, like `HsVisualLook`, so
/// both palettes resolve.
library;

import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show KitLook;

import '../hs_zone_colors.dart';
import '../ui2/theme.dart';
import 'supreme_theme.dart';

KitLook hsKitLook(BuildContext context) {
  final p = P.of(context);
  final accent = p.on(C.health);
  return KitLook(
    ink: p.ink,
    inkMuted: p.ink2,
    inkQuiet: p.ink3,
    ground: p.bg,
    surface: p.card,
    hero: p.dark ? p.card : p.heroFill,
    onInk: p.card,
    accent: accent,
    onAccent: p.card,
    lapOuter: p.ink,
    lapInner: accent,
    quietFill: p.card2,
    rail: p.track,
    toggleOff: p.ink3,
    zones: kHsZoneColors,
    glint: SupremeColors.glintLime,
    display: F.n48.copyWith(
      fontWeight: FontWeight.w800,
      height: .92,
      leadingDistribution: TextLeadingDistribution.even,
    ),
    body: F.body,
  );
}
