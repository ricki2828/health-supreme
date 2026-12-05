// The Activity tab lists a session Run sent to the server, read-only.
// Synthetic data.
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

final _start = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 86400;

class _Repo extends LocalRepository {
  _Repo(this.workouts);
  final List<Map<String, dynamic>> workouts;
  @override
  Future<Map<String, dynamic>> getProfile() async => {'weight_kg': 70.0};
  @override
  Future<Map<String, dynamic>> getInsights() async => {};
  @override
  Future<Map<String, dynamic>> getRecords() async => {'workouts_tracked': workouts.length};
  @override
  Future<Map<String, dynamic>> getChart(String metric,
          {int? from, int? to, Set<String> signals = const {}}) async =>
      {'points': []};
  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async => {'workouts': workouts};
}

class _Gate implements HsDetectionGate {
  @override
  Future<List<HsSpan>?> known(DatabaseExecutor db, {bool wait = false}) async => null;
  @override
  Future<Set<String>> heldIds() async => {};
  @override
  Future<void> setHeldIds(Set<String> ids) async {}
}

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    await LocalDb.close();
    LocalDb.dbName = 'hs_recorded_row_test.db';
    await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    await LocalDb.instance;
  });
  tearDownAll(() async => LocalDb.close());
  setUp(() => ActivityStore.gate = _Gate());
  tearDown(() => ActivityStore.gate = null);

  Future<AppLocalizations> history(WidgetTester t, List<Map<String, dynamic>> own) async {
    SharedPreferences.setMockInitialValues({kHsKnownPref: '[[$_start,${_start + 1800},"run"]]'});
    await Prefs.ensureLoaded();
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = AppState.forTesting()..repo = _Repo(own);
    addTearDown(app.dispose);
    final l = lookupAppLocalizations(const Locale('en'));
    await t.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<UnitsController>(create: (_) => UnitsController.seed(UnitSystem.metric)),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: WorkoutScreen()),
      ),
    ));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text(l.workoutTabHistory));
    await t.pumpAndSettle();
    await t.tap(find.text(l.workoutTabHistory));
    await t.pumpAndSettle();
    return l;
  }

  testWidgets('the Run Supreme row is there, with nothing to edit or delete', (t) async {
    final l = await history(t, const []);
    final row = find.textContaining('Run Supreme');
    expect(row, findsOneWidget);
    await t.ensureVisible(row);
    await t.pumpAndSettle();
    for (final label in [l.workoutDeleteSessionLabel, l.workoutFixTimesOnSessionLabel]) {
      expect(find.byWidgetPredicate((w) => w is Pressable && w.semanticLabel == label), findsNothing);
    }
    // Nothing opens: no summary, no scoring.
    await t.tap(row);
    await t.pumpAndSettle();
    expect(find.byType(WorkoutScreen), findsOneWidget);
    expect(row, findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('no second row where a session of ours covers the run', (t) async {
    await history(t, [
      {'id': 'own', 'type': 'running', 'start_ts': _start, 'duration_min': 30, 'strain': 8.0},
    ]);
    expect(find.textContaining('Run Supreme'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
