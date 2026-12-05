// "Remove strap copy": the local workout, and only the exercise session Health
// Supreme wrote for it. Synthetic data.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/hs/strap_copy.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_health');
  final deletes = <Map<Object?, Object?>>[];
  final others = <String>[];
  var fail = false;
  // Not a whole number of minutes: the health record is cleared to the second.
  const start = 100000, end = 101850;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  Future<void> wipe() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
  }

  Future<void> session(String id, int from, int to) => LocalDb.putSession({
        'id': id,
        'start_ts': from,
        'end_ts': to,
        'type': 'other',
        'status': 'done',
        'source': 'manual',
        'created_at': from * 1000,
      });

  setUp(() async {
    LocalDb.dbName = 'hs_strap_copy_test.db';
    await wipe();
    SharedPreferences.setMockInitialValues({'health_sync': true});
    deletes.clear();
    others.clear();
    fail = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'delete') {
        if (fail) throw PlatformException(code: 'delete-failed');
        deletes.add(call.arguments as Map<Object?, Object?>);
        return true;
      }
      if (call.method.startsWith('write')) others.add(call.method);
      return null;
    });
    await session('suggestion:a', start, end);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await wipe();
  });

  Future<void> remove() => hsRemoveStrapCopy('suggestion:a', deleteLocal: LocalDb.deleteSession);

  test('one delete: the exercise session, over that workout only', () async {
    await remove();
    expect(await LocalDb.session('suggestion:a'), isNull);
    expect(deletes, [
      {'dataTypeKey': 'WORKOUT', 'startTime': start * 1000, 'endTime': end * 1000},
    ]);
    expect(others, isEmpty);
  });

  test('another of our workouts in that time keeps its health record', () async {
    await session('manual:b', end - 600, end + 600);
    await remove();
    expect(await LocalDb.session('suggestion:a'), isNull);
    expect(await LocalDb.session('manual:b'), isNotNull);
    expect(deletes, isEmpty);
  });

  test('one that only touches the edge does not block it', () async {
    await session('manual:b', end, end + 600);
    await remove();
    expect(deletes, hasLength(1));
  });

  test('Health sync off: the store is not touched', () async {
    SharedPreferences.setMockInitialValues({'health_sync': false});
    await remove();
    expect(await LocalDb.session('suggestion:a'), isNull);
    expect(deletes, isEmpty);
  });

  test('an unreadable row still gets removed', () async {
    await (await LocalDb.instance).execute('DROP TABLE sessions');
    final removed = <String>[];
    await hsRemoveStrapCopy('suggestion:a', deleteLocal: (id) async => removed.add(id));
    expect(removed, ['suggestion:a']);
    expect(deletes, isEmpty);
  });

  test('a failed health delete still removes the workout, quietly', () async {
    fail = true;
    await remove();
    expect(await LocalDb.session('suggestion:a'), isNull);
  });
}
