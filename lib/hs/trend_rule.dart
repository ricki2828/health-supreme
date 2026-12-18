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

/// The step each measure is shown in (1 bpm, 1 ms, 1 min, 1 point; 0.1 breaths
/// a minute). A headline has only MOVED when, as DISPLAYED (both the headline
/// and the band edge rounded to this step), it sits at least one whole step
/// outside the usual, as well as outside by the quarter-width margin.
const Map<String, double> kTrendStep = {
  'hrv': 1,
  'resting_hr': 1,
  'sleep': 1,
  'readiness': 1,
  'resp_rate': 0.1,
};

double trendStepFor(String key) => kTrendStep[key] ?? 0;

/// [v] in whole steps of [step], rounded the way it is shown: a whole unit as
/// `round()`, a tenth as the number format does it (whole part, then the
/// fraction), so a tie such as 14.45 cannot read 14.4 on screen and 14.5 here.
int trendSteps(double v, double step) {
  if (step >= 1) return (v / step).round();
  final perUnit = (1 / step).round();
  final whole = v.floor();
  return whole * perUnit + ((v - whole) * perUnit).round();
}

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
  const TrendReading({
    this.headline,
    this.usual,
    this.previous,
    this.side,
    this.steps,
  });

  /// The 7-night average at this night, or null under the minimum.
  final double? headline;

  /// Your usual at this night, or null under its minimum.
  final TrendBand? usual;

  /// The 7-night average seven nights earlier, or null.
  final double? previous;

  /// Where the headline sits against the usual; null when either is missing.
  final TrendSide? side;

  /// How far outside the usual, in whole displayed steps (see [kTrendStep]);
  /// 0 when inside, null when there is no verdict or no step was given.
  final int? steps;
}

/// Where [v] sits against [usual]: the one place the margin and the displayed
/// step are applied, for a 7-night headline and for a single night alike.
/// [steps] is whole displayed steps outside the band (0 inside).
({TrendSide side, int steps}) trendVerdictOf(
  double v,
  TrendBand usual, {
  double step = 0,
}) {
  final margin = usual.width * kTrendMovedFraction;
  // Whole displayed steps outside each edge (0 when no step is given).
  int out(double edge, double x) =>
      step == 0 ? 1 : trendSteps(edge, step) - trendSteps(x, step);
  final below = usual.lo - v > margin && out(usual.lo, v) >= 1;
  final above = v - usual.hi > margin && out(v, usual.hi) >= 1;
  final side = below
      ? TrendSide.below
      : above
      ? TrendSide.above
      : TrendSide.inside;
  final steps = below
      ? out(usual.lo, v)
      : above
      ? out(v, usual.hi)
      : 0;
  return (side: side, steps: steps);
}

/// The reading at slot [i] of [slots]. The headline is slots i-6..i, the usual
/// is slots i-34..i-7 (the 28 nights before those 7), the previous headline is
/// the one at i-7.
/// [step] is the displayed step (0: none, so only the quarter-width margin
/// decides, as in the shared vectors).
TrendReading trendReadingAt(List<double?> slots, int i, {double step = 0}) {
  if (i < 0 || i >= slots.length) return const TrendReading();
  final head = _headlineAt(slots, i);
  final usual = _usualAt(slots, i);
  TrendSide? side;
  int? steps;
  if (head != null && usual != null) {
    final v = trendVerdictOf(head, usual, step: step);
    side = v.side;
    steps = step != 0 ? v.steps : null;
  }
  return TrendReading(
    headline: head,
    usual: usual,
    previous: _headlineAt(slots, i - kTrendHeadlineNights),
    side: side,
    steps: steps,
  );
}

/// The reading at every slot from [from] on (the line, the band and the scrub).
List<TrendReading> trendReadings(
  List<double?> slots, {
  int from = 0,
  double step = 0,
}) => [
  for (var i = from < 0 ? 0 : from; i < slots.length; i++)
    trendReadingAt(slots, i, step: step),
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
TrendBand? trendUsualOf(Iterable<double> values, {int min = kTrendUsualMin}) {
  final w = values.toList()..sort();
  if (w.length < min) return null;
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
