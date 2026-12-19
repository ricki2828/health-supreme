import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:openstrap_edge/compute/whoop_parity.dart';

int _utc(int y, int mo, int d, [int h = 0, int mi = 0]) =>
    DateTime.utc(y, mo, d, h, mi).millisecondsSinceEpoch ~/ 1000;

void main() {
  group('bandMainSleepBounds', () {
    test(
      'trims evening couch stillness, drops disconnected doze, bridges <=45m awakening',
      () {
        // 20:00..08:00 UTC (12h):
        //   20:00..20:45 awake (0)
        //   20:45..21:00 couch doze (2) — 15m, followed by 150m awake gap -> DROPPED
        //   21:00..23:30 awake/still (1)
        //   23:30..02:00 sleep (2) — 150m
        //   02:00..02:35 mid-night awakening (0) — 35m (<=45m) -> BRIDGED
        //   02:35..07:00 sleep (2) — 265m
        //   07:00..08:00 morning lie-in (3) -> TRIMMED
        final t0 = _utc(2026, 7, 9, 20, 0);
        const n = 12 * 3600;
        final ts = List<int>.generate(n, (i) => t0 + i);
        final band = List<int>.filled(n, 0);
        void fill(
          int h1,
          int m1,
          int h2,
          int m2,
          int dayOff1,
          int dayOff2,
          int st,
        ) {
          final a = _utc(2026, 7, 9 + dayOff1, h1, m1) - t0;
          final b = _utc(2026, 7, 9 + dayOff2, h2, m2) - t0;
          for (var i = a; i < b; i++) {
            band[i] = st;
          }
        }

        fill(20, 45, 21, 0, 0, 0, 2);
        fill(21, 0, 23, 30, 0, 0, 1);
        fill(23, 30, 2, 0, 0, 1, 2);
        fill(2, 0, 2, 35, 1, 1, 0);
        fill(2, 35, 7, 0, 1, 1, 2);
        fill(7, 0, 8, 0, 1, 1, 3);

        final res = bandMainSleepBounds(
          tsSec: ts,
          bandSleepState: band,
          onsetSec: t0,
          offsetSec: t0 + n,
        );
        expect(res, isNotNull);
        expect(res!.onsetSec, _utc(2026, 7, 9, 23, 30));
        expect(res.offsetSec, _utc(2026, 7, 10, 7, 0));
      },
    );

    test(
      'returns null when band_sleep_state coverage < 80% (gen4 / legacy)',
      () {
        final t0 = _utc(2026, 7, 9, 22, 0);
        const n = 8 * 3600;
        final ts = List<int>.generate(n, (i) => t0 + i);
        final band = List<int>.filled(n, -1);
        for (var i = 0; i < 3 * 3600; i++) {
          band[i] = 2; // only 37.5% known
        }
        expect(
          bandMainSleepBounds(
            tsSec: ts,
            bandSleepState: band,
            onsetSec: t0,
            offsetSec: t0 + n,
          ),
          isNull,
        );
      },
    );
    test('retains both halves of a night split by a 60-min awakening', () {
      // 22:30–01:00 sleep (2.5 h), 01:00–02:00 awake (60 min), 02:00–06:30 sleep (4.5 h)
      // Must keep the full 8 h span rather than dropping the first 2.5 h.
      final t0 = _utc(2026, 7, 10, 22, 30);
      const total = 8 * 3600;
      final ts = List<int>.generate(total, (i) => t0 + i);
      final st = List<int>.filled(total, 2);
      for (var i = 150 * 60; i < 210 * 60; i++) {
        st[i] = 0; // 60-min mid-night awakening
      }
      final bounds = bandMainSleepBounds(
        tsSec: ts,
        bandSleepState: st,
        onsetSec: t0,
        offsetSec: t0 + total,
      );
      expect(bounds, isNotNull);
      expect(bounds!.onsetSec, t0);
      expect(bounds.offsetSec, t0 + total);
    });
  });

  group('hrMotionTrimBounds (universal gen4+gen5 fallback)', () {
    test('trims elevated-HR evening lead-in and morning lie-in', () {
      final t0 = _utc(2026, 7, 10, 21, 0);
      const n = 10 * 3600; // 21:00..07:00
      final ts = List<int>.generate(n, (i) => t0 + i);
      // 21:00..22:30 elevated HR 68; 22:30..06:00 asleep HR 52; 06:00..07:00 HR 68
      final hr = List<int>.generate(n, (i) {
        if (i < 90 * 60 || i >= 9 * 3600) return 68;
        return 52;
      });
      final accel = List<ana.AccelSample>.generate(
        n,
        (i) => ana.AccelSample((t0 + i) * 1000.0, 0, 0, 1.0, valid: true),
      );

      final res = hrMotionTrimBounds(
        tsSec: ts,
        hr: hr,
        accel: accel,
        onsetSec: t0,
        offsetSec: t0 + n,
      );
      expect(res.onsetSec, _utc(2026, 7, 10, 22, 30));
      expect(res.offsetSec, _utc(2026, 7, 11, 6, 0));
    });

    test('is a no-op on an already-settled step-function window', () {
      final t0 = _utc(2026, 7, 10, 23, 0);
      const n = 8 * 3600;
      final ts = List<int>.generate(n, (i) => t0 + i);
      final hr = List<int>.filled(n, 50);
      final accel = List<ana.AccelSample>.generate(
        n,
        (i) => ana.AccelSample((t0 + i) * 1000.0, 0, 0, 1.0, valid: true),
      );
      final res = hrMotionTrimBounds(
        tsSec: ts,
        hr: hr,
        accel: accel,
        onsetSec: t0,
        offsetSec: t0 + n,
      );
      expect(res.onsetSec, t0);
      expect(res.offsetSec, t0 + n);
    });
  });

  group('isUnfinishedEveningSleep', () {
    int utcPlus8Offset(int _) => 8 * 3600;

    test('defers pre-midnight live-sync prefix (UTC+8 evening prefix)', () {
      // Synthetic UTC+8 evening prefix: 20:45..23:53 local, data ends 23:55
      final on = _utc(2026, 7, 14, 12, 45);
      final off = _utc(2026, 7, 14, 15, 53);
      final dataEnd = _utc(2026, 7, 14, 15, 55);
      expect(
        isUnfinishedEveningSleep(
          onsetSec: on,
          offsetSec: off,
          dataEndSec: dataEnd,
          recordContinues: false,
          tzOffsetAt: utcPlus8Offset,
        ),
        isTrue,
      );
    });

    test('does not defer completed morning wake or when recordContinues', () {
      final on = _utc(2026, 7, 14, 15, 30); // 23:30 UTC+8
      final off = _utc(2026, 7, 14, 23, 0); // 07:00 UTC+8 next morning
      expect(
        isUnfinishedEveningSleep(
          onsetSec: on,
          offsetSec: off,
          dataEndSec: off + 60,
          recordContinues: false,
          tzOffsetAt: utcPlus8Offset,
        ),
        isFalse,
      );
      expect(
        isUnfinishedEveningSleep(
          onsetSec: _utc(2026, 7, 14, 12, 45),
          offsetSec: _utc(2026, 7, 14, 15, 53),
          dataEndSec: _utc(2026, 7, 14, 15, 55),
          recordContinues: true,
          tzOffsetAt: utcPlus8Offset,
        ),
        isFalse,
      );
    });
  });

  group('refineSleepStagesWaso', () {
    test(
      'detects sustained 5-deg wrist movement while ignoring 1-s spikes and preserving unobserved',
      () {
        final t0 = _utc(2026, 7, 15, 0, 0);
        const n = 3600; // 1h window
        final ts = List<int>.generate(n, (i) => t0 + i);
        final accel = <ana.AccelSample>[];
        for (var i = 0; i < n; i++) {
          double deg = 90.0;
          // Single 1-s spike at 600s -> erased by 5-s rolling median!
          if (i == 600) deg = 45.0;
          // Real 6-min posture movement 1800..2160s (10-deg change held across 30s epochs)
          if (i >= 1800 && i < 2160) {
            deg = ((i ~/ 10) % 2 == 0) ? 90.0 : 75.0;
          }
          final rad = deg * math.pi / 180.0;
          accel.add(
            ana.AccelSample(
              (t0 + i) * 1000.0,
              math.cos(rad),
              0.0,
              math.sin(rad),
              valid: true,
            ),
          );
        }

        // Base stages: all 'light' except 300s of 'unobserved' at 1200..1500
        final base4 = List<String>.filled(n, 'light');
        for (var i = 1200; i < 1500; i++) {
          base4[i] = 'unobserved';
        }
        final baseSeg = ana.SleepSegmentation(
          window: ana.SleepWindow(
            onsetIdx: 0,
            offsetIdx: n,
            onsetMs: t0 * 1000.0,
            offsetMs: (t0 + n) * 1000.0,
            immobile: List<bool>.filled(n, true),
            zAngleDeg: List<double>.filled(n, 90.0),
            sptSec: n,
          ),
          stages: List<ana.SleepStage>.filled(n, ana.SleepStage.nrem),
          stages4: base4,
          tstSec: n - 300,
          wasoSec: 0,
          inBedSec: n,
          unobservedSec: 300,
          efficiencyPct: 100.0,
          nremSec: n - 300,
          lightSec: n - 300,
          deepSec: 0,
          remSec: 0,
          wakeSec: 0,
          sustainedAwakenings: 0,
          longestSleepRunSec: 2100,
          confidence: 0.6,
        );

        final refined = refineSleepStagesWaso(baseSeg, tsSec: ts, accel: accel);
        // 1-s spike at 600s stayed asleep
        expect(refined.stages4[600], 'light');
        // Unobserved gap preserved verbatim
        for (var i = 1200; i < 1500; i++) {
          expect(refined.stages4[i], 'unobserved');
        }
        expect(refined.unobservedSec, 300);
        // Real 6-min movement marked as wake -> 360s WASO, 1 sustained awakening (>=300s)
        expect(refined.wasoSec, greaterThanOrEqualTo(330));
        expect(refined.wasoSec, lessThanOrEqualTo(390));
        expect(refined.sustainedAwakenings, 1);
        expect(refined.tstSec! + refined.wakeSec! + refined.unobservedSec!, n);
      },
    );
  });

  group('swsWeightedNocturnalRhr', () {
    test('exact identity on constant HR (zero artificial offset)', () {
      const t0 = 1780000000;
      const n = 4 * 3600;
      final ts = List<int>.generate(n, (i) => t0 + i);
      final hr = List<int>.filled(n, 55);
      final stages = List<String>.filled(n, 'light');
      final r = swsWeightedNocturnalRhr(
        sleepTsSec: ts,
        sleepHr: hr,
        onsetSec: t0,
        offsetSec: t0 + n,
        hypnoStages: stages,
      );
      expect(r, closeTo(55.0, 1e-9));
    });

    test('front-loads early SWS cycles and excludes wake/unobserved seconds', () {
      const t0 = 1780000000;
      const n = 6 * 3600; // 6h
      final ts = List<int>.generate(n, (i) => t0 + i);
      // First 2h HR=60, middle 2h HR=54, final 2h HR=50; brief wake spike HR=95
      final hr = List<int>.generate(n, (i) {
        if (i >= 1800 && i < 2400) return 95; // wake spike -> excluded!
        if (i < 2 * 3600) return 60;
        if (i < 4 * 3600) return 54;
        return 50;
      });
      final stages = List<String>.generate(
        n,
        (i) => (i >= 1800 && i < 2400) ? 'wake' : 'light',
      );
      final r = swsWeightedNocturnalRhr(
        sleepTsSec: ts,
        sleepHr: hr,
        onsetSec: t0,
        offsetSec: t0 + n,
        hypnoStages: stages,
      );
      // Flat asleep mean would be ~54.5; SWS front-loading lands near ~56.8..58.0,
      // and definitely ignores the 95 bpm wake spike!
      expect(r, isNotNull);
      expect(r!, greaterThan(56.0));
      expect(r, lessThan(59.0));
    });

    test(
      'abstains (returns null) when staged sleep contains only wake/unobserved HR (P1.1)',
      () {
        const t0 = 1780000000;
        const n = 3600;
        final ts = List<int>.generate(n, (i) => t0 + i);
        final hr = List<int>.filled(n, 72);
        final stages = List<String>.filled(n, 'wake');
        expect(
          swsWeightedNocturnalRhr(
            sleepTsSec: ts,
            sleepHr: hr,
            onsetSec: t0,
            offsetSec: t0 + n,
            hypnoStages: stages,
          ),
          isNull,
        );
      },
    );
  });

  group('refineSleepStagesWaso qualification guard (P1.8)', () {
    test(
      'returns absent instead of reverting when movement refines all sleep to wake',
      () {
        final t0 = _utc(2026, 7, 16, 0, 0);
        const n = 4 * 3600;
        final ts = List<int>.generate(n, (i) => t0 + i);
        // Continuous >10-deg movement every 10s throughout the 4h window
        final accel = <ana.AccelSample>[];
        for (var i = 0; i < n; i++) {
          final deg = ((i ~/ 10) % 2 == 0) ? 90.0 : 70.0;
          final rad = deg * math.pi / 180.0;
          accel.add(
            ana.AccelSample(
              (t0 + i) * 1000.0,
              math.cos(rad),
              0.0,
              math.sin(rad),
              valid: true,
            ),
          );
        }
        final baseSeg = ana.SleepSegmentation(
          window: ana.SleepWindow(
            onsetIdx: 0,
            offsetIdx: n,
            onsetMs: t0 * 1000.0,
            offsetMs: (t0 + n) * 1000.0,
            immobile: List<bool>.filled(n, true),
            zAngleDeg: List<double>.filled(n, 90.0),
            sptSec: n,
          ),
          stages: List<ana.SleepStage>.filled(n, ana.SleepStage.nrem),
          stages4: List<String>.filled(n, 'light'),
          tstSec: n,
          wasoSec: 0,
          inBedSec: n,
          unobservedSec: 0,
          efficiencyPct: 100.0,
          nremSec: n,
          lightSec: n,
          deepSec: 0,
          remSec: 0,
          wakeSec: 0,
          sustainedAwakenings: 0,
          longestSleepRunSec: n,
          confidence: 0.6,
        );
        final refined = refineSleepStagesWaso(baseSeg, tsSec: ts, accel: accel);
        expect(refined.present, isFalse);
      },
    );
  });
}
