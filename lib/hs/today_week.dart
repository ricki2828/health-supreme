// What a Today tile says about the last week, from the same rule as the trend
// page (trend_rule.dart), so Today and the page it opens cannot disagree.
// Pure Dart: no widgets.
library;

import 'trend_measure.dart' show HsMeasure, kHsUsualAppearsAfter;
import 'trend_rule.dart';

/// How many days the tile's little chart draws.
const int kTileSparkDays = 28;

class HsTileWeek {
  const HsTileWeek({
    required this.line,
    required this.range,
    required this.side,
    required this.line7,
    required this.dots,
    required this.bandLo,
    required this.bandHi,
  });

  /// "Week: in usual", "Week: above usual", "Week: below usual", or what is
  /// missing ("Week: not enough nights", "Week: building usual").
  final String line;

  /// "Usual 61–66", or what the usual needs; empty when there is nothing to say.
  final String range;
  final TrendSide? side;

  /// The 7-night average at each of the last [kTileSparkDays] days, the
  /// readings themselves, and the usual's edges (null where there is none).
  final List<double?> line7, dots, bandLo, bandHi;

  bool get hasChart => dots.any((v) => v != null);
}

/// [slots] are calendar days, oldest first, ending today; a day with no
/// reading is null. [key] is the trend measure ('hrv', 'resting_hr', 'sleep',
/// 'readiness').
HsTileWeek hsTileWeekOf(String key, List<double?> slots) {
  final m = HsMeasure.of(key);
  final last = slots.length - 1;
  final r = trendReadingAt(slots, last, minMove: trendMinMoveFor(key));
  final from = last - kTileSparkDays + 1;
  final reads = [
    for (var i = from; i <= last; i++)
      i < 0
          ? const TrendReading()
          : trendReadingAt(slots, i, minMove: trendMinMoveFor(key)),
  ];
  final dots = [for (var i = from; i <= last; i++) i < 0 ? null : slots[i]];
  final u = r.usual;
  final String line, range;
  if (r.headline == null) {
    line = 'Week: not enough nights';
    range = '';
  } else if (u == null) {
    line = 'Week: building usual';
    final pr = trendUsualProgress(slots, last);
    range = pr.fresh
        ? 'Usual after $kHsUsualAppearsAfter nights, ${pr.soFar} so far'
        : '';
  } else {
    line = switch (r.side!) {
      TrendSide.inside => 'Week: in usual',
      TrendSide.above => 'Week: above usual',
      TrendSide.below => 'Week: below usual',
    };
    final lo = m.format(u.lo), hi = m.format(u.hi);
    range = lo == hi ? 'Usual $lo' : 'Usual $lo–$hi';
  }
  return HsTileWeek(
    line: line,
    range: range,
    side: r.side,
    line7: [for (final e in reads) e.headline],
    dots: dots,
    bandLo: [for (final e in reads) e.usual?.lo],
    bandHi: [for (final e in reads) e.usual?.hi],
  );
}
