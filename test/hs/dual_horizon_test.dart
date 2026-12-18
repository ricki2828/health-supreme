import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/dual_horizon.dart';
import 'package:openstrap_edge/hs/trend_rule.dart';

/// [n] nights: [f] gives night k's value (k = 0 oldest).
List<double?> nights(int n, double? Function(int k) f) => [
  for (var k = 0; k < n; k++) f(k),
];

void main() {
  group('anchor window', () {
    test('ends where the headline begins; the headline is not in it', () {
      // 120 flat nights at 60, last 7 at 90: the anchor must not see the 90s.
      final s = nights(120, (k) => k >= 113 ? 90 : 60);
      final d = dualHorizonAt(s, 119);
      expect(d.headline, 90);
      expect(d.anchorMedian, 60);
      expect(d.deltaVsAnchor, 30);
      expect(d.anchorNights, kAnchorNights);
    });

    test('is the 90 nights ending at i-7', () {
      // Only slots 23..112 hold 50; everything else 70. Anchor = exactly them.
      final s = nights(120, (k) => k >= 23 && k <= 112 ? 50 : 70);
      expect(dualHorizonAt(s, 119).anchorMedian, 50);
    });

    test('sparse: under kAnchorMin recorded nights there is no anchor', () {
      final s = nights(120, (k) => k % 3 == 0 ? 60 : null); // ~30 of 90
      final d = dualHorizonAt(s, 119);
      expect(d.anchor, isNull);
      expect(d.anchorMedian, isNull);
      expect(d.vsAnchor, isNull);
      expect(d.deltaVsAnchor, isNull);
    });

    test('a gap is skipped, never read as zero', () {
      final s = nights(120, (k) => k.isEven ? 60 : null);
      final d = dualHorizonAt(s, 119);
      expect(d.anchorMedian, 60);
    });

    test(
      "a short history (under 45 nights before the headline) has no anchor",
      () {
        expect(dualHorizonAt(nights(50, (_) => 60), 49).anchor, isNull);
      },
    );

    test('out of range index is empty', () {
      expect(dualHorizonAt([60.0], 5).headline, isNull);
      expect(dualHorizonAt([60.0], -1).anchor, isNull);
    });
  });

  group('drift blindness', () {
    // HRV rises 1 ms a fortnight-ish: the 28-night usual follows it, the
    // anchor does not.
    final s = nights(130, (k) => 50.0 + k * 0.2);

    test('headline sits inside the usual yet above the anchor', () {
      final d = dualHorizonAt(s, 129, step: 1);
      final r = trendReadingAt(s, 129, step: 1);
      expect(d.usual!.lo, r.usual!.lo);
      expect(d.usual!.hi, r.usual!.hi);
      expect(d.vsAnchor, TrendSide.above);
      expect(d.deltaVsAnchor!, greaterThan(5));
      expect(d.usualShift!, greaterThan(3));
    });

    test('the usual alone calls a steady climb ordinary or only mild', () {
      final d = dualHorizonAt(s, 129, step: 1);
      expect(d.anchorSteps, greaterThanOrEqualTo(1));
    });
  });

  group('verdict margin and step', () {
    test('a move smaller than one displayed step is not outside', () {
      // Anchor band 59.9..60.1 wide; headline 60.3: outside by margin but
      // under one whole displayed ms.
      final s = nights(120, (k) => k >= 113 ? 60.3 : (k.isEven ? 59.9 : 60.1));
      expect(dualHorizonAt(s, 119, step: 1).vsAnchor, TrendSide.inside);
    });

    test('inside the anchor band reads inside with 0 steps', () {
      final s = nights(120, (k) => 60.0 + (k % 5));
      final d = dualHorizonAt(s, 119, step: 1);
      expect(d.vsAnchor, TrendSide.inside);
      expect(d.anchorSteps, 0);
    });

    test('no step given: anchorSteps is null', () {
      final s = nights(120, (k) => k >= 113 ? 80 : 60 + (k % 3));
      expect(dualHorizonAt(s, 119).anchorSteps, isNull);
    });
  });
}
