import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/recovery_kinetics.dart';

List<double?> flat(int n, double? v) => List<double?>.filled(n, v);

void main() {
  group('hrrTrend (HRR-60 across time)', () {
    test('faster: recent median clearly above the earlier one', () {
      final s = flat(200, null);
      // base window = slots [82, 172): one bout every 10 days at 30 bpm.
      for (var k = 82; k < 172; k += 10) {
        s[k] = 30;
      }
      for (var k = 172; k < 200; k += 7) {
        s[k] = 38;
      }
      final t = hrrTrend(s);
      expect(t.recent, 38);
      expect(t.base, 30);
      expect(t.delta, 8);
      expect(t.move, KineticsMove.faster);
    });

    test('slower, and steady inside the 3 bpm dead band', () {
      List<double?> make(double base, double recent) {
        final s = flat(200, null);
        for (var k = 82; k < 172; k += 10) {
          s[k] = base;
        }
        for (var k = 172; k < 200; k += 7) {
          s[k] = recent;
        }
        return s;
      }

      expect(hrrTrend(make(40, 33)).move, KineticsMove.slower);
      expect(hrrTrend(make(40, 42)).move, KineticsMove.steady);
      expect(hrrTrend(make(40, 43)).move, KineticsMove.steady); // exactly 3
    });

    test('null, not a guess, when either side is thin', () {
      final s = flat(200, null);
      s[199] = 40; // one recent bout only
      s[100] = 30;
      final t = hrrTrend(s);
      expect(t.recent, isNull);
      expect(t.base, isNull);
      expect(t.move, isNull);
      expect(t.delta, isNull);
    });

    test('too short a history: no base window', () {
      final s = flat(40, null);
      for (var k = 20; k < 40; k += 4) {
        s[k] = 35;
      }
      expect(hrrTrend(s).move, isNull);
      expect(hrrTrend(const []).recent, isNull);
    });

    test('recent can read while base is missing: base stays null', () {
      final s = flat(200, null);
      for (var k = 172; k < 200; k += 7) {
        s[k] = 38;
      }
      final t = hrrTrend(s);
      expect(t.recent, 38);
      expect(t.base, isNull);
      expect(t.move, isNull);
    });
  });

  group('reboundEvents (HRV return after a hard day)', () {
    // 60 nights at 60 ms; the hard day is slot 40.
    List<double?> nights(Map<int, double?> over, {int n = 60}) {
      final s = flat(n, 60);
      over.forEach((k, v) => s[k] = v);
      return s;
    }

    test('the night of the hard day is BEFORE the session, so it never counts '
        'as recovery', () {
      // Night 40 (pre-session) is low; night 41 is the first after the work.
      final e = reboundEvents(nights({40: 40, 41: 62}), {40}).single;
      expect(e.nights, 1);
    });

    test('suppressed night then back: counts nights', () {
      final e = reboundEvents(nights({41: 45, 42: 52, 43: 58, 44: 60}), {
        40,
      }).single;
      expect(e.day, 40);
      expect(e.nights, 3); // 0.95 * 60 = 57; night 43 at 58 is back
    });

    test('exactly within 5% of the baseline median counts as back', () {
      expect(reboundEvents(nights({41: 57}), {40}).single.nights, 1);
      expect(reboundEvents(nights({41: 56.9, 42: 60}), {40}).single.nights, 2);
    });

    test('never back within five nights: not scored', () {
      final e = reboundEvents(
        nights({41: 40, 42: 40, 43: 40, 44: 40, 45: 40}),
        {40},
      ).single;
      expect(e.nights, isNull);
      expect(e.excluded, isNotNull);
    });

    test('a missing night in the way: not scored, not assumed', () {
      final e = reboundEvents(nights({41: 45, 42: null, 43: 60}), {40}).single;
      expect(e.nights, isNull);
      expect(e.excluded, isNotNull);
    });

    test('another hard day before the rebound confounds it', () {
      final e = reboundEvents(nights({41: 45, 42: 50, 43: 60}), {40, 41}).first;
      expect(e.day, 40);
      expect(e.nights, isNull);
      expect(e.excluded, isNotNull);
    });

    test('a hard day the same night as the rebound does not confound it', () {
      // Slot 41 hard: it affects night 42 onwards, and day 40 rebounds at 41.
      final e = reboundEvents(nights({41: 60}), {40, 41}).first;
      expect(e.nights, 1);
    });

    test('baseline is the 28 nights up to the session, not today', () {
      // Old nights ran at 80, the last 20 at 40: the hard day at slot 40 has a
      // baseline of ~80 and night 41 at 60 is NOT back.
      final s = <double?>[for (var k = 0; k < 60; k++) k <= 40 ? 80 : 60];
      final e = reboundEvents(s, {40}).single;
      expect(e.nights, isNull);
    });

    test('thin baseline: not scored', () {
      final s = flat(60, null);
      for (var k = 33; k <= 45; k += 2) {
        s[k] = 60; // 7 nights in the 28 before slot 40
      }
      final e = reboundEvents(s, {40}).single;
      expect(e.nights, isNull);
      expect(e.excluded, isNotNull);
    });

    test('a session today has no night after it yet', () {
      final e = reboundEvents(nights({}, n: 60), {59}).single;
      expect(e.nights, isNull);
      expect(e.excluded, isNotNull);
    });

    test('a hard day with no slot in range is ignored', () {
      expect(reboundEvents(nights({}), {-3, 99}), isEmpty);
    });
  });

  group('reboundSummary', () {
    // A rolling year of nights at 60 with four hard days per 90-day window.
    ({List<double?> hrv, Set<int> hard}) build(
      int recentNights,
      int earlyNights,
    ) {
      final s = flat(400, 60);
      final hard = <int>{};
      // recent hard days at 320, 335, 350, 365 (window = last 90 slots)
      for (final d in [320, 335, 350, 365]) {
        hard.add(d);
        s[d + 1] = 60 - 20;
        for (var j = 2; j <= recentNights; j++) {
          s[d + j] = j >= recentNights ? 60 : 50;
        }
      }
      for (final d in [230, 245, 260, 275]) {
        hard.add(d);
        s[d + 1] = 40;
        for (var j = 2; j <= earlyNights; j++) {
          s[d + j] = j >= earlyNights ? 60 : 50;
        }
      }
      return (hrv: s, hard: hard);
    }

    test('quicker now than before: medians in nights', () {
      final b = build(2, 4);
      final r = reboundSummary(b.hrv, b.hard);
      expect(r.recent, 2);
      expect(r.earlier, 4);
      expect(r.scored, 8);
    });

    test('fewer than three scored events on a side: null on that side', () {
      final b = build(2, 4);
      final r = reboundSummary(
        b.hrv,
        {...b.hard}
          ..remove(230)
          ..remove(245),
      );
      expect(r.recent, 2);
      expect(r.earlier, isNull);
    });

    test('excluded events are counted, never scored', () {
      final b = build(2, 4);
      b.hrv[322] = null;
      final r = reboundSummary(b.hrv, b.hard);
      expect(r.excluded, greaterThanOrEqualTo(1));
      expect(r.scored, 7);
    });

    test('no hard days: empty summary', () {
      final r = reboundSummary(flat(200, 60), {});
      expect(r.recent, isNull);
      expect(r.earlier, isNull);
      expect(r.scored, 0);
    });
  });
}
