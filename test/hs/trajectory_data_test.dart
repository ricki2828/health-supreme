// The sessions and splits the trajectory reads, from a real (ffi) database.
// Made-up sessions; today is whatever the clock says, ranges are relative.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/hs/trajectory_data.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

int _daysAgo(int d) =>
    DateTime.now().subtract(Duration(days: d)).millisecondsSinceEpoch ~/ 1000;

Future<void> _session(
  String id,
  int daysAgo, {
  String type = 'running',
  double strain = 17,
  String source = 'manual',
  int private = 0,
  String status = 'done',
  bool masked = false,
  bool split = true,
}) async {
  final db = await LocalDb.instance;
  final t = _daysAgo(daysAgo);
  await db.insert('sessions', {
    'id': id,
    'start_ts': t,
    'end_ts': t + 1800,
    'type': type,
    'status': status,
    'strain': strain,
    'source': source,
    'private': private,
    'created_at': t,
  });
  if (masked) {
    await db.insert('session_score_mask', {'session_id': id});
  }
  if (split) {
    await db.insert('workout_split', {
      'session_id': id,
      'km': 1,
      'meters': 1000.0,
      'duration_sec': 330,
      'avg_hr': 150.0,
      'net_elev_m': 2.0,
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_trajectory_data_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  tearDownAll(() async {
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  setUp(() async {
    final db = await LocalDb.instance;
    await db.delete('workout_split');
    await db.delete('session_score_mask');
    await db.delete('sessions');
  });

  test('a hard finished session is a hard day; an easy one is not', () async {
    await _session('hard', 5, strain: 17, split: false);
    await _session('below', 6, strain: 15, split: false);
    await _session('easy', 7, strain: 9, split: false);
    final e = await loadTrajectoryExtras(null);
    expect(e.hardDayStamps, hasLength(1));
  });

  test(
    'private, WHOOP-imported, masked and unfinished sessions are left out',
    () async {
      await _session('priv', 3, private: 1);
      await _session('w1', 4, source: 'whoop');
      await _session('whoop_77', 5);
      await _session('mask', 6, masked: true);
      await _session('live', 7, status: 'live');
      await _session('ok', 8);
      final e = await loadTrajectoryExtras(null);
      expect(e.hardDayStamps, hasLength(1));
      expect(e.splits, hasLength(1));
    },
  );

  test(
    'splits come from runs only, with their heart rate and elevation',
    () async {
      await _session('r', 4, type: 'trail_running');
      await _session('x', 5, type: 'cross_country');
      await _session('ride', 6, type: 'cycling');
      final e = await loadTrajectoryExtras(null);
      expect(e.splits, hasLength(2));
      expect(e.splits.first.row.avgHr, 150);
      expect(e.splits.first.row.netElevM, 2);
      expect(e.splits.first.row.durationSec, 330);
    },
  );

  test('older than the horizon is not read', () async {
    await _session('old', 400);
    final e = await loadTrajectoryExtras(null);
    expect(e.hardDayStamps, isEmpty);
    expect(e.splits, isEmpty);
  });

  test('nothing stored: empty extras, no throw', () async {
    final e = await loadTrajectoryExtras(null);
    expect(e.hrr, isNull);
    expect(e.hardDayStamps, isEmpty);
    expect(e.splits, isEmpty);
  });
}
