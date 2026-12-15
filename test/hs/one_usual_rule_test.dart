// "Your usual" is one rule: Progress's Health line says for HRV and resting HR
// what Today's tiles say, whatever the older stored baseline would have said.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/progress_view.dart';
import 'package:openstrap_edge/hs/today_week.dart';
import 'package:openstrap_edge/ui2/trend.dart' show UsualRange;

final today = DateTime(2026, 12, 9);

List<double?> flat(int n, double? v) => List<double?>.filled(n, v);

/// What the tile says about the week, without its "Week: ".
String tile(String key, List<double?> slots) =>
    hsTileWeekOf(key, slots).line.replaceFirst('Week: ', '');

void expectSameAsTiles(HsProgressSeries s) {
  final line = hsProgressViewOf(s, today).healthSub;
  expect(line, contains('HRV ${tile('hrv', s.hrv)}'));
  expect(line, contains('resting HR ${tile('resting_hr', s.rhr)}'));
}

void main() {
  test('in the tiles usual, outside the stored baseline: one answer', () {
    final s = HsProgressSeries(
      hrv: flat(40, 60),
      rhr: flat(40, 55),
      hrvBand: const UsualRange(70, 90),
      rhrBand: const UsualRange(40, 50),
    );
    expectSameAsTiles(s);
    final line = hsProgressViewOf(s, today).healthSub;
    expect(line, contains('HRV in usual'));
    expect(line, contains('resting HR in usual'));
  });

  test('moved on the tile, inside the stored baseline: one answer', () {
    final s = HsProgressSeries(
      hrv: [...flat(33, 60), ...flat(7, 45)],
      rhr: [...flat(33, 55), ...flat(7, 66)],
      hrvBand: const UsualRange(40, 90),
      rhrBand: const UsualRange(40, 80),
    );
    expectSameAsTiles(s);
    final line = hsProgressViewOf(s, today).healthSub;
    expect(line, contains('HRV below usual'));
    expect(line, contains('resting HR above usual'));
  });

  test('under 21 nights: still building, as the tiles say', () {
    expectSameAsTiles(
      HsProgressSeries(
        hrv: [...flat(22, null), ...flat(18, 60)],
        rhr: [...flat(22, null), ...flat(18, 55)],
        hrvBand: const UsualRange(50, 70),
        rhrBand: const UsualRange(50, 60),
      ),
    );
  });

  test('too few nights this week: as the tiles say', () {
    expectSameAsTiles(
      HsProgressSeries(
        hrv: [...flat(37, 60), null, null, null, null]..removeAt(0),
        rhr: [...flat(36, 55), null, null, null, null],
        hrvBand: const UsualRange(50, 70),
        rhrBand: const UsualRange(50, 60),
      ),
    );
  });

  test('a failed read is said as failed, not as too little history', () {
    final line = hsProgressViewOf(
      const HsProgressSeries(failed: {'hrv', 'resting_hr'}),
      today,
    ).healthSub;
    expect(line, contains("HRV couldn't be read"));
    expect(line, contains("resting HR couldn't be read"));
  });
}
