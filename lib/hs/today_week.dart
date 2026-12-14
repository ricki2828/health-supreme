// STUB (fail-first): the real rule follows once CI shows the tests red.
library;

import 'trend_rule.dart';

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
  final String line, range;
  final TrendSide? side;
  final List<double?> line7, dots, bandLo, bandHi;
  bool get hasChart => false;
}

HsTileWeek hsTileWeekOf(String key, List<double?> slots) => const HsTileWeek(
  line: '',
  range: '',
  side: null,
  line7: [],
  dots: [],
  bandLo: [],
  bandHi: [],
);
