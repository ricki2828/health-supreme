import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/health/health_export.dart';
import 'package:openstrap_edge/health/health_nap_export.dart';

/// A locked phone never answers a HealthKit call. The first timeout must stop
/// the pass instead of paying 30 s again for every later call.

class _HungNapWriter implements HealthKitNapWriter {
  @override
  Future<bool> replaceNap({required DateTime start, required DateTime end}) =>
      Future.error(TimeoutException('locked'));

  @override
  Future<bool> deleteRange({
    required DateTime start,
    required DateTime end,
    List<Map<String, int>> protectWindows = const [],
  }) =>
      Future.error(TimeoutException('locked'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('flutter_health');
  const appleSleep = MethodChannel('openstrap/healthkit_sleep');
  final now = DateTime.now();
  final y = DateTime(now.year, now.month, now.day - 1);
  String two(int x) => x.toString().padLeft(2, '0');
  final day = '${y.year}-${two(y.month)}-${two(y.day)}';

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDownAll(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(appleSleep, null);
    await LocalDb.close();
  });

  test('a nap write that times out reaches the caller', () async {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final start = nowSec - 7200;
    final e = HealthNapExporter(
      writer: _HungNapWriter(),
      isApple: true,
      healthSyncEnabled: () async => true,
      napRow: (d, s) async => null,
      dayNapRows: (d) async => [
        {'source': 'confirmed', 'start_ts': start, 'end_ts': start + 1800},
      ],
      overlapsMainSleep: (s, e) async => false,
      mainSleepWindows: (s, e) async => const [],
      getCursor: (n) async => null,
      setCursor: (n, v) async {},
    );

    await expectLater(e.exportDayNaps(day), throwsA(isA<TimeoutException>()));
  });

  test('a sleep replace that times out stops the pass', () async {
    LocalDb.dbName = 'openstrap_health_locked_store_test.db';
    await databaseFactory.deleteDatabase(
      p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName),
    );
    await LocalDb.putDayResult(
      dayId: day,
      algoVersion: 120,
      payloadJson: jsonEncode({
        'scalars': {'rhr': 55},
      }),
      windowJson: '{}',
      finalized: false,
    );
    var hung = false;
    final after = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (hung) after.add(call.method);
      if (call.method == 'delete' || call.method == 'writeData') return true;
      return null;
    });
    messenger.setMockMethodCallHandler(appleSleep, (_) {
      hung = true;
      return Completer<Object?>().future;
    });

    await HealthExporter(isApple: true).exportAll(forceRetry: true);

    expect(hung, isTrue, reason: 'the sleep replace was reached');
    expect(after, isNot(contains('delete')));
    expect(after, isNot(contains('writeData')));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
