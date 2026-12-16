// A session wholly below zone 1 is stored with no zone split ([]) while the
// re-score answers five zeros. Opening it again must not rewrite it.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/models.dart';
import 'package:openstrap_edge/gps/route_models.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_rescore_no_change_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  tearDownAll(() async {
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  test('a second open of a below-zone-1 session writes nothing', () async {
    const id = 'w-below-z1';
    const start = 600000;
    const end = start + 600;
    final repo = LocalRepositoryImpl(
      getProfileMap: () => {'age': 30, 'resting_hr': 55},
    );
    await LocalDb.putSession({
      'id': id,
      'start_ts': start,
      'end_ts': end,
      'type': 'walk',
      'status': 'done',
      'duration_min': 10,
      'source': 'manual',
      'device_family': 'gen4',
      'created_at': start * 1000,
    });
    final raws = <RawRecord>[];
    final samples = <Sample?>[];
    for (var ts = start, c = 1; ts <= end; ts++, c++) {
      raws.add(RawRecord(
          counter: c,
          packetType: 47,
          hex: 'v02$c',
          capturedAt: ts * 1000,
          recTs: ts));
      samples.add(Sample(
          tsEpoch: ts,
          counter: c,
          hr: 70,
          rrIntervalsMs: const [],
          ax: 0,
          ay: 0,
          az: 0,
          spo2RedRaw: 0,
          spo2IrRaw: 0,
          skinTempRaw: 0));
    }
    await LocalDb.commitSyncBatch(raws, samples, deviceFamily: 'gen4');

    final db = await LocalDb.instance;
    await db.execute('CREATE TABLE zone_writes (id TEXT)');
    await db.execute('CREATE TRIGGER count_zone_writes '
        'AFTER UPDATE OF zone_min_json ON sessions '
        'BEGIN INSERT INTO zone_writes VALUES (new.id); END');
    Future<int> writes() async =>
        (await db.query('zone_writes')).length;

    await repo.getWorkout(id);
    expect(await writes(), 1, reason: 'positive control: the first open scores');
    expect((await LocalDb.session(id))?['zone_min_json'], '[]');

    await repo.getWorkout(id);
    expect(await writes(), 1);
  });

  /// A scored-ready 1 km run with full 1 Hz HR.
  Future<LocalRepositoryImpl> seedRun(String id, int start, int firstCounter) async {
    const durationSec = 330;
    final end = start + durationSec;
    final repo = LocalRepositoryImpl(
      getProfileMap: () => {'age': 30, 'resting_hr': 55},
    );
    await LocalDb.putSession({
      'id': id,
      'start_ts': start,
      'end_ts': end,
      'type': 'run',
      'status': 'done',
      'duration_min': (durationSec / 60).round(),
      'source': 'manual',
      'device_family': 'gen4',
      'created_at': start * 1000,
    });
    final raws = <RawRecord>[];
    final samples = <Sample?>[];
    for (var ts = start, c = firstCounter; ts <= end; ts++, c++) {
      raws.add(RawRecord(
          counter: c,
          packetType: 47,
          hex: 'v02$c',
          capturedAt: ts * 1000,
          recTs: ts));
      samples.add(Sample(
          tsEpoch: ts,
          counter: c,
          hr: 150,
          rrIntervalsMs: const [],
          ax: 0,
          ay: 0,
          az: 0,
          spo2RedRaw: 0,
          spo2IrRaw: 0,
          skinTempRaw: 0));
    }
    await LocalDb.commitSyncBatch(raws, samples, deviceFamily: 'gen4');
    // 1 km in a straight line, so there is a full split to estimate from.
    await LocalDb.appendRoutePoints(id, [
      for (var i = 0; i <= 30; i++)
        RoutePoint(
          seq: i,
          tsMs: (start + (durationSec * i / 30).round()) * 1000,
          lat: 40.0 + 0.009 * i / 30,
          lng: -74.0,
        ).toRow(id),
    ]);

    return repo;
  }

  test('an unchanged session still gets a missing VO2max estimate', () async {
    const id = 'w-vo2-later';
    final repo = await seedRun(id, 700000, 5000);
    await repo.getWorkout(id);
    // As a row scored before the estimate existed.
    final db = await LocalDb.instance;
    await db.update('sessions', {'vo2max_estimate': null},
        where: 'id = ?', whereArgs: [id]);
    await db.execute('CREATE TABLE later_writes (id TEXT)');
    await db.execute('CREATE TRIGGER count_later_writes '
        'AFTER UPDATE OF zone_min_json ON sessions '
        'BEGIN INSERT INTO later_writes VALUES (new.id); END');

    final w = await repo.getWorkout(id);
    expect(await db.query('later_writes'), isEmpty,
        reason: 'precondition: the scores did not change');
    expect(w['vo2max_estimate'], isNotNull);
    expect((await LocalDb.session(id))?['vo2max_estimate'], isNotNull);
  });

  test('no VO2max estimate from a window the raw store has partly pruned',
      () async {
    const id = 'w-vo2-pruned';
    const start = 800000;
    final repo = await seedRun(id, start, 9000);
    await repo.getWorkout(id);
    final db = await LocalDb.instance;
    await db.update('sessions', {'vo2max_estimate': null},
        where: 'id = ?', whereArgs: [id]);
    expect(await db.delete('decoded_onehz',
        where: 'rec_ts >= ? AND rec_ts <= ?',
        whereArgs: [start, start + 60]), 61);

    final w = await repo.getWorkout(id);
    expect(w['vo2max_estimate'], isNull);
    expect((await LocalDb.session(id))?['vo2max_estimate'], isNull);
  });

}
