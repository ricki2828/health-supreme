// Synthetic weeks for the recap's tests and goldens.
import 'dart:math' as math;

import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/recap_screen.dart';
import 'package:openstrap_edge/hs/recap_view.dart';
import 'package:openstrap_edge/hs/timeline.dart';
import 'package:openstrap_edge/ui2/trend.dart' show UsualRange;

final recapNow = DateTime(2026, 12, 9, 18);

HsSession _s(int day, int minutes, String kind) {
  final start = DateTime(2026, 12, day, 7);
  return HsSession(
    start: start,
    end: start.add(Duration(minutes: minutes)),
    kind: kind,
    from: kind == 'run' ? HsFrom.run : HsFrom.gym,
  );
}

List<double?> _wave(double mid, double amp) => [
  for (var i = 0; i < 40; i++) mid + amp * math.sin(i / 3.0),
];

HsRecapData fullWeek() {
  final runs = [_s(4, 36, 'run'), _s(6, 31, 'run'), _s(8, 74, 'run')];
  const metres = [6000.0, 5200.0, 13400.0];
  return (
    recap: hsRecapOf(
      sessions: [...runs, _s(5, 55, 'gym'), _s(7, 62, 'gym')],
      imported: [
        for (var i = 0; i < runs.length; i++)
          {
            'start_ts': runs[i].start.millisecondsSinceEpoch ~/ 1000,
            'end_ts': runs[i].end.millisecondsSinceEpoch ~/ 1000,
            'kind': 'run',
            'distance_m': metres[i],
          },
      ],
      series: HsProgressSeries(
        recovery: _wave(66, 8),
        strain: _wave(10, 3),
        rhr: _wave(55, 2),
        hrv: _wave(60, 6),
        sleepMin: _wave(440, 40),
        rhrBand: const UsualRange(50, 60),
        hrvBand: const UsualRange(52, 70),
      ),
      now: recapNow,
    ),
    problem: null,
  );
}

/// Two nights of sleep and nothing else, everything read.
HsRecapData emptyWeek() => (
  recap: hsRecapOf(
    sessions: const [],
    imported: const [],
    series: const HsProgressSeries(sleepMin: [420, null, null, 390]),
    now: recapNow,
  ),
  problem: null,
);

/// The same, with the server read failed.
HsRecapData sparseWeek() => (
  recap: hsRecapOf(
    sessions: const [],
    imported: const [],
    series: const HsProgressSeries(sleepMin: [420, null, null, 390]),
    now: recapNow,
    sessionsFailed: true,
  ),
  problem: 'Could not load from your server.',
);
