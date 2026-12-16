// "Delete everything" must not leave the diagnostic logs behind.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/sync/file_log.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:openstrap_edge/telemetry/telemetry_service.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reset empties the sync log and forgets queued telemetry', () async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.ensureLoaded();
    final prefs = await SharedPreferences.getInstance();
    final temp = await Directory.systemTemp.createTemp('reset_logs_');
    final previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(temp.path);
    sqfliteFfiInit();
    final previousFactory = databaseFactoryOrNull;
    final previousName = LocalDb.dbName;
    await LocalDb.close();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = p.join(temp.path, 'reset.db');
    final app = AppState.forTesting();
    addTearDown(() async {
      app.dispose();
      await LocalDb.close();
      databaseFactoryOrNull = previousFactory;
      LocalDb.dbName = previousName;
      PathProviderPlatform.instance = previousPaths;
      ResetGate.resetForTest();
      TelemetryService.instance.debugResetOutbox();
      await temp.delete(recursive: true);
    });
    await LocalDb.instance;

    await FileLog.write('before-reset-marker');
    final log = File((await FileLog.path())!);
    expect(await log.readAsString(), contains('before-reset-marker'));
    final rotated = File('${log.path}.1')..writeAsStringSync('old-lines');
    await TelemetryService.instance.load();
    TelemetryService.instance
        .record(kind: 'error', message: 'before-reset-marker');

    await app.resetAllData();
    // The next thing recorded persists the whole in-memory outbox.
    TelemetryService.instance.record(kind: 'error', message: 'after-reset');
    await pumpEventQueue();

    expect(await log.readAsString(), isNot(contains('before-reset-marker')));
    expect(await rotated.exists(), isFalse);
    final outbox = prefs.getString('telemetry_outbox') ?? '';
    expect(outbox, contains('after-reset'));
    expect(outbox, isNot(contains('before-reset-marker')));
  });
}
