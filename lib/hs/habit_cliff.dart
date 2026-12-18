// Personal dose-response cliffs: does a timed habit (last caffeine, last drink,
// last meal) have a clock time after which the night gets worse?
//
// Pure Dart. Scans candidate cutoffs, picks the split with the largest
// difference, and then refuses to report it unless it survives a permutation
// test over the SCAN ITSELF: looking at every cutoff and quoting the best one
// manufactures cliffs out of noise, so the null distribution is the best split
// of shuffled outcomes, not a single split.

import 'dart:math' as math;

/// Days needed in total before any cutoff is looked for.
const int kCliffMinDays = 20;

/// Days needed on each side of a cutoff.
const int kCliffMinSide = 6;

/// Candidate cutoffs every 30 minutes.
const int kCliffStepMin = 30;

/// Shuffles for the scan-level permutation test.
const int kCliffPermutations = 600;

/// Significance for the scan-level test of ONE (habit, outcome) scan. The
/// ledger divides it by the number of outcomes scanned for that habit.
const double kCliffAlpha = 0.05;

enum CliffState { tooSoon, noCliff, cliff }

class CliffPoint {
  const CliffPoint(this.atMin, this.outcome);

  /// Local minutes past midnight of the LAST occurrence that day.
  final int atMin;
  final double outcome;
}

class CliffResult {
  const CliffResult({
    required this.state,
    required this.n,
    this.cutoffMin,
    this.nBefore = 0,
    this.nAfter = 0,
    this.meanBefore,
    this.meanAfter,
    this.delta,
    this.p,
  });

  final CliffState state;
  final int n;

  /// Minutes past midnight; days at or after it are "late".
  final int? cutoffMin;
  final int nBefore;
  final int nAfter;
  final double? meanBefore;
  final double? meanAfter;

  /// meanAfter - meanBefore, outcome units.
  final double? delta;

  /// Scan-level permutation p (the whole scan, not one split).
  final double? p;
}

CliffResult findCliff(
  List<CliffPoint> points, {
  int minDays = kCliffMinDays,
  int minSide = kCliffMinSide,
  int permutations = kCliffPermutations,
  double alpha = kCliffAlpha,
  int seed = 7,
}) {
  final pts = [...points]..sort((a, b) => a.atMin.compareTo(b.atMin));
  if (pts.length < minDays) {
    return CliffResult(state: CliffState.tooSoon, n: pts.length);
  }
  final times = [for (final p in pts) p.atMin];
  final cuts = <int>[];
  final lo = (times.first ~/ kCliffStepMin + 1) * kCliffStepMin;
  for (var c = lo; c <= times.last; c += kCliffStepMin) {
    final before = times.where((t) => t < c).length;
    if (before >= minSide && pts.length - before >= minSide) cuts.add(c);
  }
  if (cuts.isEmpty) {
    // Everything logged inside a narrow window: nothing to split on.
    return CliffResult(state: CliffState.tooSoon, n: pts.length);
  }

  final y = [for (final p in pts) p.outcome];
  final best = _bestSplit(times, y, cuts);
  final rng = math.Random(seed);
  final shuffled = [...y];
  var beat = 0;
  for (var i = 0; i < permutations; i++) {
    shuffled.shuffle(rng);
    if (_bestSplit(times, shuffled, cuts).score >= best.score) beat++;
  }
  final p = (beat + 1) / (permutations + 1);

  final before = <double>[], after = <double>[];
  for (var i = 0; i < pts.length; i++) {
    (times[i] < best.cut ? before : after).add(y[i]);
  }
  final mb = _mean(before), ma = _mean(after);
  return CliffResult(
    state: p <= alpha ? CliffState.cliff : CliffState.noCliff,
    n: pts.length,
    cutoffMin: best.cut,
    nBefore: before.length,
    nAfter: after.length,
    meanBefore: mb,
    meanAfter: ma,
    delta: ma - mb,
    p: p,
  );
}

({int cut, double score}) _bestSplit(
  List<int> times,
  List<double> y,
  List<int> cuts,
) {
  var bestCut = cuts.first;
  var bestScore = -1.0;
  for (final c in cuts) {
    final a = <double>[], b = <double>[];
    for (var i = 0; i < times.length; i++) {
      (times[i] < c ? a : b).add(y[i]);
    }
    final s = _welchAbsT(a, b);
    if (s > bestScore) {
      bestScore = s;
      bestCut = c;
    }
  }
  return (cut: bestCut, score: bestScore);
}

double _welchAbsT(List<double> a, List<double> b) {
  final va = _var(a) / a.length, vb = _var(b) / b.length;
  final se = math.sqrt(va + vb);
  if (se < 1e-12) return (_mean(a) - _mean(b)).abs() < 1e-12 ? 0 : 1e6;
  return ((_mean(b) - _mean(a)) / se).abs();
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
