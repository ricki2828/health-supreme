// Tests for one-time onOpen + restore/salvage strain scale conversion.
// Real sqflite ffi; all figures and dates are invented.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart' show DerivationEngine;
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/compute/strain_backfill.dart' show hasStrainScaleColumn;
import 'package:openstrap_edge/compute/strain_scale.dart' show oldStrainToNew;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/series_codec.dart';
import 'package:openstrap_edge/hs/activities.dart' show HsSessionSource;
import 'package:openstrap_edge/hs/collector.dart' show HsLocalDays;
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/readiness_brief.dart';
import 'package:openstrap_edge/hs/session_synthesis_push.dart';
import 'package:openstrap_edge/hs/sibling_strain_push.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';
import 'package:openstrap_edge/hs/vitals_collector.dart';
import 'package:openstrap_edge/hs/vitals_upload.dart';
import 'package:openstrap_edge/hs/workouts.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs/hs_fakes.dart';

class _MemSessions implements HsSessionSource {
  _MemSessions(this.rows);
  final List<Map<String, dynamic>> rows;
  @override
  Future<List<Map<String, dynamic>>> since(DateTime from) async => rows;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  var seq = 0;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tmp = Directory.systemTemp.createTempSync('strain_scale_open_test_');
  });

  tearDownAll(() async {
    await LocalDb.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<String> freshDbName(String tag) async {
    await LocalDb.close();
    LocalDb.lastRebuild = null;
    final name = 'strain_${tag}_${seq++}.db';
    final path = p.join(await databaseFactory.getDatabasesPath(), name);
    await databaseFactory.deleteDatabase(path);
    LocalDb.dbName = name;
    return path;
  }

  /// Open a fresh DB, drop `sessions.strain_scale_v` so it looks like a pre-v2
  /// database, run [seed] directly against SQLite, then close so the next
  /// `LocalDb.instance` opens it as an old database.
  Future<String> seedOldDb(String tag, Future<void> Function(Database db) seed) async {
    final path = await freshDbName(tag);
    final db = await LocalDb.instance;
    await db.execute('DROP VIEW IF EXISTS v_sessions');
    await db.execute('ALTER TABLE sessions DROP COLUMN strain_scale_v');
    await seed(db);
    await LocalDb.close();
    return path;
  }

  Future<void> insertDay(
    Database db,
    String dayId, {
    int algoVersion = 144,
    required Map<String, dynamic> payload,
    int computedAt = 1000,
    int finalized = 1,
    int imported = 0,
    String? source = 'band',
    double? seriesStrain,
    bool columnar = false,
  }) async {
    final raw = jsonEncode(payload);
    await db.insert('day_result', {
      'day_id': dayId,
      'algo_version': algoVersion,
      'payload_json': columnar ? SeriesCodec.encodePayloadJson(raw) : raw,
      'window_json': '{}',
      'computed_at': computedAt,
      'finalized': finalized,
      'skipped': 0,
      'partial': 0,
      'imported': imported,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    if (source != null) {
      await db.insert('metric_series_version', {
        'date': dayId, 'algo_version': algoVersion, 'source': source,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    if (seriesStrain != null) {
      await db.insert('metric_series', {
        'date': dayId, 'key': 'strain', 'value': seriesStrain,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<void> insertSession(
    Database db,
    String id, {
    required Object? strain,
    String source = 'manual',
    int startTs = 1893500000,
  }) => db.insert('sessions', {
        'id': id, 'start_ts': startTs, 'end_ts': startTs + 1800,
        'type': 'run', 'status': 'done', 'strain': strain,
        'source': source, 'created_at': startTs,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<double?> seriesValue(Database db, String day, String key) async {
    final r = await db.query('metric_series',
        where: 'date = ? AND key = ?', whereArgs: [day, key]);
    return r.isEmpty ? null : (r.first['value'] as num?)?.toDouble();
  }

  test('new install gets strain_scale_v DEFAULT 2, repair does not add it, export keeps it', () async {
    await freshDbName('new_install');
    final db = await LocalDb.instance;
    expect(LocalDb.strainScaleReady, isTrue);
    expect(LocalDb.schemaVersion, 63);
    final cols = await db.rawQuery('PRAGMA table_info(sessions)');
    final col = cols.firstWhere((c) => c['name'] == 'strain_scale_v');
    expect(col['notnull'], 1);
    expect(col['dflt_value'], '2');

    await LocalDb.putSession({
      'id': 's_new', 'start_ts': 1893500000, 'end_ts': 1893501800,
      'type': 'run', 'status': 'done', 'strain': 13.2, 'created_at': 1893500000,
    });
    expect((await LocalDb.session('s_new'))!['strain_scale_v'], 2);

    // Exported copy contains sessions.strain_scale_v.
    final exported = await LocalDb.exportCopy(includePrefs: false, into: tmp);
    addTearDown(() => databaseFactory.deleteDatabase(exported));
    final expDb = await databaseFactory.openDatabase(exported, options: OpenDatabaseOptions(readOnly: true));
    expect(await hasStrainScaleColumn(expDb), isTrue);
    await expDb.close();

    // _repairOpenSchema alone must NOT add strain_scale_v without converting.
    final rawPath = p.join(tmp.path, 'repair_only.db');
    final rawDb = await databaseFactory.openDatabase(rawPath, options: OpenDatabaseOptions(version: 63));
    await LocalDb.repairOpenSchemaForTest(rawDb);
    expect(await hasStrainScaleColumn(rawDb), isFalse);
    await rawDb.close();
  });

  test('old database converts all own figures once, respects WHOOP/seed/both curves, and reopen is a no-op', () async {
    await seedOldDb('old_full', (db) async {
      await insertSession(db, 's_own', strain: 10.0);
      await insertSession(db, 'whoop_1', strain: 11.0, source: 'whoop', startTs: 1893510000);
      await insertSession(db, 's_cloud', strain: 12.0, source: 'cloud', startTs: 1893520000);

      // Older algo_version (140, legacy [{t,v}] curve + coach.strain_target)
      await insertDay(db, '2030-01-05', algoVersion: 140, computedAt: 500, source: null, payload: {
        'date': '2030-01-05',
        'scalars': {'strain': 8.0, 'rhr': 54.0},
        'clinical': {'strain': {'value': 8.0, 'confidence': 0.7}},
        'series': {
          'strain_curve': [{'t': 1893801600, 'v': 3.5}, {'t': 1893805200, 'v': 8.0}],
          'hr_curve': [{'t': 1893801600, 'v': 120}],
        },
        'coach': {'strain_target': {'low': 9.0, 'high': 13.0, 'value': 11.0}},
      });
      // Served algo_version (144, SeriesCodec columnar curve + strain_coach)
      await insertDay(db, '2030-01-05', algoVersion: 144, computedAt: 1000, seriesStrain: 10.0, columnar: true, payload: {
        'date': '2030-01-05',
        'scalars': {'strain': 10.0, 'rhr': 54.0},
        'clinical': {'strain': {'value': 10.0, 'confidence': 0.8}},
        'series': {
          'strain_curve': [{'t': 1893801600, 'v': 4.0}, {'t': 1893805200, 'v': 10.0}],
          'hr_curve': [{'t': 1893801600, 'v': 125}],
        },
        'strain_coach': {'value': {'target_min': 8.0, 'target_max': 12.0}},
      });
      await db.insert('metric_series', {'date': '2030-01-05', 'key': 'rhr', 'value': 54.0});

      // Band day with WHOOP baseline_seed -> MUST be converted.
      await insertDay(db, '2030-01-06', computedAt: 1000, seriesStrain: 9.0, payload: {
        'date': '2030-01-06',
        'baseline_seed': {'source': 'whoop_export', 'days': 14},
        'scalars': {'strain': 9.0},
      });
      // WHOOP day -> NEVER converted.
      await insertDay(db, '2030-01-07', computedAt: 1000, imported: 1, source: 'whoop_export', seriesStrain: 11.5, payload: {
        'date': '2030-01-07', 'imported': true, 'source': 'whoop_export',
        'scalars': {'strain': 11.5}, 'clinical': {'strain': {'value': 11.5}},
      });
      // Cloud day (even without imported=1 column) -> NEVER converted.
      await insertDay(db, '2030-01-08', computedAt: 1000, source: 'cloud_v2', seriesStrain: 12.5, payload: {
        'date': '2030-01-08', 'source': 'cloud_v2', 'scalars': {'strain': 12.5},
      });
      // Own day without any strain -> untouched (computed_at stays 1000).
      await insertDay(db, '2030-01-09', computedAt: 1000, payload: {
        'date': '2030-01-09', 'scalars': {'rhr': 56.0},
      });

      await db.insert('baselines', {
        'key': 'crossday',
        'payload_json': jsonEncode({'strain_coach': {'value': {'target_min': 8.0, 'target_max': 12.0}}, 'n_days': 20}),
        'updated_at': 1000,
      });
      await db.insert('wake_day_features', {
        'day_id': '2030-01-05', 'algo_version': 144,
        'payload_json': jsonEncode({'strain': 10.0, 'active_min': 45}),
        'computed_at': 1000,
      });
    });

    final db = await LocalDb.instance;
    expect(LocalDb.strainScaleReady, isTrue);
    expect(await hasStrainScaleColumn(db), isTrue);

    // Sessions: own converted, WHOOP & cloud unchanged.
    expect((await LocalDb.session('s_own'))!['strain'], closeTo(oldStrainToNew(10.0), 1e-9));
    expect((await LocalDb.session('whoop_1'))!['strain'], 11.0);
    expect((await LocalDb.session('s_cloud'))!['strain'], 12.0);

    // Day 2030-01-05: BOTH algo versions converted, computed_at raised, both curve forms, no JSON mark, other fields untouched.
    final v140 = (await db.query('day_result', where: "day_id = '2030-01-05' AND algo_version = 140")).single;
    expect((v140['computed_at'] as int), greaterThan(500));
    final p140 = jsonDecode(v140['payload_json'] as String) as Map<String, dynamic>;
    expect(p140.containsKey('strain_scale_v'), isFalse);
    expect((p140['scalars'] as Map)['strain'], closeTo(oldStrainToNew(8.0), 1e-9));
    expect((p140['scalars'] as Map)['rhr'], 54.0);
    expect(((p140['clinical'] as Map)['strain'] as Map)['value'], closeTo(oldStrainToNew(8.0), 1e-9));
    expect((((p140['series'] as Map)['strain_curve'] as List).last as Map)['v'], closeTo(oldStrainToNew(8.0), 0.01));
    expect((((p140['series'] as Map)['hr_curve'] as List).single as Map)['v'], 120);
    final tgt = (p140['coach'] as Map)['strain_target'] as Map;
    expect(tgt['low'], closeTo(oldStrainToNew(9.0), 1e-9));
    expect(tgt['high'], closeTo(oldStrainToNew(13.0), 1e-9));

    final v144 = (await db.query('day_result', where: "day_id = '2030-01-05' AND algo_version = 144")).single;
    final firstAt = v144['computed_at'] as int;
    expect(firstAt, greaterThan(1000));
    final p144Raw = jsonDecode(v144['payload_json'] as String) as Map<String, dynamic>;
    expect(p144Raw.containsKey('strain_scale_v'), isFalse);
    // Columnar form preserved on disk and decoded cleanly.
    expect((p144Raw['series'] as Map)['strain_curve'], isA<Map>());
    final p144 = SeriesCodec.decodePayloadJson(v144['payload_json'])!;
    expect((p144['scalars'] as Map)['strain'], closeTo(oldStrainToNew(10.0), 1e-9));
    expect((((p144['series'] as Map)['strain_curve'] as List).last as Map)['v'], closeTo(oldStrainToNew(10.0), 0.01));
    expect((((p144['strain_coach'] as Map)['value'] as Map)['target_min']), closeTo(oldStrainToNew(8.0), 1e-9));
    expect(await seriesValue(db, '2030-01-05', 'strain'), closeTo(oldStrainToNew(10.0), 1e-9));
    expect(await seriesValue(db, '2030-01-05', 'rhr'), 54.0);

    // Band day with WHOOP baseline_seed converted; WHOOP/cloud days untouched; no-strain day untouched.
    expect(await seriesValue(db, '2030-01-06', 'strain'), closeTo(oldStrainToNew(9.0), 1e-9));
    expect(await seriesValue(db, '2030-01-07', 'strain'), 11.5);
    expect(await seriesValue(db, '2030-01-08', 'strain'), 12.5);
    final noStrain = (await db.query('day_result', where: "day_id = '2030-01-09'")).single;
    expect(noStrain['computed_at'], 1000);

    // baselines('crossday') and wake_day_features converted, without JSON mark.
    final cd = jsonDecode((await LocalDb.baseline('crossday'))!['payload_json'] as String) as Map;
    expect(cd.containsKey('strain_scale_v'), isFalse);
    expect(((cd['strain_coach'] as Map)['value'] as Map)['target_min'], closeTo(oldStrainToNew(8.0), 1e-9));
    expect(((cd['strain_coach'] as Map)['value'] as Map)['target_max'], closeTo(oldStrainToNew(12.0), 1e-9));
    final wake = jsonDecode((await db.query('wake_day_features')).single['payload_json'] as String) as Map;
    expect(wake.containsKey('strain_scale_v'), isFalse);
    expect(wake['strain'], closeTo(oldStrainToNew(10.0), 1e-9));
    expect(wake['active_min'], 45);

    // Reopen again: nothing changes.
    await LocalDb.close();
    final db2 = await LocalDb.instance;
    expect(await seriesValue(db2, '2030-01-05', 'strain'), closeTo(oldStrainToNew(10.0), 1e-9));
    expect((await db2.query('day_result', where: "day_id = '2030-01-05' AND algo_version = 144")).single['computed_at'], firstAt);
    expect((await LocalDb.session('s_own'))!['strain'], closeTo(oldStrainToNew(10.0), 1e-9));
  });

  test('mid-transaction failure rolls back without quarantine, defers derive/uploads, next open converts', () async {
    SharedPreferences.setMockInitialValues({});
    HsStrainPush.resetForTest();
    HsSynthesisPush.resetForTest();
    HsReadinessBrief.resetForTest();
    await seedOldDb('rollback', (db) async {
      await insertSession(db, 's_rb', strain: 10.0);
      await insertDay(db, '2030-02-01', seriesStrain: 10.0, payload: {
        'date': '2030-02-01', 'scalars': {'strain': 10.0},
      });
      await db.execute(
        "CREATE TRIGGER fail_mid_convert BEFORE UPDATE ON metric_series "
        "BEGIN SELECT RAISE(ABORT, 'simulated disk full'); END",
      );
    });

    final db = await LocalDb.instance;
    expect(db.isOpen, isTrue);
    expect(LocalDb.lastRebuild, isNull, reason: 'must never quarantine on conversion failure');
    expect(LocalDb.strainScaleReady, isFalse);
    expect(await hasStrainScaleColumn(db), isFalse);
    // All earlier writes in the transaction rolled back.
    expect((await LocalDb.session('s_rb'))!['strain'], 10.0);
    expect(await seriesValue(db, '2030-02-01', 'strain'), 10.0);

    // DerivationEngine.run / runDays / finalizeImport all defer and report the reason.
    const profile = Profile(ageYears: 30, weightKg: 70, heightCm: 175, sex: 'm');
    final eng = DerivationEngine();
    String? outcomeErr;
    expect(await eng.run(profile, onOutcome: (_, e) => outcomeErr = e), 0);
    expect(outcomeErr, 'strain_scale_not_ready');
    expect(eng.lastRunError, 'strain_scale_not_ready');
    eng.lastRunError = null;
    expect(await eng.runDays(profile, {'2030-02-01'}), 0);
    expect(eng.lastRunError, 'strain_scale_not_ready');
    eng.lastRunError = null;
    await eng.finalizeImport(profile);
    expect(eng.lastRunError, 'strain_scale_not_ready');

    // Strain-carrying uploads do not run while strainScaleReady is false.
    expect(await HsVitalsCollector(days: const HsLocalDays()).collect(), isEmpty);
    final server = FakeServer();
    final q = HsUploadQueue(transport: server, token: () => 'tok', onUnauthorized: () async {}, onGateOff: () async {});
    var wNow = DateTime.fromMillisecondsSinceEpoch(1893499000 * 1000);
    final w = HsWorkouts(source: _MemSessions([
      {'id': 'suggestion:x', 'source': 'auto', 'status': 'done', 'type': 'run',
       'start_ts': 1893500000, 'end_ts': 1893501800, 'strain': 10.0},
    ]), now: () => wNow);
    await w.begin();
    wNow = DateTime.fromMillisecondsSinceEpoch(1893503600 * 1000);
    await w.collect(q, (_) async => true);
    expect(q.pendingActivities, isEmpty);

    await db.insert('sibling_session', {
      'id': 'run-0001-abcd', 'app': 'run', 'kind': 'run',
      'start_ts': 1893500000, 'end_ts': 1893501800, 'open': 0, 'deleted': 0, 'sent_at': 1893501810,
    });
    var pushed = 0;
    await HsStrainPush.run(
      db: db, nowSec: 1893503600, score: (a, b) async => (strain: 10.0, covered: 1.0, after: true),
      transport: (_, __) async { pushed++; return HsStrainResult.sent; },
      installed: () async => {'app.runsupreme'},
    );
    await HsSynthesisPush.run(
      db: db, nowSec: 1893503600,
      transport: (_, __) async { pushed++; return HsStrainResult.sent; },
      installed: () async => {'app.runsupreme'},
    );
    await HsReadinessBrief.refresh(
      force: true,
      read: (_) async => const HsBriefInputs(recovery: 70, strainToday: 10.0),
      send: (_) async { pushed++; },
    );
    expect(pushed, 0);

    // Host progress & vitals uploads stay silent too.
    final host = HsOverlayHost(
      transport: server, tokens: MemoryTokens('tok'), dataDir: null, stateStore: MemoryOverlayStateStore(),
      now: () => DateTime(2030, 2, 1, 12),
      progress: () async => const HsProgressSeries(recovery: [70], strain: [10], rhr: [55], hrv: [60], sleepMin: [440]),
      vitalsSource: () async => [HsVital(day: '2030-02-01', metric: 'strain', value: 10.0, computedAt: DateTime.utc(2030, 2, 1))],
    );
    host.vitals.enabled = true;
    await host.load();
    await host.collect();
    expect(server.sent.where((r) => r.path == '/v1/overlay/progress' || r.path == '/v1/overlay/vitals'), isEmpty);

    // Next open (trigger removed) converts everything and marks ready.
    await db.execute('DROP TRIGGER fail_mid_convert');
    await LocalDb.close();
    final db2 = await LocalDb.instance;
    expect(LocalDb.strainScaleReady, isTrue);
    expect(await hasStrainScaleColumn(db2), isTrue);
    expect((await LocalDb.session('s_rb'))!['strain'], closeTo(oldStrainToNew(10.0), 1e-9));
    expect(await seriesValue(db2, '2030-02-01', 'strain'), closeTo(oldStrainToNew(10.0), 1e-9));
  });

  test('one malformed bundle and one wrong column type leave those rows alone and convert the rest', () async {
    await seedOldDb('malformed', (db) async {
      await insertSession(db, 's_good', strain: 10.0);
      await insertSession(db, 's_bad_type', strain: 'not-a-number', startTs: 1893510000);
      await db.insert('day_result', {
        'day_id': '2030-02-10', 'algo_version': 144,
        'payload_json': '{broken "strain": 10', 'window_json': '{}',
        'computed_at': 1000, 'finalized': 1, 'skipped': 0, 'partial': 0, 'imported': 0,
      });
      await insertDay(db, '2030-02-11', seriesStrain: 10.0, payload: {
        'date': '2030-02-11', 'scalars': {'strain': 10.0},
      });
      await insertDay(db, '2030-02-12', payload: {'date': '2030-02-12', 'scalars': {'strain': 9.0}});
      await db.insert('metric_series', {'date': '2030-02-12', 'key': 'strain', 'value': 'wrong-type'});
    });

    final db = await LocalDb.instance;
    expect(LocalDb.strainScaleReady, isTrue);
    expect(await hasStrainScaleColumn(db), isTrue);
    expect((await LocalDb.session('s_good'))!['strain'], closeTo(oldStrainToNew(10.0), 1e-9));
    expect((await LocalDb.session('s_bad_type'))!['strain'], 'not-a-number');
    expect((await db.query('day_result', where: "day_id = '2030-02-10'")).single['payload_json'], '{broken "strain": 10');
    expect(await seriesValue(db, '2030-02-11', 'strain'), closeTo(oldStrainToNew(10.0), 1e-9));
    expect((await db.query('metric_series', where: "date = '2030-02-12' AND key = 'strain'")).single['value'], 'wrong-type');
  });

  test('restore of old backup converts only rows from source; new backup converts nothing', () async {
    // 1. Build an OLD backup (no sessions.strain_scale_v).
    final oldPath = p.join(tmp.path, 'old_backup.db');
    await databaseFactory.deleteDatabase(oldPath);
    final oldSrc = await seedOldDb('src_old', (db) async {
      await insertSession(db, 's_local', strain: 8.0, startTs: 1893600000);
      await insertSession(db, 's_from_old', strain: 10.0, startTs: 1893610000);
      await insertSession(db, 'whoop_bak', strain: 11.0, source: 'whoop', startTs: 1893620000);
      await insertDay(db, '2030-03-01', seriesStrain: 10.0, payload: {'date': '2030-03-01', 'scalars': {'strain': 10.0}});
      await insertDay(db, '2030-03-02', imported: 1, source: 'whoop_export', seriesStrain: 11.4,
          payload: {'date': '2030-03-02', 'imported': true, 'source': 'whoop_export', 'scalars': {'strain': 11.4}});
      await insertDay(db, '2030-03-10', seriesStrain: 7.0, payload: {'date': '2030-03-10', 'scalars': {'strain': 7.0}});
      await insertDay(db, '2030-03-11', finalized: 0, seriesStrain: 9.0, payload: {'date': '2030-03-11', 'scalars': {'strain': 9.0}});
      await db.insert('baselines', {
        'key': 'crossday',
        'payload_json': jsonEncode({'strain_coach': {'value': {'target_min': 8.0, 'target_max': 12.0}}}),
        'updated_at': 1000,
      });
    });
    File(oldSrc).copySync(oldPath);

    // 2. Build a NEW backup (has sessions.strain_scale_v).
    final newPath = p.join(tmp.path, 'new_backup.db');
    await databaseFactory.deleteDatabase(newPath);
    final newSrc = await freshDbName('src_new');
    final newDb = await LocalDb.instance;
    await insertSession(newDb, 's_from_new', strain: 14.0, startTs: 1893630000);
    await insertDay(newDb, '2030-04-01', seriesStrain: 14.0, payload: {'date': '2030-04-01', 'scalars': {'strain': 14.0}});
    await LocalDb.close();
    File(newSrc).copySync(newPath);

    // 3. Open converted local DB with existing local sessions & days (finalized + unfinalized).
    await freshDbName('dest_local');
    final db = await LocalDb.instance;
    await insertSession(db, 's_local', strain: 14.5, startTs: 1893600000);
    await insertDay(db, '2030-03-10', finalized: 1, seriesStrain: 15.0, payload: {'date': '2030-03-10', 'scalars': {'strain': 15.0}});
    await insertDay(db, '2030-03-11', finalized: 0, seriesStrain: 13.0, payload: {'date': '2030-03-11', 'scalars': {'strain': 13.0}});
    await insertDay(db, '2030-03-12', finalized: 0, seriesStrain: 12.0, payload: {'date': '2030-03-12', 'scalars': {'strain': 12.0}});

    await LocalDb.importFromDbFile(oldPath);
    // Local session & finalized day & untouched unfinalized day stay on their v2 figures.
    expect((await LocalDb.session('s_local'))!['strain'], 14.5);
    expect(await seriesValue(db, '2030-03-10', 'strain'), 15.0);
    expect(await seriesValue(db, '2030-03-12', 'strain'), 12.0);
    // Rows taken from old backup are converted (including overwritten unfinalized day).
    expect((await LocalDb.session('s_from_old'))!['strain'], closeTo(oldStrainToNew(10.0), 1e-9));
    expect(await seriesValue(db, '2030-03-01', 'strain'), closeTo(oldStrainToNew(10.0), 1e-9));
    expect(await seriesValue(db, '2030-03-11', 'strain'), closeTo(oldStrainToNew(9.0), 1e-9));
    // WHOOP rows from old backup are NOT converted.
    expect((await LocalDb.session('whoop_bak'))!['strain'], 11.0);
    expect(await seriesValue(db, '2030-03-02', 'strain'), 11.4);
    // Restored crossday (local had none) is converted.
    final cd = jsonDecode((await LocalDb.baseline('crossday'))!['payload_json'] as String) as Map;
    expect(((cd['strain_coach'] as Map)['value'] as Map)['target_min'], closeTo(oldStrainToNew(8.0), 1e-9));

    // 4. Restore of a NEW backup converts nothing.
    await LocalDb.importFromDbFile(newPath);
    expect((await LocalDb.session('s_from_new'))!['strain'], 14.0);
    expect(await seriesValue(db, '2030-04-01', 'strain'), 14.0);
  });

  test('rebuild/salvage of an unopenable old database converts salvaged figures onto scale 2', () async {
    await seedOldDb('salvage_old', (db) async {
      await insertSession(db, 's_salvage', strain: 10.0);
      await insertDay(db, '2030-05-01', seriesStrain: 10.0, payload: {'date': '2030-05-01', 'scalars': {'strain': 10.0}});
      // Break an unrelated table so _repairOpenSchema throws and triggers _openOrRebuild.
      await db.execute('DROP TABLE sync_quarantine');
      await db.execute('CREATE TABLE sync_quarantine (bogus INTEGER)');
    });

    final db = await LocalDb.instance;
    expect(LocalDb.lastRebuild, isNotNull);
    expect(LocalDb.strainScaleReady, isTrue);
    expect(await hasStrainScaleColumn(db), isTrue);
    expect((await LocalDb.session('s_salvage'))!['strain'], closeTo(oldStrainToNew(10.0), 1e-9));
    expect(await seriesValue(db, '2030-05-01', 'strain'), closeTo(oldStrainToNew(10.0), 1e-9));
  });
}
