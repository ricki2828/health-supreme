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

/// The unit each measure is shown in (1 bpm, 1 ms, 1 min, 1 point; 0.1 breaths
/// a minute). A headline has only MOVED when its distance outside the usual
/// still reads as at least one such unit once rounded, i.e. at least half of it.
const Map<String, double> kTrendMinMove = {
  'hrv': 1,
  'resting_hr': 1,
  'sleep': 1,
  'readiness': 1,
  'resp_rate': 0.1,
};

double trendMinMoveFor(String key) => kTrendMinMove[key] ?? 0;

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

/// The reading at slot [i] of [slots]. The headline is slots i-6..i, the usual
/// is slots i-34..i-7 (the 28 nights before those 7), the previous headline is
/// the one at i-7.
TrendReading trendReadingAt(List<double?> slots, int i, {double minMove = 0}) {
  if (i < 0 || i >= slots.length) return const TrendReading();
  final head = _headlineAt(slots, i);
  final usual = _usualAt(slots, i);
  TrendSide? side;
  if (head != null && usual != null) {
    // Outside by more than a quarter of the band AND by at least one displayed
    // unit once rounded (half a unit or more), so "0 bpm over" cannot happen.
    final margin = usual.width * kTrendMovedFraction;
    bool far(double d) => d > margin && d >= minMove / 2 - 1e-9;
    side = far(usual.lo - head)
        ? TrendSide.below
        : far(head - usual.hi)
        ? TrendSide.above
        : TrendSide.inside;
  }
  return TrendReading(
    headline: head,
    usual: usual,
    previous: _headlineAt(slots, i - kTrendHeadlineNights),
    side: side,
  );
}

/// The reading at every slot from [from] on (the line, the band and the scrub).
List<TrendReading> trendReadings(
  List<double?> slots, {
  int from = 0,
  double minMove = 0,
}) => [
  for (var i = from < 0 ? 0 : from; i < slots.length; i++)
    trendReadingAt(slots, i, minMove: minMove),
];

double? _headlineAt(List<double?> slots, int i) {
  if (i < 0) return null;
  var sum = 0.0, n = 0;
  for (var k = i - kTrendHeadlineNights + 1; k <= i; k++) {
    final v = k >= 0 ? slots[k] : null;
    if (v != null) {
      sum += v;
      n++;
    }
  }
  return n >= kTrendHeadlineMin ? sum / n : null;
}

TrendBand? _usualAt(List<double?> slots, int i) {
  final end = i - kTrendHeadlineNights; // the last night of the usual
  if (end < 0) return null;
  final start = end - kTrendUsualNights + 1;
  return trendUsualOf([
    for (var k = start < 0 ? 0 : start; k <= end; k++) ?slots[k],
  ]);
}

/// The quartile band of [values] (the middle half, interpolated: the same
/// method as Today's usual), or null under [kTrendUsualMin] of them.
TrendBand? trendUsualOf(Iterable<double> values) {
  final w = values.toList()..sort();
  if (w.length < kTrendUsualMin) return null;
  double q(double f) {
    final x = (w.length - 1) * f;
    final a = x.floor(), b = x.ceil();
    return w[a] + (w[b] - w[a]) * (x - a);
  }

  return TrendBand(q(.25), q(.75));
}

/// Whether a move is good news: null when inside, or when the metric has no
/// better direction.
bool? trendGood(TrendSide? side, String metricKey) {
  final dir = kTrendGoodDirection[metricKey];
  if (side == null || side == TrendSide.inside || dir == null || dir == 0) {
    return null;
  }
  return (side == TrendSide.above) == (dir > 0);
}

/// How far the usual has got at slot [i]: the nights recorded from the first
/// record to [i], and whether the history starts inside the 35 nights the
/// usual reads (headline plus usual window), i.e. a genuinely new user. A
/// returning user after a long gap is not "new": their old nights are not
/// counted towards a usual that cannot see them.
({int soFar, bool fresh}) trendUsualProgress(List<double?> slots, int i) {
  var first = -1, n = 0;
  for (var k = 0; k <= i && k < slots.length; k++) {
    if (slots[k] != null) {
      first = first < 0 ? k : first;
      n++;
    }
  }
  final reach = i - (kTrendHeadlineNights + kTrendUsualNights) + 1;
  // Fresh only while the count is still short of what a usual needs, so the
  // page never says "21 needed, 25 so far".
  return (
    soFar: n,
    fresh:
        first >= 0 &&
        first >= reach &&
        n < kTrendHeadlineNights + kTrendUsualMin,
  );
}
