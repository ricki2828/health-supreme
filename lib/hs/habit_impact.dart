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

/// Fewest days a habit needs on EACH side, among days that can actually be
/// compared, before any verdict is offered.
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
    required this.nWithUsed,
    required this.nWithoutUsed,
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

  /// Every day the habit was answered and paired with an outcome.
  final int nWith;
  final int nWithout;

  /// Days that sat in a stratum holding both arms, i.e. that actually informed
  /// the adjusted delta. Smaller than [nWith]/[nWithout] when strata are
  /// lopsided; the UI prints THESE beside an estimate.
  final int nWithUsed;
  final int nWithoutUsed;
  int get nUsed => nWithUsed + nWithoutUsed;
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
    nWithUsed: nWithUsed,
    nWithoutUsed: nWithoutUsed,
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
/// from the per-arm sample variances and the degrees of freedom from
/// Welch-Satterthwaite over the strata. Strata with one arm only say nothing
/// about the habit and are dropped; the per-arm floor is then applied to the
/// days that survive.
///
/// Returns an effect whose verdict is provisional ([HabitVerdict.tooSoon] or
/// [HabitVerdict.emerging]/[HabitVerdict.noClearEffect]); [applyFdr] assigns
/// the final one.
HabitEffect estimateHabitEffect({
  required String habit,
  required String outcome,
  required List<HabitDay> days,
  int minPerArm = kHabitMinPerArm,
}) {
  final nWith = days.where((d) => d.did).length;
  final nWithout = days.length - nWith;
  HabitEffect refuse(int usedWith, int usedWithout, int strata) => HabitEffect(
    habit: habit,
    outcome: outcome,
    nWith: nWith,
    nWithout: nWithout,
    nWithUsed: usedWith,
    nWithoutUsed: usedWithout,
    strataUsed: strata,
    delta: null,
    ciLow: null,
    ciHigh: null,
    p: null,
    verdict: HabitVerdict.tooSoon,
  );
  if (nWith < minPerArm || nWithout < minPerArm) return refuse(0, 0, 0);

  final byStratum = <String, List<HabitDay>>{};
  for (final d in days) {
    (byStratum[d.stratum] ??= []).add(d);
  }

  // A thin arm has no trustworthy spread of its own; borrow the whole-sample variance
  // so a thin stratum widens the interval instead of silently shrinking it.
  final overall = _var([for (final d in days) d.outcome]);
  var wSum = 0.0, wDelta = 0.0, wVar = 0.0, dfDen = 0.0;
  var usedWith = 0, usedWithout = 0, strata = 0;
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
    // Fewer than four days is not enough to trust an arm's own spread (two
    // tied integer readings give zero variance and a fake-tight interval).
    final v1 = (n1 >= 4 ? _var(a) : overall) / n1;
    final v0 = (n0 >= 4 ? _var(b) : overall) / n0;
    final sv = v1 + v0;
    // Welch df of this stratum; a singleton arm counts as one degree.
    final dfS = sv <= 0
        ? 1.0
        : sv *
              sv /
              (v1 * v1 / math.max(1, n1 - 1) + v0 * v0 / math.max(1, n0 - 1));
    final u = w * w * sv;
    wSum += w;
    wDelta += w * (_mean(a) - _mean(b));
    wVar += u;
    dfDen += u * u / math.max(1.0, dfS);
    usedWith += n1;
    usedWithout += n0;
    strata++;
  }
  // The floor applies to the days that actually informed the estimate: 20 yes
  // days in one stratum and 20 no days in another leave nothing to compare.
  if (strata == 0 ||
      wSum <= 0 ||
      usedWith < minPerArm ||
      usedWithout < minPerArm) {
    return refuse(usedWith, usedWithout, strata);
  }

  final delta = wDelta / wSum;
  final se = math.max(math.sqrt(wVar) / wSum, 1e-9);
  final df = dfDen <= 0 ? 1.0 : math.max(1.0, wVar * wVar / dfDen);
  final t = studentCrit975(df);
  final p = studentTwoSidedP(delta / se, df);
  final low = delta - t * se;
  final high = delta + t * se;
  return HabitEffect(
    habit: habit,
    outcome: outcome,
    nWith: nWith,
    nWithout: nWithout,
    nWithUsed: usedWith,
    nWithoutUsed: usedWithout,
    strataUsed: strata,
    delta: delta,
    ciLow: low,
    ciHigh: high,
    p: p,
    verdict: (low > 0 || high < 0)
        ? HabitVerdict.emerging
        : HabitVerdict.noClearEffect,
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

/// Two-sided 97.5% t quantile for fractional [df], solved from the exact
/// Student-t CDF by bisection, so a thin sample gets its honestly wide
/// interval.
double studentCrit975(double df) {
  var lo = 0.0, hi = 2000.0;
  for (var i = 0; i < 60; i++) {
    final mid = (lo + hi) / 2;
    if (studentTwoSidedP(mid, df) > 0.05) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return (lo + hi) / 2;
}

/// Exact two-sided Student-t p: I_x(df/2, 1/2) with x = df / (df + t^2).
double studentTwoSidedP(double t, double df) =>
    _betaInc(df / 2, 0.5, df / (df + t * t)).clamp(0.0, 1.0);

/// Regularised incomplete beta by Lentz's continued fraction.
double _betaInc(double a, double b, double x) {
  if (x <= 0) return 0;
  if (x >= 1) return 1;
  final lbeta = _lgamma(a + b) - _lgamma(a) - _lgamma(b);
  final front = math.exp(lbeta + a * math.log(x) + b * math.log(1 - x));
  if (x < (a + 1) / (a + b + 2)) return front * _betaCf(a, b, x) / a;
  return 1 - front * _betaCf(b, a, 1 - x) / b;
}

double _betaCf(double a, double b, double x) {
  const tiny = 1e-300;
  var c = 1.0;
  var d = 1 - (a + b) * x / (a + 1);
  if (d.abs() < tiny) d = tiny;
  d = 1 / d;
  var h = d;
  for (var m = 1; m <= 300; m++) {
    final m2 = 2 * m;
    var aa = m * (b - m) * x / ((a + m2 - 1) * (a + m2));
    d = 1 + aa * d;
    if (d.abs() < tiny) d = tiny;
    c = 1 + aa / c;
    if (c.abs() < tiny) c = tiny;
    d = 1 / d;
    h *= d * c;
    aa = -(a + m) * (a + b + m) * x / ((a + m2) * (a + m2 + 1));
    d = 1 + aa * d;
    if (d.abs() < tiny) d = tiny;
    c = 1 + aa / c;
    if (c.abs() < tiny) c = tiny;
    d = 1 / d;
    final del = d * c;
    h *= del;
    if ((del - 1).abs() < 1e-14) break;
  }
  return h;
}

/// Lanczos approximation of ln Gamma(x), x > 0.
double _lgamma(double x) {
  const g = [
    76.18009172947146,
    -86.50532032941677,
    24.01409824083091,
    -1.231739572450155,
    0.1208650973866179e-2,
    -0.5395239384953e-5,
  ];
  var y = x;
  final tmp = x + 5.5 - (x + 0.5) * math.log(x + 5.5);
  var ser = 1.000000000190015;
  for (final c in g) {
    ser += c / ++y;
  }
  return -tmp + math.log(2.5066282746310005 * ser / x);
}
