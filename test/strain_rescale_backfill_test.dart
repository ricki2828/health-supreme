// Tests for one-time onOpen + restore/salvage strain scale conversion.
// Real sqflite ffi; all figures and dates are invented.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/strain_backfill.dart'
    show
        StrainScaleConversionException,
        convertDatabaseStrainScale,
        hasStrainScaleColumn;
import 'package:openstrap_edge/compute/strain_scale.dart' show oldStrainToNew;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/disk_space.dart' show debugFreeDiskBytes;
import 'package:openstrap_edge/data/series_codec.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  var seq = 0;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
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
  Future<String> seedOldDb(
    String tag,
    Future<void> Function(Database db) seed,
  ) async {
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
    int skipped = 0,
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
      'skipped': skipped,
      'partial': 0,
      'imported': imported,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    if (source != null) {
      await db.insert('metric_series_version', {
        'date': dayId,
        'algo_version': algoVersion,
        'source': source,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    if (seriesStrain != null) {
      await db.insert('metric_series', {
        'date': dayId,
        'key': 'strain',
        'value': seriesStrain,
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
    'id': id,
    'start_ts': startTs,
    'end_ts': startTs + 1800,
    'type': 'run',
    'status': 'done',
    'strain': strain,
    'source': source,
    'created_at': startTs,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<double?> seriesValue(Database db, String day, String key) async {
    final r = await db.query(
      'metric_series',
      where: 'date = ? AND key = ?',
      whereArgs: [day, key],
    );
    return r.isEmpty ? null : (r.first['value'] as num?)?.toDouble();
  }

  test(
    'new install gets strain_scale_v DEFAULT 2, repair does not add it, export keeps it',
    () async {
      await freshDbName('new_install');
      final db = await LocalDb.instance;
      expect(LocalDb.schemaVersion, 63);
      final cols = await db.rawQuery('PRAGMA table_info(sessions)');
      final col = cols.firstWhere((c) => c['name'] == 'strain_scale_v');
      expect(col['notnull'], 1);
      expect(col['dflt_value'], '2');

      await LocalDb.putSession({
        'id': 's_new',
        'start_ts': 1893500000,
        'end_ts': 1893501800,
        'type': 'run',
        'status': 'done',
        'strain': 13.2,
        'created_at': 1893500000,
      });
      expect((await LocalDb.session('s_new'))!['strain_scale_v'], 2);

      // Exported copy contains sessions.strain_scale_v.
      final exported = await LocalDb.exportCopy(includePrefs: false, into: tmp);
      addTearDown(() => databaseFactory.deleteDatabase(exported));
      final expDb = await databaseFactory.openDatabase(
        exported,
        options: OpenDatabaseOptions(readOnly: true),
      );
      expect(await hasStrainScaleColumn(expDb), isTrue);
      await expDb.close();

      // _repairOpenSchema alone must NOT add strain_scale_v without converting.
      final rawPath = p.join(tmp.path, 'repair_only.db');
      final rawDb = await databaseFactory.openDatabase(
        rawPath,
        options: OpenDatabaseOptions(version: 63),
      );
      await LocalDb.repairOpenSchemaForTest(rawDb);
      expect(await hasStrainScaleColumn(rawDb), isFalse);
      await rawDb.close();
    },
  );

  test(
    'old database converts all own figures once, respects WHOOP/seed/both curves/target keys, and reopen is a no-op',
    () async {
      await seedOldDb('old_full', (db) async {
        await insertSession(db, 's_own', strain: 10.0);
        await insertSession(
          db,
          'whoop_1',
          strain: 11.0,
          source: 'whoop',
          startTs: 1893510000,
        );
        await insertSession(
          db,
          's_cloud',
          strain: 12.0,
          source: 'cloud',
          startTs: 1893520000,
        );

        // Older algo_version (140, legacy [{t,v}] curve + coach.strain_target with value)
        await insertDay(
          db,
          '2030-01-05',
          algoVersion: 140,
          computedAt: 500,
          source: null,
          payload: {
            'date': '2030-01-05',
            'scalars': {'strain': 8.0, 'rhr': 54.0},
            'clinical': {
              'strain': {'value': 8.0, 'confidence': 0.7},
            },
            'series': {
              'strain_curve': [
                {'t': 1893801600, 'v': 3.5},
                {'t': 1893805200, 'v': 8.0},
              ],
              'hr_curve': [
                {'t': 1893801600, 'v': 120},
              ],
            },
            'coach': {
              'strain_target': {'low': 9.0, 'high': 13.0, 'value': 11.0},
            },
          },
        );
        // Served algo_version (144, SeriesCodec columnar 3-point curve + strain_coach)
        await insertDay(
          db,
          '2030-01-05',
          algoVersion: 144,
          computedAt: 1000,
          seriesStrain: 10.0,
          columnar: true,
          payload: {
            'date': '2030-01-05',
            'scalars': {'strain': 10.0, 'rhr': 54.0},
            'clinical': {
              'strain': {'value': 10.0, 'confidence': 0.8},
            },
            'series': {
              'strain_curve': [
                {'t': 1893801600, 'v': 2.0},
                {'t': 1893805200, 'v': 4.0},
                {'t': 1893808800, 'v': 10.0},
              ],
              'hr_curve': [
                {'t': 1893801600, 'v': 125},
              ],
            },
            'strain_coach': {
              'value': {'target_min': 8.0, 'target_max': 12.0},
            },
          },
        );
        await db.insert('metric_series', {
          'date': '2030-01-05',
          'key': 'rhr',
          'value': 54.0,
        });

        // Band day with WHOOP baseline_seed and coach.strain_target WITHOUT 'value' key.
        await insertDay(
          db,
          '2030-01-06',
          computedAt: 1000,
          seriesStrain: 9.0,
          payload: {
            'date': '2030-01-06',
            'baseline_seed': {'source': 'whoop_export', 'days': 14},
            'scalars': {'strain': 9.0},
            'coach': {
              'strain_target': {'low': 8.0, 'high': 12.0},
            },
          },
        );
        // WHOOP day -> NEVER converted.
        await insertDay(
          db,
          '2030-01-07',
          computedAt: 1000,
          imported: 1,
          source: 'whoop_export',
          seriesStrain: 11.5,
          payload: {
            'date': '2030-01-07',
            'imported': true,
            'source': 'whoop_export',
            'scalars': {'strain': 11.5},
            'clinical': {
              'strain': {'value': 11.5},
            },
          },
        );
        // Cloud day (without imported=1 column) -> NEVER converted.
        await insertDay(
          db,
          '2030-01-08',
          computedAt: 1000,
          source: 'cloud_v2',
          seriesStrain: 12.5,
          payload: {
            'date': '2030-01-08',
            'source': 'cloud_v2',
            'scalars': {'strain': 12.5},
          },
        );
        // Own day without any strain -> untouched (computed_at stays 1000).
        await insertDay(
          db,
          '2030-01-09',
          computedAt: 1000,
          payload: {
            'date': '2030-01-09',
            'scalars': {'rhr': 56.0},
          },
        );

        await db.insert('baselines', {
          'key': 'crossday',
          'payload_json': jsonEncode({
            'strain_coach': {
              'value': {'target_min': 8.0, 'target_max': 12.0},
            },
            'n_days': 20,
          }),
          'updated_at': 1000,
        });
        await db.insert('wake_day_features', {
          'day_id': '2030-01-05',
          'algo_version': 144,
          'payload_json': jsonEncode({'strain': 10.0, 'active_min': 45}),
          'computed_at': 1000,
        });
      });

      final db = await LocalDb.instance;
      expect(await hasStrainScaleColumn(db), isTrue);

      // Sessions: own converted, WHOOP & cloud unchanged.
      expect(
        (await LocalDb.session('s_own'))!['strain'],
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect((await LocalDb.session('whoop_1'))!['strain'], 11.0);
      expect((await LocalDb.session('s_cloud'))!['strain'], 12.0);

      // Day 2030-01-05: BOTH algo versions converted, computed_at raised, both curve forms, no JSON mark.
      final v140 = (await db.query(
        'day_result',
        where: "day_id = '2030-01-05' AND algo_version = 140",
      )).single;
      expect((v140['computed_at'] as int), greaterThan(500));
      final p140 =
          jsonDecode(v140['payload_json'] as String) as Map<String, dynamic>;
      expect(p140.containsKey('strain_scale_v'), isFalse);
      expect(
        (p140['scalars'] as Map)['strain'],
        closeTo(oldStrainToNew(8.0), 1e-9),
      );
      expect((p140['scalars'] as Map)['rhr'], 54.0);
      expect(
        ((p140['clinical'] as Map)['strain'] as Map)['value'],
        closeTo(oldStrainToNew(8.0), 1e-9),
      );
      expect(
        (((p140['series'] as Map)['strain_curve'] as List).last as Map)['v'],
        closeTo(oldStrainToNew(8.0), 0.01),
      );
      expect(
        (((p140['series'] as Map)['hr_curve'] as List).single as Map)['v'],
        120,
      );
      final tgt = (p140['coach'] as Map)['strain_target'] as Map;
      expect(tgt['low'], closeTo(oldStrainToNew(9.0), 1e-9));
      expect(tgt['high'], closeTo(oldStrainToNew(13.0), 1e-9));
      expect(
        tgt['value'],
        closeTo((oldStrainToNew(9.0) + oldStrainToNew(13.0)) / 2, 1e-9),
      );

      final v144 = (await db.query(
        'day_result',
        where: "day_id = '2030-01-05' AND algo_version = 144",
      )).single;
      final firstAt = v144['computed_at'] as int;
      expect(firstAt, greaterThan(1000));
      final p144Raw =
          jsonDecode(v144['payload_json'] as String) as Map<String, dynamic>;
      expect(p144Raw.containsKey('strain_scale_v'), isFalse);
      // Columnar form preserved in raw stored JSON and decoded cleanly.
      final rawCurve = (p144Raw['series'] as Map)['strain_curve'];
      expect(rawCurve, isA<Map>());
      expect(
        ((rawCurve as Map)['v'] as List).last,
        closeTo(oldStrainToNew(10.0), 0.01),
      );
      final p144 = SeriesCodec.decodePayloadJson(v144['payload_json'])!;
      expect(
        (p144['scalars'] as Map)['strain'],
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        (((p144['series'] as Map)['strain_curve'] as List).last as Map)['v'],
        closeTo(oldStrainToNew(10.0), 0.01),
      );
      expect(
        (((p144['strain_coach'] as Map)['value'] as Map)['target_min']),
        closeTo(oldStrainToNew(8.0), 1e-9),
      );
      expect(
        await seriesValue(db, '2030-01-05', 'strain'),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(await seriesValue(db, '2030-01-05', 'rhr'), 54.0);

      // Band day with WHOOP baseline_seed converted; target must NOT gain a 'value' key.
      expect(
        await seriesValue(db, '2030-01-06', 'strain'),
        closeTo(oldStrainToNew(9.0), 1e-9),
      );
      final d6 = jsonDecode(
        (await db.query('day_result', where: "day_id = '2030-01-06'"))
            .single['payload_json'] as String,
      ) as Map;
      final d6Target = (d6['coach'] as Map)['strain_target'] as Map;
      expect(d6Target['low'], closeTo(oldStrainToNew(8.0), 1e-9));
      expect(d6Target['high'], closeTo(oldStrainToNew(12.0), 1e-9));
      expect(d6Target.containsKey('value'), isFalse);

      // WHOOP/cloud days untouched; no-strain day untouched.
      expect(await seriesValue(db, '2030-01-07', 'strain'), 11.5);
      expect(await seriesValue(db, '2030-01-08', 'strain'), 12.5);
      final noStrain = (await db.query(
        'day_result',
        where: "day_id = '2030-01-09'",
      )).single;
      expect(noStrain['computed_at'], 1000);

      // baselines('crossday') and wake_day_features converted, without JSON mark.
      final cd = jsonDecode(
        (await LocalDb.baseline('crossday'))!['payload_json'] as String,
      ) as Map;
      expect(cd.containsKey('strain_scale_v'), isFalse);
      expect(
        ((cd['strain_coach'] as Map)['value'] as Map)['target_min'],
        closeTo(oldStrainToNew(8.0), 1e-9),
      );
      expect(
        ((cd['strain_coach'] as Map)['value'] as Map)['target_max'],
        closeTo(oldStrainToNew(12.0), 1e-9),
      );
      final wake = jsonDecode(
        (await db.query('wake_day_features')).single['payload_json'] as String,
      ) as Map;
      expect(wake.containsKey('strain_scale_v'), isFalse);
      expect(wake['strain'], closeTo(oldStrainToNew(10.0), 1e-9));
      expect(wake['active_min'], 45);

      // Reopen again: nothing changes.
      await LocalDb.close();
      final db2 = await LocalDb.instance;
      expect(
        await seriesValue(db2, '2030-01-05', 'strain'),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        (await db2.query(
          'day_result',
          where: "day_id = '2030-01-05' AND algo_version = 144",
        )).single['computed_at'],
        firstAt,
      );
      expect(
        (await LocalDb.session('s_own'))!['strain'],
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
    },
  );

  test(
    'metric_series converts own points without/skipped/unreadable day_result and protects imported days even without strain',
    () async {
      await seedOldDb('series_edges', (db) async {
        // No day_result at all -> own, MUST convert.
        await db.insert('metric_series', {
          'date': '2030-01-20',
          'key': 'strain',
          'value': 10.0,
        });
        // Skipped non-imported day_result -> MUST convert.
        await insertDay(
          db,
          '2030-01-21',
          skipped: 1,
          seriesStrain: 9.0,
          payload: {'date': '2030-01-21', 'scalars': {'strain': 9.0}},
        );
        // Unreadable/malformed non-imported day_result -> MUST convert.
        await db.insert('day_result', {
          'day_id': '2030-01-22',
          'algo_version': 144,
          'payload_json': '{unreadable "strain": 8.0',
          'window_json': '{}',
          'computed_at': 1000,
          'finalized': 1,
          'skipped': 0,
          'partial': 0,
          'imported': 0,
        });
        await db.insert('metric_series', {
          'date': '2030-01-22',
          'key': 'strain',
          'value': 8.0,
        });
        // No day_result, but metric_series_version says whoop_export -> MUST NOT convert.
        await db.insert('metric_series_version', {
          'date': '2030-01-23',
          'algo_version': 144,
          'source': 'whoop_export',
        });
        await db.insert('metric_series', {
          'date': '2030-01-23',
          'key': 'strain',
          'value': 11.0,
        });
        // Served day_result has imported=0 column, top-level source=whoop_export, NO strain key -> MUST NOT convert.
        await insertDay(
          db,
          '2030-01-25',
          imported: 0,
          source: null,
          seriesStrain: 11.5,
          payload: {
            'date': '2030-01-25',
            'source': 'whoop_export',
            'scalars': {'rhr': 53.0},
          },
        );
        // Served day_result has imported=0 column, top-level imported=true, NO strain key -> MUST NOT convert.
        await insertDay(
          db,
          '2030-01-26',
          imported: 0,
          source: null,
          seriesStrain: 12.5,
          payload: {
            'date': '2030-01-26',
            'imported': true,
            'scalars': {'rhr': 54.0},
          },
        );
      });

      final db = await LocalDb.instance;
      expect(
        await seriesValue(db, '2030-01-20', 'strain'),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        await seriesValue(db, '2030-01-21', 'strain'),
        closeTo(oldStrainToNew(9.0), 1e-9),
      );
      expect(
        await seriesValue(db, '2030-01-22', 'strain'),
        closeTo(oldStrainToNew(8.0), 1e-9),
      );
      expect(await seriesValue(db, '2030-01-23', 'strain'), 11.0);
      expect(await seriesValue(db, '2030-01-25', 'strain'), 11.5);
      expect(await seriesValue(db, '2030-01-26', 'strain'), 12.5);
    },
  );

  test(
    'transient mid-transaction failure rethrows without quarantine, hides payload, leaves DB unchanged, and next open converts',
    () async {
      const canary = 'canary_private_payload_99';
      final dbPath = await seedOldDb('rollback_transient', (db) async {
        await insertSession(db, 's_rb', strain: 10.0);
        await insertDay(
          db,
          '2030-02-01',
          seriesStrain: 10.0,
          payload: {
            'date': '2030-02-01',
            'note': canary,
            'scalars': {'strain': 10.0},
          },
        );
        await db.execute(
          "CREATE TRIGGER fail_mid_convert BEFORE UPDATE ON day_result "
          "BEGIN SELECT RAISE(ABORT, 'database or disk is full (code 13 SQLITE_FULL)'); END",
        );
      });

      Object? caught;
      try {
        await LocalDb.instance;
      } catch (e) {
        caught = e;
      }
      expect(caught, isA<StrainScaleConversionException>());
      expect(LocalDb.isTransientOpenError(caught!), isTrue);
      expect(
        LocalDb.lastRebuild,
        isNull,
        reason: 'transient conversion failure must not quarantine',
      );
      final text = '$caught';
      expect(text, contains('disk is full'));
      expect(text, isNot(contains(canary)));
      expect(text, isNot(contains('payload_json')));
      expect(text, isNot(contains('parameters:')));
      expect(text, isNot(contains('args [')));

      // Database file is untouched and all writes rolled back.
      final check = await databaseFactory.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      expect(await hasStrainScaleColumn(check), isFalse);
      expect(
        (await check.query('sessions', where: "id = 's_rb'")).single['strain'],
        10.0,
      );
      expect(await seriesValue(check, '2030-02-01', 'strain'), 10.0);
      await check.close();

      // Remove trigger and reopen: next open converts everything cleanly.
      final fix = await databaseFactory.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await fix.execute('DROP TRIGGER fail_mid_convert');
      await fix.close();

      final db2 = await LocalDb.instance;
      expect(LocalDb.lastRebuild, isNull);
      expect(await hasStrainScaleColumn(db2), isTrue);
      expect(
        (await LocalDb.session('s_rb'))!['strain'],
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        await seriesValue(db2, '2030-02-01', 'strain'),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
    },
  );

  test(
    'a full disk is still named when the plugin fails to roll back afterwards',
    () async {
      final path = await seedOldDb('hidden_error', (db) async {
        await insertSession(db, 's_hidden', strain: 10.0);
        await db.execute(
          "CREATE TRIGGER fail_full BEFORE UPDATE ON sessions "
          "BEGIN SELECT RAISE(ABORT, 'database or disk is full (code 13 SQLITE_FULL)'); END",
        );
      });
      final db = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await expectLater(
        convertDatabaseStrainScale(_RollbackFails(db)),
        throwsA(
          isA<StrainScaleConversionException>()
              .having((e) => e.result, 'result', contains('disk is full'))
              .having(
                (e) => e.result,
                'result',
                isNot(contains('cannot rollback')),
              ),
        ),
      );
      expect(await hasStrainScaleColumn(db), isFalse);
      await db.close();
    },
  );

  test(
    'one malformed bundle and one wrong column type leave those rows alone and convert the rest',
    () async {
      await seedOldDb('malformed', (db) async {
        await insertSession(db, 's_good', strain: 10.0);
        await insertSession(
          db,
          's_bad_type',
          strain: 'not-a-number',
          startTs: 1893510000,
        );
        await db.insert('day_result', {
          'day_id': '2030-02-10',
          'algo_version': 144,
          'payload_json': '{broken "strain": 10',
          'window_json': '{}',
          'computed_at': 1000,
          'finalized': 1,
          'skipped': 0,
          'partial': 0,
          'imported': 0,
        });
        await insertDay(
          db,
          '2030-02-11',
          seriesStrain: 10.0,
          payload: {
            'date': '2030-02-11',
            'scalars': {'strain': 10.0},
          },
        );
        await insertDay(
          db,
          '2030-02-12',
          payload: {
            'date': '2030-02-12',
            'scalars': {'strain': 9.0},
          },
        );
        await db.insert('metric_series', {
          'date': '2030-02-12',
          'key': 'strain',
          'value': 'wrong-type',
        });
      });

      final db = await LocalDb.instance;
      expect(await hasStrainScaleColumn(db), isTrue);
      expect(
        (await LocalDb.session('s_good'))!['strain'],
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect((await LocalDb.session('s_bad_type'))!['strain'], 'not-a-number');
      expect(
        (await db.query(
          'day_result',
          where: "day_id = '2030-02-10'",
        )).single['payload_json'],
        '{broken "strain": 10',
      );
      expect(
        await seriesValue(db, '2030-02-11', 'strain'),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        (await db.query(
          'metric_series',
          where: "date = '2030-02-12' AND key = 'strain'",
        )).single['value'],
        'wrong-type',
      );
    },
  );

  test(
    'restore old / new / over local rows / twice converts temp copy only and never alters source file',
    () async {
      // 1. Build an OLD backup (no sessions.strain_scale_v).
      final oldPath = p.join(tmp.path, 'old_backup.db');
      await databaseFactory.deleteDatabase(oldPath);
      final oldSrc = await seedOldDb('src_old', (db) async {
        await insertSession(db, 's_local', strain: 8.0, startTs: 1893600000);
        await insertSession(db, 's_from_old', strain: 10.0, startTs: 1893610000);
        await insertSession(
          db,
          'whoop_bak',
          strain: 11.0,
          source: 'whoop',
          startTs: 1893620000,
        );
        await insertDay(
          db,
          '2030-03-01',
          seriesStrain: 10.0,
          payload: {
            'date': '2030-03-01',
            'scalars': {'strain': 10.0},
          },
        );
        await insertDay(
          db,
          '2030-03-02',
          imported: 1,
          source: 'whoop_export',
          seriesStrain: 11.4,
          payload: {
            'date': '2030-03-02',
            'imported': true,
            'source': 'whoop_export',
            'scalars': {'strain': 11.4},
          },
        );
        await insertDay(
          db,
          '2030-03-10',
          seriesStrain: 7.0,
          payload: {
            'date': '2030-03-10',
            'scalars': {'strain': 7.0},
          },
        );
        await insertDay(
          db,
          '2030-03-11',
          finalized: 0,
          seriesStrain: 9.0,
          payload: {
            'date': '2030-03-11',
            'scalars': {'strain': 9.0},
          },
        );
        await db.insert('baselines', {
          'key': 'crossday',
          'payload_json': jsonEncode({
            'strain_coach': {
              'value': {'target_min': 8.0, 'target_max': 12.0},
            },
          }),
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
      await insertDay(
        newDb,
        '2030-04-01',
        seriesStrain: 14.0,
        payload: {
          'date': '2030-04-01',
          'scalars': {'strain': 14.0},
        },
      );
      await LocalDb.close();
      File(newSrc).copySync(newPath);

      // 3. Open converted local DB with existing local sessions & days.
      await freshDbName('dest_local');
      final db = await LocalDb.instance;
      await insertSession(db, 's_local', strain: 14.5, startTs: 1893600000);
      await insertDay(
        db,
        '2030-03-10',
        finalized: 1,
        seriesStrain: 15.0,
        payload: {
          'date': '2030-03-10',
          'scalars': {'strain': 15.0},
        },
      );
      await insertDay(
        db,
        '2030-03-11',
        finalized: 0,
        seriesStrain: 13.0,
        payload: {
          'date': '2030-03-11',
          'scalars': {'strain': 13.0},
        },
      );
      await insertDay(
        db,
        '2030-03-12',
        finalized: 0,
        seriesStrain: 12.0,
        payload: {
          'date': '2030-03-12',
          'scalars': {'strain': 12.0},
        },
      );

      await LocalDb.importFromDbFile(oldPath);
      expect((await LocalDb.session('s_local'))!['strain'], 14.5);
      expect(await seriesValue(db, '2030-03-10', 'strain'), 15.0);
      expect(await seriesValue(db, '2030-03-12', 'strain'), 12.0);
      expect(
        (await LocalDb.session('s_from_old'))!['strain'],
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        await seriesValue(db, '2030-03-01', 'strain'),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        await seriesValue(db, '2030-03-11', 'strain'),
        closeTo(oldStrainToNew(9.0), 1e-9),
      );
      expect((await LocalDb.session('whoop_bak'))!['strain'], 11.0);
      expect(await seriesValue(db, '2030-03-02', 'strain'), 11.4);
      final cd = jsonDecode(
        (await LocalDb.baseline('crossday'))!['payload_json'] as String,
      ) as Map;
      expect(
        ((cd['strain_coach'] as Map)['value'] as Map)['target_min'],
        closeTo(oldStrainToNew(8.0), 1e-9),
      );

      // The user's backup file was never modified.
      final orig = await databaseFactory.openDatabase(
        oldPath,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      expect(await hasStrainScaleColumn(orig), isFalse);
      expect(
        (await orig.query('sessions', where: "id = 's_from_old'"))
            .single['strain'],
        10.0,
      );
      await orig.close();

      // 4. Restoring the same old backup a second time never double-converts.
      await LocalDb.importFromDbFile(oldPath);
      expect(
        (await LocalDb.session('s_from_old'))!['strain'],
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        await seriesValue(db, '2030-03-01', 'strain'),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        await seriesValue(db, '2030-03-11', 'strain'),
        closeTo(oldStrainToNew(9.0), 1e-9),
      );

      // 5. Restore of a NEW backup converts nothing.
      await LocalDb.importFromDbFile(newPath);
      expect((await LocalDb.session('s_from_new'))!['strain'], 14.0);
      expect(await seriesValue(db, '2030-04-01', 'strain'), 14.0);
    },
  );

  test(
    'restore of an old backup lacking some tables and columns converts cleanly',
    () async {
      final partialPath = p.join(tmp.path, 'partial_old.db');
      await databaseFactory.deleteDatabase(partialPath);
      final src = await databaseFactory.openDatabase(
        partialPath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await src.execute('''
        CREATE TABLE sessions (
          id TEXT PRIMARY KEY,
          start_ts INTEGER NOT NULL,
          end_ts INTEGER,
          type TEXT NOT NULL,
          status TEXT NOT NULL,
          strain REAL,
          created_at INTEGER NOT NULL
        )
      ''');
      await src.execute('''
        CREATE TABLE day_result (
          day_id TEXT NOT NULL,
          algo_version INTEGER NOT NULL,
          payload_json TEXT NOT NULL,
          window_json TEXT NOT NULL,
          computed_at INTEGER NOT NULL,
          finalized INTEGER NOT NULL DEFAULT 1,
          PRIMARY KEY (day_id, algo_version)
        )
      ''');
      await src.execute('''
        CREATE TABLE metric_series (
          date TEXT NOT NULL,
          key TEXT NOT NULL,
          value REAL,
          PRIMARY KEY (date, key)
        )
      ''');
      await src.insert('sessions', {
        'id': 's_partial',
        'start_ts': 1893700000,
        'end_ts': 1893701800,
        'type': 'run',
        'status': 'done',
        'strain': 10.0,
        'created_at': 1893700000,
      });
      await src.insert('day_result', {
        'day_id': '2030-04-10',
        'algo_version': 144,
        'payload_json': jsonEncode({
          'date': '2030-04-10',
          'scalars': {'strain': 9.0},
        }),
        'window_json': '{}',
        'computed_at': 1000,
        'finalized': 1,
      });
      await src.insert('metric_series', {
        'date': '2030-04-10',
        'key': 'strain',
        'value': 9.0,
      });
      await src.close();

      await freshDbName('dest_partial');
      final db = await LocalDb.instance;
      await LocalDb.importFromDbFile(partialPath);

      expect(
        (await LocalDb.session('s_partial'))!['strain'],
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        await seriesValue(db, '2030-04-10', 'strain'),
        closeTo(oldStrainToNew(9.0), 1e-9),
      );
      final day = jsonDecode(
        (await db.query('day_result', where: "day_id = '2030-04-10'"))
            .single['payload_json'] as String,
      ) as Map;
      expect(
        (day['scalars'] as Map)['strain'],
        closeTo(oldStrainToNew(9.0), 1e-9),
      );
    },
  );

  test(
    'restore that fails during conversion fails loudly before merge and changes nothing',
    () async {
      final failPath = p.join(tmp.path, 'fail_old.db');
      await databaseFactory.deleteDatabase(failPath);
      final failSrc = await seedOldDb('src_fail', (db) async {
        await db.insert('journal', {
          'date': '2030-04-20',
          'tags_json': '[]',
          'note': 'from failing backup',
          'updated_at': 2000,
        });
        await insertSession(db, 's_fail_bak', strain: 10.0, startTs: 1893800000);
        await db.execute(
          "CREATE TRIGGER fail_convert BEFORE UPDATE ON sessions "
          "BEGIN SELECT RAISE(ABORT, 'simulated conversion error'); END",
        );
      });
      File(failSrc).copySync(failPath);

      final spacePath = p.join(tmp.path, 'space_old.db');
      await databaseFactory.deleteDatabase(spacePath);
      final spaceSrc = await seedOldDb('src_space', (db) async {
        await insertSession(db, 's_space', strain: 10.0, startTs: 1893810000);
      });
      File(spaceSrc).copySync(spacePath);

      await freshDbName('dest_fail_check');
      final db = await LocalDb.instance;
      await db.insert('journal', {
        'date': '2030-04-19',
        'tags_json': '[]',
        'note': 'local note',
        'updated_at': 1000,
      });
      final genBefore = LocalDb.storeGeneration;

      await expectLater(
        LocalDb.importFromDbFile(failPath),
        throwsA(isA<StrainScaleConversionException>()),
      );
      expect(LocalDb.storeGeneration, genBefore);
      expect(
        await db.query('journal', where: "date = '2030-04-20'"),
        isEmpty,
        reason: 'nothing may merge when conversion fails',
      );
      expect(await LocalDb.session('s_fail_bak'), isNull);
      expect(
        (await db.query('journal', where: "date = '2030-04-19'"))
            .single['note'],
        'local note',
      );

      // Low disk space also fails loudly before merge.
      debugFreeDiskBytes = () async => 0;
      addTearDown(() => debugFreeDiskBytes = null);
      await expectLater(
        LocalDb.importFromDbFile(spacePath),
        throwsA(isA<FileSystemException>()),
      );
      expect(LocalDb.storeGeneration, genBefore);
      expect(await LocalDb.session('s_space'), isNull);
    },
  );

  test(
    'rebuild/salvage of an unopenable old database converts copy and keeps quarantine file untouched',
    () async {
      await seedOldDb('salvage_old', (db) async {
        await insertSession(db, 's_salvage', strain: 10.0);
        await insertDay(
          db,
          '2030-05-01',
          seriesStrain: 10.0,
          payload: {
            'date': '2030-05-01',
            'scalars': {'strain': 10.0},
          },
        );
        // Break an unrelated table so _repairOpenSchema throws and triggers _openOrRebuild.
        await db.execute('DROP TABLE sync_quarantine');
        await db.execute('CREATE TABLE sync_quarantine (bogus INTEGER)');
      });

      final db = await LocalDb.instance;
      expect(LocalDb.lastRebuild, isNotNull);
      expect(await hasStrainScaleColumn(db), isTrue);
      expect(
        (await LocalDb.session('s_salvage'))!['strain'],
        closeTo(oldStrainToNew(10.0), 1e-9),
      );
      expect(
        await seriesValue(db, '2030-05-01', 'strain'),
        closeTo(oldStrainToNew(10.0), 1e-9),
      );

      // Quarantined file stays untouched on disk.
      final qDb = await databaseFactory.openDatabase(
        LocalDb.lastRebuild!.quarantinePath,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      expect(await hasStrainScaleColumn(qDb), isFalse);
      await qDb.close();
    },
  );

  test(
    'salvage of an unconvertible old database keeps every day, with its old strain figure',
    () async {
      const canary = 'canary_salvage_note_77';
      await seedOldDb('salvage_unconvertible', (db) async {
        await db.insert('journal', {
          'date': '2030-05-10',
          'tags_json': '[]',
          'note': 'kept journal entry',
          'updated_at': 1000,
        });
        await insertSession(db, 's_unconv', strain: 10.0);
        await insertDay(
          db,
          '2030-05-10',
          seriesStrain: 10.0,
          payload: {
            'date': '2030-05-10',
            'note': canary,
            'scalars': {'strain': 10.0, 'rhr': 55.0},
          },
        );
        await db.insert('metric_series', {
          'date': '2030-05-10',
          'key': 'rhr',
          'value': 55.0,
        });
        await db.insert('baselines', {
          'key': 'crossday',
          'payload_json': jsonEncode({
            'strain_coach': {
              'value': {'target_min': 8.0, 'target_max': 12.0},
            },
          }),
          'updated_at': 1000,
        });
        await db.insert('baselines', {
          'key': 'sleep_user_profile',
          'payload_json': jsonEncode({'nights': 5}),
          'updated_at': 1000,
        });
        // Non-transient conversion failure on both live open and temp copy.
        await db.execute(
          "CREATE TRIGGER fail_corrupt BEFORE UPDATE ON day_result "
          "BEGIN SELECT RAISE(ABORT, 'database disk image is malformed (code 11)'); END",
        );
      });

      final db = await LocalDb.instance;
      expect(LocalDb.lastRebuild, isNotNull);
      expect(LocalDb.lastRebuild!.cause, isNot(contains(canary)));
      expect(await hasStrainScaleColumn(db), isTrue);

      // Non-strain data survives.
      expect(
        (await db.query('journal', where: "date = '2030-05-10'"))
            .single['note'],
        'kept journal entry',
      );
      expect(await seriesValue(db, '2030-05-10', 'rhr'), 55.0);
      expect(await LocalDb.baseline('sleep_user_profile'), isNotNull);

      // No day is lost over one figure: the old strain stays as it was.
      expect((await LocalDb.session('s_unconv'))!['strain'], 10.0);
      expect(await seriesValue(db, '2030-05-10', 'strain'), 10.0);
      expect(await db.query('day_result'), hasLength(1));

      // Quarantined file stays untouched.
      final qDb = await databaseFactory.openDatabase(
        LocalDb.lastRebuild!.quarantinePath,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      expect(await hasStrainScaleColumn(qDb), isFalse);
      await qDb.close();
    },
  );
}

// As on Android and iOS: SQLite has rolled back already, so the plugin's own
// ROLLBACK throws and takes the place of the first error.
class _RollbackFails implements Database {
  _RollbackFails(this._db);
  final Database _db;
  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) => _db.rawQuery(sql, arguments);
  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    try {
      return await _db.transaction(action, exclusive: exclusive);
    } catch (_) {
      throw Exception('cannot rollback - no transaction is active');
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
