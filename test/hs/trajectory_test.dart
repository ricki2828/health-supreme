import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/recovery_kinetics.dart';
import 'package:openstrap_edge/hs/trajectory.dart';

const n = 140;

/// [n] nights: [base] before the last 7, [last] for the last 7, light wobble
/// so the anchor band has a width.
List<double?> series(double base, double last, {int len = n}) => [
  for (var k = 0; k < len; k++)
    k >= len - 7 ? last : base + (k % 4 - 1.5) * 0.4,
];

TrajectoryPillar pillar(TrajectoryVerdict v, TrajectoryPillarId id) =>
    v.pillars.firstWhere((p) => p.id == id);

/// A run day's splits at ~150 bpm: [count] km, pace [secPerKm].
List<RunSplit> runs(int day, int count, double secPerKm, {double hr = 150}) => [
  for (var i = 0; i < count; i++)
    RunSplit(
      day: day,
      meters: 1000,
      durationSec: secPerKm.round(),
      avgHr: hr + (i % 3 - 1),
      netElevM: 2,
    ),
];

void main() {
  group('pillars from the 90-night anchor', () {
    test('Healthier improving: HRV well above, sleep steady', () {
      final v = trajectoryVerdict(
        TrajectoryInput(
          nights: {
            'hrv': series(60, 72),
            'sleep': series(420, 421),
            'resting_hr': series(52, 52),
          },
        ),
      );
      expect(
        pillar(v, TrajectoryPillarId.healthier).direction,
        TrajectoryDirection.improving,
      );
    });

    test('Fitter improving when resting HR falls clearly below the anchor', () {
      final v = trajectoryVerdict(
        TrajectoryInput(
          nights: {'resting_hr': series(54, 49), 'hrv': series(60, 60)},
        ),
      );
      expect(
        pillar(v, TrajectoryPillarId.fitter).direction,
        TrajectoryDirection.improving,
      );
    });

    test('Fitter slipping when resting HR rises: down is the good way', () {
      final v = trajectoryVerdict(
        TrajectoryInput(nights: {'resting_hr': series(52, 58)}),
      );
      expect(
        pillar(v, TrajectoryPillarId.fitter).direction,
        TrajectoryDirection.slipping,
      );
    });

    test('steady inside the anchor band', () {
      final v = trajectoryVerdict(
        TrajectoryInput(
          nights: {
            'hrv': series(60, 60),
            'sleep': series(420, 420),
            'resting_hr': series(52, 52),
          },
        ),
      );
      expect(v.direction, TrajectoryDirection.steady);
      expect(v.sentence.toLowerCase(), contains('steady'));
    });

    test('an improving and a slipping signal read steady and mixed', () {
      final v = trajectoryVerdict(
        TrajectoryInput(
          nights: {'hrv': series(60, 74), 'sleep': series(430, 330)},
        ),
      );
      final h = pillar(v, TrajectoryPillarId.healthier);
      expect(h.direction, TrajectoryDirection.steady);
      expect(h.mixed, isTrue);
    });
  });

  group('honest insufficient data', () {
    test('no data at all: every pillar insufficient, nothing invented', () {
      final v = trajectoryVerdict(const TrajectoryInput());
      expect(v.direction, TrajectoryDirection.insufficient);
      for (final p in v.pillars) {
        expect(p.direction, TrajectoryDirection.insufficient);
        expect(p.reason, isNotNull);
      }
      expect(v.sentence, isNotEmpty);
      expect(v.sentence, isNot(contains('lower')));
      expect(v.sentence, isNot(contains('higher')));
    });

    test('three weeks of nights: no anchor, so no verdict', () {
      final v = trajectoryVerdict(
        TrajectoryInput(
          nights: {
            'hrv': series(60, 80, len: 21),
            'resting_hr': series(52, 45, len: 21),
          },
        ),
      );
      expect(v.direction, TrajectoryDirection.insufficient);
    });

    test('one judged pillar alone is not an overall verdict', () {
      final v = trajectoryVerdict(
        TrajectoryInput(nights: {'hrv': series(60, 75)}),
      );
      expect(
        pillar(v, TrajectoryPillarId.healthier).direction,
        TrajectoryDirection.improving,
      );
      expect(v.direction, TrajectoryDirection.insufficient);
    });

    test(
      'two judged pillars improving: overall improving, sentence says what',
      () {
        final v = trajectoryVerdict(
          TrajectoryInput(
            nights: {'hrv': series(60, 75), 'resting_hr': series(54, 49)},
          ),
        );
        expect(v.direction, TrajectoryDirection.improving);
        expect(v.sentence, contains('HRV'));
        expect(v.sentence, contains('higher'));
        expect(v.sentence, contains('lower'));
      },
    );

    test('Fitter and Healthier pulling apart: overall steady', () {
      final v = trajectoryVerdict(
        TrajectoryInput(
          nights: {'hrv': series(60, 75), 'resting_hr': series(52, 58)},
        ),
      );
      expect(v.direction, TrajectoryDirection.steady);
    });
  });

  group('Faster: pace at one heart rate, from Run Supreme splits', () {
    // Anchor runs (back 28..117) at 330 s/km; recent runs (last 28) at [p].
    List<RunSplit> allRuns(double recent, {double anchor = 330}) => [
      for (var d = 30; d < 118; d += 8) ...runs(n - 1 - d, 3, anchor),
      for (var d = 2; d < 28; d += 6) ...runs(n - 1 - d, 3, recent),
    ];

    test('no splits: insufficient, and says to connect Run Supreme', () {
      final v = trajectoryVerdict(
        TrajectoryInput(nights: {'hrv': series(60, 60)}),
      );
      final f = pillar(v, TrajectoryPillarId.faster);
      expect(f.direction, TrajectoryDirection.insufficient);
      expect(f.reason, contains('Run Supreme'));
    });

    test('faster at the same heart rate: improving, in s/km', () {
      final f = pillar(
        trajectoryVerdict(TrajectoryInput(splits: allRuns(315))),
        TrajectoryPillarId.faster,
      );
      expect(f.direction, TrajectoryDirection.improving);
      expect(f.signals.single.detail, contains('15 s/km faster'));
    });

    test('slower at the same heart rate: slipping', () {
      final f = pillar(
        trajectoryVerdict(TrajectoryInput(splits: allRuns(350))),
        TrajectoryPillarId.faster,
      );
      expect(f.direction, TrajectoryDirection.slipping);
    });

    test('within 2%: steady', () {
      final f = pillar(
        trajectoryVerdict(TrajectoryInput(splits: allRuns(327))),
        TrajectoryPillarId.faster,
      );
      expect(f.direction, TrajectoryDirection.steady);
    });

    test('a hard run at a different heart rate is not compared', () {
      // Recent runs are fast because they were hard (170 bpm): not evidence.
      final hard = [
        for (var d = 30; d < 118; d += 8) ...runs(n - 1 - d, 3, 330),
        for (var d = 2; d < 28; d += 6) ...runs(n - 1 - d, 3, 290, hr: 172),
      ];
      final f = pillar(
        trajectoryVerdict(TrajectoryInput(splits: hard)),
        TrajectoryPillarId.faster,
      );
      expect(f.direction, isNot(TrajectoryDirection.improving));
    });

    test('hills and splits without elevation or heart rate are left out', () {
      final noisy = [
        for (final s in allRuns(300))
          RunSplit(
            day: s.day,
            meters: s.meters,
            durationSec: s.durationSec,
            avgHr: s.avgHr,
            netElevM: null,
          ),
      ];
      final f = pillar(
        trajectoryVerdict(TrajectoryInput(splits: noisy)),
        TrajectoryPillarId.faster,
      );
      expect(f.direction, TrajectoryDirection.insufficient);
    });

    test('today is the last slot: old runs are not "recent"', () {
      // Newest run 30 days ago, nothing since. Read as if the newest run were
      // today, the faster runs 30-57 days back would look recent.
      final old = [
        for (var d = 30; d <= 110; d += 5)
          ...runs(n - 1 - d, 3, d < 60 ? 300 : 330),
      ];
      final f = pillar(
        trajectoryVerdict(TrajectoryInput(slots: n, splits: old)),
        TrajectoryPillarId.faster,
      );
      expect(f.direction, TrajectoryDirection.insufficient);
    });

    test(
      'a block run 12 bpm harder is not "faster at the same heart rate"',
      () {
        final harder = [
          for (var d = 30; d < 118; d += 8) ...runs(n - 1 - d, 3, 330, hr: 149),
          for (var d = 2; d < 28; d += 6) ...runs(n - 1 - d, 3, 300, hr: 161),
        ];
        final f = pillar(
          trajectoryVerdict(TrajectoryInput(slots: n, splits: harder)),
          TrajectoryPillarId.faster,
        );
        expect(f.direction, TrajectoryDirection.insufficient);
      },
    );

    test(
      'the heart rate written is the compared runs\', not the pooled one',
      () {
        // 16 splits at 144 bpm are compared; 15 threshold splits at 175 are not.
        // The pooled median over everything sits near 150.
        final mixed = [
          for (var d = 30; d < 118; d += 22)
            ...runs(n - 1 - d, 3, 330, hr: 144),
          ...runs(n - 1 - 100, 1, 330, hr: 155),
          for (var d = 2; d < 28; d += 9) ...runs(n - 1 - d, 2, 310, hr: 144),
          for (var d = 3; d < 118; d += 8) ...runs(n - 1 - d, 1, 250, hr: 175),
        ];
        final f = pillar(
          trajectoryVerdict(TrajectoryInput(slots: n, splits: mixed)),
          TrajectoryPillarId.faster,
        );
        expect(f.direction, TrajectoryDirection.improving);
        expect(f.signals.single.detail, contains('at 144 bpm'));
      },
    );

    test('too few runs on a side: insufficient', () {
      final few = [...runs(n - 1 - 60, 3, 330), ...runs(n - 1 - 5, 3, 300)];
      expect(
        pillar(
          trajectoryVerdict(TrajectoryInput(splits: few)),
          TrajectoryPillarId.faster,
        ).direction,
        TrajectoryDirection.insufficient,
      );
    });
  });

  group('a sub-step move is never written as "0 ms"', () {
    test(
      'past the band edge but under one displayed step: steady, no detail',
      () {
        // Anchor nights 59.40..59.48, headline 59.51: outside the 0.08-wide band
        // by more than its margin, and one whole displayed ms past the edge once
        // rounded, yet only 0.06 from the median.
        final s = <double?>[
          for (var k = 0; k < n; k++)
            k >= n - 7 ? 59.51 : (k.isEven ? 59.40 : 59.48),
        ];
        final v = trajectoryVerdict(TrajectoryInput(nights: {'hrv': s}));
        final h = pillar(v, TrajectoryPillarId.healthier);
        expect(h.direction, TrajectoryDirection.steady);
        expect(v.sentence, isNot(contains('0 ms')));
      },
    );
  });

  group('recovery speed joins Fitter', () {
    test('HRR-60 faster than before lifts a steady Fitter', () {
      final hrr = List<double?>.filled(n, null);
      for (var k = n - 118; k < n - 28; k += 9) {
        hrr[k] = 30;
      }
      for (var k = n - 27; k < n; k += 6) {
        hrr[k] = 40;
      }
      final v = trajectoryVerdict(
        TrajectoryInput(nights: {'resting_hr': series(52, 52)}, hrr: hrr),
      );
      expect(
        pillar(v, TrajectoryPillarId.fitter).direction,
        TrajectoryDirection.improving,
      );
    });

    test('HRV rebound quicker (2 nights vs 4) counts as improving', () {
      final v = trajectoryVerdict(
        TrajectoryInput(
          nights: {'resting_hr': series(52, 52)},
          rebound: const ReboundSummary(recent: 2, earlier: 4, scored: 8),
        ),
      );
      expect(
        pillar(v, TrajectoryPillarId.fitter).direction,
        TrajectoryDirection.improving,
      );
    });
  });

  group('algorithm seams', () {
    test('nights before the latest algorithm change are not compared', () {
      // The old algorithm read HRV 20 lower: across the seam this would look
      // like +20. With the seam respected only 40 nights remain: no anchor.
      final s = <double?>[for (var k = 0; k < n; k++) k < 100 ? 40 : 60];
      final across = trajectoryVerdict(TrajectoryInput(nights: {'hrv': s}));
      final cut = trajectoryVerdict(
        TrajectoryInput(nights: {'hrv': s}, breakSlots: const [100]),
      );
      expect(
        pillar(across, TrajectoryPillarId.healthier).direction,
        isNot(TrajectoryDirection.insufficient),
      );
      expect(
        pillar(cut, TrajectoryPillarId.healthier).direction,
        TrajectoryDirection.insufficient,
      );
    });

    test('a break far enough back leaves a full anchor', () {
      final s = <double?>[for (var k = 0; k < 200; k++) k < 20 ? 40 : 60];
      final v = trajectoryVerdict(
        TrajectoryInput(nights: {'hrv': s}, breakSlots: const [20]),
      );
      expect(
        pillar(v, TrajectoryPillarId.healthier).direction,
        TrajectoryDirection.steady,
      );
    });

    test('cutAtLatestBreak nulls everything before it', () {
      final s = <double?>[1, 2, 3, 4, 5];
      expect(cutAtLatestBreak(s, [1, 3]), [null, null, null, 4, 5]);
      expect(cutAtLatestBreak(s, const []), s);
      expect(cutAtLatestBreak(s, [99]), s);
    });
  });
}
