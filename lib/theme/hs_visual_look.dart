/// Health's colours and type for the shared visuals (packages/supreme_visuals).
/// The kit holds no colour of its own; Run gives its own in
/// lib/theme/visual_look.dart there. A function of the theme (not a static),
/// like `hsOverlayTheme`, so the light and dark palettes both resolve.
library;

import 'package:flutter/material.dart';
import 'package:supreme_visuals/supreme_visuals.dart';

import '../hs/trend_chart.dart' show hsMonoLabel;
import '../ui2/theme.dart';
import 'supreme_theme.dart';

abstract final class HsVisualLook {
  static const List<FontFeature> _tabular = [FontFeature.tabularFigures()];

  /// Better than usual, worse than usual: ink-strength tones that clear 4.5:1
  /// on their own soft fill and on white (the app's chart greens/reds do not).
  static const Color _up = Color(0xFF117A3D), _down = Color(0xFFC42B2B);

  /// On a white card.
  static VisualLook card(BuildContext context) {
    final p = P.of(context);
    return VisualLook(
      ink: p.ink,
      inkMuted: p.ink2,
      rail: p.track,
      surface: p.card,
      accent: SupremeColors.health,
      ghost: p.ink3.withValues(alpha: 0.45),
      up: _up,
      upSoft: _up.withValues(alpha: 0.12),
      down: _down,
      downSoft: _down.withValues(alpha: 0.10),
      neutralSoft: p.card2,
      label: hsMonoLabel(p.ink2),
      value: F.cap.copyWith(
        fontWeight: FontWeight.w700,
        color: p.ink,
        fontFeatures: _tabular,
      ),
    );
  }

  /// On the Today hero's soft violet: rails tinted from the ink, the chip's
  /// neutral fill white so it reads on the tint.
  static VisualLook hero(BuildContext context) {
    final p = P.of(context);
    final base = card(context);
    return base.copyWith(
      surface: p.dark ? p.card : SupremeColors.healthSoft,
      rail: p.ink2.withValues(alpha: 0.16),
      ghost: p.ink2.withValues(alpha: 0.40),
      neutralSoft: p.card,
    );
  }
}
