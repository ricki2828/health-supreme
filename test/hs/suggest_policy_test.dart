// H2: which detected efforts are asked about, and how loudly. Synthetic
// figures only. Local wall-clock times, so any CI timezone gives the same.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/suggest_policy.dart';

HsBoutFacts bout({
  String id = 'b',
  DateTime? start,
  int minutes = 42,
  double covered = .96,
  double? elevated = .9,
  int? rhr = 55,
  int? max = 188,
}) {
  final s = start ?? DateTime(2026, 12, 8, 18, 10);
  return HsBoutFacts(
    id: id,
    start: s,
    end: s.add(Duration(minutes: minutes)),
    covered: covered,
    elevated: elevated,
    avgBpm: 142,
    restingBpm: rhr,
    maxBpm: max,
  );
}

double credit(HsVerdict v, HsCheckId id) =>
    v.checks.firstWhere((c) => c.id == id).credit;

void main() {
  group('tiers', () {
    test('a clear evening effort is strong, 4 of 4', () {
      final v = hsJudge(bout());
      expect(v.tier, HsTier.strong);
      expect(v.score, 4);
    });

    test('the 04:00 low-signal ghost is dropped, not suggested', () {
      final v = hsJudge(
        bout(start: DateTime(2026, 12, 8, 4, 1), minutes: 30, covered: .18),
      );
      expect(v.tier, HsTier.dropped);
      expect(v.dropReason, 'Band signal under 50%');
    });

    test('a short spike is dropped', () {
      expect(hsJudge(bout(minutes: 11)).tier, HsTier.dropped);
    });

    test('half credit on two checks is a moderate "Maybe"', () {
      final v = hsJudge(bout(minutes: 15, elevated: .6));
      expect(v.score, 3);
      expect(v.tier, HsTier.moderate);
    });

    test('a perfect effort before 06:00 is still strong: half credit', () {
      final v = hsJudge(bout(start: DateTime(2026, 12, 8, 5, 30)));
      expect(credit(v, HsCheckId.time), kSugOffHoursCredit);
      expect(v.score, 3.5);
      expect(v.tier, HsTier.strong);
    });

    test('nothing is dropped for its hour alone', () {
      final v = hsJudge(
        bout(start: DateTime(2026, 12, 8, 3, 0), minutes: 15, elevated: .6),
      );
      expect(v.tier, isNot(HsTier.dropped));
      expect(v.score, 2.5);
    });

    test('weak: no baseline and low cover', () {
      final v = hsJudge(
        bout(rhr: null, max: null, elevated: null, minutes: 15, covered: .6),
      );
      expect(v.score, 2);
      expect(v.tier, HsTier.weak);
    });
  });

  group('boundaries (each threshold bites)', () {
    test('duration: 18 passes, 17 half, 12 half, 11 dropped', () {
      expect(credit(hsJudge(bout(minutes: 18)), HsCheckId.duration), 1);
      expect(credit(hsJudge(bout(minutes: 17)), HsCheckId.duration), .5);
      expect(hsJudge(bout(minutes: 12)).tier, isNot(HsTier.dropped));
      expect(hsJudge(bout(minutes: 11)).tier, HsTier.dropped);
    });

    test('signal: 80% passes, 79% half, 50% kept, 49% dropped', () {
      expect(credit(hsJudge(bout(covered: .80)), HsCheckId.signal), 1);
      expect(credit(hsJudge(bout(covered: .79)), HsCheckId.signal), .5);
      expect(hsJudge(bout(covered: .50)).tier, isNot(HsTier.dropped));
      expect(hsJudge(bout(covered: .49)).tier, HsTier.dropped);
    });

    test('heart rate: 70% passes, 69% half, 49% none', () {
      expect(credit(hsJudge(bout(elevated: .70)), HsCheckId.heartRate), 1);
      expect(credit(hsJudge(bout(elevated: .69)), HsCheckId.heartRate), .5);
      expect(credit(hsJudge(bout(elevated: .49)), HsCheckId.heartRate), 0);
    });

    test('active hours: 06:00 and 21:59 in, 05:59 and 22:00 out', () {
      double at(int h, int m) => credit(
        hsJudge(bout(start: DateTime(2026, 12, 8, h, m))),
        HsCheckId.time,
      );
      expect(at(6, 0), 1);
      expect(at(21, 59), 1);
      expect(at(5, 59), .5);
      expect(at(22, 0), .5);
    });

    test('elevated from the lower of RHR + 45 and 65% of max', () {
      expect(hsElevatedFrom(55, 188), 100);
      expect(hsElevatedFrom(null, 188), 122);
      expect(hsElevatedFrom(90, 188), 122);
      expect(hsElevatedFrom(null, null), isNull);
    });
  });

  group('routines', () {
    test('within 30 min of a dismissed time fails the time check', () {
      const at0815 = 8 * 60 + 15;
      double at(int h, int m) => credit(
        hsJudge(
          bout(start: DateTime(2026, 12, 8, h, m)),
          routines: const [at0815],
        ),
        HsCheckId.time,
      );
      expect(at(8, 45), 0);
      expect(at(8, 46), 1);
      expect(at(7, 45), 0);
      // Outside active hours AND a learned time: no credit at all.
      expect(
        credit(
          hsJudge(
            bout(start: DateTime(2026, 12, 8, 5, 0)),
            routines: const [5 * 60],
          ),
          HsCheckId.time,
        ),
        0,
      );
    });

    HsDismissal d(String id, String day, int h, int m) =>
        HsDismissal(id, day, h * 60 + m);

    test('one dismissal teaches nothing', () {
      expect(hsLearnedTimes([d('a', '2026-12-08', 7, 10)]), isEmpty);
    });

    test('two on the same day teach nothing', () {
      expect(
        hsLearnedTimes([
          d('a', '2026-12-08', 7, 10),
          d('b', '2026-12-08', 7, 30),
        ]),
        isEmpty,
      );
    });

    test('two near the same time on different days teach one time', () {
      final l = hsLearnedTimes([
        d('a', '2026-12-07', 7, 10),
        d('b', '2026-12-08', 7, 30),
      ]);
      expect([for (final t in l) t.minute], [7 * 60 + 20]);
      expect([for (final d in l.single.from) d.id], ['a', 'b']);
    });

    test('different days but far apart in time teach nothing', () {
      expect(
        hsLearnedTimes([
          d('a', '2026-12-07', 7, 10),
          d('b', '2026-12-08', 7, 41),
        ]),
        isEmpty,
      );
    });

    test('learning wraps midnight', () {
      final l = hsLearnedTimes([
        d('a', '2026-12-07', 23, 50),
        d('b', '2026-12-08', 0, 10),
      ]);
      expect([for (final t in l) t.minute], [0]);
    });

    test('dismissals older than 60 days no longer teach', () {
      final pair = [d('a', '2026-10-01', 7, 10), d('b', '2026-10-02', 7, 20)];
      expect(hsLearnedTimes(pair, now: DateTime(2026, 11, 30)), hasLength(1));
      expect(hsLearnedTimes(pair, now: DateTime(2026, 12, 2)), isEmpty);
      // One fresh day and one aged one: no longer two days.
      expect(
        hsLearnedTimes([
          d('a', '2026-10-01', 7, 10),
          d('c', '2026-12-08', 7, 10),
        ], now: DateTime(2026, 12, 8)),
        isEmpty,
      );
    });

    test('a dismissal round-trips; junk is skipped', () {
      final x = HsDismissal.of('id|with|bars', DateTime(2026, 12, 8, 7, 5));
      final y = HsDismissal.decode(x.encode())!;
      expect([y.id, y.day, y.minute], ['id|with|bars', '2026-12-08', 425]);
      expect(HsDismissal.decode('425'), isNull);
      expect(HsDismissal.decode('2026-12-08|9999|a'), isNull);
    });

    test('the match wraps midnight', () {
      expect(
        hsIsRoutine(DateTime(2026, 12, 8, 0, 10), const [23 * 60 + 50]),
        isTrue,
      );
    });
  });

  group('placing', () {
    final now = DateTime(2026, 12, 8, 21, 0);

    test('at most two a day, strongest first; the rest over the cap', () {
      final placed = hsPlace([
        bout(id: 'a', start: DateTime(2026, 12, 8, 7, 0)),
        bout(id: 'b', start: DateTime(2026, 12, 8, 12, 0), minutes: 15),
        bout(id: 'c', start: DateTime(2026, 12, 8, 18, 0)),
      ], now);
      final by = {for (final p in placed) p.id: p.hidden};
      expect(by, {
        'a': HsHidden.none,
        'b': HsHidden.dailyCap,
        'c': HsHidden.none,
      });
      expect([for (final p in placed) p.id], ['c', 'b', 'a']);
    });

    test('a tie on score and start falls to id, whatever the order', () {
      final t = DateTime(2026, 12, 8, 18, 0);
      List<String> shown(List<String> ids) => [
        for (final p in hsPlace([
          for (final id in ids) bout(id: id, start: t),
        ], now))
          if (p.shown) p.id,
      ];
      expect(shown(['z', 'y', 'x']), ['x', 'y']);
      expect(shown(['x', 'z', 'y']), ['x', 'y']);
    });

    test('expired after 48 h; dropped and weak hidden with why', () {
      final placed = hsPlace([
        bout(id: 'old', start: DateTime(2026, 12, 6, 18, 0)),
        bout(id: 'ghost', start: DateTime(2026, 12, 8, 4, 1), covered: .18),
        bout(id: 'weak', minutes: 15, covered: .6, elevated: .2),
      ], now);
      final by = {for (final p in placed) p.id: p};
      expect(by['old']!.hidden, HsHidden.expired);
      expect(by['ghost']!.hidden, HsHidden.dropped);
      expect(hsHiddenWhy(by['ghost']!), 'Hidden: Band signal under 50%');
      expect(by['weak']!.hidden, HsHidden.weak);
    });
  });
}
