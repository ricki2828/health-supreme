// One-shot backfill of stored strain onto the recalibrated 0–21 scale.
//
// Days without raw data have no per-second HR or step-cadence spans left to
// re-derive from (their walking part cannot be recovered). This backfill maps
// each stored non-imported day's 0–21 strain once via `oldStrainToNew` and
// maps its stored `strain_curve` points by the same function, leaving imported
// WHOOP days untouched and never mapping any day twice.
// Synthetic data only.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:openstrap_edge/compute/derivation_engine.dart'
    show DerivationEngine, kAlgoVersion, rawRetentionDays;
import 'package:openstrap_edge/compute/manual_session.dart'
    show computeManualSessionStats;
import 'package:openstrap_edge/compute/profile.dart' show Profile;
import 'package:openstrap_edge/compute/strain_backfill.dart';
import 'package:openstrap_edge/compute/strain_scale.dart' show oldStrainToNew;
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/series_codec.dart';
import 'package:openstrap_edge/hs/recovery_kinetics.dart' show kHardStrain;

Future<void> seedDay(
  String day, {
  required double? strain,
  double? trimp = 150.0,
  int curvePoints = 10,
  bool finalized = true,
  bool imported = false,
  int algoVersion = 144,
}) async {
  await LocalDb.putDayResult(
    dayId: day,
    algoVersion: algoVersion,
    payloadJson: jsonEncode({
      'date': day,
      if (imported) 'imported': true,
      if (imported) 'source': 'whoop_export',
      'scalars': {
        'trimp': trimp,
        'strain': strain,
      },
      'clinical': {
        'strain': {
          'value': strain ?? '—',
          'confidence': strain == null ? 0 : 0.6,
        },
      },
      if (!imported)
        'series': {
          'hr_curve': [
            {'t': 1893456000, 'v': 68},
          ],
          if (curvePoints > 0 && strain != null)
            'strain_curve': [
              for (var i = 0; i < curvePoints; i++)
                {
                  't': 1893456000 + i * 60,
                  'v': strain * (i + 1) / curvePoints,
                },
            ],
        },
    }),
    windowJson: '{}',
    finalized: finalized,
    source: imported ? 'whoop_export' : 'band',
    series: {
      'trimp': ?trimp,
      'strain': strain,
    },
  );
}

Future<double?> seriesValue(String key, String day) async {
  final rows = await LocalDb.metricSeries(key);
  for (final r in rows) {
    if (r['date'] == day) return (r['value'] as num?)?.toDouble();
  }
  return null;
}

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_strain_backfill_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  tearDownAll(() async {
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  group('rescaledStrain — pure old-to-new map', () {
    test('maps old-scale figures monotonically onto 0–21', () {
      expect(rescaledStrain(0.0), 0.0);
      expect(rescaledStrain(21.0), 21.0);
      final s10 = rescaledStrain(10.0)!;
      final s14 = rescaledStrain(14.0)!;
      expect(s10, closeTo(oldStrainToNew(10.0), 1e-12));
      expect(s14, closeTo(oldStrainToNew(14.0), 1e-12));
      expect(s14, greaterThan(s10));
      expect(s14, lessThan(21.0));
    });

    test('abstains on null or non-finite inputs rather than returning 0', () {
      expect(rescaledStrain(null), isNull);
      expect(rescaledStrain(double.nan), isNull);
      expect(rescaledStrain(double.infinity), isNull);
    });
  });

  group('backfillStrainScale — the stored history', () {
    test('an empty store is left UNMARKED for a later restore', () async {
      final r = await backfillStrainScale(female: false);
      expect(r.didWork, isFalse);
      expect(await LocalDb.computeFreshness(kStrainRescaleKey), isNull);
    });

    test('rescales a raw-pruned historical day in series, bundle and curve',
        () async {
      const oldVal = 10.0;
      final expected = oldStrainToNew(oldVal);
      await seedDay('2030-07-05', strain: oldVal, trimp: 160.0);
      // Imported WHOOP day in the same period: must never be rescaled.
      await seedDay('2030-07-06', strain: 12.2, imported: true);
      // Data edge inside retention window: left for a real re-derive.
      await seedDay('2030-07-25', strain: 13.0, finalized: false);

      final r = await backfillStrainScale(female: false);
      expect(r.seriesDays, 1);
      expect(r.bundleDays, 1);

      expect(await seriesValue('strain', '2030-07-05'), closeTo(expected, 1e-9));
      final row = await LocalDb.dayResult('2030-07-05');
      expect((row!['algo_version'] as num).toInt(), kAlgoVersion);
      final payload = SeriesCodec.decodePayloadJson(row['payload_json'])!;
      final scalars = payload['scalars'] as Map;
      expect((scalars['strain'] as num).toDouble(), closeTo(expected, 1e-9));
      // Stored TRIMP stays untouched.
      expect((scalars['trimp'] as num).toDouble(), closeTo(160.0, 1e-9));
      // Stored intraday curve is mapped onto the same scale and ends on the
      // new headline.
      final series = payload['series'] as Map;
      final curve = (series['strain_curve'] as List).cast<Map>();
      expect(curve, hasLength(10));
      expect((curve.last['v'] as num).toDouble(), closeTo(expected, 0.01));
      expect(series['hr_curve'], isNotNull);
    });

    test('leaves imported WHOOP days untouched', () async {
      expect(await seriesValue('strain', '2030-07-06'), closeTo(12.2, 1e-9));
      final row = await LocalDb.dayResult('2030-07-06');
      expect((row!['algo_version'] as num).toInt(), 144);
      final payload = jsonDecode(row['payload_json'] as String) as Map;
      expect(payload['imported'], isTrue);
      expect(payload['source'], 'whoop_export');
    });

    test('leaves days inside the raw-retention window for a real re-derive',
        () async {
      expect(await seriesValue('strain', '2030-07-25'), closeTo(13.0, 1e-9));
      final row = await LocalDb.dayResult('2030-07-25');
      expect((row!['algo_version'] as num).toInt(), 144);
    });

    test('is idempotent — a second run (even forced) rewrites nothing',
        () async {
      final expected = oldStrainToNew(10.0);
      final again = await backfillStrainScale(female: false);
      expect(again.seriesDays, 0);
      expect(again.bundleDays, 0);
      expect(await seriesValue('strain', '2030-07-05'), closeTo(expected, 1e-9));

      final forced = await backfillStrainScale(female: false, force: true);
      expect(forced.seriesDays, 0);
      expect(forced.bundleDays, 0);
      expect(await seriesValue('strain', '2030-07-05'), closeTo(expected, 1e-9));
    });

    test('maps a day even when its stored curve was already dropped', () async {
      await seedDay('2030-06-02', strain: 8.0, trimp: null, curvePoints: 0);
      final r = await backfillStrainScale(female: false, force: true);
      expect(r.bundleDays, 1);
      expect(
        await seriesValue('strain', '2030-06-02'),
        closeTo(oldStrainToNew(8.0), 1e-9),
      );
    });
  });

  group('strainRescaleCutoff — calendar days back from the data edge', () {
    test('counts calendar days across a spring-forward week', () {
      const edge = '2027-03-16';
      final expected = dayLabelOf(DateTime(2027, 3, 16 - rawRetentionDays));
      expect(strainRescaleCutoff(edge), expected);
    });

    test('a malformed edge label skips everything rather than throwing', () {
      expect(strainRescaleCutoff('bad'), 'bad');
    });
  });

  group('metadata preservation, partial days, prune boundary and crash safety', () {
    Future<void> resetDb() async {
      final db = await LocalDb.instance;
      for (final table in const [
        'day_result',
        'metric_series',
        'metric_series_version',
        'metric_method',
        'compute_freshness',
        'sessions',
        'decoded_onehz',
        'live_coverage',
        'sync_cursor',
      ]) {
        await db.delete(table);
      }
    }

    test(
      'preserves version marks, method marks (estimated), device marks, '
      'nap minutes, other metrics, WHOOP imports, and raw data untouched',
      () async {
        await resetDb();
        const oldDay = '2030-05-10';
        const whoopDay = '2030-05-11';
        const edgeDay = '2030-05-25';
        const oldStrain = 10.0;

        // Pre-v143 day with rich provenance, estimated strain class, naps and
        // other daily metrics.
        await LocalDb.putDayResult(
          dayId: oldDay,
          algoVersion: 142,
          payloadJson: jsonEncode({
            'date': oldDay,
            'device_family': 'colmi_r02',
            'scalars': {
              'strain': oldStrain,
              'trimp': 150.0,
              'rhr': 54.0,
              'rmssd': 52.0,
              'readiness': 74.0,
              'nap_min': 35.0,
              'sleep_min': 430,
            },
            'clinical': {
              'strain': {'value': oldStrain, 'confidence': 0.5},
            },
            'series': {
              'strain_curve': [
                {'t': 1904601600, 'v': 4.0},
                {'t': 1904605200, 'v': oldStrain},
              ],
            },
          }),
          windowJson: '{}',
          finalized: true,
          rhr: 54.0,
          rmssd: 52.0,
          readiness: 74.0,
          source: 'band',
          deviceFamily: 'colmi_r02',
          coverageDevices: 'dev_a,dev_b',
          priorityHash: 'prio_v1',
          seriesMethod: (k) => k == 'strain'
              ? (method: 'hr_5min', family: 'hr_5min', cls: 'estimated')
              : (method: 'band_1hz', family: 'band', cls: 'measured'),
          series: const {
            'strain': oldStrain,
            'trimp': 150.0,
            'rhr': 54.0,
            'rmssd': 52.0,
            'readiness': 74.0,
            'nap_min': 35.0,
          },
        );
        // Preserve exact nap_min scalar (putDayResult with source='band' may
        // compose nap edits, so write the exact metric_series + metric_method
        // rows and snapshot all metadata before backfill).
        await LocalDb.putMetricSeriesValue(oldDay, 'nap_min', 35.0);
        final db = await LocalDb.instance;
        await db.insert(
          'metric_method',
          {
            'date': oldDay,
            'key': 'nap_min',
            'method': 'manual_nap',
            'family': 'nap',
            'class': 'measured',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        // WHOOP imported day in same period.
        await seedDay(whoopDay, strain: 11.8, imported: true, algoVersion: 142);

        // Edge day with raw decoded_onehz rows.
        await seedDay(edgeDay, strain: 13.0, finalized: false, algoVersion: 144);
        final edgeTs = localDayStartSec(edgeDay)! + 36000;
        await db.insert('decoded_onehz', {
          'device_id': '',
          'ts_ms': edgeTs * 1000,
          'rec_ts': edgeTs,
          'counter': 1,
          'hr': 72,
        });

        final verBefore = await db.query(
          'metric_series_version',
          where: 'date = ?',
          whereArgs: [oldDay],
        );
        final methodsBefore = await db.query(
          'metric_method',
          where: 'date = ?',
          whereArgs: [oldDay],
          orderBy: 'key ASC',
        );
        final rawBefore = await db.query('decoded_onehz', orderBy: 'ts_ms ASC');

        final res = await backfillStrainScale(female: false);
        expect(res.bundleDays, 1);
        expect(res.seriesDays, 1);

        final expected = oldStrainToNew(oldStrain);
        expect(await seriesValue('strain', oldDay), closeTo(expected, 1e-9));

        // Version marks (incl. pre-v143 algo_version, coverage_devices,
        // priority_hash, device_family) are byte-for-byte identical.
        final verAfter = await db.query(
          'metric_series_version',
          where: 'date = ?',
          whereArgs: [oldDay],
        );
        expect(verAfter, verBefore);
        expect(verAfter.single['algo_version'], 142);
        expect(verAfter.single['device_family'], 'colmi_r02');
        expect(verAfter.single['coverage_devices'], 'dev_a,dev_b');
        expect(verAfter.single['priority_hash'], 'prio_v1');

        // Method marks (including strain's 'estimated' tag and nap_min) are
        // identical before and after.
        final methodsAfter = await db.query(
          'metric_method',
          where: 'date = ?',
          whereArgs: [oldDay],
          orderBy: 'key ASC',
        );
        expect(methodsAfter, methodsBefore);
        expect(
          methodsAfter.firstWhere((r) => r['key'] == 'strain')['class'],
          'estimated',
        );

        // Other daily metrics and nap minutes are identical.
        expect(await seriesValue('nap_min', oldDay), 35.0);
        expect(await seriesValue('rhr', oldDay), 54.0);
        expect(await seriesValue('rmssd', oldDay), 52.0);
        expect(await seriesValue('readiness', oldDay), 74.0);
        expect(await seriesValue('trimp', oldDay), 150.0);

        final oldRow = await LocalDb.dayResult(oldDay);
        final payload = SeriesCodec.decodePayloadJson(oldRow!['payload_json'])!;
        final sc = payload['scalars'] as Map;
        expect((sc['strain'] as num).toDouble(), closeTo(expected, 1e-9));
        expect(sc['rhr'], 54.0);
        expect(sc['rmssd'], 52.0);
        expect(sc['readiness'], 74.0);
        expect(sc['nap_min'], 35.0);
        expect(sc['sleep_min'], 430);

        // WHOOP day and raw rows are untouched.
        expect(await seriesValue('strain', whoopDay), closeTo(11.8, 1e-9));
        expect(((await LocalDb.dayResult(whoopDay))!['algo_version'] as num).toInt(), 142);
        expect(await db.query('decoded_onehz', orderBy: 'ts_ms ASC'), rawBefore);
      },
    );

    test(
      'updates metric_series on a partial == 1 pruned day too so series and '
      'bundle stay on one scale',
      () async {
        await resetDb();
        const partialDay = '2030-05-12';
        const edgeDay = '2030-05-25';
        const oldVal = 11.0;

        await LocalDb.putDayResult(
          dayId: partialDay,
          algoVersion: 144,
          payloadJson: jsonEncode({
            'date': partialDay,
            'scalars': {'strain': oldVal},
            'clinical': {
              'strain': {'value': oldVal, 'confidence': 0.6},
            },
          }),
          windowJson: '{}',
          finalized: false,
          partial: true,
        );
        // Existing pre-v145 metric_series point (from an earlier complete pass).
        await LocalDb.putMetricSeriesValue(partialDay, 'strain', oldVal);
        await seedDay(edgeDay, strain: 13.0, finalized: false, algoVersion: 145);

        final res = await backfillStrainScale(female: false);
        expect(res.bundleDays, 1);
        expect(res.seriesDays, 1);

        final expected = oldStrainToNew(oldVal);
        expect(await seriesValue('strain', partialDay), closeTo(expected, 1e-9));
        final row = await LocalDb.dayResult(partialDay);
        expect((row!['algo_version'] as num).toInt(), kAlgoVersion);
        expect((row['partial'] as num).toInt(), 1);
      },
    );

    test(
      'kill in the middle between metric_series and day_result, and between '
      'days, converts every day once and never twice',
      () async {
        await resetDb();
        const d1 = '2030-05-01';
        const d2 = '2030-05-02';
        const edge = '2030-05-25';
        await seedDay(d1, strain: 9.0, algoVersion: 144);
        await seedDay(d2, strain: 12.0, algoVersion: 144);
        await seedDay(edge, strain: 13.0, algoVersion: 145);

        // Kill 1: right after d1's metric_series write, before d1's day_result.
        await expectLater(
          () => backfillStrainScale(
            female: false,
            debugAfterStep: (stage, id) async {
              if (stage == 'metric_series' && id == d1) {
                throw StateError('simulated kill after metric_series');
              }
            },
          ),
          throwsStateError,
        );
        expect(await seriesValue('strain', d1), closeTo(oldStrainToNew(9.0), 1e-9));
        expect(((await LocalDb.dayResult(d1))!['algo_version'] as num).toInt(), 144);
        expect(await LocalDb.computeFreshness(kStrainRescaleKey), isNull);

        // Kill 2: resume, commit d1's day_result, then die before d2.
        await expectLater(
          () => backfillStrainScale(
            female: false,
            debugAfterStep: (stage, id) async {
              if (stage == 'day_result' && id == d1) {
                throw StateError('simulated kill after d1 day_result');
              }
            },
          ),
          throwsStateError,
        );
        expect(await seriesValue('strain', d1), closeTo(oldStrainToNew(9.0), 1e-9));
        expect(((await LocalDb.dayResult(d1))!['algo_version'] as num).toInt(), kAlgoVersion);
        expect(await seriesValue('strain', d2), closeTo(12.0, 1e-9));
        expect(await LocalDb.computeFreshness(kStrainRescaleKey), isNull);

        // Resume to completion: d1 is not doubled, d2 is converted once.
        final done = await backfillStrainScale(female: false);
        expect(done.bundleDays, 1);
        expect(done.seriesDays, 1);
        expect(await seriesValue('strain', d1), closeTo(oldStrainToNew(9.0), 1e-9));
        expect(await seriesValue('strain', d2), closeTo(oldStrainToNew(12.0), 1e-9));
        expect(await LocalDb.computeFreshness(kStrainRescaleKey), isNotNull);

        // Forced re-run does nothing.
        final again = await backfillStrainScale(female: false, force: true);
        expect(again.didWork, isFalse);
        expect(await seriesValue('strain', d1), closeTo(oldStrainToNew(9.0), 1e-9));
        expect(await seriesValue('strain', d2), closeTo(oldStrainToNew(12.0), 1e-9));
      },
    );

    test(
      'raw-window day already at kAlgoVersion with partial or skipped still '
      'lets backfill mark done, and prune-truncated live day is backfilled',
      () async {
        await resetDb();
        const prunedDay = '2030-04-05';
        const boundaryDay = '2030-04-10';
        const partialEdge = '2030-04-20';
        const skippedEdge = '2030-04-21';

        await seedDay(prunedDay, strain: 9.5, algoVersion: 144);
        await seedDay(boundaryDay, strain: 10.0, algoVersion: 144);

        // Raw-window days already at kAlgoVersion with partial=1 and skipped=1.
        await LocalDb.putDayResult(
          dayId: partialEdge,
          algoVersion: kAlgoVersion,
          payloadJson: jsonEncode({'date': partialEdge, 'scalars': {'strain': 14.0}}),
          windowJson: '{}',
          partial: true,
        );
        await LocalDb.putMetricSeriesValue(partialEdge, 'strain', 14.0);
        await LocalDb.putDayResult(
          dayId: skippedEdge,
          algoVersion: kAlgoVersion,
          payloadJson: jsonEncode({'date': skippedEdge, 'skipped': true}),
          windowJson: '{}',
          skipped: true,
        );
        await LocalDb.putMetricSeriesValue(skippedEdge, 'strain', 11.0);

        // Live decoded rows exist on boundaryDay afternoon, while prune cursor
        // cut at boundaryDay local midnight (truncating its nocturnal window).
        final db = await LocalDb.instance;
        final boundaryMidnight = localDayStartSec(boundaryDay)!;
        final afternoonTs = boundaryMidnight + 14 * 3600;
        await db.insert('decoded_onehz', {
          'device_id': '',
          'ts_ms': afternoonTs * 1000,
          'rec_ts': afternoonTs,
          'counter': 10,
          'hr': 75,
        });
        await LocalDb.setCursor('decoded_pruned_before', '$boundaryMidnight');

        // `_allDerivableSubstrateDays` must exclude the truncated boundary day.
        final derivable =
            await DerivationEngine.debugAllDerivableSubstrateDays();
        expect(derivable.contains(boundaryDay), isFalse);

        final res = await backfillStrainScale(
          female: false,
          rawDays: () async => {...derivable, partialEdge, skippedEdge},
        );
        expect(res.bundleDays, 2);
        expect(
          await seriesValue('strain', boundaryDay),
          closeTo(oldStrainToNew(10.0), 1e-9),
        );
        // Partial/skipped v145 raw-window days did not stall `_markDone()`.
        expect(await LocalDb.computeFreshness(kStrainRescaleKey), isNotNull);
      },
    );

    test(
      'migrates stored non-WHOOP sessions once, leaves WHOOP/cloud/live '
      'untouched, and re-scores sessions with raw HR from substrate',
      () async {
        await resetDb();
        const baseTs = 1904601600; // 2030-05-10 synthetic epoch

        Future<void> putSess({
          required String id,
          required int startTs,
          required int endTs,
          required String source,
          required double strain,
          String status = 'done',
          String type = 'running',
          double? calories,
          int? maxHr,
          double? rpe,
          String? deviceFamily,
        }) => LocalDb.putSession({
          'id': id,
          'start_ts': startTs,
          'end_ts': endTs,
          'type': type,
          'status': status,
          'strain': strain,
          'calories': calories,
          'max_hr': maxHr,
          'rpe': rpe,
          'source': source,
          'device_family': deviceFamily,
          'created_at': startTs * 1000,
        });

        // Old hard session without raw HR (old 14.0 -> new kHardStrain).
        await putSess(
          id: 's_old_hard',
          startTs: baseTs,
          endTs: baseTs + 3600,
          source: 'manual',
          strain: 14.0,
          calories: 420.0,
          maxHr: 172,
          rpe: 7.0,
        );
        await putSess(
          id: 's_old_auto',
          startTs: baseTs + 7200,
          endTs: baseTs + 10800,
          source: 'auto',
          strain: 10.0,
        );
        // WHOOP (by source and by id prefix), cloud, and live sessions.
        await putSess(
          id: 's_whoop_src',
          startTs: baseTs + 14400,
          endTs: baseTs + 18000,
          source: 'whoop',
          strain: 14.2,
        );
        await putSess(
          id: 'whoop_999',
          startTs: baseTs + 21600,
          endTs: baseTs + 25200,
          source: 'manual',
          strain: 13.5,
        );
        await putSess(
          id: 's_cloud',
          startTs: baseTs + 28800,
          endTs: baseTs + 32400,
          source: 'cloud',
          strain: 12.0,
        );
        await putSess(
          id: 's_live',
          startTs: baseTs + 36000,
          endTs: baseTs + 39600,
          source: 'manual',
          status: 'live',
          strain: 6.0,
        );

        // Recent walking session WITH raw HR (99 bpm = 34% HRR) + 100 spm steps.
        const walkDay = '2030-05-20';
        for (var i = 1; i <= 7; i++) {
          final prev = dayLabelBefore(walkDay, i)!;
          await LocalDb.putMetricSeriesValue(prev, 'quiet_hrr', 0.15);
        }
        await LocalDb.putMetricSeriesValue(walkDay, 'rhr', 55.0);
        final walkStart = localDayStartSec(walkDay)! + 10 * 3600;
        final walkEnd = walkStart + 3600; // 60 min
        await putSess(
          id: 's_raw_walk',
          startTs: walkStart,
          endTs: walkEnd,
          source: 'manual',
          type: 'walking',
          strain: 0.5,
          deviceFamily: 'gen4',
        );
        final db = await LocalDb.instance;
        await db.transaction((txn) async {
          for (var t = walkStart; t < walkEnd; t++) {
            await txn.insert('decoded_onehz', {
              'device_id': '',
              'ts_ms': t * 1000,
              'rec_ts': t,
              'counter': t - walkStart + 1,
              'hr': 99,
              'device_family': 'gen4',
            });
          }
          await txn.insert('live_coverage', {
            'start_ts': walkStart,
            'end_ts': walkEnd,
            'steps': 6000, // 100 spm
            'day': walkDay,
          });
        });

        const profile = Profile(
          ageYears: 32,
          sex: 'm',
          weightKg: 74,
          heightCm: 178,
        );
        final expectedWalk = computeManualSessionStats(
          hrTs: [for (var t = walkStart; t < walkEnd; t++) t],
          hrBpm: List<int>.filled(3600, 99),
          endSec: walkEnd,
          profile: profile,
          hrMax: 186.0,
          restingHr: 55.0,
          quietHrr: 0.15,
          stepSpans: [
            [walkStart, walkEnd, 6000],
          ],
        ).strain!;

        final res = await backfillStrainScale(profile: profile);
        expect(res.sessions, 3);

        final hardRow = (await LocalDb.session('s_old_hard'))!;
        expect((hardRow['strain'] as num).toDouble(), closeTo(kHardStrain, 1e-9));
        // Non-strain fields untouched.
        expect(hardRow['calories'], 420.0);
        expect(hardRow['max_hr'], 172);
        expect(hardRow['rpe'], 7.0);
        expect(hardRow['type'], 'running');

        expect(
          ((await LocalDb.session('s_old_auto'))!['strain'] as num).toDouble(),
          closeTo(oldStrainToNew(10.0), 1e-9),
        );
        // Raw-backed walk was re-scored from substrate (much higher than mapping 0.5).
        expect(
          ((await LocalDb.session('s_raw_walk'))!['strain'] as num).toDouble(),
          closeTo(expectedWalk, 1e-6),
        );
        expect(expectedWalk, greaterThan(oldStrainToNew(0.5) + 3.0));

        // WHOOP, cloud, and live sessions untouched.
        expect(((await LocalDb.session('s_whoop_src'))!['strain'] as num).toDouble(), 14.2);
        expect(((await LocalDb.session('whoop_999'))!['strain'] as num).toDouble(), 13.5);
        expect(((await LocalDb.session('s_cloud'))!['strain'] as num).toDouble(), 12.0);
        expect(((await LocalDb.session('s_live'))!['strain'] as num).toDouble(), 6.0);

        // Second run (normal AND forced) never migrates any session twice.
        final again = await backfillStrainScale(profile: profile);
        expect(again.sessions, 0);
        final forced = await backfillStrainScale(profile: profile, force: true);
        expect(forced.sessions, 0);
        expect(
          ((await LocalDb.session('s_old_hard'))!['strain'] as num).toDouble(),
          closeTo(kHardStrain, 1e-9),
        );
      },
    );

    test(
      'kill in the middle of session migration converts no session twice, '
      'leaves none out, and never touches post-upgrade sessions',
      () async {
        await resetDb();
        const baseTs = 1904601600;
        for (final (id, s, offset) in const [
          ('s_k1', 9.0, 0),
          ('s_k2', 11.0, 4000),
          ('s_k3', 14.0, 8000),
        ]) {
          await LocalDb.putSession({
            'id': id,
            'start_ts': baseTs + offset,
            'end_ts': baseTs + offset + 3000,
            'type': 'running',
            'status': 'done',
            'strain': s,
            'source': 'manual',
            'created_at': (baseTs + offset) * 1000,
          });
        }

        // Kill right after s_k1 commits atomically.
        await expectLater(
          () => backfillStrainScale(
            debugAfterStep: (stage, id) async {
              if (stage == 'session' && id == 's_k1') {
                throw StateError('simulated kill after s_k1');
              }
            },
          ),
          throwsStateError,
        );
        expect(
          ((await LocalDb.session('s_k1'))!['strain'] as num).toDouble(),
          closeTo(oldStrainToNew(9.0), 1e-9),
        );
        expect(
          ((await LocalDb.session('s_k2'))!['strain'] as num).toDouble(),
          closeTo(11.0, 1e-9),
        );

        // A brand-new post-upgrade workout is recorded before resume.
        await LocalDb.putSession({
          'id': 's_post_upgrade',
          'start_ts': baseTs + 20000,
          'end_ts': baseTs + 23000,
          'type': 'running',
          'status': 'done',
          'strain': 15.0,
          'source': 'manual',
          'created_at': (baseTs + 20000) * 1000,
        });

        // Resume to completion.
        final resumed = await backfillStrainScale();
        expect(resumed.sessions, 2);
        expect(
          ((await LocalDb.session('s_k1'))!['strain'] as num).toDouble(),
          closeTo(oldStrainToNew(9.0), 1e-9),
        );
        expect(
          ((await LocalDb.session('s_k2'))!['strain'] as num).toDouble(),
          closeTo(oldStrainToNew(11.0), 1e-9),
        );
        expect(
          ((await LocalDb.session('s_k3'))!['strain'] as num).toDouble(),
          closeTo(oldStrainToNew(14.0), 1e-9),
        );
        // Post-upgrade session stays on its already-new scale.
        expect(
          ((await LocalDb.session('s_post_upgrade'))!['strain'] as num).toDouble(),
          closeTo(15.0, 1e-9),
        );

        // Re-running does nothing.
        expect((await backfillStrainScale()).sessions, 0);
      },
    );
  });
}
