import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/habit_cliff.dart';
import 'package:openstrap_edge/hs/habit_impact.dart';

List<HabitDay> _days(
  int n,
  bool did,
  double Function(int i) y, {
  bool? weekend,
}) => [
  for (var i = 0; i < n; i++)
    HabitDay(did: did, outcome: y(i), weekend: weekend),
];

// Deterministic jitter in [-1, 1].
double _j(int i, [int salt = 0]) =>
    math.Random(salt * 100003 + i).nextDouble() * 2 - 1;

void main() {
  group('estimateHabitEffect', () {
    test('too soon below the per-arm floor, with no estimate', () {
      final e = estimateHabitEffect(
        habit: 'h',
        outcome: 'rmssd',
        days: [
          ..._days(kHabitMinPerArm - 1, true, (i) => 60 + _j(i)),
          ..._days(30, false, (i) => 50 + _j(i, 1)),
        ],
      );
      expect(e.verdict, HabitVerdict.tooSoon);
      expect(e.delta, isNull);
      expect(e.nWith, kHabitMinPerArm - 1);
      expect(e.nWithout, 30);
    });

    test(
      'a real shift inside matched strata has an interval excluding zero',
      () {
        final days = [
          for (final wk in [true, false]) ...[
            ..._days(15, true, (i) => 60 + _j(i, 2) * 2, weekend: wk),
            ..._days(15, false, (i) => 50 + _j(i, 3) * 2, weekend: wk),
          ],
        ];
        final e = estimateHabitEffect(habit: 'h', outcome: 'rmssd', days: days);
        expect(e.delta, closeTo(10, 1.5));
        expect(e.ciLow, greaterThan(0));
        expect(e.nWith, 30);
        expect(e.nWithout, 30);
        expect(e.strataUsed, 2);
      },
    );

    test('a weekend-only habit is not credited with what weekends do', () {
      // Weekends run 10 lower. The habit lives on weekends. Within each
      // stratum it does nothing.
      final days = [
        ..._days(20, true, (i) => 40 + _j(i, 4), weekend: true),
        ..._days(8, false, (i) => 40 + _j(i, 5), weekend: true),
        ..._days(4, true, (i) => 50 + _j(i, 6), weekend: false),
        ..._days(30, false, (i) => 50 + _j(i, 7), weekend: false),
      ];
      final naive =
          days
                  .where((d) => d.did)
                  .map((d) => d.outcome)
                  .reduce((a, b) => a + b) /
              24 -
          days
                  .where((d) => !d.did)
                  .map((d) => d.outcome)
                  .reduce((a, b) => a + b) /
              38;
      expect(naive, lessThan(-4), reason: 'raw comparison is badly confounded');
      final e = estimateHabitEffect(habit: 'h', outcome: 'rmssd', days: days);
      expect(e.delta!.abs(), lessThan(1.0));
      expect(e.ciLow! <= 0 && e.ciHigh! >= 0, isTrue);
      expect(e.verdict, HabitVerdict.noClearEffect);
    });

    test('a stratum with one arm is dropped from the estimate', () {
      final days = [
        ..._days(10, true, (i) => 55 + _j(i, 8), weekend: true),
        ..._days(10, false, (i) => 50 + _j(i, 9), weekend: true),
        // Weekday: nobody did the habit, so it says nothing about it.
        ..._days(20, false, (i) => 90 + _j(i, 10), weekend: false),
      ];
      final e = estimateHabitEffect(habit: 'h', outcome: 'rmssd', days: days);
      expect(e.strataUsed, 1);
      expect(e.nUsed, 20);
      expect(e.delta, closeTo(5, 1.5));
    });

    test('unknown confounders form their own stratum, not a known one', () {
      final e = estimateHabitEffect(
        habit: 'h',
        outcome: 'rmssd',
        days: [
          ..._days(10, true, (i) => 60 + _j(i, 11)),
          ..._days(10, false, (i) => 50 + _j(i, 12)),
        ],
      );
      expect(e.strataUsed, 1);
      expect(e.delta, closeTo(10, 2));
    });
  });

  group('applyFdr', () {
    HabitEffect e(String h, double p, {double lo = 1, double hi = 5}) =>
        HabitEffect(
          habit: h,
          outcome: 'o',
          nWith: 20,
          nWithout: 20,
          nWithUsed: 20,
          nWithoutUsed: 20,
          strataUsed: 1,
          delta: 3,
          ciLow: lo,
          ciHigh: hi,
          p: p,
          verdict: HabitVerdict.emerging,
        );

    test('q is monotone and step-up adjusted', () {
      final out = applyFdr([e('a', .001), e('b', .02), e('c', .5)]);
      expect(out[0].q, closeTo(.003, 1e-9));
      expect(out[1].q, closeTo(.03, 1e-9));
      expect(out[2].q, closeTo(.5, 1e-9));
    });

    test('many looks demote a lone p of .04 to no clear effect', () {
      final many = [for (var i = 0; i < 20; i++) e('h$i', .5)];
      final out = applyFdr([e('lucky', .04, lo: .1), ...many]);
      expect(out.first.verdict, HabitVerdict.noClearEffect);
    });

    test('proven needs q <= 5% AND an interval clear of zero', () {
      final clear = applyFdr([e('a', .001)]).single;
      expect(clear.verdict, HabitVerdict.proven);
      final touching = applyFdr([e('a', .001, lo: -.2)]).single;
      expect(touching.verdict, HabitVerdict.emerging);
    });

    test('refused rows keep too soon and do not count as tests', () {
      const refused = HabitEffect(
        habit: 'x',
        outcome: 'o',
        nWith: 2,
        nWithout: 30,
        nWithUsed: 0,
        nWithoutUsed: 0,
        strataUsed: 0,
        delta: null,
        ciLow: null,
        ciHigh: null,
        p: null,
        verdict: HabitVerdict.tooSoon,
      );
      final out = applyFdr([refused, e('a', .04)]);
      expect(out[0].verdict, HabitVerdict.tooSoon);
      // m == 1, so q == p: the refused row did not inflate the correction.
      expect(out[1].q, closeTo(.04, 1e-9));
    });
  });

  group('findCliff', () {
    List<CliffPoint> pts(double Function(int at) y, {int n = 40}) => [
      for (var i = 0; i < n; i++)
        CliffPoint(
          10 * 60 + (i * 37) % (10 * 60),
          y(10 * 60 + (i * 37) % (10 * 60)) + _j(i, 13) * 2,
        ),
    ];

    test('finds a planted cutoff near 15:00', () {
      final r = findCliff(pts((at) => at >= 15 * 60 ? 40 : 60));
      expect(r.state, CliffState.cliff);
      expect(r.cutoffMin!, inInclusiveRange(14 * 60 + 30, 15 * 60 + 30));
      expect(r.delta!, lessThan(-15));
      expect(r.p!, lessThanOrEqualTo(kCliffAlpha));
    });

    test(
      'noise with a best split is not a cliff after the scan correction',
      () {
        final r = findCliff(pts((_) => 55));
        expect(r.state, CliffState.noCliff);
      },
    );

    test('sparse logs never produce a cutoff', () {
      final r = findCliff(
        pts((at) => at >= 15 * 60 ? 40 : 60, n: kCliffMinDays - 1),
      );
      expect(r.state, CliffState.tooSoon);
      expect(r.cutoffMin, isNull);
    });

    test('a narrow logging window has nothing to split on', () {
      final r = findCliff([
        for (var i = 0; i < 30; i++)
          CliffPoint(14 * 60 + i % 10, 50 + _j(i, 14)),
      ]);
      expect(r.state, CliffState.tooSoon);
    });
  });

  group('statistics', () {
    test('t quantile and p match the exact Student-t', () {
      expect(studentCrit975(10), closeTo(2.228, 0.002));
      expect(studentCrit975(1.5), greaterThan(4));
      expect(studentTwoSidedP(6, 5), closeTo(0.00185, 0.0002));
      expect(studentTwoSidedP(0, 7), closeTo(1, 1e-9));
      // No floor: a huge statistic at df 2 is still a tiny p.
      expect(studentTwoSidedP(1000, 2), lessThan(1e-5));
    });

    test('thin strata widen the interval (Welch df, not pooled)', () {
      // Two lopsided strata: 2 yes / 20 no and 20 yes / 2 no.
      List<HabitDay> thin(bool wk) => [
        ..._days(wk ? 2 : 20, true, (i) => 52 + _j(i, 20) * 6, weekend: wk),
        ..._days(wk ? 20 : 2, false, (i) => 50 + _j(i, 21) * 6, weekend: wk),
      ];
      final lop = estimateHabitEffect(
        habit: 'h',
        outcome: 'o',
        days: [...thin(true), ...thin(false)],
      );
      final bal = estimateHabitEffect(
        habit: 'h',
        outcome: 'o',
        days: [
          for (final wk in [true, false]) ...[
            ..._days(11, true, (i) => 52 + _j(i, 22) * 6, weekend: wk),
            ..._days(11, false, (i) => 50 + _j(i, 23) * 6, weekend: wk),
          ],
        ],
      );
      expect(lop.ciHigh! - lop.ciLow!, greaterThan(bal.ciHigh! - bal.ciLow!));
    });

    test('the per-arm floor counts days that can be compared', () {
      // 21 yes and 21 no overall, but only 1 + 1 share a stratum.
      final e = estimateHabitEffect(
        habit: 'h',
        outcome: 'o',
        days: [
          ..._days(20, true, (i) => 60 + _j(i, 24), weekend: true),
          ..._days(20, false, (i) => 50 + _j(i, 25), weekend: false),
          ..._days(1, true, (i) => 55, weekend: false),
          ..._days(1, false, (i) => 54, weekend: false),
        ],
      );
      expect(e.nWith, 21);
      expect(e.nWithout, 21);
      expect(e.nWithUsed, 1);
      expect(e.verdict, HabitVerdict.tooSoon);
      expect(e.delta, isNull);
    });

    test('an unknown bucket is not merged with a known one', () {
      // Known-weekday days run high, unknown-bucket days low; the habit does
      // nothing. Merging unknown into "weekday" would blend the two means.
      final e = estimateHabitEffect(
        habit: 'h',
        outcome: 'o',
        days: [
          ..._days(10, true, (i) => 70 + _j(i, 26), weekend: false),
          ..._days(10, false, (i) => 70 + _j(i, 27), weekend: false),
          ..._days(10, true, (i) => 30 + _j(i, 28)),
          ..._days(10, false, (i) => 30 + _j(i, 29)),
        ],
      );
      expect(e.strataUsed, 2);
      expect(e.delta!.abs(), lessThan(1));
    });

    test('BH clamps from the tail and keeps input order', () {
      HabitEffect mk(String h, double p) => HabitEffect(
        habit: h,
        outcome: 'o',
        nWith: 20,
        nWithout: 20,
        nWithUsed: 20,
        nWithoutUsed: 20,
        strataUsed: 1,
        delta: 1,
        ciLow: .5,
        ciHigh: 1.5,
        p: p,
        verdict: HabitVerdict.emerging,
      );
      // Unsorted; p*m/rank for the middle one (.04*3/2=.06) exceeds the
      // largest rank's (.05*3/3=.05), so it is clamped down to .05.
      final out = applyFdr([mk('mid', .04), mk('hi', .05), mk('lo', .001)]);
      expect(out.map((e) => e.habit), ['mid', 'hi', 'lo']);
      expect(out[0].q, closeTo(.05, 1e-9));
      expect(out[1].q, closeTo(.05, 1e-9));
      expect(out[2].q, closeTo(.003, 1e-9));
    });
  });

  test('tied values in thin strata do not make a zero-width interval', () {
    final e = estimateHabitEffect(
      habit: 'h',
      outcome: 'rhr',
      days: [
        // Big stratum with real spread, plus a tiny tied one.
        ..._days(10, true, (i) => 56 + _j(i, 30) * 4, weekend: true),
        ..._days(10, false, (i) => 58 + _j(i, 31) * 4, weekend: true),
        ..._days(2, true, (i) => 54, weekend: false),
        ..._days(2, false, (i) => 58, weekend: false),
      ],
    );
    expect(e.ciHigh! - e.ciLow!, greaterThan(1.5));
  });
}
