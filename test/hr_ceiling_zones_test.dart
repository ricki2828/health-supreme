// TS-03 / TS-04 / TS-05 — the observed heart-rate ceiling and everything
// anchored on it, end to end.
//
// The chain each test walks:
//   compute  · `deriveDayBundle` bins the day's zones on the ceiling it was
//              handed and STAMPS which anchors it used (`zone_source`).
//   store    · `hr_ceiling_bpm` is a metric_series key, so "highest we've seen"
//              is a max over one small series rather than a bundle scan.
//   payload  · `getZones` serves the ceiling with its date + session, the edges
//              with the two numbers behind them, and the 28-day distribution.
//   screen   · gated: no measured anchors ⇒ NO distribution, not a caption.
//
// The gate is the point. A three-bar "you train too hard" built on 220−age is
// manufactured, so these tests assert the ABSENCE as hard as the presence.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show kAlgoVersion;
import 'package:openstrap_edge/compute/hr_max.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart'
    show kZonesWhy, zonesWhy;
import 'package:openstrap_edge/compute/manual_session.dart';
import 'package:openstrap_edge/compute/onehz_pipeline.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';

void main() {
  // ── one zone definition (Run's, 11-Dec-2026), and it says where its max came
  // from. Run's own vectors are in hr_zones_match_run_test.dart.
  group('trainingZones', () {
    final rhr28 = List<double>.filled(28, 50);

    test('nothing typed, no observed ceiling ⇒ 220 − age, and it says so', () {
      final z = trainingZones(age: 30, deviceFamily: 'gen4')!;
      expect(z.source, 'age');
      expect(z.maxHr, 190); // 220 − 30, as Run
      expect(z.zones.first.lower, closeTo(95, 0.01));
      expect(z.zones[1].lower, closeTo(114, 0.01));
      expect(zonesAreMeasured(z.source), isFalse);
    });

    test('an observed ceiling above the age line, inside the guard, is the max',
        () {
      final z = trainingZones(
        age: 30,
        deviceFamily: 'gen4',
        observedCeilingBpm: 196,
        restingHrHistory: rhr28,
      )!;
      // Resting history no longer switches the method by itself: % of max
      // stays the default, as in Run.
      expect(z.source, 'observed');
      expect(z.maxHr, 196);
      expect(z.zones.first.lower, closeTo(98, 0.01));
      expect(zonesAreMeasured(z.source), isTrue);
    });

    // The reported bug from TS-03 still holds: a ceiling the band happened to
    // see (166) never lowers anyone's max.
    test('an observed ceiling below the age line does not move the zones', () {
      final z = trainingZones(
        age: 25,
        deviceFamily: 'gen4',
        observedCeilingBpm: 166,
        restingHrHistory: rhr28,
      )!;
      expect(z.source, 'age');
      expect(z.maxHr, 195);
      expect(z.zones.last.lower, closeTo(175.5, 0.01));
      expect(z.zoneNumber(166), 4);
      expect(z.zoneNumber(148), 3);
    });

    test('an observed ceiling past Run\'s guard is not applied', () {
      // 190 + 10 = 200 is the most an untyped max takes without asking.
      final z = trainingZones(age: 30, observedCeilingBpm: 205)!;
      expect(z.source, 'age');
      expect(z.maxHr, 190);
    });

    test('no age and nothing typed ⇒ Run\'s 190, labelled as the default', () {
      final z = trainingZones(age: null, deviceFamily: 'gen4')!;
      expect(z.source, 'fallback');
      expect(z.maxHr, 190);
      expect(zonesAreMeasured(z.source), isFalse);
      // A measured ceiling above 190 stands on its own, inside the guard.
      expect(trainingZones(observedCeilingBpm: 196)?.source, 'observed');
    });

    test('the strap does not matter', () {
      expect(trainingZones(age: 30, deviceFamily: null)?.source, 'age');
    });
  });

  // ── manual zone override — wins outright, and only when well-formed ────────
  group('manual zone override', () {
    test('five ascending thresholds win outright, ignoring age and ceiling',
        () {
      final z = trainingZones(
        age: 30,
        deviceFamily: 'gen4',
        observedCeilingBpm: 196,
        restingHrHistory: List<double>.filled(28, 50),
        manualZoneLowerBpm: [100, 120, 140, 160, 180],
      )!;
      expect(z.source, 'custom');
      expect(z.zones.map((zone) => zone.lower), [100, 120, 140, 160, 180]);
      expect(z.zones[0].upper, 120);
      // Z5 is open-ended for classification (zoneNumber never consults its
      // upper edge) but still finite: every getZones()/session-summary
      // caller rounds it for display, and Infinity.round() throws.
      expect(z.zones.last.upper.isFinite, isTrue);
      expect(z.zones.last.upper.round(), isA<int>());
      expect(z.zoneNumber(190), 5);
      expect(z.zoneNumber(90), 0);
    });

    test("a manual top threshold above the hard ceiling still gets a real "
        "upper edge above it", () {
      final z = trainingZones(manualZoneLowerBpm: [180, 190, 200, 210, 225])!;
      expect(z.zones.last.upper, greaterThan(225));
      expect(z.zones.last.upper.isFinite, isTrue);
    });

    test('works with no age and no ceiling at all — the point of an override',
        () {
      final z = trainingZones(manualZoneLowerBpm: [90, 110, 130, 150, 170])!;
      expect(z.source, 'custom');
    });

    test('null override falls through to the computed set', () {
      final z = trainingZones(age: 30, deviceFamily: 'gen4')!;
      expect(z.source, 'age');
    });

    test('wrong length falls through rather than half-applying', () {
      final z = trainingZones(
        age: 30,
        deviceFamily: 'gen4',
        manualZoneLowerBpm: [100, 120, 140],
      )!;
      expect(z.source, 'age');
    });

    group('manualZoneBoundsFromProfile', () {
      test('reads five ascending bounds', () {
        expect(
          manualZoneBoundsFromProfile({
            'hr_zone_bounds': [100, 120, 140, 160, 180],
          }),
          [100, 120, 140, 160, 180],
        );
      });

      test('survives the Profile round trip the day derive goes through', () {
        // The engine hands the pipeline `Profile.fromMap(user).toMap()`, so a
        // key Profile drops never reaches the day's zone set.
        final m = Profile.fromMap({
          'age': 30,
          'hr_zone_bounds': [100, 120, 140, 160, 180],
        }).toMap();
        expect(manualZoneBoundsFromProfile(m), [100, 120, 140, 160, 180]);
      });

      test('null profile, missing key, or wrong length ⇒ null', () {
        expect(manualZoneBoundsFromProfile(null), isNull);
        expect(manualZoneBoundsFromProfile({}), isNull);
        expect(
          manualZoneBoundsFromProfile({
            'hr_zone_bounds': [100, 120, 140],
          }),
          isNull,
        );
      });

      test('not strictly ascending ⇒ null, not clamped or sorted', () {
        expect(
          manualZoneBoundsFromProfile({
            'hr_zone_bounds': [100, 120, 120, 160, 180],
          }),
          isNull,
        );
        expect(
          manualZoneBoundsFromProfile({
            'hr_zone_bounds': [180, 160, 140, 120, 100],
          }),
          isNull,
        );
      });

      test('non-numeric entry ⇒ null', () {
        expect(
          manualZoneBoundsFromProfile({
            'hr_zone_bounds': [100, 120, 'x', 160, 180],
          }),
          isNull,
        );
      });

      test('Z1 below the sensor-dropout floor ⇒ null, even if ascending', () {
        expect(
          manualZoneBoundsFromProfile({
            'hr_zone_bounds': [-50, -20, 0, 40, 80],
          }),
          isNull,
        );
        expect(
          manualZoneBoundsFromProfile({
            'hr_zone_bounds': [0, 1, 2, 3, 4],
          }),
          isNull,
        );
      });

      test('Z1 exactly at the floor still passes', () {
        expect(
          manualZoneBoundsFromProfile({
            'hr_zone_bounds': [kHrFloorBpm, 60, 90, 120, 150],
          }),
          [kHrFloorBpm, 60, 90, 120, 150],
        );
      });
    });
  });

  // ── TS-04 — the footnote a zone chart carries names the RIGHT anchors ─────
  //
  // The session summary hard-coded `kZonesWhy` while the day screen switched on
  // the stamp, so the same bands were described two ways and the card in the
  // report claimed the age estimate for edges that came off a measured ceiling.
  group('zonesWhy', () {
    test('names the measured ceiling when the set was measured', () {
      expect(zonesWhy('observed', 184), contains('184 bpm'));
      expect(zonesWhy('observed', 184), contains('measured, not estimated'));
      expect(zonesWhy('karvonen', 184), contains('184 bpm'));
      expect(zonesWhy('karvonen', 184), contains('Both measured on you'));
      // The estimate's sentence is the one thing a measured set must not say.
      expect(zonesWhy('observed', 184), isNot(kZonesWhy));
      expect(zonesWhy('karvonen', 184), isNot(kZonesWhy));
    });

    test('falls back to the estimate sentence, never to a "null bpm"', () {
      expect(zonesWhy('tanaka', 190.5), kZonesWhy);
      expect(zonesWhy(null, null), kZonesWhy);
      // A measured stamp with no ceiling to name has no measured sentence.
      expect(zonesWhy('observed', null), kZonesWhy);
      expect(zonesWhy('karvonen', null), isNot(contains('null')));
    });

    test('typed-in zones never claim an age or a ceiling', () {
      // trainingZones stamps manual sets with a placeholder maxHr of 220.
      expect(zonesWhy('manual', 220), isNot(kZonesWhy));
      expect(zonesWhy('manual', 220), contains('Set by you'));
      expect(zonesWhy('manual', null), contains('Set by you'));
      expect(zonesWhy('custom', 188), contains('Set by you'));
    });

    test("Run's sources say where the max came from", () {
      expect(zonesWhy('typed', 188), contains('188 bpm'));
      expect(zonesWhy('typed', 188), contains('you typed'));
      expect(zonesWhy('reserve', 188), contains('188 bpm'));
      expect(zonesWhy('fallback', 190), contains('no age'));
      // 220 − age is still an age estimate.
      expect(zonesWhy('age', 190), kZonesWhy);
    });
  });

  // ── one definition — a session's persisted split and its recomputed bands ──
  group('zoneMinutesFor', () {
    // 120 bpm for 120 minutes. On %HRmax off 187 that is Z2; on Karvonen off
    // 50/184 it is Z1. The persisted `zone_min` and the `zone_bands` the detail
    // screen recomputes both come off the SET, so they cannot land differently.
    final hr = List<int>.filled(120 * 60, 120);

    test(
      'the ceiling-only fallback is exactly the %HRmax bands it replaced',
      () {
        final fallback = zoneMinutesFor(hr, 187);
        final explicit = zoneMinutesFor(
          hr,
          0,
          zoneSet: ana.HeartRateZones.zonesFromMaxHr(187),
        );
        expect(fallback, explicit);
        expect(fallback[1], closeTo(120, 0.1)); // Z2
      },
    );

    test('a reserve set rebins the same heartbeats', () {
      final z = zoneMinutesFor(
        hr,
        187,
        zoneSet: trainingZones(profile: {
          'max_hr': 184,
          'resting_hr': 50,
          'hr_zone_method': 'reserve',
        }),
      );
      expect(z[0], closeTo(120, 0.1)); // Z1 now
      expect(z[1], 0);
    });

    test(
      'no set and no ceiling ⇒ an empty split, never five zeroes to draw',
      () {
        expect(zoneMinutesFor(hr, 0), isEmpty);
      },
    );
  });

  // ── TS-05 — the shape is a description, and it needs a clear largest share ──
  group('intensityShape', () {
    test('names the three shapes', () {
      expect(LocalRepositoryImpl.intensityShape(300, 60, 40), 'pyramidal');
      expect(LocalRepositoryImpl.intensityShape(300, 20, 80), 'polarised');
      expect(LocalRepositoryImpl.intensityShape(50, 200, 30), 'middle-heavy');
      // Hard-led is not "middle-heavy": no middle minutes at all here.
      expect(LocalRepositoryImpl.intensityShape(100, 0, 200), isNull);
      expect(LocalRepositoryImpl.intensityShape(0, 0, 0), isNull);
    });
  });

  // ── compute — the day's zones are binned on what they were handed ─────────
  group('deriveDayBundle zone anchors', () {
    // A flat 6 h day at 128 bpm. On % of max off 220 − 30 = 190 that is 67%
    // = Z2; on heart-rate reserve with max 196 and rest 50 it is below Z2's
    // 138 = Z1. The SAME heartbeats, and the bundle has to say which
    // convention binned them.
    Map<String, dynamic> bundle({
      double? ceiling,
      int rhrDays = 28,
      Map<String, dynamic> zoneSettings = const {},
    }) {
      const t0 = 1780000000;
      const n = 6 * 3600;
      return deriveDayBundle(
        DayBundleInput(
          date: '2026-06-01',
          dayTsSec: [for (var i = 0; i < n; i++) t0 + i],
          dayHr: List<int>.filled(n, 128),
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
            'age': 30,
            'sex': 'm',
            'weight_kg': 75,
            'height_cm': 178,
            'resting_hr': 50,
            ...zoneSettings,
          },
          rhrHistory: List<double>.filled(rhrDays, 50),
          deviceFamily: 'gen4',
          observedHrCeilingBpm: ceiling,
        ).toJson(),
      );
    }

    const reserve = {'max_hr': 196, 'hr_zone_method': 'reserve'};

    test('no observed ceiling ⇒ 220 − age, and the minutes land in Z2', () {
      final b = bundle();
      expect(b['zone_source'], 'age');
      expect(b['zone_max_hr'], 190);
      // Run's display edges: bottoms rounded up.
      expect(b['zone_lower_bpm'], [95, 114, 133, 152, 171]);
      expect((b['zones'] as Map)['z2'], greaterThan(300));
      expect((b['zones'] as Map)['z1'], 0);
    });

    test('the reserve method rebins the same day', () {
      final b = bundle(zoneSettings: reserve);
      expect(b['zone_source'], 'reserve');
      expect(b['zone_max_hr'], 196);
      // 128 bpm is now Z1 (Z2 starts at 50 + 0.6 × 146 = 138), not Z2.
      expect((b['zones'] as Map)['z1'], greaterThan(300));
      expect((b['zones'] as Map)['z2'], 0);
      // `max_hr_used` is DELIBERATELY untouched: TRIMP/calories stay on the
      // Tanaka estimate, because moving them re-scores every strain the user
      // has ever seen. The two maxima on one screen are named, not merged.
      expect(b['max_hr_used'], closeTo(187, 0.01));
    });

    test('the zone timeline is binned by the same set as the zone minutes', () {
      final tl =
          (bundle(zoneSettings: reserve)['series'] as Map)['zone_timeline'];
      expect((tl as List), isNotEmpty);
      expect(tl.every((e) => (e as Map)['z'] == 1), isTrue);
    });
  });

  // ── payload — the ceiling, its attribution, and the TS-05 gate ────────────
  group('getZones', () {
    late LocalRepositoryImpl repo;

    setUp(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      LocalDb.dbName = 'openstrap_hr_ceiling_zones_test.db';
      final dir = await databaseFactory.getDatabasesPath();
      await LocalDb.close();
      await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
      repo = LocalRepositoryImpl(getProfileMap: () => {'age': 30});
    });

    tearDown(() async {
      await LocalDb.close();
      final dir = await databaseFactory.getDatabasesPath();
      await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    });

    Future<void> seedRhr(int days) async {
      for (var i = 0; i < days; i++) {
        await LocalDb.putMetricSeriesValue(
          '2026-05-${(i + 1).toString().padLeft(2, '0')}',
          'rhr',
          50,
        );
      }
    }

    /// A derived day carrying nothing but its strap stamp — the provenance the
    /// zone edges are named after. `decoded_onehz` is pruned at
    /// `rawRetentionDays`, so the derived day is where it survives.
    Future<void> seedStampedDay({Map<String, dynamic> extra = const {}}) =>
        LocalDb.putDayResult(
          dayId: todayLabel(),
          algoVersion: kAlgoVersion,
          payloadJson: jsonEncode({'device_family': 'gen4', ...extra}),
          windowJson: '{}',
          finalized: true,
        );

    test(
      'an unstamped install still gets the AGE-estimate zones',
      () async {
        await seedRhr(28);
        final z = await repo.getZones();
        // Provenance is still honestly unknown and still not claimed as gen4…
        expect(z['device_family'], isNull);
        // …but the bands are 220 − age, which no strap can move.
        expect(z['source'], 'age');
        expect(z['max_hr'], 190);
        expect(z['zones'], isNotEmpty);
        // The DISTRIBUTION still refuses: it needs measured anchors.
        expect(z['distribution'], isNull);
      },
    );

    test(
      'no ceiling series ⇒ age-estimate zones and NO distribution',
      () async {
        await seedRhr(28);
        await seedStampedDay();
        final z = await repo.getZones();
        expect(z['ceiling'], isNull);
        expect(z['source'], 'age');
        expect(z['max_source'], 'age');
        expect(z['max_hr'], 190);
        // THE GATE. Not a chart with a caveat — nothing at all.
        expect(z['distribution'], isNull);
        // …and no resting anchor is claimed either, because these edges are not
        // built from one.
        expect(z['resting_hr'], isNull);
      },
    );

    test('the ceiling is the MAX of the series, with the day and session that '
        'set it', () async {
      await seedRhr(28);
      await LocalDb.putMetricSeriesValue('2026-08-01', 'hr_ceiling_bpm', 171);
      await LocalDb.putMetricSeriesValue('2026-08-03', 'hr_ceiling_bpm', 196);
      await LocalDb.putMetricSeriesValue('2026-08-09', 'hr_ceiling_bpm', 176);
      await seedStampedDay();
      // The day that set it carries the envelope with the session behind it.
      await LocalDb.putDayResult(
        dayId: '2026-08-03',
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({
          'hr_ceiling': {
            'value': {
              'bpm': 196.0,
              'ts_ms': 0,
              'held_seconds': 22,
              'motion_g': 0.2,
            },
            'confidence': 1.0,
            'tier': 'high',
            'inputs_used': const ['hr_1hz'],
            'session_id': 's-1',
            'session_type': 'Running',
          },
        }),
        windowJson: '{}',
        finalized: true,
      );

      final z = await repo.getZones();
      final c = z['ceiling'] as Map;
      expect(c['bpm'], 196); // not 176, the most RECENT one
      expect(c['date'], '2026-08-03');
      expect(c['session_type'], 'Running');
      expect(c['held_seconds'], 22);
      // Above 220 − 30 and inside Run's guard ⇒ the max; % of max stays the
      // method, so no resting anchor is claimed.
      expect(z['source'], 'observed');
      expect(z['max_hr'], 196);
      expect(z['resting_hr'], isNull);
      // …but the nights are offered for the reserve method.
      expect(z['resting_suggestion'], 50);
      expect((z['zones'] as List).first, containsPair('lo', 98));
    });

    test(
      'measured anchors but too few sessions ⇒ still no distribution',
      () async {
        await seedRhr(28);
        await LocalDb.putMetricSeriesValue('2026-08-03', 'hr_ceiling_bpm', 196);
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        // Three sessions, each with a frozen per-minute trace. Real anchors, real
        // traces, and it still refuses: three workouts are not a pattern.
        for (var i = 0; i < 3; i++) {
          await LocalDb.putSession({
            'id': 'w-$i',
            'start_ts': now - (i + 1) * 86400,
            'end_ts': now - (i + 1) * 86400 + 1800,
            'type': 'run',
            'status': 'done',
            'device_family': 'gen4',
            'created_at': (now - (i + 1) * 86400) * 1000,
            'trace_json': jsonEncode({
              'hr': [
                for (var m = 0; m < 30; m++) {'t': m * 60, 'v': 150},
              ],
            }),
          });
        }
        expect((await repo.getZones())['distribution'], isNull);
      },
    );

    test('enough sessions with measured anchors ⇒ the distribution, described '
        'and not prescribed', () async {
      await seedRhr(28);
      await LocalDb.putMetricSeriesValue('2026-08-03', 'hr_ceiling_bpm', 196);
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      // 10 sessions: 40 easy minutes at 128 bpm (Z2 on % of 196) and
      // 10 hard minutes at 185 bpm (Z5) each — polarised by construction.
      for (var i = 0; i < 10; i++) {
        await LocalDb.putSession({
          'id': 'w-$i',
          'start_ts': now - (i + 1) * 86400,
          'end_ts': now - (i + 1) * 86400 + 3000,
          'type': 'run',
          'status': 'done',
          'device_family': 'gen4',
          'created_at': (now - (i + 1) * 86400) * 1000,
          'trace_json': jsonEncode({
            'hr': [
              for (var m = 0; m < 40; m++) {'t': m * 60, 'v': 128},
              for (var m = 40; m < 50; m++) {'t': m * 60, 'v': 185},
            ],
          }),
        });
      }
      final d = (await repo.getZones())['distribution'] as Map;
      expect(d['sessions'], 10);
      expect(d['easy_min'], 400);
      expect(d['moderate_min'], 0);
      expect(d['hard_min'], 100);
      expect(d['shape'], 'polarised');
      expect((d['minutes'] as List)[1], 400);
    });

    test('a session outside the 28-day window is not counted', () async {
      await seedRhr(28);
      await LocalDb.putMetricSeriesValue('2026-08-03', 'hr_ceiling_bpm', 196);
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      for (var i = 0; i < 10; i++) {
        await LocalDb.putSession({
          'id': 'old-$i',
          'start_ts': now - (40 + i) * 86400,
          'end_ts': now - (40 + i) * 86400 + 3000,
          'type': 'run',
          'status': 'done',
          'device_family': 'gen4',
          'created_at': (now - (40 + i) * 86400) * 1000,
          'trace_json': jsonEncode({
            'hr': [
              for (var m = 0; m < 50; m++) {'t': m * 60, 'v': 120},
            ],
          }),
        });
      }
      expect((await repo.getZones())['distribution'], isNull);
    });

    test(
        'a manual override above the hard ceiling still serializes — '
        'Infinity.round() throws, so this is the regression that matters',
        () async {
      final manualRepo = LocalRepositoryImpl(
        getProfileMap: () =>
            {'age': 30, 'hr_zone_bounds': [200, 205, 210, 215, 225]},
      );
      final z = await manualRepo.getZones();
      expect(z['source'], 'custom');
      expect(z['zones'], hasLength(5));
      expect((z['zones'] as List).last['zone'], 5);
      expect((z['zones'] as List).last['hi'], greaterThan(225));
      // The max is still the resolved one (220 − 30), as in Run.
      expect(z['max_hr'], 190);
    });

    test(
      'custom zones are the user\'s own numbers: the distribution waits only '
      'for sessions, never for resting-HR nights',
      () async {
        await seedRhr(28);
        final manualRepo = LocalRepositoryImpl(
          getProfileMap: () =>
              {'age': 30, 'hr_zone_bounds': [100, 120, 140, 160, 180]},
        );
        final z = await manualRepo.getZones();
        expect(z['source'], 'custom');
        expect(z['method'], 'custom');
        expect(z['distribution'], isNull);
        final note = (z['absent'] as Map)['distribution']['note'] as String;
        expect(note, startsWith('need_input:name=sessions'));
      },
    );

    test('an age-line max gives no distribution, and says to type a max',
        () async {
      await seedRhr(28);
      final z = await repo.getZones();
      expect(z['distribution'], isNull);
      expect((z['absent'] as Map)['distribution']['note'],
          'need_input:name=max_hr');
    });

    test('a typed max and the reserve method reach the screen payload',
        () async {
      final typedRepo = LocalRepositoryImpl(
        getProfileMap: () => {
          'age': 40,
          'max_hr': 188,
          'resting_hr': 54,
          'hr_zone_method': 'reserve',
        },
      );
      final z = await typedRepo.getZones();
      expect(z['source'], 'reserve');
      expect(z['max_source'], 'typed');
      expect(z['max_hr'], 188);
      expect(z['resting_hr'], 54);
      expect(z['typed_max_hr'], 188);
      expect([for (final r in z['zones'] as List) r['lo']],
          [108, 134, 148, 161, 175]);
      expect((z['zones'] as List).last['hi'], 188);
    });
  });
}
