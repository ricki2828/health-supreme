// Stored strain scale conversion (D1–D7) — all-or-nothing single-transaction
// conversion keyed by per-record scale marks (`strain_scale_v = 2`).
//
// Synthetic and invented data only.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/crossday_pipeline.dart'
    show buildCrossDayBundle;
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show DerivationEngine, kAlgoVersion, kOwnInputsKey;
import 'package:openstrap_edge/compute/onehz_pipeline.dart'
    show DayBundleInput, deriveDayBundle;
import 'package:openstrap_edge/compute/profile.dart' show Profile;
import 'package:openstrap_edge/compute/strain_backfill.dart';
import 'package:openstrap_edge/compute/strain_scale.dart'
    show
        kStrainScaleVersion,
        kStrainScaleVersionKey,
        oldStrainToNew,
        strainScoreFromSeries;
import 'package:openstrap_edge/data/activity_store.dart' show ActivityStore;
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart' show coachToday;
import 'package:openstrap_edge/data/series_codec.dart';
import 'package:openstrap_edge/hs/activities.dart' show HsSessionSource;
import 'package:openstrap_edge/hs/collector.dart'
    show HsSendableDays, hsDay;
import 'package:openstrap_edge/hs/progress_inputs.dart'
    show HsProgressSeries, hsProgressAt;
import 'package:openstrap_edge/hs/progress_upload.dart' show HsProgressQueue;
import 'package:openstrap_edge/hs/recovery_kinetics.dart' show kHardStrain;
import 'package:openstrap_edge/hs/upload_queue.dart' show HsUploadQueue;
import 'package:openstrap_edge/hs/vitals_collector.dart' show HsVitalsCollector;
import 'package:openstrap_edge/hs/vitals_upload.dart' show HsVitalsQueue;
import 'package:openstrap_edge/hs/workouts.dart' show HsWorkouts;
import 'package:openstrap_edge/models/activity_suggestion.dart'
    show ActivityKind, ActivitySuggestion;
import 'package:openstrap_edge/state/workout_controller.dart'
    show LiveWorkoutState;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

class _RecordingTransport implements OverlayTransport {
  final List<OverlayRequest> requests = [];

  @override
  Future<OverlayReply> send(OverlayRequest request) async {
    requests.add(request);
    return const OverlayReply(200, '{"status":"ok"}');
  }
}

class _ListSessions implements HsSessionSource {
  final List<Map<String, dynamic>> rows;
  _ListSessions(this.rows);

  @override
  Future<List<Map<String, dynamic>>> since(DateTime from) async => [
    for (final r in rows)
      if ((r['start_ts'] as int) >= from.millisecondsSinceEpoch ~/ 1000) r,
  ];
}

class _SessionsStrainWriterVisitor extends RecursiveAstVisitor<void> {
  final List<({String method, String source, bool hasStamp})> writers = [];

  static bool _isSessionsLiteral(Expression expr) =>
      expr is SimpleStringLiteral && expr.value == 'sessions';

  static bool _sqlWritesSessionsStrain(String sql) {
    final upper = sql.toUpperCase();
    final insertsSessions =
        RegExp(r'\bINSERT\b[^;]*\bINTO\s+SESSIONS\b').hasMatch(upper);
    final updatesSessionsStrain =
        RegExp(r'\bUPDATE\s+SESSIONS\b').hasMatch(upper) &&
            RegExp(r'\bSTRAIN\b').hasMatch(upper);
    return insertsSessions || updatesSessionsStrain;
  }

  static bool _mapHasKey(SetOrMapLiteral map, String key) {
    for (final e in map.elements) {
      if (e is MapLiteralEntry) {
        final k = e.key;
        if (k is SimpleStringLiteral && k.value == key) return true;
      }
    }
    return false;
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    final args = node.argumentList.arguments;
    if (args.isNotEmpty) {
      if (name == 'insert' && _isSessionsLiteral(args.first)) {
        final payload = args.length > 1 ? args[1] : null;
        final hasStamp = payload is SetOrMapLiteral &&
            _mapHasKey(payload, 'strain_scale_v');
        writers.add((method: name, source: node.toSource(), hasStamp: hasStamp));
      } else if (name == 'update' && _isSessionsLiteral(args.first)) {
        final payload = args.length > 1 ? args[1] : null;
        final writesStrain =
            payload is! SetOrMapLiteral || _mapHasKey(payload, 'strain');
        if (writesStrain) {
          final hasStamp = payload is SetOrMapLiteral &&
              _mapHasKey(payload, 'strain_scale_v');
          writers.add(
            (method: name, source: node.toSource(), hasStamp: hasStamp),
          );
        }
      } else if (name == 'rawInsert' ||
          name == 'rawUpdate' ||
          name == 'execute') {
        final first = args.first;
        final sql = first is StringLiteral ? first.stringValue : null;
        if (sql != null && _sqlWritesSessionsStrain(sql)) {
          final hasStamp = sql.toLowerCase().contains('strain_scale_v');
          writers.add(
            (method: name, source: node.toSource(), hasStamp: hasStamp),
          );
        }
      }
    }
    super.visitMethodInvocation(node);
  }
}

Future<void> _resetDb() async {
  final db = await LocalDb.instance;
  for (final table in const [
    'day_result',
    'metric_series',
    'metric_series_version',
    'metric_method',
    'compute_freshness',
    'baselines',
    'wake_day_features',
    'sessions',
    'activity_suggestions',
    'decoded_onehz',
    'decoded_rr',
    'live_coverage',
    'sync_cursor',
  ]) {
    await db.delete(table);
  }
}

Future<void> _seedLegacyDay(
  String day, {
  required double? strain,
  double? trimp = 150.0,
  double rhr = 54.0,
  double rmssd = 52.0,
  double readiness = 74.0,
  int curvePoints = 10,
  bool finalized = true,
  bool partial = false,
  bool imported = false,
  bool ownInputs = false,
  bool marked = false,
  int algoVersion = 144,
  String? deviceFamily,
}) async {
  await LocalDb.putDayResult(
    dayId: day,
    algoVersion: algoVersion,
    payloadJson: jsonEncode({
      'date': day,
      if (marked) kStrainScaleVersionKey: kStrainScaleVersion,
      if (ownInputs) kOwnInputsKey: true,
      if (imported) 'imported': true,
      if (imported) 'source': 'whoop_export',
      if (deviceFamily != null) 'device_family': deviceFamily,
      'scalars': {
        'trimp': trimp,
        'strain': strain,
        'rhr': rhr,
        'rmssd': rmssd,
        'readiness': readiness,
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
            for (var i = 0; i < 6; i++)
              {'t': 1893456000 + i * 60, 'v': 66 + (i % 3)},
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
    partial: partial,
    rhr: rhr,
    rmssd: rmssd,
    readiness: readiness,
    source: imported ? 'whoop_export' : 'band',
    deviceFamily: deviceFamily,
    series: {
      if (trimp != null) 'trimp': trimp,
      'strain': strain,
      'rhr': rhr,
      'rmssd': rmssd,
      'readiness': readiness,
    },
  );
}

/// Inserts a legacy v1 session row bypassing `putSession` (omitting
/// `strain_scale_v` so SQLite's `DEFAULT 1` applies).
Future<void> _insertLegacySession({
  required String id,
  required int startTs,
  required int endTs,
  required double? strain,
  String source = 'manual',
  String status = 'done',
  String type = 'running',
  double? calories,
  int? maxHr,
  double? rpe,
  String? deviceFamily,
}) async {
  final db = await LocalDb.instance;
  await db.insert('sessions', {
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
}

Future<double?> _seriesValue(String key, String day) async {
  for (final r in await LocalDb.metricSeries(key)) {
    if (r['date'] == day) return (r['value'] as num?)?.toDouble();
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    LocalDb.dbName = 'openstrap_strain_backfill_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  tearDownAll(() async {
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    DerivationEngine.debugStrainConvert = null;
    await _resetDb();
  });

  group('D1 — scale marks and source-scan guard', () {
    test('sessions.strain_scale_v exists with DEFAULT 1 without raising schemaVersion', () async {
      expect(LocalDb.schemaVersion, 63);
      final db = await LocalDb.instance;
      final cols = await db.rawQuery('PRAGMA table_info(sessions)');
      final col = cols.firstWhere((c) => c['name'] == 'strain_scale_v');
      expect(col['notnull'], 1);
      expect('${col['dflt_value']}', '1');
    });

    test('putSession, setSessionScores, and ActivityStore.confirm all stamp strain_scale_v = 2', () async {
      const t0 = 1904601600;
      await LocalDb.putSession({
        'id': 's_put',
        'start_ts': t0,
        'end_ts': t0 + 1800,
        'type': 'running',
        'status': 'done',
        'strain': 14.2,
        'source': 'manual',
        'created_at': t0 * 1000,
      });
      expect((await LocalDb.session('s_put'))!['strain_scale_v'], kStrainScaleVersion);

      // Even a row seeded at v1 gets stamped 2 by setSessionScores.
      await _insertLegacySession(
        id: 's_rescore',
        startTs: t0 + 3600,
        endTs: t0 + 5400,
        strain: 10.0,
      );
      expect((await LocalDb.session('s_rescore'))!['strain_scale_v'], 1);
      await LocalDb.setSessionScores(
        's_rescore',
        strain: 14.6,
        calories: 320.0,
        maxHr: 168,
        zoneMinJson: '[5,10,15,0,0]',
        ifWindow: (t0 + 3600, t0 + 5400),
      );
      expect((await LocalDb.session('s_rescore'))!['strain_scale_v'], kStrainScaleVersion);

      // ActivityStore.confirm stamps 2 in its sessions insert (window must be
      // in the past relative to wall clock).
      final db = await LocalDb.instance;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final nowSec = nowMs ~/ 1000;
      final sStart = nowSec - 7200;
      final sEnd = nowSec - 5400;
      await db.insert('activity_suggestions', {
        'id': 'sug_1',
        'kind': 'workout',
        'day_id': dayLabelOf(DateTime.fromMillisecondsSinceEpoch(sStart * 1000)),
        'start_ts': sStart,
        'end_ts': sEnd,
        'detection_start': sStart,
        'detection_end': sEnd,
        'details_json': '{"sport":"running"}',
        'status': 'pending',
        'revision': 0,
        'created_at': nowMs,
        'updated_at': nowMs,
      });
      final suggestion = ActivitySuggestion(
        id: 'sug_1',
        kind: ActivityKind.workout,
        startTs: sStart,
        endTs: sEnd,
        revision: 0,
        details: const {'sport': 'running'},
      );
      await ActivityStore(db).confirm(
        suggestion,
        startTs: sStart,
        endTs: sEnd,
        session: {
          'id': 'suggestion:sug_1',
          'start_ts': sStart,
          'end_ts': sEnd,
          'type': 'running',
          'status': 'done',
          'strain': 13.8,
          'source': 'auto',
          'created_at': nowMs,
        },
      );
      expect(
        (await LocalDb.session('suggestion:sug_1'))!['strain_scale_v'],
        kStrainScaleVersion,
      );
    });

    test('source-scan fails when any lib/ writer of sessions.strain lacks strain_scale_v', () {
      final found = <String, int>{};
      final unstamped = <String>[];

      for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final visitor = _SessionsStrainWriterVisitor();
        parseString(content: f.readAsStringSync()).unit.accept(visitor);
        if (visitor.writers.isEmpty) continue;
        found[f.path] = visitor.writers.length;
        for (final w in visitor.writers) {
          if (!w.hasStamp) unstamped.add('${f.path}: ${w.source}');
        }
      }

      expect(unstamped, isEmpty, reason: 'Unstamped sessions.strain writers found');
      expect(found, {
        'lib/data/db.dart': 2, // putSession + setSessionScores
        'lib/data/activity_store.dart': 1, // confirm
        'lib/compute/strain_backfill.dart': 2, // batched + stepped updates
      });

      // Positive control: unstamped writers MUST fail the scanner.
      final probe = _SessionsStrainWriterVisitor();
      parseString(content: '''
        Future<void> bad(dynamic db) async {
          await db.insert('sessions', {'id': 'x', 'strain': 10.0});
          await db.update('sessions', {'strain': 11.0}, where: 'id = ?');
          await db.rawUpdate('UPDATE sessions SET strain = 12.0 WHERE id = ?');
        }
      ''').unit.accept(probe);
      expect(probe.writers, hasLength(3));
      expect(probe.writers.every((w) => !w.hasStamp), isTrue);
    });

    test('normal day calculation and cross-day bundle emit strain_scale_v = 2', () {
      const t0 = 1893456000;
      final dayBundle = deriveDayBundle(
        DayBundleInput(
          date: '2030-01-10',
          dayTsSec: [for (var i = 0; i < 600; i++) t0 + i],
          dayHr: List<int>.filled(600, 120),
          sleepTsSec: const [],
          sleepHr: const [],
          sleepRrTsMs: const [],
          sleepRrMs: const [],
          sleepSkinTemp: const [],
          sleepJson: const {},
          hypnoStages: const [],
          sleepOnsetSec: 0,
          sleepOffsetSec: 0,
          profile: const {'age': 32, 'sex': 'm', 'resting_hr': 55},
          quietHrrHistory: const [0.15, 0.15, 0.15, 0.15, 0.15],
        ),
      );
      expect(dayBundle[kStrainScaleVersionKey], kStrainScaleVersion);

      final cd = buildCrossDayBundle(
        [
          {'date': '2030-01-10', 'readiness': 75.0, 'strain': 12.0, 'is_today': true},
        ],
        const {'age': 32, 'sex': 'm'},
      );
      expect(cd[kStrainScaleVersionKey], kStrainScaleVersion);
    });
  });

  group('D2 — single-transaction conversion, atomicity, concurrency, byte-for-byte preservation', () {
    test('converts ALL days (raw or not), strain curve, strain target, metric_series, and sessions in one transaction without raising algo_version', () async {
      const oldDay = '2030-05-01';
      const rawDay = '2030-05-20';
      const whoopDay = '2030-05-02';
      const baseTs = 1904601600;

      await _seedLegacyDay(
        oldDay,
        strain: 10.0,
        trimp: 160.0,
        rhr: 53.0,
        rmssd: 58.0,
        readiness: 76.0,
        deviceFamily: 'colmi_r02',
        algoVersion: 142,
      );
      await _seedLegacyDay(rawDay, strain: 12.0, finalized: false, algoVersion: 144);
      await _seedLegacyDay(whoopDay, strain: 11.8, imported: true, algoVersion: 142);

      // Raw HR on disk for rawDay — conversion still maps it immediately and
      // keeps algo_version = 144 so a later derive re-scores it with cadence.
      final db = await LocalDb.instance;
      final rawTs = localDayStartSec(rawDay)! + 36000;
      await db.insert('decoded_onehz', {
        'device_id': '',
        'ts_ms': rawTs * 1000,
        'rec_ts': rawTs,
        'counter': 1,
        'hr': 99,
      });

      // Pre-v2 crossday baseline with old-scale strain_coach target.
      await LocalDb.putBaseline(
        'crossday',
        jsonEncode({
          'computed_at_marker': true,
          'built_for_day': rawDay,
          'strain_coach': {
            'value': {'target_min': 10.0, 'target_max': 14.0, 'band': 'build'},
            'confidence': 0.8,
          },
          'recent': [
            {'date': rawDay, 'rhr': 54.0},
          ],
        }),
      );

      // Legacy sessions (manual, auto, WHOOP by source, WHOOP by id, cloud, live).
      await _insertLegacySession(
        id: 's_hard',
        startTs: baseTs,
        endTs: baseTs + 3600,
        strain: 14.0,
        calories: 420.0,
        maxHr: 172,
        rpe: 7.0,
      );
      await _insertLegacySession(
        id: 's_whoop_src',
        startTs: baseTs + 7200,
        endTs: baseTs + 10800,
        strain: 13.5,
        source: 'whoop',
      );
      await _insertLegacySession(
        id: 'whoop_888',
        startTs: baseTs + 14400,
        endTs: baseTs + 18000,
        strain: 12.4,
        source: 'manual',
      );
      await _insertLegacySession(
        id: 's_cloud',
        startTs: baseTs + 21600,
        endTs: baseTs + 25200,
        strain: 11.2,
        source: 'cloud',
      );
      await _insertLegacySession(
        id: 's_live',
        startTs: baseTs + 28800,
        endTs: baseTs + 32400,
        strain: 6.0,
        status: 'live',
      );

      final verBefore = await db.query(
        'metric_series_version',
        where: 'date = ?',
        whereArgs: [oldDay],
      );
      final oldRawPayload =
          jsonDecode((await LocalDb.dayResult(oldDay))!['payload_json'] as String)
              as Map<String, dynamic>;
      final hrCurveBefore = jsonEncode((oldRawPayload['series'] as Map)['hr_curve']);

      final res = await backfillStrainScale();
      expect(res.bundleDays, 2);
      expect(res.seriesDays, 2);
      expect(res.sessions, 1);
      expect(res.crossDay, isTrue);

      // Old day and raw-window day BOTH converted; algo_version NOT raised.
      final oldRow = (await LocalDb.dayResult(oldDay))!;
      expect((oldRow['algo_version'] as num).toInt(), 142);
      final rawRow = (await LocalDb.dayResult(rawDay))!;
      expect((rawRow['algo_version'] as num).toInt(), 144);
      expect(await _seriesValue('strain', oldDay), closeTo(oldStrainToNew(10.0), 1e-9));
      expect(await _seriesValue('strain', rawDay), closeTo(oldStrainToNew(12.0), 1e-9));

      // Every other field of oldDay stays byte-for-byte identical (incl.
      // compact hr_curve, rhr, rmssd, readiness, trimp, metric_series_version).
      final oldAfterRaw =
          jsonDecode(oldRow['payload_json'] as String) as Map<String, dynamic>;
      expect(oldAfterRaw[kStrainScaleVersionKey], kStrainScaleVersion);
      expect(
        jsonEncode((oldAfterRaw['series'] as Map)['hr_curve']),
        hrCurveBefore,
      );
      expect(
        await db.query('metric_series_version', where: 'date = ?', whereArgs: [oldDay]),
        verBefore,
      );
      final decodedOld = SeriesCodec.decodePayloadJson(oldRow['payload_json'])!;
      final curve = ((decodedOld['series'] as Map)['strain_curve'] as List).cast<Map>();
      expect((curve.last['v'] as num).toDouble(), closeTo(oldStrainToNew(10.0), 0.01));
      expect((decodedOld['scalars'] as Map)['trimp'], 160.0);
      expect((decodedOld['scalars'] as Map)['rhr'], 53.0);
      expect((decodedOld['scalars'] as Map)['rmssd'], 58.0);
      expect((decodedOld['scalars'] as Map)['readiness'], 76.0);

      // WHOOP day completely untouched.
      expect(await _seriesValue('strain', whoopDay), closeTo(11.8, 1e-9));
      expect(((await LocalDb.dayResult(whoopDay))!['algo_version'] as num).toInt(), 142);

      // Cross-day strain target converted and marked.
      final cdAfter = jsonDecode(
        (await LocalDb.baseline('crossday'))!['payload_json'] as String,
      ) as Map<String, dynamic>;
      expect(cdAfter[kStrainScaleVersionKey], kStrainScaleVersion);
      final tgt = coachToday(cdAfter)!['strain_target'] as Map;
      expect((tgt['low'] as num).toDouble(), closeTo(oldStrainToNew(10.0), 1e-9));
      expect((tgt['high'] as num).toDouble(), closeTo(oldStrainToNew(14.0), 1e-9));

      // Session converted and stamped 2; every other field byte-for-byte identical.
      final sHard = (await LocalDb.session('s_hard'))!;
      expect((sHard['strain'] as num).toDouble(), closeTo(kHardStrain, 1e-9));
      expect(sHard['strain_scale_v'], kStrainScaleVersion);
      expect(sHard['calories'], 420.0);
      expect(sHard['max_hr'], 172);
      expect(sHard['rpe'], 7.0);
      expect(sHard['type'], 'running');

      // WHOOP, cloud, live sessions untouched.
      expect(((await LocalDb.session('s_whoop_src'))!['strain'] as num).toDouble(), 13.5);
      expect(((await LocalDb.session('whoop_888'))!['strain'] as num).toDouble(), 12.4);
      expect(((await LocalDb.session('s_cloud'))!['strain'] as num).toDouble(), 11.2);
      expect(((await LocalDb.session('s_live'))!['strain'] as num).toDouble(), 6.0);

      // Running a second time is a no-op.
      final again = await backfillStrainScale();
      expect(again.didWork, isFalse);
    });

    test('kill inside the transaction rolls back EVERY day, series, session, and target (all-or-nothing)', () async {
      await _seedLegacyDay('2030-05-01', strain: 9.0, algoVersion: 144);
      await _seedLegacyDay('2030-05-02', strain: 12.0, algoVersion: 144);
      await _insertLegacySession(
        id: 's_kill',
        startTs: 1904601600,
        endTs: 1904605200,
        strain: 11.0,
      );
      await LocalDb.putBaseline(
        'crossday',
        jsonEncode({
          'strain_coach': {
            'value': {'target_min': 9.0, 'target_max': 13.0},
          },
        }),
      );

      // Simulated crash right before commit, after all updates inside txn ran.
      await expectLater(
        () => backfillStrainScale(
          debugAfterStep: (stage, id) async {
            if (stage == 'before_commit') {
              throw StateError('simulated kill inside transaction');
            }
          },
        ),
        throwsStateError,
      );

      // Everything rolled back to the pre-conversion state.
      expect(await _seriesValue('strain', '2030-05-01'), closeTo(9.0, 1e-9));
      expect(await _seriesValue('strain', '2030-05-02'), closeTo(12.0, 1e-9));
      expect(
        jsonDecode((await LocalDb.dayResult('2030-05-01'))!['payload_json'] as String)[
            kStrainScaleVersionKey],
        isNull,
      );
      expect(((await LocalDb.session('s_kill'))!['strain'] as num).toDouble(), 11.0);
      expect((await LocalDb.session('s_kill'))!['strain_scale_v'], 1);
      final cdMid = jsonDecode(
        (await LocalDb.baseline('crossday'))!['payload_json'] as String,
      ) as Map;
      expect(cdMid[kStrainScaleVersionKey], isNull);

      // Retry after restart converts everything once cleanly.
      final ok = await backfillStrainScale();
      expect(ok.bundleDays, 2);
      expect(ok.sessions, 1);
      expect(ok.crossDay, isTrue);
      expect(await _seriesValue('strain', '2030-05-01'), closeTo(oldStrainToNew(9.0), 1e-9));
      expect(await _seriesValue('strain', '2030-05-02'), closeTo(oldStrainToNew(12.0), 1e-9));
      expect(
        ((await LocalDb.session('s_kill'))!['strain'] as num).toDouble(),
        closeTo(oldStrainToNew(11.0), 1e-9),
      );
      expect((await LocalDb.session('s_kill'))!['strain_scale_v'], kStrainScaleVersion);
    });

    test('two concurrent conversion passes convert once and never double-convert (Case 4)', () async {
      await _seedLegacyDay('2030-05-01', strain: 10.0, algoVersion: 144);
      await _seedLegacyDay('2030-05-02', strain: 13.0, algoVersion: 144);
      await _insertLegacySession(
        id: 's_conc',
        startTs: 1904601600,
        endTs: 1904605200,
        strain: 12.0,
      );

      final gate = Completer<void>();
      var preparedCount = 0;
      Future<void> syncPrepare(String stage, String id) async {
        if (stage == 'prepared') {
          preparedCount++;
          if (preparedCount == 2) gate.complete();
          await gate.future;
        }
      }

      final results = await Future.wait([
        backfillStrainScale(debugAfterStep: syncPrepare),
        backfillStrainScale(debugAfterStep: syncPrepare),
      ]);

      // Exactly one pass committed the updates; the other saw the marks and skipped.
      expect(results[0].bundleDays + results[1].bundleDays, 2);
      expect(results[0].sessions + results[1].sessions, 1);
      expect(await _seriesValue('strain', '2030-05-01'), closeTo(oldStrainToNew(10.0), 1e-9));
      expect(await _seriesValue('strain', '2030-05-02'), closeTo(oldStrainToNew(13.0), 1e-9));
      expect(
        ((await LocalDb.session('s_conc'))!['strain'] as num).toDouble(),
        closeTo(oldStrainToNew(12.0), 1e-9),
      );
    });

    test('400 days with columnar curves convert cleanly and quickly', () async {
      final start = DateTime(2029, 1, 1);
      final db = await LocalDb.instance;
      // Seed 400 legacy days with SeriesCodec columnar curves + 20 sessions.
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (var i = 0; i < 400; i++) {
          final day = dayLabelOf(start.add(Duration(days: i)));
          final s = 4.0 + (i % 15);
          final payload = SeriesCodec.encodePayloadJson(jsonEncode({
            'date': day,
            'scalars': {'strain': s, 'rhr': 55.0, 'trimp': 120.0},
            'clinical': {
              'strain': {'value': s, 'confidence': 0.7},
            },
            'series': {
              'hr_curve': [
                for (var m = 0; m < 120; m++)
                  {'t': 1861920000 + i * 86400 + m * 60, 'v': 65 + (m % 10)},
              ],
              'strain_curve': [
                for (var m = 0; m < 120; m++)
                  {
                    't': 1861920000 + i * 86400 + m * 60,
                    'v': s * (m + 1) / 120,
                  },
              ],
            },
          }));
          batch.insert('day_result', {
            'day_id': day,
            'algo_version': 144,
            'payload_json': payload,
            'window_json': '{}',
            'computed_at': 1861920000000 + i * 1000,
            'finalized': 1,
            'skipped': 0,
            'partial': 0,
            'rhr': 55.0,
          });
          batch.insert('metric_series', {
            'date': day,
            'key': 'strain',
            'value': s,
          });
        }
        for (var i = 0; i < 20; i++) {
          batch.insert('sessions', {
            'id': 's_bench_$i',
            'start_ts': 1861920000 + i * 86400,
            'end_ts': 1861923600 + i * 86400,
            'type': 'running',
            'status': 'done',
            'strain': 8.0 + (i % 10),
            'source': 'manual',
            'created_at': (1861920000 + i * 86400) * 1000,
          });
        }
        await batch.commit(noResult: true);
      });

      final sw = Stopwatch()..start();
      final res = await backfillStrainScale();
      sw.stop();

      expect(res.bundleDays, 400);
      expect(res.seriesDays, 400);
      expect(res.sessions, 20);
      // Spot-check first and last days, including columnar strain_curve.
      final firstDay = dayLabelOf(start);
      final lastDay = dayLabelOf(start.add(const Duration(days: 399)));
      expect(await _seriesValue('strain', firstDay), closeTo(oldStrainToNew(4.0), 1e-9));
      expect(
        await _seriesValue('strain', lastDay),
        closeTo(oldStrainToNew(4.0 + (399 % 15)), 1e-9),
      );
      final lastRow = (await LocalDb.dayResult(lastDay))!;
      final lastDecoded = SeriesCodec.decodePayloadJson(lastRow['payload_json'])!;
      expect(lastDecoded[kStrainScaleVersionKey], kStrainScaleVersion);
      final lastCurve =
          ((lastDecoded['series'] as Map)['strain_curve'] as List).cast<Map>();
      expect(
        (lastCurve.last['v'] as num).toDouble(),
        closeTo(oldStrainToNew(4.0 + (399 % 15)), 0.01),
      );
      // Second run hits the single cheap query and does 0 work.
      final noopSw = Stopwatch()..start();
      final again = await backfillStrainScale();
      noopSw.stop();
      expect(again.didWork, isFalse);
      // Sanity upper bound (400 days should finish well within seconds).
      expect(sw.elapsedMilliseconds, lessThan(30000));
      expect(noopSw.elapsedMilliseconds, lessThan(5000));
    });
  });

  group('Second-round review cases (Cases 1–5) & fresh install', () {
    test('Case 1: workout recorded before first derive pass & fresh install with no history and no raw HR are never double-converted', () async {
      // Brand-new install with 0 history: user records first workout with NO raw HR.
      const t0 = 1904601600;
      await LocalDb.putSession({
        'id': 's_fresh_first',
        'start_ts': t0,
        'end_ts': t0 + 2400,
        'type': 'running',
        'status': 'done',
        'strain': 14.5, // already on new scale
        'source': 'manual',
        'created_at': t0 * 1000,
      });
      expect(
        (await LocalDb.session('s_fresh_first'))!['strain_scale_v'],
        kStrainScaleVersion,
      );

      // First conversion / derive pass runs afterwards.
      final res = await backfillStrainScale();
      expect(res.didWork, isFalse);
      expect(
        ((await LocalDb.session('s_fresh_first'))!['strain'] as num).toDouble(),
        closeTo(14.5, 1e-9),
      );

      // Existing install: legacy session exists alongside a workout recorded
      // after upgrade and BEFORE the first derive pass.
      await _insertLegacySession(
        id: 's_pre_upgrade',
        startTs: t0 - 86400,
        endTs: t0 - 82800,
        strain: 10.0,
      );
      final upgradeRes = await backfillStrainScale();
      expect(upgradeRes.sessions, 1);
      expect(
        ((await LocalDb.session('s_pre_upgrade'))!['strain'] as num).toDouble(),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      // Post-upgrade workout stays untouched at 14.5.
      expect(
        ((await LocalDb.session('s_fresh_first'))!['strain'] as num).toDouble(),
        closeTo(14.5, 1e-9),
      );
    });

    test('Case 2: rescore or window edit between prepare and transaction commit is neither double-converted nor overwritten', () async {
      const t0 = 1904601600;
      await _insertLegacySession(
        id: 's_retime',
        startTs: t0,
        endTs: t0 + 3600,
        strain: 10.0,
      );
      await _insertLegacySession(
        id: 's_rescored',
        startTs: t0 + 7200,
        endTs: t0 + 10800,
        strain: 9.0,
      );
      await _insertLegacySession(
        id: 's_untouched',
        startTs: t0 + 14400,
        endTs: t0 + 18000,
        strain: 11.0,
      );

      final res = await backfillStrainScale(
        debugAfterStep: (stage, id) async {
          if (stage == 'prepared') {
            // Simulate a window edit landing before the transaction starts.
            await LocalDb.putSession({
              'id': 's_retime',
              'start_ts': t0 + 300,
              'end_ts': t0 + 3900,
              'type': 'running',
              'status': 'done',
              'strain': 16.2, // new window's new-scale strain
              'source': 'manual',
              'created_at': t0 * 1000,
            });
            // Simulate rescoreRecentSessions / setSessionScores landing before commit.
            await LocalDb.setSessionScores(
              's_rescored',
              strain: 13.7,
              calories: 250.0,
              maxHr: 162,
              zoneMinJson: '[10,15,5,0,0]',
              ifWindow: (t0 + 7200, t0 + 10800),
            );
          }
        },
      );

      // Only s_untouched was converted; the retimed and rescored rows kept
      // their new-scale values and windows.
      expect(res.sessions, 1);
      final retimed = (await LocalDb.session('s_retime'))!;
      expect(retimed['start_ts'], t0 + 300);
      expect(retimed['end_ts'], t0 + 3900);
      expect((retimed['strain'] as num).toDouble(), closeTo(16.2, 1e-9));
      expect(retimed['strain_scale_v'], kStrainScaleVersion);

      final rescored = (await LocalDb.session('s_rescored'))!;
      expect((rescored['strain'] as num).toDouble(), closeTo(13.7, 1e-9));
      expect(rescored['strain_scale_v'], kStrainScaleVersion);

      final untouched = (await LocalDb.session('s_untouched'))!;
      expect(
        (untouched['strain'] as num).toDouble(),
        closeTo(oldStrainToNew(11.0), 1e-9),
      );
      expect(untouched['strain_scale_v'], kStrainScaleVersion);
    });

    test('Case 3 / D4: restoring an old backup converts ONLY restored unmarked rows; restoring a new backup keeps its marks', () async {
      final tmp = Directory.systemTemp.createTempSync('strain_restore_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      // Local DB already has a converted day + new-scale session.
      await _seedLegacyDay('2030-06-10', strain: 15.0, marked: true, algoVersion: 145);
      await LocalDb.putSession({
        'id': 's_local_new',
        'start_ts': 1907280000,
        'end_ts': 1907283600,
        'type': 'running',
        'status': 'done',
        'strain': 15.5,
        'source': 'manual',
        'created_at': 1907280000000,
      });
      expect((await backfillStrainScale()).didWork, isFalse);

      // Build an OLD backup SQLite DB lacking `strain_scale_v` on `sessions`
      // and lacking `"strain_scale_v": 2` on `day_result`.
      final oldBackupPath = p.join(tmp.path, 'old_backup.db');
      final oldDb = await databaseFactory.openDatabase(
        oldBackupPath,
        options: OpenDatabaseOptions(
          version: 63,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE day_result (
                day_id TEXT NOT NULL,
                algo_version INTEGER NOT NULL,
                payload_json TEXT NOT NULL,
                window_json TEXT NOT NULL,
                computed_at INTEGER NOT NULL,
                finalized INTEGER NOT NULL DEFAULT 0,
                skipped INTEGER NOT NULL DEFAULT 0,
                partial INTEGER NOT NULL DEFAULT 0,
                imported INTEGER NOT NULL DEFAULT 0,
                rhr REAL, rmssd REAL, readiness REAL,
                PRIMARY KEY (day_id, algo_version)
              )
            ''');
            await db.execute('''
              CREATE TABLE metric_series (
                date TEXT NOT NULL, key TEXT NOT NULL, value REAL,
                PRIMARY KEY (date, key)
              )
            ''');
            // Pre-upgrade sessions table: NO strain_scale_v column!
            await db.execute('''
              CREATE TABLE sessions (
                id TEXT PRIMARY KEY,
                start_ts INTEGER NOT NULL,
                end_ts INTEGER,
                type TEXT NOT NULL,
                status TEXT NOT NULL,
                calories REAL, strain REAL, max_hr INTEGER,
                duration_min INTEGER, zone_min_json TEXT,
                steps INTEGER, cadence_spm INTEGER, hrr_bpm REAL,
                source TEXT NOT NULL DEFAULT 'manual',
                private INTEGER NOT NULL DEFAULT 0,
                device_family TEXT, trace_json TEXT, trace_samples INTEGER,
                rpe REAL, created_at INTEGER NOT NULL
              )
            ''');
          },
        ),
      );
      await oldDb.insert('day_result', {
        'day_id': '2030-06-01',
        'algo_version': 144,
        'payload_json': jsonEncode({
          'date': '2030-06-01',
          'scalars': {'strain': 10.0, 'rhr': 54.0},
          'clinical': {
            'strain': {'value': 10.0, 'confidence': 0.6},
          },
        }),
        'window_json': '{}',
        'computed_at': 1906502400000,
        'finalized': 1,
        'rhr': 54.0,
      });
      await oldDb.insert('metric_series', {
        'date': '2030-06-01',
        'key': 'strain',
        'value': 10.0,
      });
      await oldDb.insert('sessions', {
        'id': 's_restored_old',
        'start_ts': 1906502400,
        'end_ts': 1906506000,
        'type': 'running',
        'status': 'done',
        'strain': 11.0,
        'source': 'manual',
        'created_at': 1906502400000,
      });
      await oldDb.close();

      await LocalDb.importFromDbFile(oldBackupPath);

      // Restored session received DEFAULT 1; local session stayed at 2.
      expect((await LocalDb.session('s_restored_old'))!['strain_scale_v'], 1);
      expect((await LocalDb.session('s_local_new'))!['strain_scale_v'], kStrainScaleVersion);

      // Next conversion converts ONLY the restored day and session.
      final afterRestore = await backfillStrainScale();
      expect(afterRestore.bundleDays, 1);
      expect(afterRestore.sessions, 1);
      expect(
        await _seriesValue('strain', '2030-06-01'),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        ((await LocalDb.session('s_restored_old'))!['strain'] as num).toDouble(),
        closeTo(oldStrainToNew(11.0), 1e-9),
      );
      // Local new-scale day and session were NOT double-converted.
      expect(await _seriesValue('strain', '2030-06-10'), closeTo(15.0, 1e-9));
      expect(
        ((await LocalDb.session('s_local_new'))!['strain'] as num).toDouble(),
        closeTo(15.5, 1e-9),
      );

      // Now verify a backup made by the NEW version preserves its marks on restore.
      final newBackupPath = p.join(tmp.path, 'new_backup.db');
      final newDb = await databaseFactory.openDatabase(
        newBackupPath,
        options: OpenDatabaseOptions(
          version: 63,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE day_result (
                day_id TEXT NOT NULL,
                algo_version INTEGER NOT NULL,
                payload_json TEXT NOT NULL,
                window_json TEXT NOT NULL,
                computed_at INTEGER NOT NULL,
                finalized INTEGER NOT NULL DEFAULT 0,
                skipped INTEGER NOT NULL DEFAULT 0,
                partial INTEGER NOT NULL DEFAULT 0,
                imported INTEGER NOT NULL DEFAULT 0,
                rhr REAL, rmssd REAL, readiness REAL,
                PRIMARY KEY (day_id, algo_version)
              )
            ''');
            await db.execute('''
              CREATE TABLE metric_series (
                date TEXT NOT NULL, key TEXT NOT NULL, value REAL,
                PRIMARY KEY (date, key)
              )
            ''');
            await db.execute('''
              CREATE TABLE sessions (
                id TEXT PRIMARY KEY,
                start_ts INTEGER NOT NULL,
                end_ts INTEGER,
                type TEXT NOT NULL,
                status TEXT NOT NULL,
                calories REAL, strain REAL, max_hr INTEGER,
                duration_min INTEGER, zone_min_json TEXT,
                steps INTEGER, cadence_spm INTEGER, hrr_bpm REAL,
                source TEXT NOT NULL DEFAULT 'manual',
                private INTEGER NOT NULL DEFAULT 0,
                device_family TEXT, trace_json TEXT, trace_samples INTEGER,
                rpe REAL,
                strain_scale_v INTEGER NOT NULL DEFAULT 1,
                created_at INTEGER NOT NULL
              )
            ''');
          },
        ),
      );
      await newDb.insert('day_result', {
        'day_id': '2030-06-05',
        'algo_version': 145,
        'payload_json': jsonEncode({
          'date': '2030-06-05',
          kStrainScaleVersionKey: kStrainScaleVersion,
          'scalars': {'strain': 14.8},
        }),
        'window_json': '{}',
        'computed_at': 1906848000000,
        'finalized': 1,
      });
      await newDb.insert('metric_series', {
        'date': '2030-06-05',
        'key': 'strain',
        'value': 14.8,
      });
      await newDb.insert('sessions', {
        'id': 's_restored_new',
        'start_ts': 1906848000,
        'end_ts': 1906851600,
        'type': 'running',
        'status': 'done',
        'strain': 15.1,
        'source': 'manual',
        'strain_scale_v': kStrainScaleVersion,
        'created_at': 1906848000000,
      });
      await newDb.close();

      await LocalDb.importFromDbFile(newBackupPath);
      expect(
        (await LocalDb.session('s_restored_new'))!['strain_scale_v'],
        kStrainScaleVersion,
      );
      expect((await backfillStrainScale()).didWork, isFalse);
      expect(await _seriesValue('strain', '2030-06-05'), closeTo(14.8, 1e-9));
      expect(
        ((await LocalDb.session('s_restored_new'))!['strain'] as num).toDouble(),
        closeTo(15.1, 1e-9),
      );
    });

    test('Case 5 & D3: DerivationEngine.run runs conversion first on light/background passes; failure skips pass without mixing scales', () async {
      // Seed 14 days (7 older pruned + 7 in raw window) on v144 old scale, plus
      // a legacy session so session floor sees scale v2 before any derive.
      for (var i = 1; i <= 14; i++) {
        final d = '2030-05-${i.toString().padLeft(2, '0')}';
        await _seedLegacyDay(
          d,
          strain: 10.0,
          finalized: i <= 7,
          algoVersion: 144,
        );
      }
      await _insertLegacySession(
        id: 's_before_sweep',
        startTs: localDayStartSec('2030-05-14')! + 36000,
        endTs: localDayStartSec('2030-05-14')! + 39600,
        strain: 12.0,
      );

      // 1. Failing conversion skips the pass and logs it without deriving anything.
      final logs = <String>[];
      String? outcomeError;
      DerivationEngine.debugStrainConvert = () async {
        throw StateError('simulated disk error');
      };
      final engine = DerivationEngine(log: logs.add, background: true);
      final derivedOnFail = await engine.run(
        const Profile(ageYears: 32, sex: 'm'),
        heavy: false,
        onOutcome: (_, err) => outcomeError = err,
      );
      expect(derivedOnFail, 0);
      expect(outcomeError, contains('strain_rescale_failed'));
      expect(
        logs.any((l) => l.contains('skipping pass')),
        isTrue,
      );
      // Every day is still unconverted (nothing mixed).
      for (var i = 1; i <= 14; i++) {
        final d = '2030-05-${i.toString().padLeft(2, '0')}';
        expect(await _seriesValue('strain', d), closeTo(10.0, 1e-9));
      }

      // 2. Next pass (light + background) succeeds: ALL 14 days (incl. raw
      //    window) and the session are on scale v2 in one shot — zero cliff.
      DerivationEngine.debugStrainConvert = null;
      await engine.run(
        const Profile(ageYears: 32, sex: 'm'),
        heavy: false,
      );
      final expected = oldStrainToNew(10.0);
      for (var i = 1; i <= 14; i++) {
        final d = '2030-05-${i.toString().padLeft(2, '0')}';
        expect(await _seriesValue('strain', d), closeTo(expected, 1e-9));
        // algo_version stays 144 so raw-window days still re-derive on heavy pass.
        expect(((await LocalDb.dayResult(d))!['algo_version'] as num).toInt(), 144);
      }
      expect(
        ((await LocalDb.session('s_before_sweep'))!['strain'] as num).toDouble(),
        closeTo(oldStrainToNew(12.0), 1e-9),
      );
      expect(
        (await LocalDb.session('s_before_sweep'))!['strain_scale_v'],
        kStrainScaleVersion,
      );
    });
  });

  group('D5 — desk-deck vitals, Progress, and Workouts re-send changed figures after conversion', () {
    test('HsVitalsCollector + HsVitalsQueue re-send every converted day and today target', () async {
      final now = DateTime(2030, 5, 20, 14, 0);
      final today = hsDay(now);
      final past = hsDay(now, 3);

      await _seedLegacyDay(
        past,
        strain: 10.0,
        readiness: 72.0,
        ownInputs: true,
        algoVersion: 144,
      );
      await _seedLegacyDay(
        today,
        strain: 8.0,
        readiness: 75.0,
        ownInputs: true,
        algoVersion: 144,
      );
      await LocalDb.putBaseline(
        'crossday',
        jsonEncode({
          'built_for_day': today,
          'built_at_epoch': now.millisecondsSinceEpoch ~/ 1000,
          'strain_coach': {
            'value': {'target_min': 10.0, 'target_max': 14.0},
          },
        }),
      );

      final collector = HsVitalsCollector(
        days: const HsSendableDays(),
        strainTarget: (day) async {
          final raw = (await LocalDb.baseline('crossday'))?['payload_json'];
          if (raw is! String) return null;
          final cd = jsonDecode(raw) as Map<String, dynamic>;
          final st = coachToday(cd)?['strain_target'];
          if (st is! Map) return null;
          return (
            low: (st['low'] as num).toDouble(),
            high: (st['high'] as num).toDouble(),
            computedAt: now.toUtc(),
          );
        },
        now: () => now,
      );
      final transport = _RecordingTransport();
      final queue = HsVitalsQueue(
        transport: transport,
        token: () => 'tok',
        onUnauthorized: () async {},
        now: () => now,
      );
      await queue.setEnabled(true);

      // Before conversion: sends old-scale strain (and warms collector._dayCache).
      await queue.addAll(await collector.collect(), today: today);
      await queue.flush();
      expect(transport.requests, hasLength(1));

      // Unchanged collect sends nothing.
      await queue.addAll(await collector.collect(), today: today);
      await queue.flush();
      expect(transport.requests, hasLength(1));

      // Run conversion: bumps computed_at, converts past + today + target.
      final conv = await backfillStrainScale();
      expect(conv.bundleDays, 2);
      expect(conv.crossDay, isTrue);

      // Collector invalidates cache on bumped computed_at; queue re-sends every changed strain.
      await queue.addAll(await collector.collect(), today: today);
      await queue.flush();
      expect(transport.requests, hasLength(2));
      final secondItems = (jsonDecode(transport.requests.last.body!) as Map)['items'] as List;
      final byKey = {
        for (final i in secondItems.cast<Map>()) '${i['day']}|${i['metric']}': i,
      };
      expect(
        (byKey['$past|strain']!['value'] as num).toDouble(),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        (byKey['$today|strain']!['value'] as num).toDouble(),
        closeTo(oldStrainToNew(8.0), 1e-9),
      );
      expect(
        (byKey['$today|strain']!['low'] as num).toDouble(),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        (byKey['$today|strain']!['high'] as num).toDouble(),
        closeTo(oldStrainToNew(14.0), 1e-9),
      );
    });

    test('HsProgressQueue re-sends today when converted strain changes Progress score', () async {
      final now = DateTime(2030, 5, 20, 14, 0);
      final today = hsDay(now);
      final transport = _RecordingTransport();
      final queue = HsProgressQueue(
        transport: transport,
        token: () => 'tok',
        onUnauthorized: () async {},
      );

      // 21 lower-strain days (5.0) followed by 6 harder days (12.0) + today
      // (8.0): the concave old->new map lifts 5.0 relatively more than 12.0,
      // moving 7d/28d from 1.68 to 1.36 and shifting Progress from ~50 to ~74.
      final oldStrains = <double?>[
        ...List<double?>.filled(12, null),
        ...List<double?>.filled(21, 5.0),
        ...List<double?>.filled(6, 12.0),
        8.0,
      ];
      final newStrains = <double?>[
        for (final s in oldStrains) s == null ? null : oldStrainToNew(s),
      ];
      final rec = List<double?>.filled(40, 75.0);
      final beforeP = hsProgressAt(
        HsProgressSeries(recovery: rec, strain: oldStrains),
        0,
      );
      final afterP = hsProgressAt(
        HsProgressSeries(recovery: rec, strain: newStrains),
        0,
      );
      expect(afterP.score, isNot(beforeP.score));

      await queue.add(today, beforeP, now);
      await queue.flush();
      expect(transport.requests, hasLength(1));

      await queue.add(today, afterP, now.add(const Duration(seconds: 5)));
      await queue.flush();
      expect(transport.requests, hasLength(2));
      expect(
        (jsonDecode(transport.requests.last.body!) as Map)['score'],
        afterP.score,
      );
    });

    test('HsWorkouts re-sends an uploaded workout when strain_scale_v moves to 2', () async {
      final t0 = DateTime(2030, 5, 20, 8, 0);
      final now = t0.add(const Duration(hours: 3));
      final rows = <Map<String, dynamic>>[
        {
          'id': 'w1905494400000',
          'source': 'manual',
          'status': 'done',
          'start_ts': t0.millisecondsSinceEpoch ~/ 1000,
          'end_ts': t0.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
          'type': 'running',
          'strain': 10.0,
          'strain_scale_v': 1,
          'avg_hr': 142,
        },
      ];
      final deleted = <String>[];
      final transport = _RecordingTransport();
      final uploadQ = HsUploadQueue(
        transport: transport,
        token: () => 'tok',
        onUnauthorized: () async {},
      );
      var clock = t0.subtract(const Duration(hours: 1));
      final runner = HsWorkouts(source: _ListSessions(rows), now: () => clock);
      await runner.begin();
      clock = now;

      await runner.collect(uploadQ, (op) async {
        deleted.add(op);
        return true;
      });
      expect(uploadQ.pendingActivities, hasLength(1));
      final firstOp = uploadQ.pendingActivities.single['op_id'] as String;
      await uploadQ.clear();

      // Convert session to scale v2.
      rows.single['strain'] = oldStrainToNew(10.0);
      rows.single['strain_scale_v'] = kStrainScaleVersion;
      await runner.collect(uploadQ, (op) async {
        deleted.add(op);
        return true;
      });
      expect(deleted, [firstOp]);
      expect(uploadQ.pendingActivities, hasLength(1));
      expect(
        (uploadQ.pendingActivities.single['strain'] as num).toDouble(),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
    });
  });

  group('D7 — live walking strain gauge uses cadence', () {
    test('sub-quiet walking workout accrues strain live when cadence >= 60 spm', () {
      const profile = Profile(ageYears: 32, sex: 'm', weightKg: 75, heightCm: 178);
      final w = LiveWorkoutState(
        startTime: DateTime(2030, 5, 20, 9, 0),
        targetKcal: 300,
        type: 'walking',
        profile: profile,
        hrMax: 185.0,
        restingHr: 55.0,
        quietHrr: 0.35,
      );
      // 15 minutes at 99 bpm (34% HRR < 35% quiet), 100 spm cadence.
      for (var m = 0; m < 15; m++) {
        w.elapsed = Duration(minutes: m, seconds: 20);
        w.accrueHr(99);
        w.elapsed = Duration(minutes: m + 1);
        w.recordMinuteCadence(100);
      }
      final expected = strainScoreFromSeries(
        List<double>.filled(15, 99.0),
        restingHr: 55.0,
        maxHr: 185.0,
        quietHrr: 0.35,
        female: false,
        cadenceSpmPerMin: List<double?>.filled(15, 100.0),
      )!;
      expect(w.strain, closeTo(expected, 1e-9));
      expect(w.strain!, greaterThan(1.0));
    });
  });
}
