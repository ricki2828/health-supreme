// Assembles the habit-impact ledger from raw per-day maps: which days a habit
// was done, what happened on the paired night, and which confounder buckets
// that night sits in. Pure Dart; the repository only fetches the maps.

import 'dart:math' as math;

import 'habit_cliff.dart';
import 'habit_impact.dart';

class LedgerOutcome {
  const LedgerOutcome(this.key, this.label, this.unit, this.higherBetter);
  final String key;
  final String label;
  final String unit;
  final bool higherBetter;
}

/// Outcomes offered by the selector. Every key is a `metric_series` key that
/// the derive pass already writes.
const kLedgerOutcomes = <LedgerOutcome>[
  LedgerOutcome('rmssd', 'HRV', 'ms', true),
  LedgerOutcome('readiness', 'Recovery', '', true),
  LedgerOutcome('efficiency', 'Sleep efficiency', '%', true),
  LedgerOutcome('tst_min', 'Sleep duration', 'min', true),
  LedgerOutcome('rhr', 'Resting HR', 'bpm', false),
];

/// A habit's raw days. [did] holds only days the user actually answered: a day
/// with no journal row is unknown and must not count as "did not".
class HabitSeries {
  const HabitSeries({
    required this.key,
    required this.label,
    required this.did,
    required this.lagDays,
    this.lastAtMin = const {},
  });

  final String key;
  final String label;
  final Map<String, bool> did;
  final int lagDays;

  /// Day -> minutes past midnight of the last occurrence, where logged.
  final Map<String, int> lastAtMin;
}

class LedgerRow {
  const LedgerRow({
    required this.habit,
    required this.label,
    required this.outcome,
    required this.effect,
    required this.helped,
  });
  final String habit;
  final String label;
  final LedgerOutcome outcome;
  final HabitEffect effect;

  /// Whether the (adjusted) shift moved the outcome the good way. Null with no
  /// estimate.
  final bool? helped;
}

class CliffRow {
  const CliffRow({
    required this.habit,
    required this.label,
    required this.outcome,
    required this.result,
    required this.helped,
  });
  final String habit;
  final String label;
  final LedgerOutcome outcome;
  final CliffResult result;
  final bool? helped;
}

class Ledger {
  const Ledger({required this.rows, required this.cliffs});
  final List<LedgerRow> rows;
  final List<CliffRow> cliffs;
}

String shiftLabel(String day, int by) {
  final d = DateTime.utc(
    int.parse(day.substring(0, 4)),
    int.parse(day.substring(5, 7)),
    int.parse(day.substring(8, 10)),
  ).add(Duration(days: by));
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';
}

bool _isWeekend(String day) {
  final d = DateTime.utc(
    int.parse(day.substring(0, 4)),
    int.parse(day.substring(5, 7)),
    int.parse(day.substring(8, 10)),
  );
  return d.weekday == DateTime.saturday || d.weekday == DateTime.sunday;
}

/// Onset as minutes on a continuous evening-to-morning axis, so 23:30 and
/// 00:30 sit an hour apart, not 23 hours.
double _onsetAxis(double sec) {
  final m = (sec % 86400) / 60;
  return m < 12 * 60 ? m + 24 * 60 : m;
}

Ledger buildLedger({
  required List<HabitSeries> habits,
  required Map<String, Map<String, double>> outcomes,
  required Map<String, double> strainByDay,
  required Map<String, double> onsetSecByDay,
  List<LedgerOutcome> outcomeDefs = kLedgerOutcomes,
}) {
  // Confounder cut-points from the user's OWN history.
  final strains = strainByDay.values.toList()..sort();
  final strainMedian = strains.isEmpty ? null : strains[strains.length ~/ 2];
  final onsets = [for (final s in onsetSecByDay.values) _onsetAxis(s)]..sort();
  final onsetMedian = onsets.length < 5 ? null : onsets[onsets.length ~/ 2];

  bool? strainHigh(String outcomeDay) {
    final s = strainByDay[shiftLabel(outcomeDay, -1)];
    return (s == null || strainMedian == null) ? null : s > strainMedian;
  }

  bool? bedShifted(String outcomeDay) {
    final s = onsetSecByDay[outcomeDay];
    return (s == null || onsetMedian == null)
        ? null
        : (_onsetAxis(s) - onsetMedian).abs() > 45;
  }

  final rows = <LedgerRow>[];
  final cliffs = <CliffRow>[];
  // A habit with no yes/no answers (a timed dose) has nothing to compare; it
  // exists only for its cliff.
  final comparable = [
    for (final h in habits)
      if (h.did.isNotEmpty) h,
  ];
  for (final o in outcomeDefs) {
    final series = outcomes[o.key] ?? const {};
    final raw = <LedgerRow>[];
    for (final h in comparable) {
      final days = <HabitDay>[];
      for (final e in h.did.entries) {
        final od = shiftLabel(e.key, h.lagDays);
        final y = series[od];
        if (y == null) continue;
        days.add(
          HabitDay(
            did: e.value,
            outcome: y,
            weekend: _isWeekend(od),
            priorStrainHigh: strainHigh(od),
            bedtimeShifted: bedShifted(od),
          ),
        );
      }
      final eff = estimateHabitEffect(habit: h.key, outcome: o.key, days: days);
      raw.add(
        LedgerRow(
          habit: h.key,
          label: h.label,
          outcome: o,
          effect: eff,
          helped: null,
        ),
      );
    }
    final fdr = applyFdr([for (final r in raw) r.effect]);
    for (var i = 0; i < raw.length; i++) {
      final d = fdr[i].delta;
      rows.add(
        LedgerRow(
          habit: raw[i].habit,
          label: raw[i].label,
          outcome: o,
          effect: fdr[i],
          helped: (d == null || d == 0) ? null : (d > 0) == o.higherBetter,
        ),
      );
    }

    for (final h in habits) {
      if (h.lastAtMin.length < kCliffMinDays) continue;
      final pts = <CliffPoint>[];
      for (final e in h.lastAtMin.entries) {
        final y = series[shiftLabel(e.key, h.lagDays)];
        // A day runs 06:00 to 06:00: a 00:30 drink belongs after 23:00, not
        // before 10:00.
        if (y != null) {
          pts.add(CliffPoint(e.value < 360 ? e.value + 1440 : e.value, y));
        }
      }
      // Several outcomes are scanned per habit; split the alpha between them.
      final r = findCliff(pts, alpha: kCliffAlpha / outcomeDefs.length);
      cliffs.add(
        CliffRow(
          habit: h.key,
          label: h.label,
          outcome: o,
          result: r,
          helped: (r.delta == null || r.delta == 0)
              ? null
              : (r.delta! > 0) == o.higherBetter,
        ),
      );
    }
  }
  return Ledger(rows: rows, cliffs: cliffs);
}

/// Sort for display: proven, emerging, no clear effect, too soon; strongest
/// standardised shift first within a verdict.
int compareRows(LedgerRow a, LedgerRow b) {
  final v = a.effect.verdict.index.compareTo(b.effect.verdict.index);
  if (v != 0) return v;
  double mag(LedgerRow r) => math.max((r.effect.delta ?? 0).abs(), 0);
  return mag(b).compareTo(mag(a));
}
