// The numbers and words Today shows for Progress, computed once from the
// stored series (pure Dart). Every sentence is a computed claim; a missing
// number is a dash, never a zero.
library;

import '../compute/findings.dart' show kReadinessEasyBelow, kReadinessGoodFrom;
import '../ui2/trend.dart' show Side, UsualRange;
import 'progress_inputs.dart';
import 'progress_score.dart';

/// Domain dot colours (spec section 5 fills).
const int kRecoveryFill = 0xFFB79CFF,
    kLoadFill = 0xFFC6F24E,
    kSleepFill = 0xFF6FD6FF;

class HsPartRow {
  const HsPartRow({
    required this.id,
    required this.label,
    required this.score,
    required this.sub,
    required this.spark,
  });
  final String id, label, sub;
  final double? score;

  /// The last 7 days of the series behind the part; null = no reading.
  final List<double?> spark;
}

/// A piece of the status sentence. [key] words are ink, the rest soft grey.
class HsSpan {
  const HsSpan(this.text, {this.key = false, this.dot});
  final String text;
  final bool key;

  /// An inline domain dot (ARGB) drawn before the text.
  final int? dot;
}

class HsGridRow {
  const HsGridRow({
    required this.label,
    required this.fill,
    required this.days,
  });
  final String label;
  final int fill;

  /// Last 7 days, oldest first, today last: was there a reading.
  final List<bool> days;
  int get count => days.where((d) => d).length;
}

class HsProgressView {
  const HsProgressView({
    required this.progress,
    required this.delta,
    required this.rows,
    required this.grid,
    required this.sentence,
    required this.weekdays,
    required this.today,
    this.last,
    this.lastDaysAgo,
  });
  final HsProgress progress;

  /// The newest earlier day that had a reading and a number, only when today
  /// has none. [lastDaysAgo] is its age in calendar days.
  final HsProgress? last;
  final int? lastDaysAgo;
  final int? delta;
  final List<HsPartRow> rows;
  final List<HsGridRow> grid;
  final List<HsSpan> sentence;

  /// Letters for the 7 columns, oldest first.
  final List<String> weekdays;
  final DateTime today;
}

const _letters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

List<double?> _tail(List<double?> s, int n) {
  final out = List<double?>.filled(n, null);
  for (var i = 0; i < n; i++) {
    final at = s.length - n + i;
    if (at >= 0 && at < s.length) out[i] = s[at];
  }
  return out;
}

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

  // No number today: an old one beats none. Only a day that recorded
  // something counts, so a trailing window is never dated as newer than it is.
  HsProgress? last;
  int? lastDaysAgo;
  if (p.score == null) {
    final all = [s.recovery, s.strain, s.rhr, s.hrv, s.sleepMin];
    final len = all.fold(0, (n, v) => v.length > n ? v.length : n);
    for (var back = 1; back < len; back++) {
      if (!all.any((v) => hsWindow(v, back, 1).isNotEmpty)) continue;
      final was = hsProgressAt(s, back, weights: weights);
      if (was.score == null) continue;
      last = was;
      lastDaysAgo = back;
      break;
    }
  }

  // Complete days only, as in hsProgressAt.
  final usual = hsUsualWeeklyStrain(s.strain, 1);
  final week = hsWeeklyStrain(s.strain, 1);
  final ratio = (usual != null && week != null && usual > 0)
      ? week / usual
      : null;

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
    return bits.isEmpty ? 'Needs a usual range (14 nights)' : bits.join(' · ');
  }

  final rows = [
    HsPartRow(
      id: 'recovery',
      label: 'Recovery',
      score: p.recovery,
      sub: p.recovery == null
          ? 'No recovery score yet today'
          : 'Recovery is ${_word(p.recovery!)} today',
      spark: _tail(s.recovery, 7),
    ),
    HsPartRow(
      id: 'load',
      label: 'Load',
      score: p.load,
      sub: ratio == null
          ? 'Needs $kProgressLoadMinDays days of history'
          : '${(ratio * 100).round()}% of your usual week',
      spark: _tail(s.strain, 7),
    ),
    HsPartRow(
      id: 'health',
      label: 'Health',
      score: p.health,
      sub: healthSub(),
      spark: _tail(s.hrv, 7),
    ),
  ];

  List<bool> seen(List<double?> v) => [for (final x in _tail(v, 7)) x != null];
  final grid = [
    HsGridRow(label: 'Recovery', fill: kRecoveryFill, days: seen(s.recovery)),
    HsGridRow(label: 'Load', fill: kLoadFill, days: seen(s.strain)),
    HsGridRow(label: 'Sleep', fill: kSleepFill, days: seen(s.sleepMin)),
  ];

  final spans = <HsSpan>[];
  if (p.score == null) {
    spans.add(
      HsSpan(
        last == null
            ? 'Not enough data yet for a Progress number. '
            : 'No Progress number for today yet. ',
        key: true,
      ),
    );
    spans.add(HsSpan('${p.parts} of ${p.of} parts so far.'));
  } else {
    if (p.recovery != null) {
      spans.add(
        HsSpan(
          'Recovery is ${_word(p.recovery!)}, ',
          key: true,
          dot: kRecoveryFill,
        ),
      );
      spans.add(HsSpan('${p.recovery!.round()}. '));
    }
    if (ratio != null) {
      final w = ratio < .9 ? 'light' : (ratio > 1.2 ? 'heavy' : 'on track');
      spans.add(HsSpan('Load is $w', key: true, dot: kLoadFill));
      spans.add(HsSpan(', ${(ratio * 100).round()}% of your usual week.'));
    } else {
      spans.add(
        const HsSpan('Load needs $kProgressLoadMinDays days of history.'),
      );
    }
  }

  // Calendar days, not 24 h steps: those skip a day across a clock change.
  final days = [
    for (var i = 6; i >= 0; i--) DateTime(now.year, now.month, now.day - i),
  ];
  return HsProgressView(
    progress: p,
    delta: delta,
    rows: rows,
    grid: grid,
    sentence: spans,
    weekdays: [for (final d in days) _letters[d.weekday - 1]],
    today: now,
    last: last,
    lastDaysAgo: lastDaysAgo,
  );
}
