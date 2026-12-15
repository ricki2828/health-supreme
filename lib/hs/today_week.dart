// What a Today tile says about the last week, from the same rule as the trend
// page (trend_rule.dart), so Today and the page it opens cannot disagree.
// Pure Dart: no widgets.
library;

import '../ui2/trend.dart' show Side, UsualRange;
import 'trend_measure.dart' show HsMeasure, kHsUsualAppearsAfter;
import 'trend_rule.dart';

/// How many days the tile's little chart draws.
const int kTileSparkDays = 28;

class HsTileWeek {
  const HsTileWeek({
    required this.words,
    required this.range,
    required this.side,
    required this.line7,
    required this.dots,
    required this.bandLo,
    required this.bandHi,
  });

  /// "in usual", "above usual", "below usual", or what is missing ("not enough
  /// nights", "building usual"): the one wording of where the week sits, used
  /// by the tiles and by Progress.
  final String words;
  String get line => 'Week: $words';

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
  final r = trendReadingAt(slots, last, step: trendStepFor(key));
  final from = last - kTileSparkDays + 1;
  final reads = [
    for (var i = from; i <= last; i++)
      i < 0
          ? const TrendReading()
          : trendReadingAt(slots, i, step: trendStepFor(key)),
  ];
  final dots = [for (var i = from; i <= last; i++) i < 0 ? null : slots[i]];
  final u = r.usual;
  final String words, range;
  if (r.headline == null) {
    words = 'not enough nights';
    range = '';
  } else if (u == null) {
    words = 'building usual';
    final pr = trendUsualProgress(slots, last);
    range = pr.fresh
        ? 'Usual after $kHsUsualAppearsAfter nights, ${pr.soFar} so far'
        : '';
  } else {
    words = switch (r.side!) {
      TrendSide.inside => 'in usual',
      TrendSide.above => 'above usual',
      TrendSide.below => 'below usual',
    };
    final lo = m.format(u.lo), hi = m.format(u.hi);
    range = lo == hi ? 'Usual $lo' : 'Usual $lo–$hi';
  }
  return HsTileWeek(
    words: words,
    range: range,
    side: r.side,
    line7: [for (final e in reads) e.headline],
    dots: dots,
    bandLo: [for (final e in reads) e.usual?.lo],
    bandHi: [for (final e in reads) e.usual?.hi],
  );
}

/// What a measure's "All the detail" screen judges its newest night by: the
/// same usual as the tiles and the trend page. [building] is what the tile
/// writes while there is no usual yet (may be empty).
({UsualRange? band, Side? side, String building}) hsDetailUsualOf(
  String key,
  List<double?> slots,
  double latest,
) {
  final step = trendStepFor(key);
  final u = trendReadingAt(slots, slots.length - 1, step: step).usual;
  if (u == null) {
    return (band: null, side: null, building: hsTileWeekOf(key, slots).range);
  }
  return (
    band: UsualRange(u.lo, u.hi),
    side: switch (trendVerdictOf(latest, u, step: step).side) {
      TrendSide.below => Side.below,
      TrendSide.inside => Side.inside,
      TrendSide.above => Side.above,
    },
    building: '',
  );
}
