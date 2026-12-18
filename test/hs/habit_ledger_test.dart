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

  test('a timed-only habit makes no forest row, just its cliff', () {
    final y = {for (var i = 0; i < 80; i++) _day(i): 55.0 + _j(i, 6)};
    final l = buildLedger(
      habits: [
        HabitSeries(
          key: 'caf',
          label: 'Caffeine',
          did: const {},
          lagDays: 0,
          lastAtMin: {
            for (var i = 0; i < 50; i++) _day(i): 600 + (i * 37) % 600,
          },
        ),
      ],
      outcomes: {'rmssd': y},
      strainByDay: const {},
      onsetSecByDay: const {},
      outcomeDefs: const [LedgerOutcome('rmssd', 'HRV', 'ms', true)],
    );
    expect(l.rows, isEmpty);
    expect(l.cliffs, hasLength(1));
  });

  test('a 00:30 last drink sorts after 23:00, so a late cliff is found', () {
    // Outcome drops for drinks after 22:00 including past-midnight ones.
    final times = <String, int>{};
    final y = <String, double>{};
    for (var i = 0; i < 60; i++) {
      final late = i % 2 == 0;
      final at = late
          ? (i % 4 == 0 ? 30 : 23 * 60 + (i % 40))
          : 17 * 60 + (i % 60);
      times[_day(i)] = at;
      y[_day(i)] = (late ? 40 : 60) + _j(i, 7);
    }
    final l = buildLedger(
      habits: [
        HabitSeries(
          key: 'alc',
          label: 'Alcohol',
          did: const {},
          lagDays: 0,
          lastAtMin: times,
        ),
      ],
      outcomes: {'rmssd': y},
      strainByDay: const {},
      onsetSecByDay: const {},
      outcomeDefs: const [LedgerOutcome('rmssd', 'HRV', 'ms', true)],
    );
    final r = l.cliffs.single.result;
    expect(r.state.name, 'cliff');
    expect(r.cutoffMin!, inInclusiveRange(17 * 60 + 30, 23 * 60));
    expect(r.delta!, lessThan(-15));
  });

  test(
    'multi-outcome ledgers run FDR per outcome and confounders feed strata',
    () {
      final did = {for (var i = 0; i < 80; i++) _day(i): i % 3 == 0};
      final a = {for (var i = 0; i < 80; i++) _day(i): 50.0 + _j(i, 8) * 3};
      final b = {
        for (var i = 0; i < 80; i++)
          _day(i): (i % 3 == 0 ? 58.0 : 50.0) + _j(i, 9) * 2,
      };
      final strain = {for (var i = 0; i < 80; i++) _day(i): (i % 5).toDouble()};
      final onset = {
        for (var i = 0; i < 80; i++) _day(i): 82800.0 + (i % 7) * 1800,
      };
      final l = buildLedger(
        habits: [HabitSeries(key: 'h', label: 'H', did: did, lagDays: 0)],
        outcomes: {'noise': a, 'real': b},
        strainByDay: strain,
        onsetSecByDay: onset,
        outcomeDefs: const [
          LedgerOutcome('noise', 'Noise', '', true),
          LedgerOutcome('real', 'Real', '', true),
        ],
      );
      expect(l.rows, hasLength(2));
      final real = l.rows.firstWhere((r) => r.outcome.key == 'real').effect;
      expect(real.delta, closeTo(8, 2));
      expect(real.strataUsed, greaterThan(2));
      expect(real.verdict, HabitVerdict.proven);
    },
  );
}
