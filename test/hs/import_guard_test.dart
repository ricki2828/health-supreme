import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/hs/import_guard.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  const guard = HsImportGuard();
  late Directory tmp;

  Future<String> pathOf(String name) async =>
      p.join(await databaseFactory.getDatabasesPath(), name);

  Future<void> use(String name) async {
    await LocalDb.close();
    LocalDb.dbName = name;
  }

  /// A database written by this app's (unchanged v0.13.0) schema code.
  Future<String> makeSource({int? version}) async {
    await use('hs_guard_source.db');
    await databaseFactory.deleteDatabase(await pathOf(LocalDb.dbName));
    final db = await LocalDb.instance;
    for (final day in ['2026-12-01', '2026-12-02']) {
      await db.insert('day_result', {
        'day_id': day, 'algo_version': 1, 'payload_json': '{}',
        'computed_at': 1, 'rhr': 52.0,
      });
    }
    await db.insert('sessions', {
      'id': 's1', 'start_ts': 1, 'type': 'run', 'status': 'done', 'created_at': 1,
    });
    final copy = p.join(tmp.path, 'source_${version ?? 'ok'}.db');
    final old = File(copy);
    if (old.existsSync()) old.deleteSync(); // VACUUM INTO won't overwrite
    await db.execute('VACUUM INTO ?', [copy]);
    if (version != null) {
      final c = await databaseFactory.openDatabase(copy,
          options: OpenDatabaseOptions(singleInstance: false));
      await c.execute('PRAGMA user_version = $version');
      await c.close();
    }
    return copy;
  }

  Future<void> emptyTarget() async {
    await use('hs_guard_target.db');
    await databaseFactory.deleteDatabase(await pathOf(LocalDb.dbName));
  }

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tmp = await Directory.systemTemp.createTemp('hs_guard_test_');
  });

  tearDownAll(() async {
    await LocalDb.close();
    await tmp.delete(recursive: true);
  });

  test('round trip into an empty app: counts match', () async {
    final src = await makeSource();
    await emptyTarget();
    final check = await guard.check(src);
    expect(check.refusal, isNull);
    expect('${check.source}', '2 nights, 1 workouts');
    await LocalDb.importFromDbFile(src);
    expect(await guard.report(check.source!),
        contains('In this app now: 2 nights, 1 workouts.'));
  });

  test('refuses once the app holds days', () async {
    final src = await makeSource();
    await emptyTarget();
    await LocalDb.importFromDbFile(src);
    expect((await guard.check(src)).refusal, contains('already holds'));
    await emptyTarget();
    await (await LocalDb.instance).insert('sessions', {
      'id': 'x', 'start_ts': 1, 'type': 'run', 'status': 'done', 'created_at': 1,
    });
    expect((await guard.check(src)).refusal, contains('already holds'));
  });

  test('refuses a newer or unversioned database, and a non-database', () async {
    final newer = await makeSource(version: LocalDb.schemaVersion + 1);
    final unversioned = await makeSource(version: 0);
    final junk = File(p.join(tmp.path, 'junk.db'))..writeAsStringSync('no');
    await emptyTarget();
    expect((await guard.check(newer)).refusal, contains('newer'));
    expect((await guard.check(unversioned)).refusal, contains('Could not read'));
    expect((await guard.check(junk.path)).refusal, contains('Could not read'));
  });
}
