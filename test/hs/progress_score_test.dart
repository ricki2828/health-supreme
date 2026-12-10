// Progress scoring (draft definition). Synthetic numbers only.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_score.dart';

void main() {
  test('default weights are 40/35/25', () {
    const w = HsProgressWeights();
    expect((w.recovery, w.load, w.health), (.40, .35, .25));
    expect(w.valid, isTrue);
    expect(
      const HsProgressWeights(recovery: 0, load: 0, health: 0).valid,
      isFalse,
    );
    expect(const HsProgressWeights(recovery: -1).valid, isFalse);
  });

  group('combine', () {
    test('all three: weighted mean', () {
      final p = hsProgress(recovery: 80, load: 60, health: 40);
      expect(p.score, (80 * .40 + 60 * .35 + 40 * .25).round());
      expect((p.parts, p.of), (3, 3));
      expect(p.coverage, closeTo(1, 1e-9));
    });
    test(
      'a missing part is dropped and the rest rescale, never zero-filled',
      () {
        final p = hsProgress(recovery: 80, load: 60);
        expect(p.score, ((80 * .40 + 60 * .35) / .75).round());
        expect(p.parts, 2);
        expect(p.score, isNot((80 * .40 + 60 * .35).round()));
      },
    );
    test('coverage under 60% is a dash', () {
      expect(hsProgress(recovery: 90).score, isNull); // 40%
      expect(hsProgress(load: 90).score, isNull); // 35%
      expect(hsProgress().score, isNull);
      expect(hsProgress(recovery: 90).parts, 1);
    });
    test('exactly 60% still scores (load + health)', () {
      final p = hsProgress(load: 50, health: 70);
      expect(p.coverage, closeTo(.60, 1e-9));
      expect(p.score, 58);
    });
    test('weights are parameters', () {
      final eq = hsProgress(
        recovery: 90,
        load: 60,
        health: 30,
        weights: const HsProgressWeights(recovery: 1, load: 1, health: 1),
      );
      expect(eq.score, 60);
      final recOnly = hsProgress(
        recovery: 90,
        load: 10,
        health: 10,
        weights: const HsProgressWeights(recovery: 1, load: 0, health: 0),
      );
      expect(recOnly.score, 90);
    });
    test('NaN and infinity are missing, not zero', () {
      final nan = hsProgress(recovery: double.nan, load: 50, health: 50);
      expect((nan.parts, nan.score), (2, 50));
      expect(
        hsProgress(
          recovery: double.negativeInfinity,
          load: 50,
          health: 50,
        ).score,
        50,
      );
      expect(
        hsProgress(recovery: double.infinity, load: 50, health: 50).parts,
        2,
      );
    });
    test('out-of-range parts clamp to 0-100', () {
      expect(hsProgress(recovery: 140, load: 100, health: 100).score, 100);
      expect(hsProgress(recovery: -5, load: 0, health: 0).score, 0);
    });
    test('each part clamps before it is weighted', () {
      expect(hsProgress(recovery: 140, load: 0, health: 0).score, 40);
      expect(hsRecoveryPart(140), 100);
      expect(hsRecoveryPart(-5), 0);
      expect(hsRecoveryPart(double.nan), isNull);
    });
    test('delta chip needs both numbers', () {
      final a = hsProgress(recovery: 80, load: 80, health: 80);
      final b = hsProgress(recovery: 70, load: 70, health: 70);
      expect(hsProgressDelta(a, b), 10);
      expect(hsProgressDelta(a, hsProgress(recovery: 70)), isNull);
    });
  });

  group('load', () {
    test('90-120% of usual tops out', () {
      for (final r in [.9, 1.0, 1.2]) {
        expect(hsLoadPart(r * 20, 20, 28), 100, reason: '$r');
      }
    });
    test('detraining and overreach score lower, both ends reach 0', () {
      expect(hsLoadPart(10, 20, 28)!, lessThan(100)); // 50%
      expect(hsLoadPart(10, 20, 28)!, closeTo(100 * (.5 - .4) / .5, 1e-9));
      expect(hsLoadPart(8, 20, 28), 0); // 40%
      expect(hsLoadPart(0, 20, 28), 0);
      expect(hsLoadPart(28, 20, 28)!, lessThan(100)); // 140%
      expect(hsLoadPart(36, 20, 28), 0); // 180%
      expect(hsLoadPart(60, 20, 28), 0);
    });
    test('under 14 days of history, no usual, or bad input: no part', () {
      expect(hsLoadPart(20, 20, 13), isNull);
      expect(hsLoadPart(20, 20, 14), 100);
      expect(hsLoadPart(20, 0, 28), isNull);
      expect(hsLoadPart(20, null, 28), isNull);
      expect(hsLoadPart(null, 20, 28), isNull);
      expect(hsLoadPart(-1, 20, 28), isNull);
    });
  });

  group('health', () {
    test('band: inside or on the good side is 100; past the bad edge falls 50 per half-band', () {
      const hrv = (value: 62.0, lo: 50.0, hi: 70.0);
      expect(hsBandScore(hrv, HsGood.higher), 100);
      expect(
        hsBandScore((value: 90.0, lo: 50.0, hi: 70.0), HsGood.higher),
        100,
      );
      expect(
        hsBandScore((value: 45.0, lo: 50.0, hi: 70.0), HsGood.higher),
        75,
      ); // 5 under, half = 10
      expect(hsBandScore((value: 30.0, lo: 50.0, hi: 70.0), HsGood.higher), 0);
      const rhr = (value: 52.0, lo: 50.0, hi: 60.0);
      expect(hsBandScore(rhr, HsGood.lower), 100);
      expect(hsBandScore((value: 40.0, lo: 50.0, hi: 60.0), HsGood.lower), 100);
      expect(hsBandScore((value: 65.0, lo: 50.0, hi: 60.0), HsGood.lower), 50);
      expect(hsBandScore((value: 70.0, lo: 50.0, hi: 60.0), HsGood.lower), 0);
      expect(
        hsBandScore((value: 1.0, lo: 5.0, hi: 5.0), HsGood.higher),
        isNull,
      );
      expect(hsBandScore(null, HsGood.higher), isNull);
    });
    test('sleep duration and regularity', () {
      expect(hsSleepDurationScore(8), 100);
      expect(hsSleepDurationScore(6), 75);
      expect(hsSleepDurationScore(10), 75);
      expect(hsSleepDurationScore(3), 0);
      expect(hsSleepDurationScore(null), isNull);
      expect(hsSleepRegularityScore(20), 100);
      expect(hsSleepRegularityScore(75), 50);
      expect(hsSleepRegularityScore(200), 0);
      expect(hsSleepRegularityScore(null), isNull);
    });
    test('needs two of the four sub-scores, else no part', () {
      expect(hsHealthPart(sleepHours7: 8), isNull);
      expect(hsHealthPart(sleepHours7: 8, bedtimeSpreadMinutes7: 75), 75);
      expect(
        hsHealthPart(hrv: (value: 45.0, lo: 50.0, hi: 70.0), sleepHours7: 8),
        87.5,
      );
      expect(hsHealthPart(sleepHours7: 8, minSub: 1), 100);
    });
  });
}
