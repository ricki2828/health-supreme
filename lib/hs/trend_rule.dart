// The trend rule (display only): one headline, one usual, one verdict, the same
// at every past night. Pure Dart, no Flutter. Slots are CALENDAR days, oldest
// first, ending today; a night with no reading is null, never zero.
library;

/// The headline is the average of this many calendar nights ending at the night
/// read, and needs at least [kTrendHeadlineMin] of them recorded.
const int kTrendHeadlineNights = 7;
const int kTrendHeadlineMin = 4;

/// Usual is the middle half (quartiles) of this many nights immediately before
/// the headline's nights, and needs at least [kTrendUsualMin] recorded. With
/// the headline's 7 that is 21 nights before the usual first appears.
const int kTrendUsualNights = 28;
const int kTrendUsualMin = 14;

/// A headline has MOVED when it is outside the usual by MORE than this fraction
/// of the usual's width.
const double kTrendMovedFraction = 0.25;

/// Which way is good, per metric: 1 up, -1 down, 0 neither.
const Map<String, int> kTrendGoodDirection = {
  'hrv': 1,
  'resting_hr': -1,
  'sleep': 1,
  'readiness': 1,
  'resp_rate': 0,
};

enum TrendSide { below, inside, above }

class TrendBand {
  const TrendBand(this.lo, this.hi);
  final double lo, hi;
  double get width => hi - lo;
}

class TrendReading {
  const TrendReading({this.headline, this.usual, this.previous, this.side});

  /// The 7-night average at this night, or null under the minimum.
  final double? headline;

  /// Your usual at this night, or null under its minimum.
  final TrendBand? usual;

  /// The 7-night average seven nights earlier, or null.
  final double? previous;

  /// Where the headline sits against the usual; null when either is missing.
  final TrendSide? side;
}

/// STAGED RED (not the rule): the naive version, an average of whatever the
/// last 7 slots hold and quartiles of the last 28 slots, with no minimums, no
/// gap between them and no margin. Replaced by the real rule in the next commit.
TrendReading trendReadingAt(List<double?> slots, int i) {
  final week = <double>[
    for (var k = i; k > i - kTrendHeadlineNights && k >= 0; k--) ?slots[k],
  ];
  if (week.isEmpty) return const TrendReading();
  final head = week.reduce((a, b) => a + b) / week.length;
  final usual = trendUsualOf([
    for (var k = i; k > i - kTrendUsualNights && k >= 0; k--) ?slots[k],
  ]);
  return TrendReading(
    headline: head,
    usual: usual,
    side: usual == null
        ? null
        : head < usual.lo
        ? TrendSide.below
        : head > usual.hi
        ? TrendSide.above
        : TrendSide.inside,
  );
}

/// The reading at every slot from [from] on (the line, the band and the scrub).
List<TrendReading> trendReadings(List<double?> slots, {int from = 0}) => [
  for (var i = from; i < slots.length; i++) trendReadingAt(slots, i),
];

/// The quartile band of [values], or null when there are none.
TrendBand? trendUsualOf(Iterable<double> values) {
  final w = values.toList()..sort();
  if (w.isEmpty) return null;
  double q(double f) {
    final x = (w.length - 1) * f;
    final a = x.floor(), b = x.ceil();
    return w[a] + (w[b] - w[a]) * (x - a);
  }

  return TrendBand(q(.25), q(.75));
}

/// Whether a move is good news: null when inside, or when the metric has no
/// better direction.
bool? trendGood(TrendSide? side, String metricKey) => null;
