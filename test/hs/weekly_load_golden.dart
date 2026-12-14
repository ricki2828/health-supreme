// Run by the CI "goldens" job: the three tiles with the weekly load, on a
// narrow phone. Synthetic data.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/detection_gate.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/ui2/screens/workout_screen.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../support/bundled_fonts.dart';
import 'hs_fakes.dart';

// Early on this week's Monday, so every row is "this week".
final _now = DateTime.now();
final _week =
    DateTime(_now.year, _now.month, _now.day - (_now.weekday - 1)).millisecondsSinceEpoch ~/ 1000 + 60;

class _Repo extends LocalRepository {
  @override
  Future<Map<String, dynamic>> getProfile() async => {'weight_kg': 70.0};
  @override
  Future<Map<String, dynamic>> getInsights() async => {};
  @override
  Future<Map<String, dynamic>> getRecords() async => {'workouts_tracked': 128};
  @override
  Future<Map<String, dynamic>> getChart(String metric,
          {int? from, int? to, Set<String> signals = const {}}) async =>
      {'points': []};
  // Five long sessions: a three-figure load is the widest the tile shows.
  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async => {
        'workouts': [
          for (var i = 1; i <= 5; i++)
            {'id': 'own$i', 'type': 'other', 'start_ts': _week + i * 3600, 'duration_min': 30, 'strain': 20.0},
        ],
      };
}

class _Offline implements OverlayTransport {
  @override
  Future<OverlayReply> send(OverlayRequest request) async => throw const OverlayNetworkError();
}

void main() {
  setUpAll(() async {
    await loadFonts();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    await LocalDb.close();
    LocalDb.dbName = 'hs_weekly_load_golden.db';
    await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    await LocalDb.instance;
    ActivityStore.gate = HsStoredGate(tokens: MemoryTokens('t'), transport: _Offline());
  });
  tearDownAll(() async {
    ActivityStore.gate = null;
    await LocalDb.close();
  });

  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1 ? '' : '_x13';
    testWidgets('weekly load tiles$suffix', (t) async {
      SharedPreferences.setMockInitialValues({kHsKnownPref: '[[$_week,${_week + 1800},"run",5.2,true]]'});
      await Prefs.ensureLoaded();
      t.view.physicalSize = const Size(360 * 2, 800 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final app = AppState.forTesting()..repo = _Repo();
      addTearDown(app.dispose);
      final l = lookupAppLocalizations(const Locale('en'));
      await t.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<UnitsController>(create: (_) => UnitsController.seed(UnitSystem.metric)),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const Scaffold(body: WorkoutScreen()),
        ),
      ));
      await t.pumpAndSettle();
      // The totals are on All sessions, one tap from the Activity page.
      await t.ensureVisible(find.byKey(const ValueKey('hs-act-door-sessions')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('hs-act-door-sessions')));
      await t.pumpAndSettle();
      final label = find.text('Week load');
      await Scrollable.ensureVisible(t.element(label), alignment: 0.5);
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/weekly_load$suffix.png'));
      // One line, like its neighbour, and the figure is whole.
      expect(find.text('~105'), findsOneWidget);
      expect(t.getSize(label).height, t.getSize(find.text(l.workoutTrackedLabel)).height);
      await t.pumpWidget(const SizedBox());
    });
  }
}
