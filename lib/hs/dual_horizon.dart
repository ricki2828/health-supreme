// Dual-horizon reading (display only): the 28-night usual of trend_rule.dart
// beside a 90-night ANCHOR, so a slow structural shift is not lost when the
// usual drifts with it. Pure Dart, no Flutter. Slots are CALENDAR days, oldest
// first, ending today; a night with no reading is null, never zero.
library;

import 'trend_rule.dart';

/// The anchor is the middle half of this many nights ending where the
/// headline's nights begin (the same cut as the usual's window), so the
/// headline never sits inside the reference it is compared with.
const int kAnchorNights = 90;

/// Fewest recorded nights an anchor needs. Under it there is no anchor: a
/// quarter the strap barely saw is not a reference.
const int kAnchorMin = 45;

/// One night's two references and where the headline sits against each.
class DualHorizon {
  const DualHorizon({
    this.headline,
    this.usual,
    this.anchor,
    this.anchorMedian,
    this.usualMedian,
    this.vsAnchor,
    this.anchorSteps,
    this.anchorNights = 0,
  });

  /// The 7-night average, as in [TrendReading.headline].
  final double? headline;

  /// The 28-night usual (trend_rule.dart), unchanged.
  final TrendBand? usual;

  /// The middle half of the anchor's nights, or null under [kAnchorMin].
  final TrendBand? anchor;
  final double? anchorMedian;
  final double? usualMedian;

  /// Where the headline sits against the ANCHOR band, by the same margin and
  /// displayed step as the usual's verdict; null when either is missing.
  final TrendSide? vsAnchor;

  /// Whole displayed steps outside the anchor (0 inside); null with no step.
  final int? anchorSteps;

  /// Nights the anchor was read from.
  final int anchorNights;

  /// Headline minus the anchor's median, or null when either is missing.
  double? get deltaVsAnchor => headline == null || anchorMedian == null
      ? null
      : headline! - anchorMedian!;

  /// The usual's median minus the anchor's: how far the usual has drifted
  /// from the quarter. Null when either is missing.
  double? get usualShift => usualMedian == null || anchorMedian == null
      ? null
      : usualMedian! - anchorMedian!;
}

/// The dual reading at slot [i] of [slots]. The anchor is the 90 nights
/// ending at i-7 (slots i-96..i-7, the same cut as the usual's window end), so
/// the headline's own 7 nights are never in the reference. [step] is the
/// displayed step, as in [trendReadingAt].
DualHorizon dualHorizonAt(List<double?> slots, int i, {double step = 0}) {
  if (i < 0 || i >= slots.length) return const DualHorizon();
  final r = trendReadingAt(slots, i, step: step);
  final end = i - kTrendHeadlineNights;
  final vals = <double>[];
  if (end >= 0) {
    for (var k = end - kAnchorNights + 1; k <= end; k++) {
      final v = k >= 0 ? slots[k] : null;
      if (v != null) vals.add(v);
    }
  }
  final band = trendUsualOf(vals, min: kAnchorMin);
  TrendSide? side;
  int? steps;
  if (r.headline != null && band != null) {
    final v = trendVerdictOf(r.headline!, band, step: step);
    side = v.side;
    steps = step != 0 ? v.steps : null;
  }
  return DualHorizon(
    headline: r.headline,
    usual: r.usual,
    anchor: band,
    anchorMedian: band == null ? null : _median(vals),
    usualMedian: r.usual == null ? null : _usualMedian(slots, i),
    vsAnchor: side,
    anchorSteps: steps,
    anchorNights: band == null ? 0 : vals.length,
  );
}

double _median(List<double> v) {
  final w = [...v]..sort();
  final m = w.length ~/ 2;
  return w.length.isOdd ? w[m] : (w[m - 1] + w[m]) / 2;
}

/// The median of the usual's own nights (slots i-34..i-7).
double? _usualMedian(List<double?> slots, int i) {
  final end = i - kTrendHeadlineNights;
  final vals = <double>[
    for (var k = end - kTrendUsualNights + 1; k <= end; k++)
      if (k >= 0 && slots[k] != null) slots[k]!,
  ];
  return vals.length < kTrendUsualMin ? null : _median(vals);
}
