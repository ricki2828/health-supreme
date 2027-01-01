// A still night with a raised heart rate (illness, a hot room) is still a
// night. Every figure here is made up.

import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:openstrap_edge/compute/substrate.dart';
import 'package:openstrap_edge/compute/whoop_parity.dart';

int _at(int d, int h) => DateTime(2025, 6, d, h).millisecondsSinceEpoch ~/ 1000;

/// Noon to the next evening, in bed 01:00-08:00, turning over every 40 min.
Substrate _build(double nightHr, double dayHr) {
  final r = math.Random(7);
  final start = _at(15, 12),
      end = _at(16, 20),
      bed = _at(16, 1),
      wake = _at(16, 8);
  final ts = <int>[], hr = <int>[];
  final ax = <double>[], ay = <double>[], az = <double>[];
  var pose = 0.0;
  for (var t = start; t < end; t++) {
    final asleep = t >= bed && t < wake;
    ts.add(t);
    final wave = 3 * math.sin((t - bed) / 5400 * 2 * math.pi);
    hr.add(
      ((asleep ? nightHr + wave : dayHr + 2 * wave) + r.nextInt(5) - 2).round(),
    );
    if (asleep) {
      if ((t - bed) % 2400 == 0) pose += 0.5;
      ax.add(math.sin(pose) + r.nextDouble() * .004);
      az.add(math.cos(pose) + r.nextDouble() * .004);
    } else {
      final a = (t % 9) * 10.0 * math.pi / 180;
      ax.add(math.cos(a));
      az.add(math.sin(a));
    }
    ay.add(0);
  }
  final z = List<int>.filled(ts.length, 0);
  return Substrate(
    tsSec: ts,
    hr: hr,
    rrTsMs: const [],
    rrMs: const [],
    ax: ax,
    ay: ay,
    az: az,
    spo2Red: z,
    spo2Ir: z,
    skinTemp: z,
    skinContact: z,
  );
}

const _usual = ana.SleepUserProfile(
  nights: 28,
  hrFloorP5: 47,
  hrFloorP25: 50,
  hrSleepMedian: 53,
  hrArousal: 60,
);

PhysioDay _night(double nightHr, {SleepWindowOverride? override}) =>
    calendarDays(
      _build(nightHr, 100),
      override: override,
    ).firstWhere((d) => d.date == '2025-06-16');

void main() {
  tearDown(() => ana.cardioUserProfile = null);

  for (final nightHr in [66.0, 70.0, 75.0, 90.0]) {
    test(
      'a still night at $nightHr bpm is not scored awake by the usual profile',
      () {
        ana.cardioUserProfile = null;
        final alone = _night(nightHr).sleep.tstSec!;
        ana.cardioUserProfile = _usual;
        final day = _night(nightHr);
        expect(alone, greaterThan(6 * 3600));
        expect(day.sleepSource, 'auto');
        expect(day.sleep.tstSec, alone);
        expect(ana.cardioUserProfile, same(_usual), reason: 'restored');
      },
    );
  }

  test('a window the user set gets the same treatment', () {
    ana.cardioUserProfile = _usual;
    final day = _night(
      75,
      override: SleepWindowOverride(
        dayId: '2025-06-16',
        onsetSec: _at(16, 1),
        offsetSec: _at(16, 8),
        source: 'manual',
      ),
    );
    expect(day.sleep.tstSec, greaterThan(6 * 3600));
  });

  test('the window the user set is the one judged', () {
    final sub = _build(75, 100);
    ana.SleepUserProfile over(int from, int to) => profileForNight(
      const ana.SleepUserProfile(nights: 28, hrArousal: 90),
      sub.accelSamples(),
      sub.hr1hz(),
      window: (onsetSec: from, offsetSec: to),
    );
    expect(over(_at(16, 1), _at(16, 8)).hrArousal, 90);
    expect(over(_at(16, 10), _at(16, 15)).hrArousal, isNull);
  });

  test('four hours with minutes of sleep are not published as a night', () {
    const n = 4 * 3600;
    final start = _at(16, 1);
    final stages = [for (var i = 0; i < n; i++) i < 600 ? 'light' : 'wake'];
    final night = refineSleepStagesWaso(
      ana.SleepSegmentation(
        window: ana.SleepWindow(
          onsetIdx: 0,
          offsetIdx: n,
          onsetMs: start * 1000.0,
          offsetMs: (start + n) * 1000.0,
          immobile: const [],
          zAngleDeg: const [],
          sptSec: n,
        ),
        stages: const [],
        stages4: stages,
        tstSec: 600,
        wasoSec: 0,
        inBedSec: n,
        unobservedSec: 0,
        efficiencyPct: 100 * 600 / n,
        nremSec: 600,
        lightSec: 600,
        deepSec: 0,
        remSec: 0,
        wakeSec: n - 600,
        sustainedAwakenings: 0,
        longestSleepRunSec: 600,
        confidence: .5,
      ),
      tsSec: [for (var i = 0; i < n; i++) start + i],
      accel: [
        for (var i = 0; i < n; i++)
          ana.AccelSample((start + i) * 1000.0, 0, 0, 1),
      ],
    );
    expect(night.present, isFalse);
    expect(night.absenceReason, 'wake_dominated_window');
  });

  test('a night with few heart-rate readings keeps the whole profile', () {
    final sub = _build(75, 100);
    final hr = sub.hr1hz();
    for (var i = 0; i < hr.length; i++) {
      if (i % 3 != 0) hr[i] = 0;
    }
    expect(profileForNight(_usual, sub.accelSamples(), hr), same(_usual));
  });

  test('a usual night keeps the whole profile', () {
    final sub = _build(53, 100);
    expect(
      profileForNight(_usual, sub.accelSamples(), sub.hr1hz()),
      same(_usual),
    );
  });

  test('a raised night drops only the heart-rate fields', () {
    final sub = _build(75, 100);
    const full = ana.SleepUserProfile(
      nights: 28,
      hrArousal: 60,
      hrSleepMedian: 53,
      rmssdMed: 40,
      enmoMoveCut: .1,
    );
    final p = profileForNight(full, sub.accelSamples(), sub.hr1hz());
    expect([
      p.hrArousal,
      p.hrSleepMedian,
      p.hrFloorP5,
      p.hrFloorP25,
    ], everyElement(isNull));
    expect([p.nights, p.rmssdMed, p.enmoMoveCut], [28, 40, .1]);
  });
}
