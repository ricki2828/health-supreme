// A session wholly below zone 1 is stored with no zone split ([]) while the
// re-score answers five zeros. Opening it again must not rewrite it.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/models.dart';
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
}
