// PROGRESS: one 0-100 number from three parts (definition approved 9-Dec,
// brief b_55d121114f43). Pure Dart, no Flutter, no I/O.
//
//   PROGRESS = 40% Recovery + 35% Load + 25% Health   (weights are parameters)
//
// A part that cannot be scored is DROPPED and the others rescale; it is never
// filled with zero. Under 60% of the weight present there is no number at all.
//
// UNVALIDATED: the curves and cut-offs below are judgement, not fitted. Tune
// them on the owner's own history locally; never on third-party services or CI.
library;

import 'dart:math' as math;

/// The formula's version, sent with the score so the server only compares like
/// with like. Bump it when a weight, curve or cut-off below changes.
const int kHsProgressFormulaV = 1;

/// How much each part counts. Only the ratios matter; they need not sum to 1.
class HsProgressWeights {
  const HsProgressWeights({
    this.recovery = .40,
    this.load = .35,
    this.health = .25,
  });
  final double recovery, load, health;

  double get total => recovery + load + health;
  bool get valid =>
      [recovery, load, health].every((w) => w.isFinite && w >= 0) && total > 0;
}

/// Below this share of the total weight there is no number, just a dash.
const double kProgressMinCoverage = .60;

/// Days of history Load needs before it scores (7d vs your own 28d usual).
const int kProgressLoadMinDays = 14;

/// How 7-day strain against the 28-day usual maps to 0-100. Top inside
/// [lo]..[hi] of usual, falling linearly to 0 at [zeroBelow] and [zeroAbove].
class HsLoadCurve {
  const HsLoadCurve({
    this.lo = .90,
    this.hi = 1.20,
    this.zeroBelow = .40,
    this.zeroAbove = 1.80,
  });
  final double lo, hi, zeroBelow, zeroAbove;

  double score(double ratio) {
    if (!ratio.isFinite || ratio < 0) return double.nan;
    if (ratio >= lo && ratio <= hi) return 100;
    if (ratio < lo) {
      return (100 * (ratio - zeroBelow) / (lo - zeroBelow))
          .clamp(0, 100)
          .toDouble();
    }
    return (100 * (zeroAbove - ratio) / (zeroAbove - hi))
        .clamp(0, 100)
        .toDouble();
  }
}

/// A reading judged against your own band for the same metric.
typedef HsBandReading = ({double value, double lo, double hi});

/// Which side of the band is good.
enum HsGood { higher, lower }

double? _clean(double? v) => (v == null || !v.isFinite) ? null : v;

/// Recovery is already 0-100.
double? hsRecoveryPart(double? recovery) {
  final r = _clean(recovery);
  return r?.clamp(0, 100).toDouble();
}

/// Load: [acute7] is the last 7 days of strain, [usualWeekly] your own 28-day
/// usual expressed per 7 days. Null under [kProgressLoadMinDays] days of
/// history or when there is no usual to compare with.
double? hsLoadPart(
  double? acute7,
  double? usualWeekly,
  int historyDays, {
  HsLoadCurve curve = const HsLoadCurve(),
}) {
  final a = _clean(acute7), u = _clean(usualWeekly);
  if (a == null ||
      u == null ||
      u <= 0 ||
      a < 0 ||
      historyDays < kProgressLoadMinDays) {
    return null;
  }
  final s = curve.score(a / u);
  return s.isNaN ? null : s;
}

/// A band reading: 100 inside the band or on the good side of it, falling 50
/// points per half-band-width past the bad edge.
double? hsBandScore(HsBandReading? r, HsGood good) {
  if (r == null) return null;
  final v = _clean(r.value), lo = _clean(r.lo), hi = _clean(r.hi);
  if (v == null || lo == null || hi == null || hi <= lo) return null;
  final half = (hi - lo) / 2;
  final excess = good == HsGood.higher ? (lo - v) : (v - hi);
  if (excess <= 0) return 100;
  return (100 - 50 * (excess / half)).clamp(0, 100).toDouble();
}

/// Sleep duration over 7 days: 100 for 7-9 h, 25 points off per hour outside.
double? hsSleepDurationScore(double? avgHours) {
  final h = _clean(avgHours);
  if (h == null || h < 0) return null;
  final off = h < 7 ? 7 - h : (h > 9 ? h - 9 : 0.0);
  return (100 - 25 * off).clamp(0, 100).toDouble();
}

/// Sleep regularity over 7 days from the spread of bedtime, in minutes:
/// 100 at 30 min or less, 0 at 120 min or more.
double? hsSleepRegularityScore(double? bedtimeSpreadMinutes) {
  final m = _clean(bedtimeSpreadMinutes);
  if (m == null || m < 0) return null;
  return (100 * (120 - m) / 90).clamp(0, 100).toDouble();
}

/// Health: mean of the sub-scores that exist, needing at least [minSub] of the
/// four (RHR, HRV, sleep duration, sleep regularity). Fewer = no part.
double? hsHealthPart({
  HsBandReading? restingHr,
  HsBandReading? hrv,
  double? sleepHours7,
  double? bedtimeSpreadMinutes7,
  int minSub = 2,
}) {
  final subs = <double>[
    ?hsBandScore(restingHr, HsGood.lower),
    ?hsBandScore(hrv, HsGood.higher),
    ?hsSleepDurationScore(sleepHours7),
    ?hsSleepRegularityScore(bedtimeSpreadMinutes7),
  ];
  if (subs.isEmpty || subs.length < minSub) return null;
  return subs.reduce((a, b) => a + b) / subs.length;
}

/// The result. [score] is null (a dash) under [kProgressMinCoverage].
class HsProgress {
  const HsProgress({
    this.score,
    required this.parts,
    required this.of,
    required this.coverage,
    this.recovery,
    this.load,
    this.health,
  });
  final int? score;

  /// Parts that scored, out of [of] (3 now; Strength and Fuel join later).
  final int parts, of;

  /// Share of the total weight that was present, 0-1.
  final double coverage;
  final double? recovery, load, health;
}

HsProgress hsProgress({
  double? recovery,
  double? load,
  double? health,
  HsProgressWeights weights = const HsProgressWeights(),
}) {
  assert(
    weights.valid,
    'weights must be finite, non-negative and not all zero',
  );
  final parts = <(double?, double)>[
    (_clean(recovery)?.clamp(0, 100).toDouble(), weights.recovery),
    (_clean(load)?.clamp(0, 100).toDouble(), weights.load),
    (_clean(health)?.clamp(0, 100).toDouble(), weights.health),
  ];
  var present = 0.0, sum = 0.0;
  var n = 0;
  for (final (v, w) in parts) {
    if (v == null) continue;
    n++;
    present += w;
    sum += v * w;
  }
  final total = weights.total;
  final coverage = total > 0 ? present / total : 0.0;
  final scored = coverage + 1e-9 >= kProgressMinCoverage && present > 0;
  return HsProgress(
    score: scored ? math.max(0, math.min(100, (sum / present).round())) : null,
    parts: n,
    of: 3,
    coverage: coverage,
    recovery: parts[0].$1,
    load: parts[1].$1,
    health: parts[2].$1,
  );
}

/// The delta chip: now against seven days ago. Null if either has no number,
/// or if they were scored from different parts (that move would not be real).
int? hsProgressDelta(HsProgress now, HsProgress weekAgo) =>
    (now.score == null ||
        weekAgo.score == null ||
        (now.recovery == null) != (weekAgo.recovery == null) ||
        (now.load == null) != (weekAgo.load == null) ||
        (now.health == null) != (weekAgo.health == null))
    ? null
    : now.score! - weekAgo.score!;
