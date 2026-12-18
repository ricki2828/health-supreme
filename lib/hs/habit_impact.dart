// Habit impact: a stratified, honest "did the days you did X differ?" engine.
//
// Pure Dart, no Flutter, no I/O. The repository gathers the days; this file
// only does arithmetic, so every gate below is unit-testable.
//
// What it does that the old rank-correlation pass does not:
//  * compares habit days with non-habit days WITHIN strata of weekday/weekend,
//    prior-day strain and bedtime shift, so a habit that lives on Saturdays is
//    not credited with what Saturdays do;
//  * reports a 95% interval and both sample sizes on every row;
//  * corrects for the number of (habit, outcome) pairs looked at with
//    Benjamini-Hochberg, and says "too soon" / "no clear effect" out loud
//    instead of ranking noise.

import 'dart:math' as math;

/// Fewest days a habit needs on EACH side before any verdict is offered.
const int kHabitMinPerArm = 8;

/// BH false-discovery rate for "Proven".
const double kHabitProvenQ = 0.05;

/// BH false-discovery rate for "Emerging".
const double kHabitEmergingQ = 0.20;

enum HabitVerdict { proven, emerging, noClearEffect, tooSoon }

/// One day that has an outcome value, with the confounder buckets it falls in.
class HabitDay {
  const HabitDay({
    required this.did,
    required this.outcome,
    this.weekend,
    this.priorStrainHigh,
    this.bedtimeShifted,
  });

  /// Whether the habit was done on the day this outcome is paired with.
  final bool did;
  final double outcome;

  /// Null buckets are "unknown": they form their own stratum rather than being
  /// folded into a known one.
  final bool? weekend;
  final bool? priorStrainHigh;
  final bool? bedtimeShifted;

  String get stratum =>
      '${_b(weekend)}${_b(priorStrainHigh)}${_b(bedtimeShifted)}';

  static String _b(bool? v) => v == null ? 'u' : (v ? '1' : '0');
}

class HabitEffect {
  const HabitEffect({
    required this.habit,
    required this.outcome,
    required this.nWith,
    required this.nWithout,
    required this.nUsed,
    required this.strataUsed,
    required this.delta,
    required this.ciLow,
    required this.ciHigh,
    required this.p,
    this.q,
    required this.verdict,
  });

  final String habit;
  final String outcome;
  final int nWith;
  final int nWithout;

  /// Days that sat in a stratum holding both arms, i.e. that actually informed
  /// the adjusted delta. Smaller than nWith + nWithout when strata are lopsided.
  final int nUsed;
  final int strataUsed;

  /// Adjusted mean difference (habit days minus other days), outcome units.
  /// Null when it could not be estimated.
  final double? delta;
  final double? ciLow;
  final double? ciHigh;
  final double? p;
  final double? q;
  final HabitVerdict verdict;

  HabitEffect copyWith({double? q, HabitVerdict? verdict}) => HabitEffect(
    habit: habit,
    outcome: outcome,
    nWith: nWith,
    nWithout: nWithout,
    nUsed: nUsed,
    strataUsed: strataUsed,
    delta: delta,
    ciLow: ciLow,
    ciHigh: ciHigh,
    p: p,
    q: q ?? this.q,
    verdict: verdict ?? this.verdict,
  );
}

/// Mantel-Haenszel-style stratified difference of means.
///
/// Within each stratum holding at least one day on each side, take the
/// difference of means; combine strata weighted by n1*n0/(n1+n0), the
/// inverse-variance weight under equal variances. The standard error comes
/// from the per-arm sample variances. Strata with one arm only say nothing
/// about the habit and are dropped (and counted out of [HabitEffect.nUsed]).
///
/// Returns an effect whose verdict is provisional ([HabitVerdict.tooSoon] or
/// [HabitVerdict.noClearEffect]); [applyFdr] assigns proven/emerging.
HabitEffect estimateHabitEffect({
  required String habit,
  required String outcome,
  required List<HabitDay> days,
  int minPerArm = kHabitMinPerArm,
}) {
  final nWith = days.where((d) => d.did).length;
  final nWithout = days.length - nWith;
  HabitEffect refuse(int used, int strata) => HabitEffect(
    habit: habit,
    outcome: outcome,
    nWith: nWith,
    nWithout: nWithout,
    nUsed: used,
    strataUsed: strata,
    delta: null,
    ciLow: null,
    ciHigh: null,
    p: null,
    verdict: HabitVerdict.tooSoon,
  );
  if (nWith < minPerArm || nWithout < minPerArm) return refuse(0, 0);

  final byStratum = <String, List<HabitDay>>{};
  for (final d in days) {
    (byStratum[d.stratum] ??= []).add(d);
  }

  // A singleton arm has no spread of its own; borrow the whole-sample variance
  // so a thin stratum widens the interval instead of silently shrinking it.
  final overall = _var([for (final d in days) d.outcome]);
  var wSum = 0.0, wDelta = 0.0, wVar = 0.0;
  var used = 0, strata = 0;
  for (final s in byStratum.values) {
    final a = [
      for (final d in s)
        if (d.did) d.outcome,
    ];
    final b = [
      for (final d in s)
        if (!d.did) d.outcome,
    ];
    if (a.isEmpty || b.isEmpty) continue;
    final n1 = a.length, n0 = b.length;
    final w = n1 * n0 / (n1 + n0);
    final v1 = (n1 > 1 ? _var(a) : overall) / n1;
    final v0 = (n0 > 1 ? _var(b) : overall) / n0;
    wSum += w;
    wDelta += w * (_mean(a) - _mean(b));
    wVar += w * w * (v1 + v0);
    used += n1 + n0;
    strata++;
  }
  if (strata == 0 || wSum <= 0) return refuse(0, 0);

  final delta = wDelta / wSum;
  final seUsed = math.max(math.sqrt(wVar) / wSum, 1e-9);

  // Degrees of freedom: days actually used, less one mean per stratum arm.
  final df = math.max(1, used - 2 * strata);
  final t = _tCrit975(df);
  final p = _twoSidedP(delta / seUsed, df);
  final low = delta - t * seUsed;
  final high = delta + t * seUsed;
  final clear = low > 0 || high < 0;
  return HabitEffect(
    habit: habit,
    outcome: outcome,
    nWith: nWith,
    nWithout: nWithout,
    nUsed: used,
    strataUsed: strata,
    delta: delta,
    ciLow: low,
    ciHigh: high,
    p: p,
    verdict: clear ? HabitVerdict.emerging : HabitVerdict.noClearEffect,
  );
}

/// Benjamini-Hochberg over every estimable effect in [effects], then maps the
/// q-value and the interval onto the final verdict:
///
///  * proven    — q <= 5% and the 95% interval excludes zero;
///  * emerging  — q <= 20% (the interval may still touch zero);
///  * noClearEffect — adequately sampled, nothing survives;
///  * tooSoon   — refused earlier for sample size (left as is).
///
/// Order is preserved. Effects that were refused do not count toward the
/// number of tests: they made no claim to correct for.
List<HabitEffect> applyFdr(List<HabitEffect> effects) {
  final idx = [
    for (var i = 0; i < effects.length; i++)
      if (effects[i].p != null) i,
  ]..sort((a, b) => effects[a].p!.compareTo(effects[b].p!));
  final m = idx.length;
  final q = List<double?>.filled(effects.length, null);
  var running = 1.0;
  for (var r = m - 1; r >= 0; r--) {
    final i = idx[r];
    running = math.min(running, effects[i].p! * m / (r + 1));
    q[i] = running;
  }
  return [
    for (var i = 0; i < effects.length; i++)
      if (effects[i].p == null)
        effects[i]
      else
        effects[i].copyWith(q: q[i], verdict: _final(effects[i], q[i]!)),
  ];
}

HabitVerdict _final(HabitEffect e, double q) {
  final excludesZero = (e.ciLow ?? 0) > 0 || (e.ciHigh ?? 0) < 0;
  if (q <= kHabitProvenQ && excludesZero) return HabitVerdict.proven;
  if (q <= kHabitEmergingQ) return HabitVerdict.emerging;
  return HabitVerdict.noClearEffect;
}

double _mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;

double _var(List<double> v) {
  if (v.length < 2) return 0;
  final m = _mean(v);
  var s = 0.0;
  for (final x in v) {
    s += (x - m) * (x - m);
  }
  return s / (v.length - 1);
}

/// Two-sided 97.5% t quantile, tabled for small df and 1.96 beyond.
double _tCrit975(int df) {
  const table = <int, double>{
    1: 12.706,
    2: 4.303,
    3: 3.182,
    4: 2.776,
    5: 2.571,
    6: 2.447,
    7: 2.365,
    8: 2.306,
    9: 2.262,
    10: 2.228,
    12: 2.179,
    15: 2.131,
    20: 2.086,
    25: 2.060,
    30: 2.042,
    40: 2.021,
    60: 2.000,
    120: 1.980,
  };
  if (df >= 120) return 1.96;
  var best = 1;
  for (final k in table.keys) {
    if (k <= df) best = k;
  }
  return table[best]!;
}

/// Two-sided p from a t statistic via a normal approximation with a
/// small-sample inflation (t -> z by the Cornish-Fisher shrink). Conservative
/// enough for ranking; the interval, not this p, carries the claim.
double _twoSidedP(double t, int df) {
  final z = t.abs() * (1 - 1 / (4 * df)) / math.sqrt(1 + t * t / (2 * df));
  return math.min(1.0, 2 * (1 - _normalCdf(z)));
}

double _normalCdf(double x) {
  // Abramowitz-Stegun 7.1.26.
  final s = x < 0 ? -1.0 : 1.0;
  final a = x.abs() / math.sqrt2;
  final tt = 1 / (1 + 0.3275911 * a);
  final y =
      1 -
      (((((1.061405429 * tt - 1.453152027) * tt) + 1.421413741) * tt -
                      0.284496736) *
                  tt +
              0.254829592) *
          tt *
          math.exp(-a * a);
  return 0.5 * (1 + s * y);
}
