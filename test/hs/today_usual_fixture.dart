// One synthetic series for the usual grid's tests and goldens. No real data.
import 'dart:math' as math;

import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/ui2/sleep_ring_model.dart' show SleepStageMin;
import 'package:openstrap_edge/ui2/trend.dart' show UsualRange;

List<double?> usualWave(
  int n,
  double mid,
  double amp, {
  Set<int> gaps = const {},
  double? last,
}) => [
  for (var i = 0; i < n; i++)
    if (gaps.contains(n - 1 - i))
      null
    else
      mid + amp * math.sin(i / 3.0) + ((i * 7) % 5 - 2),
]..[n - 1] = last;

/// 40 days ending today: a good morning (recovery up on usual, resting HR
/// under it), a week of strain near usual.
HsProgressSeries goodMorning() => HsProgressSeries(
  recovery: usualWave(40, 64, 8, gaps: {3, 12}, last: 74),
  strain: usualWave(40, 9, 3, gaps: {1, 5}, last: 11.4),
  rhr: usualWave(40, 55, 2, last: 52),
  hrv: usualWave(40, 56, 6, last: 62),
  sleepMin: usualWave(40, 440, 35, gaps: {2}, last: 438),
  rhrBand: const UsualRange(50, 58),
  hrvBand: const UsualRange(46, 64),
);

/// Fourteen days in: no usual yet for most things, today's readings present.
HsProgressSeries earlyDays() => HsProgressSeries(
  recovery: usualWave(10, 64, 6, last: 70),
  strain: usualWave(10, 9, 2, last: 8.2),
  rhr: usualWave(10, 55, 2, last: 54),
  hrv: usualWave(10, 56, 5, last: 57),
  sleepMin: usualWave(10, 430, 30, last: 421),
);

const stagesSample = SleepStageMin(deep: 78, rem: 96, light: 240, awake: 24);
