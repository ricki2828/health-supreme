// The trajectory verdict (display only): Fitter, Faster, Healthier over the
// last quarter, each judged against the 90-night anchor (dual_horizon.dart).
// Pure Dart, no Flutter, no network, no LLM: every word is a rule over the
// nights on this phone, and a pillar with too little data says so.
library;

import 'dual_horizon.dart';
import 'recovery_kinetics.dart';
import 'trend_rule.dart';

enum TrajectoryDirection { improving, steady, slipping, insufficient }

enum TrajectoryPillarId { fitter, faster, healthier }

/// One judged input of a pillar.
class TrajectorySignal {
  const TrajectorySignal({
    required this.key,
    required this.label,
    required this.direction,
    this.detail,
  });
  final String key, label;
  final TrajectoryDirection direction;

  /// "2 bpm lower than your 90-day normal", or null when insufficient.
  final String? detail;
}

class TrajectoryPillar {
  const TrajectoryPillar({
    required this.id,
    required this.direction,
    this.signals = const [],
    this.mixed = false,
    this.reason,
  });
  final TrajectoryPillarId id;
  final TrajectoryDirection direction;
  final List<TrajectorySignal> signals;

  /// Some signals improved while others slipped; the pillar reads steady.
  final bool mixed;

  /// Why the pillar is insufficient (shown instead of a number), else null.
  final String? reason;
}

class TrajectoryVerdict {
  const TrajectoryVerdict({
    required this.pillars,
    required this.direction,
    required this.sentence,
    this.mixed = false,
  });
  final List<TrajectoryPillar> pillars;
  final TrajectoryDirection direction;
  final String sentence;

  /// The pillars pulled in opposite directions; the verdict reads steady.
  final bool mixed;
}

/// A kilometre split of a run: enough to compare pace at one heart rate.
class RunSplit {
  const RunSplit({
    required this.day,
    required this.meters,
    required this.durationSec,
    this.avgHr,
    this.netElevM,
  });

  /// Slot index of the run's day (same slots as the nights).
  final int day;
  final double meters;
  final int durationSec;
  final double? avgHr;
  final double? netElevM;
}

/// Everything the verdict reads. Slots are calendar days, oldest first, ending
/// today, all the same length; null where nothing was recorded.
class TrajectoryInput {
  const TrajectoryInput({
    this.nights = const {},
    this.hrr = const [],
    this.splits = const [],
    this.rebound = const ReboundSummary(),
    this.breakSlots = const [],
    this.slots = 0,
  });

  /// How many calendar-day slots every series spans (today is slot
  /// `slots - 1`). 0 = take the longest series given.
  final int slots;

  /// `resting_hr`, `hrv`, `sleep` → the band's OWN nights.
  final Map<String, List<double?>> nights;

  /// Daily HRR-60 (bpm), may be empty.
  final List<double?> hrr;
  final List<RunSplit> splits;
  final ReboundSummary rebound;

  /// Slots where the algorithm version changed (a night before the latest is
  /// not comparable with one after).
  final List<int> breakSlots;
}

/// Nights of history the anchor needs, in words for the empty state.
const String kTrajectoryNeeds =
    'Needs about 7 weeks of nights on this phone before a 90-day read.';

/// Pace comparison: the recent and anchor windows (days back from today), the
/// splits worth comparing, and how much evidence each side needs.
const int kPaceRecentDays = 28;
const int kPaceAnchorDays = 90;
const double kPaceMinMeters = 950;
const double kPaceMaxElevM = 10;
const double kPaceHrBand = 6;
const int kPaceRecentMinSplits = 6, kPaceRecentMinRuns = 3;
const int kPaceAnchorMinSplits = 10, kPaceAnchorMinRuns = 4;

/// The slowest or fastest a pace must move (fraction of the anchor pace, and
/// at least this many seconds a km) before it is called a change.
const double kPaceMoveFraction = 0.02;
const double kPaceMoveMinSec = 3;

/// How each night measure is judged and written: the key, the word, the unit
/// of a difference, and how to turn a difference into a figure.
const _kNightSignals =
    <
      String,
      ({String label, String unit, TrajectoryPillarId pillar, double step})
    >{
      'resting_hr': (
        label: 'Resting HR',
        unit: 'bpm',
        pillar: TrajectoryPillarId.fitter,
        step: 1,
      ),
      'hrv': (
        label: 'HRV',
        unit: 'ms',
        pillar: TrajectoryPillarId.healthier,
        step: 1,
      ),
      'sleep': (
        label: 'Sleep',
        unit: 'min',
        pillar: TrajectoryPillarId.healthier,
        step: 1,
      ),
    };

TrajectoryVerdict trajectoryVerdict(TrajectoryInput input) {
  final signals = <TrajectoryPillarId, List<TrajectorySignal>>{
    for (final id in TrajectoryPillarId.values) id: [],
  };
  final cut = input.breakSlots;

  for (final e in _kNightSignals.entries) {
    final raw = input.nights[e.key];
    if (raw == null || raw.isEmpty) continue;
    final slots = cutAtLatestBreak(raw, cut);
    final d = dualHorizonAt(slots, slots.length - 1, step: e.value.step);
    final side = d.vsAnchor;
    if (side == null || d.deltaVsAnchor == null) {
      signals[e.value.pillar]!.add(
        TrajectorySignal(
          key: e.key,
          label: e.value.label,
          direction: TrajectoryDirection.insufficient,
        ),
      );
      continue;
    }
    final delta = d.deltaVsAnchor!;
    // Moved by the band's edge but not by a whole displayed step from the
    // median: written as "0 ms higher" it would contradict itself, so steady.
    final good = delta.abs().round() == 0 ? null : trendGood(side, e.key);
    final dir = good == null
        ? TrajectoryDirection.steady
        : good
        ? TrajectoryDirection.improving
        : TrajectoryDirection.slipping;
    signals[e.value.pillar]!.add(
      TrajectorySignal(
        key: e.key,
        label: e.value.label,
        direction: dir,
        detail: dir == TrajectoryDirection.steady
            ? null
            : '${delta.abs().round()} ${e.value.unit} '
                  '${delta > 0 ? 'higher' : 'lower'}',
      ),
    );
  }

  // Heart-rate recovery: an analytics value stored per bout, only compared.
  if (input.hrr.isNotEmpty) {
    final t = hrrTrend(cutAtLatestBreak(input.hrr, cut));
    signals[TrajectoryPillarId.fitter]!.add(
      TrajectorySignal(
        key: 'hrr',
        label: 'Heart-rate recovery',
        direction: switch (t.move) {
          null => TrajectoryDirection.insufficient,
          KineticsMove.faster => TrajectoryDirection.improving,
          KineticsMove.slower => TrajectoryDirection.slipping,
          KineticsMove.steady => TrajectoryDirection.steady,
        },
        detail: t.move == null || t.move == KineticsMove.steady
            ? null
            : '${t.delta!.abs().round()} bpm ${t.delta! > 0 ? 'more' : 'less'}',
      ),
    );
  }

  // HRV rebound: nights back to within 5% of the pre-session median.
  final rb = input.rebound;
  if (rb.recent != null && rb.earlier != null) {
    final d = rb.recent! - rb.earlier!;
    signals[TrajectoryPillarId.fitter]!.add(
      TrajectorySignal(
        key: 'rebound',
        label: 'HRV rebound',
        direction: d <= -1
            ? TrajectoryDirection.improving
            : d >= 1
            ? TrajectoryDirection.slipping
            : TrajectoryDirection.steady,
        detail: d.abs() < 1
            ? null
            : '${d.abs().round()} ${d.abs().round() == 1 ? 'night' : 'nights'} '
                  '${d < 0 ? 'quicker' : 'slower'}',
      ),
    );
  }

  final pace = _paceSignal(input.splits, input.nights, input.slots);
  if (pace != null) signals[TrajectoryPillarId.faster]!.add(pace);

  final pillars = [
    for (final id in TrajectoryPillarId.values) _pillar(id, signals[id]!),
  ];
  final judged = [
    for (final p in pillars)
      if (p.direction != TrajectoryDirection.insufficient) p,
  ];
  final overall = judged.length < 2
      ? (dir: TrajectoryDirection.insufficient, mixed: false)
      : _combine([for (final p in judged) p.direction]);
  return TrajectoryVerdict(
    pillars: pillars,
    direction: overall.dir,
    mixed: overall.mixed,
    sentence: _sentence(overall.dir, pillars),
  );
}

TrajectoryPillar _pillar(TrajectoryPillarId id, List<TrajectorySignal> sigs) {
  final judged = [
    for (final s in sigs)
      if (s.direction != TrajectoryDirection.insufficient) s,
  ];
  if (judged.isEmpty) {
    return TrajectoryPillar(
      id: id,
      direction: TrajectoryDirection.insufficient,
      signals: sigs,
      reason: id == TrajectoryPillarId.faster
          ? 'Connect Run Supreme and log a few runs with a heart-rate strap '
                'to see pace at the same heart rate.'
          : kTrajectoryNeeds,
    );
  }
  final c = _combine([for (final s in judged) s.direction]);
  return TrajectoryPillar(
    id: id,
    direction: c.dir,
    signals: sigs,
    mixed: c.mixed,
  );
}

/// Improving beats steady; slipping beats steady; both at once read steady and
/// mixed. Never called with an insufficient entry.
({TrajectoryDirection dir, bool mixed}) _combine(List<TrajectoryDirection> d) {
  final up = d.contains(TrajectoryDirection.improving);
  final down = d.contains(TrajectoryDirection.slipping);
  if (up && down) return (dir: TrajectoryDirection.steady, mixed: true);
  if (up) return (dir: TrajectoryDirection.improving, mixed: false);
  if (down) return (dir: TrajectoryDirection.slipping, mixed: false);
  return (dir: TrajectoryDirection.steady, mixed: false);
}

double _median(List<double> v) {
  final w = [...v]..sort();
  final m = w.length ~/ 2;
  return w.length.isOdd ? w[m] : (w[m - 1] + w[m]) / 2;
}

/// Pace at one heart rate: kilometre splits that are flat, full and carry a
/// heart rate, within a band of the median heart rate, recent against anchor.
TrajectorySignal? _paceSignal(
  List<RunSplit> splits,
  Map<String, List<double?>> nights,
  int slots,
) {
  if (splits.isEmpty) return null;
  var len = slots;
  for (final v in nights.values) {
    if (v.length > len) len = v.length;
  }
  for (final s in splits) {
    if (s.day + 1 > len) len = s.day + 1;
  }
  final today = len - 1;
  const horizon = kPaceRecentDays + kPaceAnchorDays;
  final ok = [
    for (final s in splits)
      if (s.meters >= kPaceMinMeters &&
          s.durationSec > 0 &&
          s.avgHr != null &&
          s.netElevM != null &&
          s.netElevM!.abs() <= kPaceMaxElevM &&
          today - s.day >= 0 &&
          today - s.day < horizon)
        s,
  ];
  TrajectorySignal none() => const TrajectorySignal(
    key: 'pace',
    label: 'Pace at the same heart rate',
    direction: TrajectoryDirection.insufficient,
  );
  if (ok.isEmpty) return none();
  final centre = _median([for (final s in ok) s.avgHr!]);
  final near = [
    for (final s in ok)
      if ((s.avgHr! - centre).abs() <= kPaceHrBand) s,
  ];
  double pace(RunSplit s) => s.durationSec / (s.meters / 1000);
  final recent = [
    for (final s in near)
      if (today - s.day < kPaceRecentDays) s,
  ];
  final anchor = [
    for (final s in near)
      if (today - s.day >= kPaceRecentDays) s,
  ];
  if (recent.length < kPaceRecentMinSplits ||
      recent.map((s) => s.day).toSet().length < kPaceRecentMinRuns ||
      anchor.length < kPaceAnchorMinSplits ||
      anchor.map((s) => s.day).toSet().length < kPaceAnchorMinRuns) {
    return none();
  }
  // Both sides must have been run at the same effort: pooled around one
  // centre, a recent block 12 bpm harder than the anchor block would still
  // sit inside the band, and its speed-up is the effort, not fitness.
  final hrGap =
      (_median([for (final s in recent) s.avgHr!]) -
              _median([for (final s in anchor) s.avgHr!]))
          .abs();
  if (hrGap > kPaceHrBand / 2) return none();
  // Reported at the heart rate of the splits actually compared, not the
  // pooled median the band was drawn around.
  final at = _median([for (final s in near) s.avgHr!]);
  final r = _median([for (final s in recent) pace(s)]);
  final a = _median([for (final s in anchor) pace(s)]);
  final d = r - a; // negative = faster
  final move = (a * kPaceMoveFraction) < kPaceMoveMinSec
      ? kPaceMoveMinSec
      : a * kPaceMoveFraction;
  final dir = d <= -move
      ? TrajectoryDirection.improving
      : d >= move
      ? TrajectoryDirection.slipping
      : TrajectoryDirection.steady;
  return TrajectorySignal(
    key: 'pace',
    label: 'Pace',
    direction: dir,
    detail: dir == TrajectoryDirection.steady
        ? null
        : '${d.abs().round()} s/km ${d < 0 ? 'faster' : 'slower'} at '
              '${at.round()} bpm',
  );
}

/// One plain sentence from the signals that moved; nothing is said about one
/// that did not, and nothing at all is claimed without an anchor.
String _sentence(TrajectoryDirection overall, List<TrajectoryPillar> pillars) {
  final moved = [
    for (final p in pillars)
      for (final s in p.signals)
        if (s.detail != null &&
            (s.direction == TrajectoryDirection.improving ||
                s.direction == TrajectoryDirection.slipping))
          s,
  ];
  if (overall == TrajectoryDirection.insufficient && moved.isEmpty) {
    return kTrajectoryNeeds;
  }
  if (moved.isEmpty) {
    return 'Steady: nothing has moved from your 90-day normal.';
  }
  final shown = moved.take(3).toList();
  final parts = [for (final s in shown) '${s.label} ${s.detail}'];
  final text = parts.length == 1
      ? parts.single
      : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
  return '$text than your 90-day normal.';
}

/// [slots] with every night before the latest break in [breakSlots] (a slot
/// where the calculation changed, within range) set to null: a reading from
/// the old calculation is not comparable with one from the new.
List<double?> cutAtLatestBreak(List<double?> slots, List<int> breakSlots) {
  var latest = -1;
  for (final b in breakSlots) {
    if (b > latest && b < slots.length) latest = b;
  }
  if (latest <= 0) return slots;
  return [for (var k = 0; k < slots.length; k++) k < latest ? null : slots[k]];
}
