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

    test('a perfect effort before 06:00 is only a "Maybe"', () {
      final v = hsJudge(bout(start: DateTime(2026, 12, 8, 5, 30)));
      expect(credit(v, HsCheckId.time), 0);
      expect(v.tier, HsTier.moderate);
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
      expect(at(5, 59), 0);
      expect(at(22, 0), 0);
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
