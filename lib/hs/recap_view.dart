// The numbers and words of the weekly recap (pure Dart). The week is the last
// 7 calendar days, today included. Every sentence is a computed claim; a
// missing number is a dash, never a zero.
library;

import 'dart:math' as math;

import 'progress_inputs.dart';
import 'progress_score.dart';
import 'timeline.dart';

typedef HsRecapRow = ({String day, String value});

class HsRecapChapter {
  const HsRecapChapter({
    required this.unit,
    required this.lead,
    required this.rest,
    this.value,
    this.rows = const [],
  });

  /// As shown; null is a dash.
  final String? value;
  final String unit, lead, rest;
  final List<HsRecapRow> rows;
}

class HsRecap {
  const HsRecap({
    required this.run,
    required this.gym,
    required this.sleep,
    required this.together,
  });
  final HsRecapChapter run, gym, sleep, together;
}

const _short = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _long = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const _dash = '\u2013';
const _partial = 'Could not load everything, so some may be missing.';

String _length(Duration d) =>
    d.inMinutes < 60 ? '${d.inMinutes}m' : '${d.inHours}h ${d.inMinutes % 60}m';

String _km(double metres) => (metres / 1000).toStringAsFixed(1);

/// The stored distance of the imported run covering most of [s]; null unless
/// the two share at least half of each.
double? _distance(HsSession s, List<Map<String, dynamic>> imported) {
  double? best;
  var most = Duration.zero;
  for (final row in imported) {
    final w = hsWatchSession(row), m = row['distance_m'];
    if (w == null || w.kind != 'run' || m is! num) continue;
    if (!m.isFinite || m <= 0 || !w.overlaps(s)) continue;
    final shared = (w.end.isBefore(s.end) ? w.end : s.end).difference(
      w.start.isAfter(s.start) ? w.start : s.start,
    );
    if (shared > most && shared * 2 >= s.length && shared * 2 >= w.length) {
      most = shared;
      best = m.toDouble();
    }
  }
  return best;
}

bool _isRun(HsSession s) => s.from == HsFrom.run || s.kind == 'run';
bool _isGym(HsSession s) => s.from == HsFrom.gym || s.kind == 'gym';

HsRecapChapter _runs(
  List<HsSession> week,
  List<HsSession> before,
  List<Map<String, dynamic>> imported, {
  required bool failed,
  required bool compare,
}) {
  if (week.isEmpty) {
    return HsRecapChapter(
      unit: 'runs',
      lead: failed ? 'Could not load your runs' : 'No runs recorded',
      rest: 'in the last 7 days.',
    );
  }
  final metres = [for (final s in week) _distance(s, imported)];
  final rows = [
    for (var i = 0; i < week.length; i++)
      (
        day: _short[week[i].start.weekday - 1],
        value: metres[i] == null
            ? _length(week[i].length)
            : '${_km(metres[i]!)} km',
      ),
  ];
  final n = week.length;
  if (metres.contains(null)) {
    final time = week.fold(Duration.zero, (a, s) => a + s.length);
    return HsRecapChapter(
      value: '$n',
      unit: n == 1 ? 'run' : 'runs',
      lead: failed
          ? '${_length(time)} loaded.'
          : '${_length(time)} in total.',
      rest: failed ? _partial : 'Distance is not recorded for every run.',
      rows: rows,
    );
  }
  final all = [for (final m in metres) m!];
  final longest = all.reduce(math.max);
  final prior = [for (final s in before) _distance(s, imported)];
  final further =
      compare &&
      prior.isNotEmpty &&
      !prior.contains(null) &&
      // As shown: 13.4 is not further than 13.4.
      prior.every((m) => double.parse(_km(m!)) < double.parse(_km(longest)));
  return HsRecapChapter(
    value: _km(all.reduce((a, b) => a + b)),
    unit: 'km',
    lead: failed
        ? (n == 1 ? '1 run loaded.' : '$n runs loaded.')
        : (n == 1 ? '1 run.' : '$n runs.'),
    rest: failed
        ? _partial
        : further
        ? 'Your longest, ${_km(longest)} km, was further than any in the '
              '7 days before.'
        : 'Your longest was ${_km(longest)} km.',
    rows: rows,
  );
}

HsRecapChapter _gym(List<HsSession> week, {required bool failed}) {
  if (week.isEmpty) {
    return HsRecapChapter(
      unit: 'sessions',
      lead: failed
          ? 'Could not load your gym sessions'
          : 'No gym sessions recorded',
      rest: 'in the last 7 days.',
    );
  }
  final n = week.length;
  final longest = week.reduce((a, b) => b.length > a.length ? b : a);
  final day = _long[longest.start.weekday - 1];
  return HsRecapChapter(
    value: '$n',
    unit: n == 1 ? 'session' : 'sessions',
    lead:
        '${_length(week.fold(Duration.zero, (a, s) => a + s.length))} '
        '${failed ? 'loaded' : 'in total'}.',
    rest: failed
        ? _partial
        : n == 1
        ? 'On $day.'
        : 'The longest was ${_length(longest.length)}, on $day.',
    rows: [
      for (final s in week)
        (day: _short[s.start.weekday - 1], value: _length(s.length)),
    ],
  );
}

HsRecapChapter _sleep(
  List<double?> series,
  List<DateTime> days, {
  required bool failed,
}) {
  if (failed) {
    return const HsRecapChapter(
      unit: 'h a night',
      lead: 'Could not load your sleep',
      rest: 'for the last 7 days.',
    );
  }
  double? at(int i) {
    final k = series.length - 7 + i;
    final v = k < 0 ? null : series[k];
    return v == null || !v.isFinite || v <= 0 ? null : v / 60;
  }

  final hours = [for (var i = 0; i < 7; i++) at(i)];
  final seen = [for (final h in hours) ?h];
  final rows = [
    for (var i = 0; i < 7; i++)
      (
        day: _short[days[i].weekday - 1],
        value: hours[i] == null ? _dash : '${hours[i]!.toStringAsFixed(1)} h',
      ),
  ];
  if (seen.length < kProgressMinWeekDays) {
    return HsRecapChapter(
      unit: 'h a night',
      lead: seen.isEmpty
          ? 'No sleep recorded'
          : 'Only ${seen.length} of 7 nights recorded.',
      rest: seen.isEmpty
          ? 'in the last 7 days.'
          : 'An average needs $kProgressMinWeekDays.',
      rows: rows,
    );
  }
  final low = seen.reduce(math.min);
  return HsRecapChapter(
    value: (seen.reduce((a, b) => a + b) / seen.length).toStringAsFixed(1),
    unit: 'h a night',
    lead: '${seen.length} of 7 nights recorded.',
    rest:
        'The shortest was ${_long[days[hours.indexOf(low)].weekday - 1]}, '
        '${low.toStringAsFixed(1)} h.',
    rows: rows,
  );
}

HsRecapChapter _together(HsProgressSeries series, {required bool compare}) {
  // A score from the parts that did load would not be Today's score.
  if (series.failed.isNotEmpty) {
    return const HsRecapChapter(
      unit: '/100',
      lead: 'Could not load your score',
      rest: 'because some numbers are missing.',
    );
  }
  // The same figure and the same comparison as Today's Progress card.
  final p = hsProgressAt(series, 0);
  final score = p.score;
  final delta = compare
      ? hsProgressDelta(p, hsProgressAt(series, 7))
      : null;
  final parts = '${p.parts} of ${p.of} parts scored.';
  final (lead, rest) = score == null
      ? ('No number yet.', parts)
      : switch (delta) {
          null => ('Progress today.', parts),
          0 => ('Same', 'as seven days ago.'),
          > 0 => ('Up $delta', 'on seven days ago.'),
          _ => ('Down ${-delta}', 'on seven days ago.'),
        };
  return HsRecapChapter(
    value: score?.toString(),
    unit: '/100',
    lead: lead,
    rest: rest,
  );
}

/// [sessions] is the merged activity timeline (no doubles); [imported] are the
/// health-store rows, the only place a run's distance is stored.
HsRecap hsRecapOf({
  required List<HsSession> sessions,
  required List<Map<String, dynamic>> imported,
  required HsProgressSeries series,
  required DateTime now,
  bool sessionsFailed = false,
}) {
  // Calendar days, not 24 h steps: those skip a day across a clock change.
  DateTime back(int n) => DateTime(now.year, now.month, now.day - n);
  List<HsSession> between(int oldest, int newest) => [
    for (final s in sessions)
      if (!s.start.isBefore(back(oldest)) && s.start.isBefore(back(newest - 1)))
        s,
  ]..sort((a, b) => a.start.compareTo(b.start));
  final week = between(6, 0), before = between(13, 7);
  // No comparison is claimed while anything is missing.
  final compare = !sessionsFailed && series.failed.isEmpty;
  return HsRecap(
    run: _runs(
      week.where(_isRun).toList(),
      before.where(_isRun).toList(),
      imported,
      failed: sessionsFailed,
      compare: compare,
    ),
    gym: _gym(week.where(_isGym).toList(), failed: sessionsFailed),
    sleep: _sleep(
      series.sleepMin,
      [for (var i = 6; i >= 0; i--) back(i)],
      failed: series.failed.contains('sleep'),
    ),
    together: _together(series, compare: compare),
  );
}
