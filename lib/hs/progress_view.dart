// The number and the one line Today shows for Progress, computed once from the
// stored series (pure Dart). Every sentence is a computed claim; a missing
// number is a dash, never a zero.
library;

import '../compute/findings.dart' show kReadinessEasyBelow, kReadinessGoodFrom;
import '../ui2/trend.dart' show Side, UsualRange;
import 'progress_inputs.dart';
import 'progress_score.dart';
import 'today_usual_view.dart' show hsQuartileBand;

class HsProgressView {
  const HsProgressView({
    required this.progress,
    required this.delta,
    required this.line,
    required this.loadSub,
    required this.healthSub,
    required this.today,
    this.usualLo,
    this.usualHi,
    this.usualHave = 0,
    this.usualAnyScored = 0,
  });
  final HsProgress progress;
  final int? delta;

  /// What the number means, or what it is still waiting for.
  final String line;

  /// Load against your usual week, or what Load still needs.
  final String loadSub;

  /// HRV and resting HR against your range and the 7-day sleep average, or
  /// what Health still needs.
  final String healthSub;
  final DateTime today;

  /// Your own usual Progress: the middle half of the last 28 days' scores, or
  /// null (with [usualHave] days counted) while there are too few to say.
  final double? usualLo, usualHi;
  final int usualHave;

  /// Days of the last 28 that scored from any parts. When this is 14 or more
  /// and [usualHave] is not, the usual is missing because of which parts those
  /// days had, not because of too few days, and the card says no "n/14".
  final int usualAnyScored;
}

/// Whether [a] and [b] were scored from the same parts (which ones, not how
/// many): a day missing Load is not on the scale of one missing Health.
bool hsSameParts(HsProgress a, HsProgress b) =>
    (a.recovery != null) == (b.recovery != null) &&
    (a.load != null) == (b.load != null) &&
    (a.health != null) == (b.health != null);

String _word(double r) => r < kReadinessEasyBelow
    ? 'low'
    : (r >= kReadinessGoodFrom ? 'good' : 'steady');

HsProgressView hsProgressViewOf(
  HsProgressSeries s,
  DateTime now, {
  HsProgressWeights weights = const HsProgressWeights(),
}) {
  final p = hsProgressAt(s, 0, weights: weights);
  final delta = hsProgressDelta(p, hsProgressAt(s, 7, weights: weights));

  // Complete days only, as in hsProgressAt.
  final usual = hsUsualWeeklyStrain(s.strain, 1);
  final week = hsWeeklyStrain(s.strain, 1);
  final ratio = (usual != null && week != null && usual > 0)
      ? week / usual
      : null;

  // After a gap there is history, just not enough of it lately.
  final past = hsWindow(s.strain, 1, s.strain.length).length;
  final loadNeeds = past < kProgressLoadMinDays
      ? 'Needs $kProgressLoadMinDays days of history'
      : week == null
      ? 'Needs $kProgressMinWeekDays days in the last 7'
      : 'Needs $kProgressLoadMinDays days in the last 28';

  final loadSub = ratio == null
      ? loadNeeds
      : '${(ratio * 100).round()}% of your usual week';
  String healthSub() {
    String? side(List<double?> v, UsualRange? band, String name) {
      final w = hsWindow(v, 0, 7);
      if (band == null || w.length < kProgressMinReadingDays) return null;
      final m = w.reduce((a, b) => a + b) / w.length;
      return switch (band.side(m)) {
        Side.inside => '$name inside your range',
        Side.below => '$name below your range',
        Side.above => '$name above your range',
      };
    }

    final bits = [
      side(s.hrv, s.hrvBand, 'HRV'),
      side(s.rhr, s.rhrBand, 'resting HR'),
    ].whereType<String>().toList();
    final sleep = hsWindow(s.sleepMin, 0, 7);
    if (sleep.length >= kProgressMinWeekDays) {
      bits.add(
        '${(sleep.reduce((a, b) => a + b) / sleep.length / 60).toStringAsFixed(1)} h sleep',
      );
    }
    if (bits.isNotEmpty) return bits.join(' · ');
    return s.hrvBand == null && s.rhrBand == null
        ? 'Needs a usual range (14 nights)'
        : 'Not enough readings in the last 7 days';
  }

  final loadLine = ratio == null
      ? 'Load n${loadNeeds.substring(1)}.'
      : 'Load is ${ratio < .9 ? 'light' : (ratio > 1.2 ? 'heavy' : 'on track')}, '
            '$loadSub.';
  final recoveryLine = p.recovery == null
      ? 'No recovery score yet today.'
      : 'Recovery is ${_word(p.recovery!)}.';

  final String line;
  if (p.score == null) {
    // The first missing part says what the number is waiting for. Any two
    // parts make a number, so here Recovery or Load is always missing.
    final waiting = p.recovery == null
        ? recoveryLine
        : 'Load n${loadNeeds.substring(1)}.';
    line = '${p.parts} of ${p.of} parts so far. $waiting';
  } else {
    line = [
      recoveryLine,
      loadLine,
      if (p.parts < p.of) '${p.parts} of ${p.of} parts.',
    ].join(' ');
  }

  // Yesterday back to four weeks ago, each as it stood that day, counting only
  // days scored from the same parts as today: a day with no Load behind it is
  // not on the same scale. (The stored series is 40 days, so the oldest days
  // here have no Load behind them and drop out.)
  final earlier = [
    for (var k = 1; k <= 28; k++) hsProgressAt(s, k, weights: weights),
  ];
  final own = hsQuartileBand([
    for (final h in earlier)
      if (h.score != null && hsSameParts(h, p)) h.score!.toDouble(),
  ]);

  return HsProgressView(
    usualLo: own.band?.lo,
    usualHi: own.band?.hi,
    usualHave: own.have,
    usualAnyScored: earlier.where((h) => h.score != null).length,
    progress: p,
    delta: delta,
    line: line,
    loadSub: loadSub,
    healthSub: healthSub(),
    today: now,
  );
}
