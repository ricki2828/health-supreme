// Unit and integration tests for the recalibrated 0–21 strain scale.
// All data is synthetic and invented.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:openstrap_edge/compute/crossday_pipeline.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show DerivationEngine, kAlgoVersion;
import 'package:openstrap_edge/compute/manual_session.dart';
import 'package:openstrap_edge/compute/onehz_pipeline.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/compute/step_cadence.dart';
import 'package:openstrap_edge/compute/strain_scale.dart';
import 'package:openstrap_edge/compute/substrate.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart' show coachToday;
import 'package:openstrap_edge/data/series_codec.dart';
import 'package:openstrap_edge/hs/readiness_brief.dart' show hsBriefStrainRange;
import 'package:openstrap_edge/hs/recovery_kinetics.dart' show kHardStrain;
import 'package:openstrap_edge/state/workout_controller.dart'
    show LiveWorkoutState;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Fixed epoch second on a minute boundary (synthetic).
const int _t0 = 1893456000;

Substrate _sub(List<(int, int)> bouts) {
  final ts = <int>[], hr = <int>[];
  final ax = <double>[], ay = <double>[], az = <double>[];
  var i = 0;
  for (final (mins, bpm) in bouts) {
    for (var s = 0; s < mins * 60; s++, i++) {
      ts.add(_t0 + i);
      hr.add(bpm);
      ax.add(0.01 * ((i % 7) - 3));
      ay.add(0.01 * ((i % 5) - 2));
      az.add(1.0);
    }
  }
  final n = ts.length;
  return Substrate(
    tsSec: ts,
    hr: hr,
    rrTsMs: const [],
    rrMs: const [],
    ax: ax,
    ay: ay,
    az: az,
    spo2Red: List<int>.filled(n, 0),
    spo2Ir: List<int>.filled(n, 0),
    skinTemp: List<int>.filled(n, 0),
    skinContact: List<int>.filled(n, 0),
    deviceFamily: 'gen4',
  );
}

List<Map<String, dynamic>> _crossDaySynthDays(
  int n, {
  double? todayStrain,
  double todayReadiness = 72.0,
}) {
  final days = <Map<String, dynamic>>[];
  var dt = DateTime(2030, 1, 7); // Monday
  for (var i = 0; i < n; i++) {
    final date =
        '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    final isLast = i == n - 1;
    final wobble = (i % 5) - 2;
    final onsetSec = 23 * 3600;
    final wakeSec = 31 * 3600;
    days.add({
      'date': date,
      'rhr': 56.0 + wobble,
      'rmssd': 48.0 + wobble * 1.5,
      'readiness': isLast ? todayReadiness : 70.0 + wobble * 2.0,
      'resp_rate': 14.0,
      'skin_temp_z': wobble * 0.2,
      'skin_temp_adc': 3000.0 + wobble * 5.0,
      'trimp': 90.0 + (i % 5) * 10.0,
      'onset_sec': onsetSec,
      'wake_sec': wakeSec,
      'tst_min': 450,
      'hypnogram': [
        {'start': onsetSec, 'end': wakeSec, 'stage': 'nrem'},
      ],
      if (isLast) 'is_today': true,
      if (isLast && todayStrain != null) 'strain': todayStrain,
    });
    dt = dt.add(const Duration(days: 1));
  }
  return days;
}

void main() {
  group('Banister minute load parity with openstrap_analytics', () {
    test('minuteStrainLoad matches ana.banisterTrimp for male and female', () {
      const rhr = 55.0;
      const maxHr = 185.0;
      const hrs = <double>[55, 70, 99.2, 115, 145, 175, 190];
      for (final female in const [false, true]) {
        final expected = ana.banisterTrimp(
          hrs,
          restingHr: rhr,
          maxHr: maxHr,
          sex: female ? ana.Sex.female : ana.Sex.male,
        );
        expect(expected.present, isTrue);
        var ours = 0.0;
        for (final hr in hrs) {
          final x = ((hr - rhr) / (maxHr - rhr)).clamp(0.0, 1.0);
          ours += minuteStrainLoad(x, female: female);
        }
        expect(ours, closeTo(expected.value!, 1e-9));
      }
    });
  });

  group('walking cadence active rule and quiet netting', () {
    const rhr = 55.0;
    const maxHr = 185.0; // reserve = 130
    // 34 % reserve = 55 + 0.34 * 130 = 99.2 bpm (below 40 % HRR).
    const walkHr = rhr + 0.34 * (maxHr - rhr);
    // Calm waking minutes at 5 % reserve (below quiet level 0.15).
    const calmHr = rhr + 0.05 * (maxHr - rhr);
    const quiet = 0.15;

    test(
      'walk of 100 min at 34 % reserve with cadence 100 inside a calm day '
      'scores the same as the walk alone',
      () {
        final walkOnly = strainScoreFromSeries(
          List<double>.filled(100, walkHr),
          restingHr: rhr,
          maxHr: maxHr,
          quietHrr: quiet,
          female: false,
          cadenceSpmPerMin: List<double?>.filled(100, 100.0),
        );
        final walkInCalmDay = strainScoreFromSeries(
          [
            ...List<double>.filled(300, calmHr),
            ...List<double>.filled(100, walkHr),
            ...List<double>.filled(300, calmHr),
          ],
          restingHr: rhr,
          maxHr: maxHr,
          quietHrr: quiet,
          female: false,
          cadenceSpmPerMin: [
            ...List<double?>.filled(300, null),
            ...List<double?>.filled(100, 100.0),
            ...List<double?>.filled(300, null),
          ],
        );

        expect(walkOnly, isNotNull);
        expect(walkOnly!, greaterThan(5.0));
        expect(walkInCalmDay, closeTo(walkOnly, 1e-12));
      },
    );

    test('the same walk without cadence follows the old netting', () {
      final withoutCadence = strainScoreFromSeries(
        [
          ...List<double>.filled(300, calmHr),
          ...List<double>.filled(100, walkHr),
          ...List<double>.filled(300, calmHr),
        ],
        restingHr: rhr,
        maxHr: maxHr,
        quietHrr: quiet,
        female: false,
      );
      // 600 calm minutes at 0.05 HRR deeply outweigh 100 minutes at 0.34 HRR
      // against quiet 0.15, netting below 0 -> floored at 0.0.
      expect(withoutCadence, 0.0);

      // Cadence just below 60 spm (59.9) also follows the calm netting.
      final belowGate = strainScoreFromSeries(
        [
          ...List<double>.filled(300, calmHr),
          ...List<double>.filled(100, walkHr),
          ...List<double>.filled(300, calmHr),
        ],
        restingHr: rhr,
        maxHr: maxHr,
        quietHrr: quiet,
        female: false,
        cadenceSpmPerMin: [
          ...List<double?>.filled(300, null),
          ...List<double?>.filled(100, 59.9),
          ...List<double?>.filled(300, null),
        ],
      );
      expect(belowGate, 0.0);
    });

    test('a still day stays 0', () {
      final still = strainScoreFromSeries(
        List<double>.filled(900, calmHr),
        restingHr: rhr,
        maxHr: maxHr,
        quietHrr: quiet,
        female: false,
      );
      expect(still, 0.0);

      // Exact quiet-level HR all day also stays 0.
      final atQuiet = strainScoreFromSeries(
        List<double>.filled(900, rhr + quiet * (maxHr - rhr)),
        restingHr: rhr,
        maxHr: maxHr,
        quietHrr: quiet,
        female: false,
      );
      expect(atQuiet, 0.0);
    });

    test('end-to-end walk with stepSpans matches walk alone in engine and '
        'pipeline, and curve ends on headline', () {
      // Age 32 -> Tanaka HRmax = 208 - 0.7 * 32 = 185.6; RHR 55 -> reserve 130.6.
      // 34 % reserve = 99.4 -> 99 bpm (0.3369 HRR, below 0.40).
      const profile = Profile(
        ageYears: 32,
        sex: 'm',
        weightKg: 74,
        heightCm: 178,
      );
      final walkOnlySub = _sub(const [(100, 99)]);
      final walkDaySub = _sub(const [(300, 62), (100, 99), (300, 62)]);
      final walkOnlySpans = [
        [_t0, _t0 + 100 * 60, 10000], // 100 spm for 100 min
      ];
      final walkDaySpans = [
        [_t0 + 300 * 60, _t0 + 400 * 60, 10000], // 100 spm during the walk
      ];

      double? engineScore(Substrate s, List<List<int>> spans) {
        final scalars = <String, dynamic>{};
        DerivationEngine.applyDayActivity(
          bundle: <String, dynamic>{},
          scalars: scalars,
          daySub: s,
          profile: profile,
          sleepOnsetSec: 0,
          sleepOffsetSec: 0,
          dayStartSec: s.tsSec.first,
          dayCalendarEndSec: s.tsSec.last + 1,
          dataNowSec: s.tsSec.last + 1,
          restingHr: 55,
          stepSpans: spans,
          quietHrrHistory: List<double>.filled(7, 0.15),
        );
        return (scalars['strain'] as num?)?.toDouble();
      }

      final alone = engineScore(walkOnlySub, walkOnlySpans);
      final inDay = engineScore(walkDaySub, walkDaySpans);
      final noSteps = engineScore(walkDaySub, const []);

      expect(alone, isNotNull);
      expect(alone!, greaterThan(5.0));
      expect(inDay, closeTo(alone, 1e-12));
      expect(noSteps, 0.0);

      // Pure pipeline headline and curve end on the exact engine headline.
      final bundle = deriveDayBundle(
        DayBundleInput(
          date: '2030-02-01',
          dayTsSec: walkDaySub.tsSec,
          dayHr: walkDaySub.hr,
          stepSpans: walkDaySpans,
          sleepTsSec: const [],
          sleepHr: const [],
          sleepRrTsMs: const [],
          sleepRrMs: const [],
          sleepSkinTemp: const [],
          sleepJson: const {},
          hypnoStages: const [],
          sleepOnsetSec: 0,
          sleepOffsetSec: 0,
          profile: const {
            'age': 32,
            'sex': 'm',
            'weight_kg': 74,
            'height_cm': 178,
            'resting_hr': 55,
          },
          deviceFamily: 'gen4',
          quietHrrHistory: List<double>.filled(7, 0.15),
        ).toJson(),
      );
      final pipeStrain =
          ((bundle['scalars'] as Map)['strain'] as num).toDouble();
      final curve =
          ((bundle['series'] as Map)['strain_curve'] as List).cast<Map>();
      expect(pipeStrain, closeTo(inDay!, 1e-12));
      expect(curve, hasLength(700));
      expect((curve.last['v'] as num).toDouble(), closeTo(inDay, 0.01));
    });
  });

  group('curve ends on headline and abstention rules', () {
    test('strainCurveFromSeries ends on strainScoreFromSeries', () {
      const rhr = 54.0;
      const maxHr = 186.0;
      final hrs = [
        ...List<double>.filled(60, 62),
        ...List<double>.filled(40, 148),
        ...List<double>.filled(120, 66),
        ...List<double>.filled(50, 100),
        ...List<double>.filled(60, 60),
      ];
      final spms = [
        ...List<double?>.filled(220, null),
        ...List<double?>.filled(50, 95.0),
        ...List<double?>.filled(60, null),
      ];
      final headline = strainScoreFromSeries(
        hrs,
        restingHr: rhr,
        maxHr: maxHr,
        quietHrr: 0.14,
        female: true,
        cadenceSpmPerMin: spms,
      );
      final curve = strainCurveFromSeries(
        hrs,
        restingHr: rhr,
        maxHr: maxHr,
        quietHrr: 0.14,
        female: true,
        cadenceSpmPerMin: spms,
      );
      expect(headline, isNotNull);
      expect(curve, isNotNull);
      expect(curve!.length, hrs.length);
      expect(curve.last, closeTo(headline!, 1e-12));
      // Active run load banked by minute 100 never drops in calm minutes after.
      final afterRun = curve[99];
      for (var i = 100; i < curve.length; i++) {
        expect(curve[i], greaterThanOrEqualTo(afterRun - 1e-12));
      }
    });

    test('abstains (null, never 0) when any required anchor or minute is missing',
        () {
      const hrs = <double>[130, 140, 150];
      expect(
        strainScoreFromSeries(
          const [],
          restingHr: 55,
          maxHr: 185,
          quietHrr: 0.15,
          female: false,
        ),
        isNull,
      );
      expect(
        strainScoreFromSeries(
          const [0, -10, double.nan],
          restingHr: 55,
          maxHr: 185,
          quietHrr: 0.15,
          female: false,
        ),
        isNull,
      );
      expect(
        strainScoreFromSeries(
          hrs,
          restingHr: null,
          maxHr: 185,
          quietHrr: 0.15,
          female: false,
        ),
        isNull,
      );
      expect(
        strainScoreFromSeries(
          hrs,
          restingHr: 55,
          maxHr: null,
          quietHrr: 0.15,
          female: false,
        ),
        isNull,
      );
      expect(
        strainScoreFromSeries(
          hrs,
          restingHr: 55,
          maxHr: 185,
          quietHrr: null,
          female: false,
        ),
        isNull,
      );
      expect(
        strainScoreFromSeries(
          hrs,
          restingHr: 185,
          maxHr: 185,
          quietHrr: 0.15,
          female: false,
        ),
        isNull,
      );
      // Zero or negative resting HR must abstain rather than fabricate a reserve.
      expect(
        strainScoreFromSeries(
          hrs,
          restingHr: 0.0,
          maxHr: 185,
          quietHrr: 0.15,
          female: false,
        ),
        isNull,
      );
      expect(
        strainScoreFromSeries(
          hrs,
          restingHr: -10.0,
          maxHr: 185,
          quietHrr: 0.15,
          female: false,
        ),
        isNull,
      );
      expect(
        strainCurveFromSeries(
          hrs,
          restingHr: 0.0,
          maxHr: 185,
          quietHrr: 0.15,
          female: false,
        ),
        isNull,
      );
      // quietHrr above the exercise floor (0.40) or non-positive must abstain;
      // exactly 0.40 is accepted (matching openstrap_analytics maxQuietHrr).
      expect(
        strainScoreFromSeries(
          hrs,
          restingHr: 55,
          maxHr: 185,
          quietHrr: kStrainActiveHrr,
          female: false,
        ),
        isNotNull,
      );
      expect(
        strainScoreFromSeries(
          hrs,
          restingHr: 55,
          maxHr: 185,
          quietHrr: 0.45,
          female: false,
        ),
        isNull,
      );
      expect(
        strainScoreFromSeries(
          hrs,
          restingHr: 55,
          maxHr: 185,
          quietHrr: 0.0,
          female: false,
        ),
        isNull,
      );
      expect(
        strainCurveFromSeries(
          hrs,
          restingHr: 55,
          maxHr: 185,
          quietHrr: kStrainActiveHrr,
          female: false,
        ),
        isNotNull,
      );
      expect(
        strainCurveFromSeries(
          hrs,
          restingHr: 55,
          maxHr: 185,
          quietHrr: 0.45,
          female: false,
        ),
        isNull,
      );
      expect(
        strainCurveFromSeries(
          hrs,
          restingHr: 55,
          maxHr: 185,
          quietHrr: null,
          female: false,
        ),
        isNull,
      );
    });
  });

  group('day never below its hardest session', () {
    test('headline and curve both floor at the hardest finished session', () {
      const profile = Profile(
        ageYears: 32,
        sex: 'm',
        weightKg: 74,
        heightCm: 178,
      );
      final daySub = _sub(const [(120, 62)]);
      // A walking session with cadence 100 at 99 bpm (34 % reserve).
      final walkTs = [for (var s = 0; s < 60 * 60; s++) _t0 + 1800 + s];
      final walkBpm = List<int>.filled(walkTs.length, 99);
      final sessionStats = computeManualSessionStats(
        hrTs: walkTs,
        hrBpm: walkBpm,
        profile: profile,
        hrMax: 185.6,
        restingHr: 55,
        quietHrr: 0.15,
        stepSpans: [
          [_t0 + 1800, _t0 + 5400, 6000], // 100 spm
        ],
      );
      expect(sessionStats.strain, isNotNull);
      expect(sessionStats.strain!, greaterThan(5.0));

      final scalars = <String, dynamic>{};
      final sessions = [
        {
          'status': 'done',
          'private': 0,
          'strain': sessionStats.strain,
          'end_ts': _t0 + 5400,
        },
        // Private and live sessions must NOT lift the day.
        {
          'status': 'done',
          'private': 1,
          'strain': 19.5,
          'end_ts': _t0 + 5400,
        },
        {
          'status': 'live',
          'private': 0,
          'strain': 20.0,
          'end_ts': _t0 + 5400,
        },
      ];
      DerivationEngine.applyDayActivity(
        bundle: <String, dynamic>{},
        scalars: scalars,
        daySub: daySub,
        profile: profile,
        sleepOnsetSec: 0,
        sleepOffsetSec: 0,
        dayStartSec: daySub.tsSec.first,
        dayCalendarEndSec: daySub.tsSec.last + 1,
        dataNowSec: daySub.tsSec.last + 1,
        restingHr: 55,
        sessions: sessions,
        quietHrrHistory: List<double>.filled(7, 0.15),
      );
      expect(
        (scalars['strain'] as num).toDouble(),
        closeTo(sessionStats.strain!, 1e-12),
      );

      final rawCurve = [
        for (var m = 0; m < 120; m++) {'t': _t0 + m * 60, 'v': 0.0},
      ];
      final floored = DerivationEngine.strainCurveFlooredAtSessions(
        rawCurve,
        sessions,
      );
      expect(
        (floored.last['v'] as num).toDouble(),
        closeTo(sessionStats.strain!, 1e-12),
      );
    });
  });

  group('old-to-new mapping properties', () {
    test('monotone, 0 to 0, never above 21, exact inverse round-trip', () {
      expect(oldStrainToNew(0.0), 0.0);
      expect(oldStrainToNew(-3.0), 0.0);
      expect(oldStrainToNew(21.0), 21.0);
      expect(oldStrainToNew(25.0), 21.0);
      expect(mapOldStrainToNew(null), isNull);
      expect(mapOldStrainToNew(double.nan), isNull);
      expect(mapOldStrainToNew(double.infinity), isNull);

      var prev = -1.0;
      for (var i = 0; i <= 210; i++) {
        final old = i / 10.0;
        final mapped = oldStrainToNew(old);
        expect(mapped, greaterThan(prev));
        expect(mapped, inInclusiveRange(0.0, 21.0));
        expect(newStrainToOld(mapped), closeTo(old, 1e-9));
        prev = mapped;
      }

      // Formula check at a midpoint (old = 14):
      final net14 = (400.0 / 14.0) * (math.pow(15.0, 14.0 / 21.0) - 1.0);
      final expected14 =
          21.0 * math.log(1.0 + net14 / 4.0) / math.log(101.0);
      expect(oldStrainToNew(14.0), closeTo(expected14, 1e-12));
      expect(kHardStrain, closeTo(expected14, 1e-12));
    });
  });

  group('cross-day target and sleep need', () {
    test('target and today\'s strain are on one scale', () {
      final days = _crossDaySynthDays(30, todayReadiness: 78.0);
      final bundle = buildCrossDayBundle(days, const {});
      final sc = bundle['strain_coach'] as Map;
      final v = sc['value'] as Map;
      final lo = (v['target_min'] as num).toDouble();
      final hi = (v['target_max'] as num).toDouble();

      // Compare directly against analytics' old-scale target mapped through
      // oldStrainToNew.
      final load = (bundle['load'] as Map)['value'] as Map?;
      final oldTarget = ana.strainTarget(
        recovery0to100: 78.0,
        ctl: (load?['ctl'] as num?)?.toDouble(),
        atl: (load?['atl'] as num?)?.toDouble(),
        tsb: (load?['tsb'] as num?)?.toDouble(),
      );
      expect(oldTarget.present, isTrue);
      final oldVal =
          (oldTarget.toJson((v) => v.toJson())['value'] as Map);
      final oldMin = (oldVal['target_min'] as num).toDouble();
      final oldMax = (oldVal['target_max'] as num).toDouble();
      expect(lo, closeTo(oldStrainToNew(oldMin), 1e-9));
      expect(hi, closeTo(oldStrainToNew(oldMax), 1e-9));
      expect(lo, greaterThan(oldMin));
      expect(hi, lessThanOrEqualTo(21.0));
      expect(lo, lessThanOrEqualTo(hi));

      // Downstream target bridges preserve the new-scale range.
      final bridged = coachToday(bundle)?['strain_target'] as Map?;
      expect((bridged?['low'] as num).toDouble(), closeTo(lo, 1e-9));
      expect((bridged?['high'] as num).toDouble(), closeTo(hi, 1e-9));
      final brief = hsBriefStrainRange(sc);
      expect(brief?.lo, closeTo(lo, 1e-9));
      expect(brief?.hi, closeTo(hi, 1e-9));
    });

    test('sleep need bonus is unchanged across the scale change', () {
      for (final oldStrain in const [0.0, 5.0, 10.0, 14.0, 18.0, 21.0]) {
        final newStrain = oldStrainToNew(oldStrain);
        final bundle = buildCrossDayBundle(
          _crossDaySynthDays(30, todayStrain: newStrain),
          const {},
        );
        final sleepCoach = bundle['sleep_coach'] as Map<String, dynamic>;
        final needSec =
            (((sleepCoach['need'] as Map)['value'] as Map)['need_sec'] as num)
                .toDouble();
        final bonusMin = sleepCoach['strain_bonus_min'] as int?;

        // Reference: analytics' sleepNeed evaluated on the OLD-scale figure.
        final ref = ana.sleepNeed(
          baselineNeedSec: 450.0 * 60.0,
          sleepDebtSec: 0.0,
          dayStrain: oldStrain,
          napCreditSec: 0.0,
        );
        final refZero = ana.sleepNeed(
          baselineNeedSec: 450.0 * 60.0,
          sleepDebtSec: 0.0,
          dayStrain: 0.0,
          napCreditSec: 0.0,
        );
        expect(ref.present, isTrue);
        expect(needSec, closeTo(ref.value!.needSec, 1e-6),
            reason: 'old=$oldStrain new=$newStrain');
        expect(
          bonusMin,
          ((ref.value!.needSec - refZero.value!.needSec) / 60).round(),
        );
      }

      // Absent strain still yields null strain_bonus_min (never 0).
      final absent = buildCrossDayBundle(_crossDaySynthDays(30), const {});
      expect(
        (absent['sleep_coach'] as Map)['strain_bonus_min'],
        isNull,
      );
    });
  });

  group('backfill idempotence and WHOOP import preservation', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      LocalDb.dbName = 'openstrap_strain_scale_test.db';
      final dir = await databaseFactory.getDatabasesPath();
      await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    });

    tearDownAll(() async {
      await LocalDb.close();
      final dir = await databaseFactory.getDatabasesPath();
      await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    });

    Future<double?> seriesStrain(String day) async {
      for (final r in await LocalDb.metricSeries('strain')) {
        if (r['date'] == day) return (r['value'] as num?)?.toDouble();
      }
      return null;
    }

    test('backfill twice = once, and WHOOP imported days stay unchanged',
        () async {
      // Old band day without raw data (v144 -> mapped once).
      const oldBandDay = '2030-01-05';
      const oldBandStrain = 10.0;
      await LocalDb.putDayResult(
        dayId: oldBandDay,
        algoVersion: kAlgoVersion - 1,
        payloadJson: jsonEncode({
          'date': oldBandDay,
          'scalars': {'strain': oldBandStrain},
          'clinical': {
            'strain': {'value': oldBandStrain, 'confidence': 0.6},
          },
          'series': {
            'strain_curve': [
              {'t': 1893801600, 'v': 4.0},
              {'t': 1893805200, 'v': oldBandStrain},
            ],
          },
        }),
        windowJson: '{}',
        finalized: true,
        source: 'band',
        series: {'strain': oldBandStrain},
      );

      // Imported WHOOP day on the same era — must NEVER be rescaled.
      const whoopDay = '2030-01-06';
      const whoopStrain = 11.4;
      await LocalDb.putDayResult(
        dayId: whoopDay,
        algoVersion: kAlgoVersion - 1,
        payloadJson: jsonEncode({
          'date': whoopDay,
          'imported': true,
          'source': 'whoop_export',
          'scalars': {'strain': whoopStrain},
          'clinical': {
            'strain': {'value': whoopStrain, 'confidence': 0.7},
          },
        }),
        windowJson: '{}',
        finalized: true,
        source: 'whoop_export',
        series: {'strain': whoopStrain},
      );

      // Simulate a pre-v2 database by dropping sessions.strain_scale_v and reopening.
      final db = await LocalDb.instance;
      await db.execute('DROP VIEW IF EXISTS v_sessions');
      await db.execute('ALTER TABLE sessions DROP COLUMN strain_scale_v');
      await LocalDb.close();
      await LocalDb.instance;

      final expectedMapped = oldStrainToNew(oldBandStrain);
      expect(await seriesStrain(oldBandDay), closeTo(expectedMapped, 1e-9));
      final mappedRow = await LocalDb.dayResult(oldBandDay);
      // algo_version is NOT raised so days with raw data still re-derive later.
      expect((mappedRow!['algo_version'] as num).toInt(), kAlgoVersion - 1);
      final mappedPayload =
          SeriesCodec.decodePayloadJson(mappedRow['payload_json'])!;
      expect(mappedPayload.containsKey('strain_scale_v'), isFalse);
      expect(
        ((mappedPayload['scalars'] as Map)['strain'] as num).toDouble(),
        closeTo(expectedMapped, 1e-9),
      );
      expect(
        (((mappedPayload['clinical'] as Map)['strain'] as Map)['value'] as num)
            .toDouble(),
        closeTo(expectedMapped, 1e-9),
      );
      final mappedCurve =
          ((mappedPayload['series'] as Map)['strain_curve'] as List).cast<Map>();
      expect(
        (mappedCurve.last['v'] as num).toDouble(),
        closeTo(expectedMapped, 0.01),
      );

      // WHOOP day is completely untouched.
      expect(await seriesStrain(whoopDay), closeTo(whoopStrain, 1e-9));
      final whoopRow = await LocalDb.dayResult(whoopDay);
      expect((whoopRow!['algo_version'] as num).toInt(), kAlgoVersion - 1);
      final whoopPayload =
          jsonDecode(whoopRow['payload_json'] as String) as Map;
      expect(whoopPayload['imported'], isTrue);
      expect(whoopPayload['source'], 'whoop_export');
      expect(
        ((whoopPayload['scalars'] as Map)['strain'] as num).toDouble(),
        closeTo(whoopStrain, 1e-9),
      );

      // Reopen a second time: column is present so nothing changes.
      await LocalDb.close();
      await LocalDb.instance;
      expect(await seriesStrain(oldBandDay), closeTo(expectedMapped, 1e-9));
      expect(await seriesStrain(whoopDay), closeTo(whoopStrain, 1e-9));
    });
  });

  group('D7 — live strain gauge uses live walking cadence', () {
    test('walking workout below 40% HRR with >= 60 spm accrues live strain', () {
      const profile = Profile(ageYears: 32, sex: 'm', weightKg: 75, heightCm: 178);
      final walk = LiveWorkoutState(
        startTime: DateTime(2030, 5, 1, 9, 0),
        targetKcal: 300,
        type: 'walking',
        profile: profile,
        hrMax: 185.0,
        restingHr: 55.0,
        quietHrr: 0.35, // 34% HRR walk sits below quietHrr
      );
      final still = LiveWorkoutState(
        startTime: DateTime(2030, 5, 1, 9, 0),
        targetKcal: 300,
        type: 'walking',
        profile: profile,
        hrMax: 185.0,
        restingHr: 55.0,
        quietHrr: 0.35,
      );

      // 30 minutes at 99 bpm (34% HRR < 40% and < 35% quiet).
      for (var m = 0; m < 30; m++) {
        walk.elapsed = Duration(minutes: m, seconds: 30);
        walk.accrueHr(99);
        walk.elapsed = Duration(minutes: m + 1);
        walk.recordMinuteCadence(100); // 100 spm >= 60 spm

        still.elapsed = Duration(minutes: m, seconds: 30);
        still.accrueHr(99);
      }

      final expected = strainScoreFromSeries(
        List<double>.filled(30, 99.0),
        restingHr: 55.0,
        maxHr: 185.0,
        quietHrr: 0.35,
        female: false,
        cadenceSpmPerMin: List<double?>.filled(30, 100.0),
      )!;
      expect(walk.strain, isNotNull);
      expect(walk.strain!, closeTo(expected, 1e-9));
      expect(walk.strain!, greaterThan(2.0));
      // Without cadence, the same sub-quiet HR stays netted to 0.0.
      expect(still.strain, 0.0);
    });
  });

  group('cadenceSpmForMinutes integration', () {
    test('credited span at 100 spm flags minute active, 50 spm does not', () {
      final keys = [_t0 ~/ 60, (_t0 ~/ 60) + 1];
      final spans = [
        [_t0, _t0 + 60, 100], // 100 spm in minute 0
        [_t0 + 60, _t0 + 120, 50], // 50 spm in minute 1
      ];
      final spms = cadenceSpmForMinutes(keys, spans);
      expect(spms, [100.0, 50.0]);
      final s = strainScoreFromSeries(
        const [99.2, 99.2],
        restingHr: 55,
        maxHr: 185,
        quietHrr: 0.35,
        female: false,
        cadenceSpmPerMin: spms,
      );
      // Minute 0 counts full load (cadence >= 60); minute 1 is below quiet
      // (0.34 < 0.35) so nets negative and floors at 0 without offsetting min 0.
      final min0Only = strainScoreFromSeries(
        const [99.2],
        restingHr: 55,
        maxHr: 185,
        quietHrr: 0.35,
        female: false,
        cadenceSpmPerMin: const [100.0],
      );
      expect(s, closeTo(min0Only!, 1e-12));
    });
  });

  group('lifting adds its minutes to the day', () {
    ({int start, int end}) at(int fromMin, int toMin) =>
        (start: _t0 + fromMin * 60, end: _t0 + toMin * 60);
    List<List<int>> spans(List<({int start, int end})> s,
            {int from = 0, int to = 1440}) =>
        [
          for (final x in liftSpans(s,
              fromSec: _t0 + from * 60, toSec: _t0 + to * 60))
            [(x[0] - _t0) ~/ 60, (x[1] - _t0) ~/ 60],
        ];

    test('loadFromStrain is the inverse of strainFromLoad', () {
      for (final l in [0.0, 0.5, 4.0, 40.0, 150.0, 399.0]) {
        expect(loadFromStrain(strainFromLoad(l)), closeTo(l, 1e-6));
      }
      expect(loadFromStrain(21.0), kStrainRefLoad);
      expect(loadFromStrain(-1.0), 0.0);
      expect(loadFromStrain(double.nan), 0.0);
    });

    test('short, forgotten, doubled and midnight sessions', () {
      expect(spans([at(60, 69)]), isEmpty, reason: 'under 10 minutes');
      expect(spans([at(60, 70)]), [
        [60, 70]
      ]);
      expect(spans([at(60, 400)]), [
        [60, 150]
      ], reason: 'the first 90 minutes');
      expect(spans([at(200, 240), at(60, 100), at(61, 101)]), [
        [60, 101],
        [200, 240]
      ], reason: 'two copies of one session count once');
      expect(spans([at(-20, 40)]), [
        [0, 40]
      ]);
      expect(spans([at(-20, 40)], from: -1440, to: 0), [
        [-20, 0]
      ], reason: 'each day gets its own part');
      expect(spans([at(-100, 40)]), isEmpty,
          reason: 'its 90 minutes were over before midnight');
    });

    test('strain rises with the minutes, never past 21, never from nothing',
        () {
      final lift = liftSpans([at(60, 100)], fromSec: _t0, toSec: _t0 + 86400);
      expect(strainWithLifting(null, lift), isNull);
      expect(strainWithLifting(6.0, const []), 6.0);
      expect(strainWithLifting(0.0, lift),
          closeTo(strainFromLoad(40 * kLiftLoadPerMinute), 1e-12));
      expect(
          strainWithLifting(9.0, lift),
          closeTo(
              strainFromLoad(loadFromStrain(9.0) + 40 * kLiftLoadPerMinute),
              1e-12));
      expect(strainWithLifting(20.99, lift), 21.0);
      expect(strainWithLifting(9.0, lift, untilSec: _t0 + 60 * 60), 9.0);
      expect(strainWithLifting(9.0, lift, untilSec: _t0 + 80 * 60),
          closeTo(strainFromLoad(loadFromStrain(9.0) + 20), 1e-12));
    });

    test('the day, its curve and its session floor agree', () {
      const profile =
          Profile(ageYears: 32, sex: 'm', weightKg: 74, heightCm: 178);
      final daySub = _sub(const [(120, 62)]);
      double? day(List<List<int>> lifts,
          {List<Map<String, dynamic>> sessions = const [], double? rhr = 55}) {
        final scalars = <String, dynamic>{};
        DerivationEngine.applyDayActivity(
          bundle: <String, dynamic>{},
          scalars: scalars,
          daySub: daySub,
          profile: profile,
          sleepOnsetSec: 0,
          sleepOffsetSec: 0,
          dayStartSec: daySub.tsSec.first,
          dayCalendarEndSec: daySub.tsSec.last + 1,
          dataNowSec: daySub.tsSec.last + 1,
          restingHr: rhr,
          sessions: sessions,
          lifts: lifts,
          quietHrrHistory: List<double>.filled(7, 0.15),
        );
        return (scalars['strain'] as num?)?.toDouble();
      }

      final lift = liftSpans([at(30, 70)], fromSec: _t0, toSec: _t0 + 86400);
      expect(day(const []), 0.0);
      final lifted = day(lift)!;
      expect(lifted, closeTo(strainFromLoad(40 * kLiftLoadPerMinute), 1e-9));
      expect(day(lift, rhr: null), isNull,
          reason: 'no heart-rate figure, no day');
      // The session's own figure is a floor, not added on top.
      expect(
          day(lift, sessions: [
            {'status': 'done', 'strain': 3.0, 'end_ts': _t0 + 4200},
          ]),
          lifted);

      final curve = [
        for (var m = 0; m < 120; m++) {'t': _t0 + m * 60, 'v': 0.0},
      ];
      final out = DerivationEngine.strainCurveWithLifting(curve, lift);
      expect(out[30]['v'], 0.0);
      expect(out[50]['v'], closeTo(strainFromLoad(20), 0.006));
      expect((out.last['v'] as num).toDouble(), closeTo(lifted, 0.006));
      for (var i = 1; i < out.length; i++) {
        expect(out[i]['v'] as num, greaterThanOrEqualTo(out[i - 1]['v'] as num));
      }
      expect(curve.every((p) => p['v'] == 0.0), isTrue);
      expect(DerivationEngine.strainCurveWithLifting(curve, const []), curve);
      expect(DerivationEngine.strainCurveWithLifting(const [], lift), isEmpty);
      // Lifting after the last heart rate: one more point, on the headline.
      final late =
          DerivationEngine.strainCurveWithLifting(curve.sublist(0, 40), lift);
      expect(late, hasLength(41));
      expect(late.last['t'], _t0 + 70 * 60);
      expect((late.last['v'] as num).toDouble(), closeTo(lifted, 0.006));
    });
  });
}
