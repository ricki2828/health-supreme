import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/habit_impact.dart';
import 'package:openstrap_edge/hs/habit_ledger.dart';

double _j(int i, int s) => math.Random(s * 100003 + i).nextDouble() * 2 - 1;

String _day(int i) => shiftLabel('2026-01-01', i);

void main() {
  test('shiftLabel crosses month and year boundaries', () {
    expect(shiftLabel('2026-12-31', 1), '2027-01-01');
    expect(shiftLabel('2026-03-01', -1), '2026-02-28');
  });

  test('a lag-1 habit is paired with the NEXT day\'s outcome', () {
    // The habit day is perfectly separated by the following day's value only.
    final did = <String, bool>{};
    final y = <String, double>{};
    for (var i = 0; i < 60; i++) {
      final d = i.isEven;
      did[_day(i)] = d;
      y[_day(i + 1)] = (d ? 60 : 50) + _j(i, 1);
      y[_day(i)] ??= 55 + _j(i, 2) * 5;
    }
    final l = buildLedger(
      habits: [HabitSeries(key: 'h', label: 'H', did: did, lagDays: 1)],
      outcomes: {'rmssd': y},
      strainByDay: const {},
      onsetSecByDay: const {},
      outcomeDefs: const [LedgerOutcome('rmssd', 'HRV', 'ms', true)],
    );
    final e = l.rows.single.effect;
    expect(e.delta, closeTo(10, 2));
    expect(l.rows.single.helped, isTrue);
  });

  test('days without an answer are unknown, never counted as "did not"', () {
    // 30 answered yes days, nothing answered no: one arm only.
    final did = {for (var i = 0; i < 30; i++) _day(i): true};
    final y = {for (var i = 0; i < 60; i++) _day(i): 50.0 + _j(i, 3)};
    final l = buildLedger(
      habits: [HabitSeries(key: 'h', label: 'H', did: did, lagDays: 0)],
      outcomes: {'rmssd': y},
      strainByDay: const {},
      onsetSecByDay: const {},
      outcomeDefs: const [LedgerOutcome('rmssd', 'HRV', 'ms', true)],
    );
    expect(l.rows.single.effect.verdict, HabitVerdict.tooSoon);
    expect(l.rows.single.effect.nWithout, 0);
  });

  test('a lower-is-better outcome flips "helped"', () {
    final did = {for (var i = 0; i < 60; i++) _day(i): i.isEven};
    final y = {
      for (var i = 0; i < 60; i++) _day(i): (i.isEven ? 50.0 : 60.0) + _j(i, 4),
    };
    final l = buildLedger(
      habits: [HabitSeries(key: 'h', label: 'H', did: did, lagDays: 0)],
      outcomes: {'rhr': y},
      strainByDay: const {},
      onsetSecByDay: const {},
      outcomeDefs: const [LedgerOutcome('rhr', 'Resting HR', 'bpm', false)],
    );
    expect(l.rows.single.effect.delta!, lessThan(0));
    expect(l.rows.single.helped, isTrue);
  });

  test('a timed habit yields a cliff row only with enough timed days', () {
    final y = {for (var i = 0; i < 80; i++) _day(i): 55.0 + _j(i, 5)};
    HabitSeries h(int n) => HabitSeries(
      key: 'caf',
      label: 'Caffeine',
      did: const {},
      lagDays: 0,
      lastAtMin: {for (var i = 0; i < n; i++) _day(i): 600 + (i * 37) % 600},
    );
    const od = [LedgerOutcome('rmssd', 'HRV', 'ms', true)];
    final few = buildLedger(
      habits: [h(10)],
      outcomes: {'rmssd': y},
      strainByDay: const {},
      onsetSecByDay: const {},
      outcomeDefs: od,
    );
    expect(few.cliffs, isEmpty);
    final enough = buildLedger(
      habits: [h(50)],
      outcomes: {'rmssd': y},
      strainByDay: const {},
      onsetSecByDay: const {},
      outcomeDefs: od,
    );
    expect(enough.cliffs, hasLength(1));
  });
}
