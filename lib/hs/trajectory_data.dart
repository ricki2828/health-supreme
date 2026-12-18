// What the trajectory verdict reads, put in the slots the rules want
// (trajectory.dart). Reads only: the nights come from the same MetricData the
// trend rows use, HRR-60 from its stored `hrr` series, hard days and run splits
// from the local sessions. Nothing here writes, derives or leaves the phone.
library;

import 'package:clock/clock.dart' as pc;

import '../data/day_label.dart' show calendarDaysBetween;
import '../data/db.dart';
import '../data/local_repository.dart';
import '../ui2/screens/home_screen.dart' show ChartPoint, denseDays;
import '../ui2/screens/metric_detail.dart' show MetricData;
import 'recovery_kinetics.dart';
import 'trajectory.dart';

/// Slots the verdict reads: enough for the anchor's reach (7 + 90), the pace
/// rule's 28 + 90 days, and the rebound summary's two 90-day halves.
const int kTrajectorySlots = 190;

/// Everything beyond the night series: HRR-60, hard days, run splits.
class TrajectoryExtras {
  const TrajectoryExtras({
    this.hrr,
    this.hardDayStamps = const [],
    this.splits = const [],
  });

  /// Daily HRR-60 as the `hrr` chart serves it, or null when it was not read.
  final MetricData? hrr;

  /// Epoch seconds inside each day with a session at or above [kHardStrain].
  final List<int> hardDayStamps;

  /// Kilometre splits with the epoch second their run started.
  final List<({int startSec, RunSplitRow row})> splits;

  static const empty = TrajectoryExtras();
}

/// One stored split, before it is placed on a day.
typedef RunSplitRow = ({
  double meters,
  int durationSec,
  double? avgHr,
  double? netElevM,
});

int? _slotOf(int epochSec, int len) {
  final behind = calendarDaysBetween(
    DateTime.fromMillisecondsSinceEpoch(epochSec * 1000),
    pc.clock.now(),
  );
  final slot = len - 1 - behind;
  return behind < 0 || slot < 0 ? null : slot;
}

/// The input the rules take, from the trend rows' [data] and [extras]. Only the
/// band's OWN nights are read: an imported night is another algorithm's output.
TrajectoryInput trajectoryInputFrom(
  Map<String, MetricData> data,
  TrajectoryExtras extras,
) {
  var len = kTrajectorySlots;
  int span(List<ChartPoint> pts) {
    var s = 0;
    for (final p in pts) {
      final b = calendarDaysBetween(
        DateTime.fromMillisecondsSinceEpoch(p.t * 1000),
        pc.clock.now(),
      );
      if (b + 1 > s) s = b + 1;
    }
    return s;
  }

  for (final k in const ['resting_hr', 'hrv', 'sleep']) {
    final d = data[k];
    if (d != null) {
      final s = span(d.ownSeries);
      if (s > len) len = s;
    }
  }
  final nights = <String, List<double?>>{
    for (final k in const ['resting_hr', 'hrv', 'sleep'])
      if (data[k] != null && data[k]!.ownSeries.isNotEmpty)
        k: denseDays(data[k]!.ownSeries, len),
  };
  final breaks = <int>[
    for (final k in const ['resting_hr', 'hrv', 'sleep'])
      for (final t in data[k]?.versionBreaks ?? const <int>[]) ?_slotOf(t, len),
    for (final t in extras.hrr?.versionBreaks ?? const <int>[])
      ?_slotOf(t, len),
  ];
  final hrr = extras.hrr == null || extras.hrr!.ownSeries.isEmpty
      ? const <double?>[]
      : denseDays(extras.hrr!.ownSeries, len);
  final hard = <int>{for (final t in extras.hardDayStamps) ?_slotOf(t, len)};
  final hrv = nights['hrv'];
  return TrajectoryInput(
    nights: nights,
    hrr: hrr,
    breakSlots: breaks,
    slots: len,
    splits: [
      for (final s in extras.splits)
        if (_slotOf(s.startSec, len) case final day?)
          RunSplit(
            day: day,
            meters: s.row.meters,
            durationSec: s.row.durationSec,
            avgHr: s.row.avgHr,
            netElevM: s.row.netElevM,
          ),
    ],
    rebound: hrv == null
        ? const ReboundSummary()
        : reboundSummary(cutAtLatestBreak(hrv, breaks), hard),
  );
}

/// Reads the sessions and splits the rules need. A failed read gives the empty
/// set: the verdict then says "not enough", it never guesses.
Future<TrajectoryExtras> loadTrajectoryExtras(
  LocalRepository? repo, {
  Future<MetricData> Function(String key)? loader,
}) async {
  MetricData? hrr;
  try {
    hrr = loader != null
        ? await loader('hrr')
        : repo == null
        ? null
        : await MetricData.load(repo, 'hrr');
  } catch (_) {
    hrr = null;
  }
  final sinceSec =
      pc.clock
          .now()
          .subtract(const Duration(days: 220))
          .millisecondsSinceEpoch ~/
      1000;
  var hard = const <int>[];
  var splits = const <({int startSec, RunSplitRow row})>[];
  try {
    final rows = await LocalDb.withReadExecutor((db) async {
      final h = await db.rawQuery(
        // v_sessions: no private sessions, and a score a now flag-off sensor
        // measured is empty. Not WHOOP's imported workouts: this app did not
        // track those.
        'SELECT start_ts FROM v_sessions '
        "WHERE status = 'done' AND strain >= ? AND start_ts >= ? "
        "AND source IS NOT 'whoop' AND substr(id, 1, 6) <> 'whoop_'",
        [kHardStrain, sinceSec],
      );
      final s = await db.rawQuery(
        'SELECT s.start_ts AS start_ts, w.meters AS meters, '
        'w.duration_sec AS duration_sec, w.avg_hr AS avg_hr, '
        'w.net_elev_m AS net_elev_m '
        'FROM workout_split w JOIN sessions s ON s.id = w.session_id '
        'LEFT JOIN session_score_mask m ON m.session_id = s.id '
        "WHERE s.status = 'done' AND s.private = 0 AND m.session_id IS NULL "
        "AND s.type IN ('running', 'trail_running', 'cross_country') "
        "AND s.source IS NOT 'whoop' AND substr(s.id, 1, 6) <> 'whoop_' "
        'AND s.start_ts >= ?',
        [sinceSec],
      );
      return (h, s);
    });
    hard = [for (final r in rows.$1) (r['start_ts'] as num).toInt()];
    splits = [
      for (final r in rows.$2)
        (
          startSec: (r['start_ts'] as num).toInt(),
          row: (
            meters: (r['meters'] as num).toDouble(),
            durationSec: (r['duration_sec'] as num).toInt(),
            avgHr: (r['avg_hr'] as num?)?.toDouble(),
            netElevM: (r['net_elev_m'] as num?)?.toDouble(),
          ),
        ),
    ];
  } catch (_) {
    // No sessions table yet, or a read that failed: nothing is claimed.
  }
  return TrajectoryExtras(hrr: hrr, hardDayStamps: hard, splits: splits);
}
