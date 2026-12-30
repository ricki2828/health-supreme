import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/today_week.dart';
import 'package:openstrap_edge/hs/trend_measure.dart' show HsMeasure;
import 'package:openstrap_edge/hs/trend_rule.dart';

List<double?> _flat(int n, double mid) => [
  for (var i = 0; i < n; i++) mid + (i % 5 - 2).toDouble(),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('last week above the usual says so, with the usual range', () {
    final s = _flat(40, 60);
    for (var i = 33; i < 40; i++) {
      s[i] = 80;
    }
    final w = hsTileWeekOf('hrv', s);
    expect(w.line, 'Week: above usual');
    final u = trendUsualOf([for (var i = 5; i < 33; i++) s[i]!])!;
    expect(w.range, 'Usual ${u.lo.round()}–${u.hi.round()}');
    expect(w.side, TrendSide.above);
  });

  test('inside and below', () {
    expect(hsTileWeekOf('hrv', _flat(40, 60)).line, 'Week: in usual');
    final s = _flat(40, 60);
    for (var i = 33; i < 40; i++) {
      s[i] = 30;
    }
    expect(hsTileWeekOf('hrv', s).line, 'Week: below usual');
  });

  test('the tile agrees with the trend rule for every measure', () {
    for (final k in ['hrv', 'resting_hr', 'sleep', 'readiness']) {
      final s = _flat(45, k == 'sleep' ? 420 : 60);
      for (var i = 38; i < 45; i++) {
        s[i] = k == 'sleep' ? 520 : 85;
      }
      final r = trendReadingAt(s, 44, step: trendStepFor(k));
      expect(hsTileWeekOf(k, s).side, r.side, reason: k);
      expect(hsTileWeekOf(k, s).line, 'Week: above usual', reason: k);
    }
  });

  test('the average shown is the one the verdict is about', () {
    for (final k in ['hrv', 'resting_hr', 'sleep', 'readiness']) {
      // Last night far from the week, so one night cannot pass for the average.
      final s = _flat(45, k == 'sleep' ? 420 : 60)..[44] = 95;
      final head = trendReadingAt(s, 44, step: trendStepFor(k)).headline!;
      final w = hsTileWeekOf(k, s);
      expect(w.average, HsMeasure.of(k).format(head), reason: k);
      expect(w.average, isNot(HsMeasure.of(k).format(95)), reason: k);
      expect(w.line7.last, head, reason: k);
      expect(
        w.averageLine.replaceAll('\u00A0', ' '),
        '7-day average ${w.average}',
      );
    }
  });

  test('a young history says what it needs, not a band', () {
    final w = hsTileWeekOf('hrv', _flat(10, 60));
    expect(w.line, 'Week: building usual');
    expect(w.range, 'Usual after 21 nights, 10 so far');
    expect(w.bandLo.every((v) => v == null), isTrue);
  });

  test('too few nights: no verdict, and a gap is never a zero', () {
    final s = <double?>[...List<double?>.filled(37, null), 55, null, 57];
    final w = hsTileWeekOf('hrv', s);
    expect(w.line, 'Week: not enough nights');
    expect(w.average, '', reason: 'two nights are not an average');
    expect(w.averageLine, '');
    expect(w.range, '');
    expect(w.dots.where((v) => v == 0), isEmpty);
    expect(w.dots.length, kTileSparkDays);
  });
}
