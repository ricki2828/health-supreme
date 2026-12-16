// "Delete this day" takes every row dated that day, a day export carries the
// same rows, a deleted import stays deleted, a deleted workout takes its
// children, and a restored race shows only the backup's segments.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/health/health_workout_import.dart'
    show HealthWorkoutImporter, deletedUuids;
import 'package:openstrap_edge/import/whoop_import.dart';
import 'package:openstrap_edge/state/app_state.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getApplicationCachePath() async => root;
}

int _sec(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

class _FakeHealth extends Health {
  _FakeHealth(this.points);
  final List<HealthDataPoint> points;

  @override
  Future<void> configure() async {}

  @override
  Future<List<HealthDataPoint>> getHealthDataFromTypes({
    required List<HealthDataType> types,
    required DateTime startTime,
    required DateTime endTime,
    List<RecordingMethod> recordingMethodsToFilter = const [],
  }) async =>
      points;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Fixed past days: nothing here depends on the clock.
  const day = '2026-03-10';
  const next = '2026-03-11';
  final noon = _sec(DateTime(2026, 3, 10, 12));
  final nextNoon = _sec(DateTime(2026, 3, 11, 12));

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    PathProviderPlatform.instance = _FakePathProvider(
      Directory.systemTemp.createTempSync('day_complete_paths').path,
    );
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  tearDownAll(() async {
    await LocalDb.close();
  });

  Future<Database> freshDb(String name) async {
    await LocalDb.close();
    LocalDb.dbName = name;
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, name));
    return LocalDb.instance;
  }

  /// One row per table for the day that starts around [ts].
  Future<void> seedDay(Database db, String date, int ts, String tag) async {
    await db.insert('food_entry', {
      'id': 'food_$tag',
      'date': date,
      'meal': 'lunch',
      'food_key': 'food',
      'label': 'x',
      'created_at': ts,
      'updated_at': ts,
    });
    await db.insert('med_dose', {
      'med_key': 'med',
      'date': date,
      'slot_min': 480,
      'updated_at': ts,
    });
    await db.insert('lab_result', {
      'marker': 'marker',
      'taken_on': date,
      'value': 1.0,
      'unit': 'u',
      'updated_at': ts,
    });
    await db.insert('breathing_session', {
      'started_at': ts * 1000,
      'ended_at': (ts + 60) * 1000,
      'pattern': 'box',
      'seconds': 60,
    });
    await db.insert('ecg_reading', {
      'id': 'ecg_$tag',
      'device_id': 'd',
      'source': 's',
      'wrist': 'left',
      'start_ts': ts,
      'end_ts': ts + 30,
      'result_code': 0,
      'category': 'c',
      'sample_count': 0,
      'status': 'ok',
      'created_at': ts,
    });
    await db.insert('ecg_reading_packet', {
      'reading_id': 'ecg_$tag',
      'ordinal': 0,
      'sequence': 0,
      'sample_count': 0,
      'samples': Uint8List(0),
      'inner_hex': '',
    });
    await db.insert('ecg_raw_packet', {
      'hex': 'linked_$tag',
      'device_id': 'd',
      'strap_seconds': ts,
      'captured_at': ts * 1000,
      'reading_id': 'ecg_$tag',
    });
    await db.insert('ecg_raw_packet', {
      'hex': 'loose_$tag',
      'device_id': 'd',
      'strap_seconds': ts,
      'captured_at': ts * 1000,
    });
    await db.insert('imported_workout', {
      'uuid': 'imp_$tag',
      'start_ts': ts,
      'end_ts': ts + 600,
      'kind': 'RUNNING',
      'source': 'Other app',
    });
    await db.insert('workout_route', {
      'session_id': 'imp_$tag',
      'seq': 0,
      'ts_ms': ts * 1000,
      'lat': 1.0,
      'lng': 2.0,
    });
    await db.insert('imported_measurement', {
      'uuid': 'm_$tag',
      'ts': ts,
      'kind': 'weight',
      'value': 1.0,
      'unit': 'u',
      'source': 's',
    });
    await db.insert('observation', {
      'device_id': 'ring',
      'ts_ms': ts * 1000,
      'date': date,
      'source_kind': 'k',
      'key': 'spo2',
      'value': 1.0,
      'attribution': 'a',
    });
    await db.insert('cycle_symptom', {'date': date, 'symptoms_json': '[]'});
    await db.insert('workout_suggestions', {
      'id': 'sug_$tag',
      'date': date,
      'start_ts': ts,
      'end_ts': ts + 600,
      'created_at': ts,
    });
    await db.insert('sleep_override', {
      'day_id': date,
      'onset_ts': ts,
      'offset_ts': ts + 600,
      'source': 's',
      'created_at': ts,
    });
  }

  Future<void> seedDefs(Database db) async {
    await db.insert('food_def', {'key': 'food', 'label': 'x', 'created_at': 1});
    await db.insert('med_def', {'key': 'med', 'label': 'x', 'created_at': 1});
    await db.insert('lab_marker_def', {
      'key': 'marker',
      'label': 'x',
      'unit': 'u',
      'category': 'c',
      'created_at': 1,
    });
  }

  // Rows per table that one seeded day accounts for.
  const perDay = {
    'food_entry': 1,
    'med_dose': 1,
    'lab_result': 1,
    'breathing_session': 1,
    'ecg_reading': 1,
    'ecg_reading_packet': 1,
    'ecg_raw_packet': 2,
    'imported_workout': 1,
    'workout_route': 1,
    'imported_measurement': 1,
    'observation': 1,
    'cycle_symptom': 1,
    'workout_suggestions': 1,
    'sleep_override': 1,
  };
  const definitions = ['food_def', 'med_def', 'lab_marker_def'];

  Future<Map<String, int>> counts(Database db) async => {
        for (final t in perDay.keys) t: (await db.query(t)).length,
      };

  test('deleting a day takes every row dated that day and no other', () async {
    final db = await freshDb('day_complete_delete.db');
    await seedDefs(db);
    await seedDay(db, day, noon, 'a');
    await seedDay(db, next, nextNoon, 'b');

    await LocalDb.deleteDays({day});

    // A blood test is typed in by hand and has its own delete.
    expect(await counts(db), {...perDay, 'lab_result': 2});
    expect((await db.query('food_entry')).single['id'], 'food_b');
    expect((await db.query('workout_route')).single['session_id'], 'imp_b');
    for (final t in definitions) {
      expect(await db.query(t), hasLength(1), reason: t);
    }
  });

  test('a day export carries what day delete removes, and restores it',
      () async {
    final db = await freshDb('day_complete_export.db');
    await seedDefs(db);
    await seedDay(db, day, noon, 'a');
    await seedDay(db, next, nextNoon, 'b');

    final path = await LocalDb.exportDaysDb({day});
    final out = await databaseFactory.openDatabase(path,
        options: OpenDatabaseOptions(readOnly: true));
    expect(await counts(out), perDay);
    for (final t in definitions) {
      expect(await out.query(t), hasLength(1), reason: t);
    }
    await out.close();

    await LocalDb.deleteDays({day});
    await LocalDb.importFromDbFile(path);
    expect(await counts(db),
        {for (final e in perDay.entries) e.key: e.value * 2});
    await File(path).delete();
  });

  test('day delete keeps a deleted import from coming back', () async {
    final db = await freshDb('day_complete_tombstone.db');
    await db.insert('sessions', {
      'id': 'whoop_$noon',
      'start_ts': noon,
      'end_ts': noon + 600,
      'type': 'run',
      'status': 'done',
      'source': 'whoop',
      'created_at': 1,
    });
    await db.insert('imported_workout', {
      'uuid': 'health-uuid',
      'start_ts': noon,
      'end_ts': noon + 600,
      'kind': 'RUNNING',
      'source': 'Other app',
    });

    await AppState.forTesting().deleteDays({day});

    expect(await WhoopImporter.deletedWorkoutIds(), contains('whoop_$noon'));
    expect(await deletedUuids(), contains('health-uuid'));
  });

  test('deleting a workout takes its strap heart rate, mask and tally',
      () async {
    final db = await freshDb('day_complete_session.db');
    await db.insert('sessions', {
      'id': 'w1',
      'start_ts': noon,
      'end_ts': noon + 600,
      'type': 'run',
      'status': 'done',
      'created_at': 1,
    });
    await db.insert('external_hr',
        {'ts': noon, 'source': 'strap', 'hr': 120, 'session_id': 'w1'});
    await db.insert('session_score_mask', {'session_id': 'w1'});
    await db.insert('live_workout_tally', {
      'workout_id': 'w1',
      'updated_ts': noon,
      'per_minute_hr': '[]',
      'zone_seconds': '[]',
      'seconds_by_bpm': '{}',
    });

    await LocalRepositoryImpl(getProfileMap: () => const {})
        .deleteWorkout('w1');

    for (final t in [
      'sessions',
      'external_hr',
      'session_score_mask',
      'live_workout_tally',
    ]) {
      expect(await db.query(t), isEmpty, reason: t);
    }
  });

  test("a restored race shows only the backup's segments", () async {
    Future<void> race(Database db,
        {required int updated, required int legs}) async {
      await db.insert('triathlon_session', {
        'id': 'race',
        'kind': 'race',
        'preset': 'sprint',
        'status': 'active',
        'plan_json': '{"segments":[{}]}',
        'start_ts': noon,
        'created_at': 1,
        'updated_at': updated,
      });
      for (var i = 0; i < legs; i++) {
        await db.insert('triathlon_segment', {
          'session_id': 'race',
          'idx': i,
          'kind': 'swim',
          'start_ts': noon + i,
        });
      }
    }

    final source = await freshDb('day_complete_race_src.db');
    await race(source, updated: 2000, legs: 1);
    final path = await LocalDb.exportDaysDb({day});

    final db = await freshDb('day_complete_race_dst.db');
    await race(db, updated: 1000, legs: 2);
    await LocalDb.importFromDbFile(path);

    expect(await db.query('triathlon_segment'), hasLength(1));
    await File(path).delete();
  });

  test('a day ends at midnight', () async {
    final db = await freshDb('day_complete_midnight.db');
    final midnight = _sec(DateTime(2026, 3, 11));
    await seedDay(db, day, midnight - 1, 'a');
    await seedDay(db, next, midnight, 'b');

    await LocalDb.deleteDays({day});

    expect(await counts(db), {...perDay, 'lab_result': 2});
    expect((await db.query('imported_workout')).single['uuid'], 'imp_b');
    expect((await db.query('ecg_reading')).single['id'], 'ecg_b');
  });

  test('a restored day export is not undone by the next health import',
      () async {
    final db = await freshDb('day_complete_revive.db');
    final start = _sec(DateTime(2026, 8, 1, 9));
    await db.insert('sessions', {
      'id': 'whoop_$start',
      'start_ts': start,
      'end_ts': start + 3600,
      'type': 'run',
      'status': 'done',
      'source': 'whoop',
      'created_at': 1,
    });
    await db.insert('imported_workout', {
      'uuid': 'health-uuid',
      'start_ts': start,
      'end_ts': start + 3600,
      'kind': 'RUNNING',
      'source': 'Strava',
    });
    await db.insert('workout_route', {
      'session_id': 'health-uuid',
      'seq': 0,
      'ts_ms': start * 1000,
      'lat': 1.0,
      'lng': 2.0,
    });
    final path = await LocalDb.exportDaysDb({'2026-08-01'});
    final app = AppState.forTesting();
    await app.deleteDays({'2026-08-01'});

    await app.importEdgeBackup(path);
    await HealthWorkoutImporter(
      isApple: false,
      health: _FakeHealth([
        HealthDataPoint(
          uuid: 'health-uuid',
          value: WorkoutHealthValue(
            workoutActivityType: HealthWorkoutActivityType.RUNNING,
          ),
          type: HealthDataType.WORKOUT,
          unit: HealthDataUnit.NO_UNIT,
          dateFrom: DateTime(2026, 8, 1, 9),
          dateTo: DateTime(2026, 8, 1, 10),
          sourceId: 'src',
          sourcePlatform: HealthPlatformType.appleHealth,
          sourceDeviceId: 'dev',
          sourceName: 'Strava',
        ),
      ]),
    ).sync(now: DateTime(2026, 8, 2));

    expect(await db.query('imported_workout'), hasLength(1));
    expect(await db.query('workout_route'), hasLength(1));
    expect(await WhoopImporter.deletedWorkoutIds(), isEmpty);
    await File(path).delete();
  });

  test('a day file brings only the definitions its rows name, and never '
      'replaces one', () async {
    final source = await freshDb('day_complete_defs_src.db');
    await seedDefs(source);
    await source
        .insert('food_def', {'key': 'other', 'label': 'x', 'created_at': 1});
    await source
        .insert('med_def', {'key': 'other', 'label': 'x', 'created_at': 1});
    await source.insert('lab_marker_def', {
      'key': 'other',
      'label': 'x',
      'unit': 'u',
      'category': 'c',
      'created_at': 1,
    });
    await seedDay(source, day, noon, 'a');
    final path = await LocalDb.exportDaysDb({day});

    final db = await freshDb('day_complete_defs_dst.db');
    await db
        .insert('food_def', {'key': 'food', 'label': 'mine', 'created_at': 2});
    await db.insert('lab_marker_def', {
      'key': 'marker',
      'label': 'mine',
      'unit': 'u',
      'category': 'c',
      'created_at': 2,
    });
    await db.insert('lab_result', {
      'marker': 'marker',
      'taken_on': day,
      'value': 2.0,
      'unit': 'u',
      'updated_at': noon + 1,
    });
    await LocalDb.importFromDbFile(path);

    expect((await db.query('food_def')).single['label'], 'mine');
    expect((await db.query('lab_marker_def')).single['label'], 'mine');
    expect((await db.query('med_def')).single['key'], 'med');
    expect((await db.query('lab_result')).single['value'], 2.0);
    await File(path).delete();
  });

}
