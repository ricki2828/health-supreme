// The recap's behaviour: chapters, haptics, the end card, reduce motion.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/recap_screen.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'recap_fixtures.dart';

class _Repo extends LocalRepository {
  @override
  Future<Map<String, dynamic>> getProfile() async => {};
  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async => {'points': []};
}

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    await LocalDb.close();
    LocalDb.dbName = 'hs_recap_screen.db';
    await databaseFactory.deleteDatabase(
      p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName),
    );
    await LocalDb.instance;
  });
  tearDownAll(LocalDb.close);

  Future<List<MethodCall>> open(
    WidgetTester t, {
    int page = 0,
    bool still = false,
  }) async {
    t.view.physicalSize = const Size(360 * 2, 800 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final haptics = <MethodCall>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') haptics.add(call);
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(disableAnimations: still),
          child: child!,
        ),
        home: HsRecapScreen(initialPage: page, loader: () async => fullWeek()),
      ),
    );
    await t.pump();
    return haptics;
  }

  String number(WidgetTester t, int i) =>
      t.widget<Text>(find.byKey(ValueKey('recap-number-$i'))).data!;

  testWidgets('the real loader reads the phone\'s own rows', (t) async {
    SharedPreferences.setMockInitialValues({});
    final start = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 3600;
    await t.runAsync(
      () => LocalDb.putImportedWorkouts([
        {
          'uuid': 'recap-run',
          'start_ts': start,
          'end_ts': start + 1800,
          'kind': 'RUNNING',
          'distance_m': 5000.0,
          'source': 'app.runsupreme',
        },
      ]),
    );
    final app = AppState.forTesting()..repo = _Repo();
    addTearDown(app.dispose);
    await t.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const HsRecapScreen(),
        ),
      ),
    );
    final first = find.byKey(const ValueKey('recap-number-0'));
    for (var i = 0; i < 40 && first.evaluate().isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(number(t, 0), '5.0');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('one haptic a chapter, none on opening', (t) async {
    final haptics = await open(t);
    await t.pumpAndSettle();
    expect(haptics, isEmpty);
    await t.fling(find.byType(PageView), const Offset(0, -400), 2000);
    await t.pumpAndSettle();
    expect(haptics.length, 1);
    expect(number(t, 1), '2');
  });

  testWidgets('the first number counts up', (t) async {
    await open(t);
    await t.pump(const Duration(milliseconds: 100));
    expect(number(t, 0), isNot('24.6'));
    await t.pumpAndSettle();
    expect(number(t, 0), '24.6');
  });

  testWidgets('reduce motion shows the figure at once', (t) async {
    await open(t, still: true);
    expect(number(t, 0), '24.6');
  });

  testWidgets('the end card switches and opens the days', (t) async {
    final semantics = t.ensureSemantics();
    await open(t, page: 4);
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('24.6'), findsOneWidget);
    expect(find.text('13.4 km'), findsNothing);
    await t.tap(find.text('Show the days'));
    await t.pumpAndSettle();
    expect(find.text('13.4 km'), findsOneWidget);
    await t.tap(find.text('Gym'));
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('2'), findsOneWidget);
    expect(find.text('13.4 km'), findsNothing);
    expect(find.text('55m'), findsOneWidget);
    await t.tap(find.text('Hide the days'));
    await t.pumpAndSettle();
    expect(find.text('55m'), findsNothing);
    semantics.dispose();
  });
}
