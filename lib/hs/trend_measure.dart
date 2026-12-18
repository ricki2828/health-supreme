// The five measures the trend page and list cover, and the view of one of them
// over one range: dense nights, the line, the band, the verdict. No widgets.
library;

import 'package:flutter/painting.dart' show Color;

import '../l10n/decimal_text.dart' show displayFixed;
import '../theme/supreme_theme.dart';
import '../ui2/screens/home_screen.dart' show daysBehind, denseDays, hm;
import '../ui2/screens/metric_detail.dart' show MetricData;
import 'dual_horizon.dart';
import 'trajectory.dart' show cutAtLatestBreak;
import 'trend_rule.dart';

/// The five, in the order the pills and the list give them.
const List<String> kHsTrendKeys = [
  'hrv',
  'resting_hr',
  'sleep',
  'readiness',
  'resp_rate',
];

/// One measure: what it is called, its colour, how a value is written.
class HsMeasure {
  const HsMeasure._(
    this.key,
    this.name,
    this.color,
    this.unit,
    this.format,
    this.axis,
    this.diff,
  );

  /// The key MetricData / specOf / the pipeline use.
  final String key;
  final String name;
  final Color color;

  /// Written after the number on the hero and the last-night row; may be empty.
  final String unit;

  /// A value as the app writes it (sleep as hours and minutes).
  final String Function(double) format;

  /// A value on the chart axis, as short as it can be.
  final String Function(double) axis;

  /// A distance between two values, with its unit.
  final String Function(double) diff;

  static String _whole(double v) => v.round().toString();
  static String _one(double v) => displayFixed(v, 1);
  static String _sleepAxis(double v) {
    final m = v.round();
    return '${m ~/ 60}h${(m % 60).toString().padLeft(2, '0')}';
  }

  static final Map<String, HsMeasure> _all = {
    'hrv': HsMeasure._(
      'hrv',
      'HRV',
      SupremeColors.hrv,
      'ms',
      _whole,
      _whole,
      (d) => '${d.round()} ms',
    ),
    'resting_hr': HsMeasure._(
      'resting_hr',
      'Resting HR',
      SupremeColors.restingHr,
      'bpm',
      _whole,
      _whole,
      (d) => '${d.round()} bpm',
    ),
    'sleep': HsMeasure._(
      'sleep',
      'Sleep',
      SupremeColors.sleep,
      '',
      hm,
      _sleepAxis,
      (d) => '${d.round()} min',
    ),
    'readiness': HsMeasure._(
      'readiness',
      'Recovery',
      SupremeColors.recovery,
      '',
      _whole,
      _whole,
      _whole,
    ),
    'resp_rate': HsMeasure._(
      'resp_rate',
      'Breathing',
      SupremeColors.breathing,
      '',
      _one,
      _one,
      _one,
    ),
  };

  static HsMeasure of(String key) => _all[key] ?? _all['hrv']!;

  /// "53" or "53 ms": the figure with its unit when it has one.
  String withUnit(double v) => unit.isEmpty ? format(v) : '${format(v)} $unit';
}

/// Days from the oldest stored point to today, inclusive.
int hsSpanOf(List<({int t, double v})> pts) {
  var span = 0;
  for (final p in pts) {
    final b = daysBehind(p.t);
    if (b != null && b + 1 > span) span = b + 1;
  }
  return span;
}

/// One range button. [days] is 0 for ALL; [open] is whether the history fills it.
typedef HsRange = ({String label, int days, bool open});

/// The five ranges for a history that covers [span] calendar days. A range is
/// open once the history is at least that long; ALL once it passes a week.
List<HsRange> hsRangesFor(int span) => [
  (label: '7D', days: 7, open: true),
  (label: '30D', days: 30, open: span >= 30),
  (label: '90D', days: 90, open: span >= 90),
  (label: '1Y', days: 365, open: span >= 365),
  (label: 'ALL', days: 0, open: span > 7),
];

/// The range opened first: 30D when the history fills it, else 7D.
int hsDefaultRange(List<HsRange> r) => r[1].open ? 1 : 0;

/// Why a closed range is closed, in one line.
///
/// The history is counted in calendar days from the first record, so it says
/// "days of history". ALL opens past a week, so at 8 days.
String hsLockedText(HsRange r, int span) {
  final need = r.days <= 0 ? 8 : r.days;
  return '${r.label} opens at $need days of history. You have $span.';
}

/// Whether the dates along the x axis need a year: when the first and last
/// night shown fall in different calendar years, "12 Apr" alone could be any
/// of several. Inside one year the short form stays.
bool hsAxisNeedsYear(DateTime first, DateTime last) => first.year != last.year;

/// Whole calendar days from [a] to [b] (b later), safe across a clock change.
int hsDaysBetween(DateTime a, DateTime b) => DateTime.utc(
  b.year,
  b.month,
  b.day,
).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

/// Nights in the long moving average, and how many of them must have a reading
/// before a point is drawn.
const int kHsLongAvgNights = 90;
const int kHsLongAvgMin = 10;

/// The mean of the [window] nights ending at each slot, or null where fewer than
/// [min] of them have a reading. A missing night is skipped, never read as zero.
List<double?> hsMovingAverage(
  List<double?> slots, {
  int window = kHsLongAvgNights,
  int min = kHsLongAvgMin,
}) => [
  for (var i = 0; i < slots.length; i++)
    () {
      var sum = 0.0, n = 0;
      for (var k = i - window + 1; k <= i; k++) {
        final v = k >= 0 ? slots[k] : null;
        if (v != null) {
          sum += v;
          n++;
        }
      }
      return n >= min ? sum / n : null;
    }(),
];

/// One measure over one range, worked out once. [endBack] is how many days
/// before today the range ends: 0 for the presets, more for a custom range.
class HsTrendView {
  HsTrendView(this.measure, MetricData d, this.days, {this.endBack = 0})
    : span = hsSpanOf(d.series),
      _versionBreaks = d.versionBreaks,
      full = denseDays(
        d.series,
        _fullLength(d, days + endBack),
      ).sublist(0, _fullLength(d, days + endBack) - endBack) {
    final from = full.length - days;
    raw = full.sublist(from);
    final step = trendStepFor(measure.key);
    if (d.importedDays.isEmpty) {
      // No import: exactly the one rule over every night, as it always was.
      own = full;
      avg90 = hsMovingAverage(own).sublist(from);
      readings = trendReadings(full, from: from, step: step);
      imported = List<bool>.filled(days, false);
      seams = const [];
    } else {
      // Nights an export supplied are another algorithm's output. The band's
      // own nights make the average, the usual and the verdict alone; the
      // import's nights get an average of their own and no usual, and the
      // change of source is a seam.
      bool isImp(({int t, double v}) p) => d.importedDays.contains(p.t);
      own = denseDays([
        for (final p in d.series)
          if (!isImp(p)) p,
      ], full.length + endBack).sublist(0, full.length);
      final imp = denseDays([
        for (final p in d.series)
          if (isImp(p)) p,
      ], full.length + endBack).sublist(0, full.length);
      final ownR = trendReadings(own, from: from, step: step);
      final impR = trendReadings(imp, from: from, step: step);
      // The source of each slot: that of the latest night recorded at or before
      // it, so a few empty days stay with the run they follow.
      final era = List<bool>.filled(full.length, false);
      final seamAt = <int>[];
      bool? last;
      for (var j = 0; j < full.length; j++) {
        final bool? here = imp[j] != null
            ? true
            : own[j] != null
            ? false
            : null;
        if (here != null) {
          if (last != null && here != last && j >= from) seamAt.add(j - from);
          last = here;
        }
        era[j] = last ?? false;
      }
      readings = [
        for (var i = 0; i < ownR.length; i++)
          era[from + i]
              ? TrendReading(
                  headline: impR[i].headline,
                  previous: impR[i].previous,
                )
              : ownR[i],
      ];
      imported = [for (var i = 0; i < days; i++) era[from + i]];
      seams = seamAt;
      // Each source averages its own nights, as the line does: the import's
      // stretch is not left empty, and the two are never blended.
      final ownAvg = hsMovingAverage(own), impAvg = hsMovingAverage(imp);
      avg90 = [
        for (var i = 0; i < days; i++)
          era[from + i] ? impAvg[from + i] : ownAvg[from + i],
      ];
    }
    line = [for (final r in readings) r.headline];
    bands = [for (final r in readings) r.usual];
  }

  static int _fullLength(MetricData d, int days) {
    final s = hsSpanOf(d.series);
    return s > days ? s : days;
  }

  final HsMeasure measure;

  /// Calendar days the history covers, and the range's length.
  final int span, days;

  /// Days between the range's last night and today.
  final int endBack;

  /// The 90-night average at each night of the range: the band's own nights
  /// over its stretch, an import's over the import's.
  late final List<double?> avg90;

  /// Every night from the first record to today, then the range's slice of it.
  final List<double?> full;
  late final List<double?> raw, line;
  late final List<TrendBand?> bands;
  late final List<TrendReading> readings;

  /// The history with only the band's own nights (the same list as [full] when
  /// nothing was imported).
  late final List<double?> own;

  /// Per slot of the range: the stretch it belongs to is an import's.
  late final List<bool> imported;

  /// Slots where the source changes from the night before that has a reading.
  late final List<int> seams;

  TrendReading get now => readings.last;

  /// The last night's 28-night usual beside the 90-night anchor, read from the
  /// band's own nights (an import's are another algorithm's output).
  late final DualHorizon anchorNow = () {
    // A night from before the latest calculation change is not comparable
    // with one after it: the anchor reads only the nights since.
    final slots = cutAtLatestBreak(own, [
      for (final t in _versionBreaks)
        if (daysBehind(t) case final b?) own.length - 1 - (b - endBack),
    ]);
    return dualHorizonAt(
      slots,
      slots.length - 1,
      step: trendStepFor(measure.key),
    );
  }();
  final List<int> _versionBreaks;

  /// Nights with a reading inside the range, and in all of the history.
  int get recorded => raw.where((v) => v != null).length;
  int get recordedAll => full.where((v) => v != null).length;

  /// Last night's own reading, or null when there is none.
  double? get lastNight => raw.last;

  /// Where the usual stands at slot [sel] of the range: nights recorded so
  /// far, and whether this is a new history rather than a long gap.
  ({int soFar, bool fresh}) progressAt(int sel) =>
      trendUsualProgress(own, full.length - days + sel);

  bool? get good => trendGood(now.side, measure.key);
}

/// Nights it takes for the usual to appear.
const int kHsUsualAppearsAfter = kTrendHeadlineNights + kTrendUsualMin;
