// The number and the one line Today shows for Progress, computed once from the
// stored series (pure Dart). Every sentence is a computed claim; a missing
// number is a dash, never a zero.
library;

import '../compute/findings.dart' show kReadinessEasyBelow, kReadinessGoodFrom;
import 'progress_inputs.dart';
import 'progress_score.dart';

class HsProgressView {
  const HsProgressView({
    required this.progress,
    required this.delta,
    required this.line,
    required this.loadSub,
    required this.today,
  });
  final HsProgress progress;
  final int? delta;

  /// What the number means, or what it is still waiting for.
  final String line;

  /// Load against your usual week, or what Load still needs.
  final String loadSub;
  final DateTime today;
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
  final healthNeeds = s.hrvBand == null && s.rhrBand == null
      ? 'a usual range (14 nights)'
      : 'more readings from the last 7 days';

  final loadLine = ratio == null
      ? 'Load n${loadNeeds.substring(1)}.'
      : 'Load is ${ratio < .9 ? 'light' : (ratio > 1.2 ? 'heavy' : 'on track')}, '
            '$loadSub.';
  final recoveryLine = p.recovery == null
      ? 'No recovery score yet today.'
      : 'Recovery is ${_word(p.recovery!)}.';

  final String line;
  if (p.score == null) {
    // The first missing part says what the number is waiting for.
    final waiting = p.recovery == null
        ? recoveryLine
        : p.load == null
        ? 'Load n${loadNeeds.substring(1)}.'
        : 'Health needs $healthNeeds.';
    line = '${p.parts} of ${p.of} parts so far. $waiting';
  } else {
    line = [
      recoveryLine,
      loadLine,
      if (p.parts < p.of) '${p.parts} of ${p.of} parts.',
    ].join(' ');
  }

  return HsProgressView(
    progress: p,
    delta: delta,
    line: line,
    loadSub: loadSub,
    today: now,
  );
}
