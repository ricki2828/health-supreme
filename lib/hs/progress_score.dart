// PROGRESS score: STUB so the tests below fail for the right reason first.
library;

class HsProgressWeights {
  const HsProgressWeights({this.recovery = .40, this.load = .35, this.health = .25});
  final double recovery, load, health;
  double get total => recovery + load + health;
  bool get valid => true;
}

const double kProgressMinCoverage = .60;
const int kProgressLoadMinDays = 14;

class HsLoadCurve {
  const HsLoadCurve({this.lo = .90, this.hi = 1.20, this.zeroBelow = .40, this.zeroAbove = 1.80});
  final double lo, hi, zeroBelow, zeroAbove;
  double score(double ratio) => double.nan;
}

typedef HsBandReading = ({double value, double lo, double hi});

enum HsGood { higher, lower }

double? hsRecoveryPart(double? recovery) => null;
double? hsLoadPart(double? acute7, double? usualWeekly, int historyDays, {HsLoadCurve curve = const HsLoadCurve()}) => null;
double? hsBandScore(HsBandReading? r, HsGood good) => null;
double? hsSleepDurationScore(double? avgHours) => null;
double? hsSleepRegularityScore(double? bedtimeSpreadMinutes) => null;
double? hsHealthPart({HsBandReading? restingHr, HsBandReading? hrv, double? sleepHours7, double? bedtimeSpreadMinutes7, int minSub = 2}) => null;

class HsProgress {
  const HsProgress({this.score, required this.parts, required this.of, required this.coverage, this.recovery, this.load, this.health});
  final int? score;
  final int parts, of;
  final double coverage;
  final double? recovery, load, health;
}

HsProgress hsProgress({double? recovery, double? load, double? health, HsProgressWeights weights = const HsProgressWeights()}) =>
    const HsProgress(parts: 0, of: 3, coverage: 0);

int? hsProgressDelta(HsProgress now, HsProgress weekAgo) => null;
