import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/watch_route.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late List<String> calls;
  late Map<String, Object?> Function(String method) native;
  var rows = <Map<String, dynamic>>[];

  setUp(() {
    root = Directory.systemTemp.createTempSync('routes');
    calls = [];
    rows = [
      {'uuid': 'short', 'start_ts': 1000, 'end_ts': 1100},
      {'uuid': 'game/1', 'start_ts': 1000, 'end_ts': 5000},
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(kHsRouteChannel,
        (c) async {
      calls.add('${c.method} ${(c.arguments as Map)['id']}');
      return native(c.method);
    });
  });
  tearDown(() => root.deleteSync(recursive: true));

  HsWatchRoutes routes() => HsWatchRoutes(Directory('${root.path}/hs_routes'), imports: () async => rows);

  const points = [
    [2000, -36.85, 174.76, 4.0],
    [1000, -36.85, 174.76, null],
    [3000, 400.0, 174.76, 4.0],
  ];

  test('asks once, keeps the route, sorted and without bad points', () async {
    native = (m) => m == 'read' ? {'state': 'consent'} : {'state': 'data', 'points': points};
    final first = (await routes().forSession(1000, 5000))!;
    expect([for (final f in first) f.ms], [1000, 2000]);
    expect((await routes().forSession(1000, 5000))!.length, 2);
    expect(calls, ['read game/1', 'ask game/1']);
  });

  test('declined is remembered and not asked again', () async {
    native = (m) => {'state': m == 'read' ? 'consent' : 'declined'};
    expect(await routes().forSession(1000, 5000), isNull);
    expect(await routes().forSession(1000, 5000), isNull);
    expect(calls, hasLength(2));
  });

  test('asked again only when the user says so; never off screen', () async {
    native = (m) => {'state': m == 'read' ? 'consent' : 'declined'};
    expect(await routes().forSession(1000, 5000, mayAsk: () => false), isEmpty);
    expect(calls, ['read game/1']);
    expect(await routes().forSession(1000, 5000), isNull);
    await routes().forgetRefusal(1000, 5000);
    native = (m) => {'state': 'data', 'points': points};
    expect(await routes().forSession(1000, 5000), hasLength(2));
  });

  test('a second copy of the game is tried when the first has no route', () async {
    rows = [
      {'uuid': 'a', 'start_ts': 1000, 'end_ts': 5000},
      {'uuid': 'b', 'start_ts': 1200, 'end_ts': 5000},
    ];
    var n = 0;
    native = (_) => ++n == 1 ? {'state': 'none'} : {'state': 'data', 'points': points};
    expect(await routes().forSession(1000, 5000), hasLength(2));
    expect(calls, ['read a', 'read b']);
  });

  test('nothing to read, or no way to ask, is tried again', () async {
    native = (m) => {'state': m == 'read' ? 'consent' : 'busy'};
    expect(await routes().forSession(1000, 5000), isEmpty);
    native = (_) => {'state': 'error'};
    expect(await routes().forSession(1000, 5000), isEmpty);
    expect(calls, hasLength(3));
    expect(await routes().forSession(90000, 99000), isEmpty);
    expect(calls, hasLength(3));
  });

  test('a route goes with its imported workout, and with Delete everything', () async {
    native = (_) => {'state': 'data', 'points': points};
    await routes().forSession(1000, 5000);
    final dir = Directory('${root.path}/hs_routes');
    expect(dir.listSync(), hasLength(1));
    await expectLater(
        HsWatchRoutes(dir, imports: () async => throw StateError('no db')).prune(), throwsStateError);
    expect(dir.listSync(), hasLength(1));
    rows = [];
    await routes().prune();
    expect(dir.listSync(), isEmpty);
    hsRouteRoot = dir;
    hsDeleteRoutes();
    hsRouteRoot = null;
    expect(dir.existsSync(), isFalse);
  });

  // The database is exported whole and routes are location data.
  test('routes have no way into the database, the network or a backup', () {
    final imports = File('lib/hs/watch_route.dart').readAsLinesSync().where((l) => l.startsWith('import ')).join('\n');
    for (final banned in ['../data/', 'sqflite', 'upload_queue', 'package:http']) {
      expect(imports, isNot(contains(banned)));
    }
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:allowBackup="false"'));
    expect(manifest, contains('android.permission.health.READ_EXERCISE_ROUTES'));
    final rules = File('android/app/src/main/res/xml/data_extraction_rules.xml').readAsStringSync();
    expect('<exclude domain="file" />'.allMatches(rules), hasLength(2));
    expect(File('android/app/src/main/kotlin/wtf/openstrap/openstrap_edge/HsExerciseRoute.kt').readAsStringSync(),
        isNot(contains('Log.')));
  });
}
