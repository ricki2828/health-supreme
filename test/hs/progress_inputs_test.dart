// Progress inputs from dense daily series. Synthetic numbers only.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/progress_score.dart';
import 'package:openstrap_edge/hs/progress_view.dart';
import 'package:openstrap_edge/ui2/trend.dart' show UsualRange;

List<double?> flat(int n, double v) => List<double?>.filled(n, v);

void main() {
  test('window reads present values, newest first, back-shifted', () {
    final s = <double?>[1, 2, null, 4, 5];
    expect(hsWindow(s, 0, 3), [5, 4]);
    expect(hsWindow(s, 1, 3), [4, 2]);
    expect(hsWindow(s, 9, 3), isEmpty);
  });

  test('missing days are not zero strain', () {
    final four = <double?>[...flat(21, 10), null, null, null, 10, 10, 10, 10];
    expect(hsWeeklyStrain(four, 0), closeTo(70, 1e-9));
    final three = <double?>[...flat(24, 10), null, null, null, null];
    expect(hsWeeklyStrain(three, 0), isNull, reason: 'under 4 of the last 7');
  });

  test('usual needs 14 present days', () {
    expect(hsUsualWeeklyStrain(flat(13, 10), 0), isNull);
    expect(hsUsualWeeklyStrain(flat(14, 10), 0), closeTo(70, 1e-9));
  });

  test('a steady history scores Load at the top and all parts count', () {
    final s = HsProgressSeries(
      recovery: flat(40, 70),
      strain: flat(40, 10),
      rhr: flat(40, 55),
      hrv: flat(40, 60),
      sleepMin: flat(40, 8 * 60),
      rhrBand: const UsualRange(50, 60),
      hrvBand: const UsualRange(50, 70),
    );
    final p = hsProgressAt(s, 0);
    expect(p.parts, 3);
    expect(p.load, 100);
    expect(p.health, 100);
    expect(p.score, ((70 * .4 + 100 * .35 + 100 * .25)).round());
  });

  test('a new install (under 14 days) has no Load part and may dash', () {
    final s = HsProgressSeries(recovery: flat(10, 70), strain: flat(10, 10));
    final p = hsProgressAt(s, 0);
    expect(p.load, isNull);
    expect(p.parts, 1);
    expect(p.score, isNull);
  });

  test('missing recovery today drops that part; the rest rescale', () {
    final rec = <double?>[...flat(39, 70), null];
    final s = HsProgressSeries(
      recovery: rec,
      strain: flat(40, 10),
      rhr: flat(40, 55),
      hrv: flat(40, 60),
      sleepMin: flat(40, 480),
      rhrBand: const UsualRange(50, 60),
      hrvBand: const UsualRange(50, 70),
    );
    final p = hsProgressAt(s, 0);
    expect(p.recovery, isNull);
    expect(p.parts, 2);
    expect(p.score, 100);
    expect(hsProgressAt(s, 1).parts, 3, reason: 'yesterday had recovery');
  });

  test('delta is today against seven days ago', () {
    final rec = <double?>[...flat(33, 60), ...flat(7, 80)];
    final s = HsProgressSeries(
      recovery: rec,
      strain: flat(40, 10),
      rhr: flat(40, 55),
      hrv: flat(40, 60),
      sleepMin: flat(40, 480),
      rhrBand: const UsualRange(50, 60),
      hrvBand: const UsualRange(50, 70),
    );
    final d = hsProgressDelta(hsProgressAt(s, 0), hsProgressAt(s, 7));
    expect(d, isNotNull);
    expect(d!, greaterThan(0));
  });

  test('a band is needed for a health reading; sleep alone is one sub-score so no Health part', () {
    final s = HsProgressSeries(
      recovery: flat(40, 70),
      strain: flat(40, 10),
      sleepMin: flat(40, 480),
    );
    expect(hsProgressAt(s, 0).health, isNull);
  });

  test('no delta when the two days were scored from different parts', () {
    final s = HsProgressSeries(
      recovery: <double?>[...flat(39, 40), null],
      strain: flat(40, 10),
      rhr: flat(40, 55),
      hrv: flat(40, 60),
      sleepMin: flat(40, 480),
      rhrBand: const UsualRange(50, 60),
      hrvBand: const UsualRange(50, 70),
    );
    expect(hsProgressDelta(hsProgressAt(s, 0), hsProgressAt(s, 7)), isNull);
  });

  test("today's part-day strain does not lower Load", () {
    final s = HsProgressSeries(strain: <double?>[...flat(39, 10), 0.5]);
    expect(hsProgressAt(s, 0).load, 100);
    expect(
      hsProgressViewOf(s, DateTime(2026, 12, 9)).rows[1].sub,
      '100% of your usual week',
    );
  });

  test('no usable health inputs is no part, whatever the minimum', () {
    expect(hsHealthPart(minSub: 0), isNull);
  });
}
