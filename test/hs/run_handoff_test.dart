// Runs open Run Supreme; every other activity keeps the in-app recorder
// (card b_1d1ebb8ecc80). Synthetic data only.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/launch.dart';
import 'package:openstrap_edge/hs/run_handoff.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/picker.dart';
import 'package:openstrap_edge/ui2/activity/setup.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart';
import 'package:openstrap_edge/ui2/screens/log_workout.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

class _Launcher implements HsLauncher {
  _Launcher(this.installed);
  final Set<String> installed;
  final List<String> opened = [], stores = [];
  @override
  Future<bool> openApp(String p) async {
    if (!installed.contains(p)) return false;
    opened.add(p);
    return true;
  }

  @override
  Future<bool> openStore(String p) async {
    stores.add(p);
    return true;
  }
}

/// Answers the reads the Activity tab needs: a weight and [workouts].
class _Repo extends LocalRepository {
  _Repo([this.workouts = const []]);
  final List<Map<String, Object?>> workouts;
  @override
  Future<Map<String, dynamic>> getProfile() async => {'weight_kg': 70.0};
  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async => {
    'workouts': workouts,
  };
}

Widget _frame(Widget child) =>
    MaterialApp(theme: buildTheme(Brightness.light), home: child);

// Providers above the app, so a pushed route (the summary) sees them too.
Widget _tab(AppState app) => MultiProvider(
  providers: [
    ChangeNotifierProvider<AppState>.value(value: app),
    ChangeNotifierProvider<LocaleController>.value(
      value: LocaleController.seed(null),
    ),
    ChangeNotifierProvider<UnitsController>(
      create: (_) => UnitsController.seed(UnitSystem.metric),
    ),
  ],
  child: _frame(const Scaffold(body: WorkoutScreen())),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Launcher launcher;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    launcher = _Launcher({'app.runsupreme'});
    hsRunLauncher = launcher;
  });
  tearDown(() => hsRunLauncher = const HsAndroidLauncher());

  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(390 * 3, 3000 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  Future<AppState> openTab(
    WidgetTester t, [
    List<Map<String, Object?>> workouts = const [],
  ]) async {
    tall(t);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    app.repo = _Repo(workouts);
    await t.pumpWidget(_tab(app));
    await t.pumpAndSettle();
    return app;
  }

  test('the three on-foot GPS runs hand off; nothing else does', () {
    expect(
      [
        for (final a in allActivities)
          if (hsIsRunHandoff(a)) a.typeKey,
      ],
      ['running', 'trail_running', 'cross_country'],
    );
  });

  group('picker', () {
    Future<void> search(WidgetTester t, String q) async {
      tall(t);
      await t.pumpWidget(_frame(const ActivityPicker(weightKg: 70)));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), q);
      await t.pumpAndSettle();
    }

    testWidgets('a run opens Run Supreme, not the setup screen', (t) async {
      await search(t, 'Trail');
      await t.tap(find.text('Trail running'));
      await t.pumpAndSettle();
      expect(find.byType(ActivitySetup), findsNothing);
      expect(launcher.opened, ['app.runsupreme']);
    });

    testWidgets('re-typing a session: a run is only picked, not handed off', (
      t,
    ) async {
      tall(t);
      Activity? picked;
      await t.pumpWidget(_frame(ActivityPicker(onPick: (_, a) => picked = a)));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Trail');
      await t.pumpAndSettle();
      expect(find.text('Run Supreme'), findsNothing);
      await t.tap(find.text('Trail running'));
      await t.pumpAndSettle();
      expect(picked?.typeKey, 'trail_running');
      expect(launcher.opened, isEmpty);
    });

    testWidgets('cycling still opens the in-app setup screen', (t) async {
      // Not the full name: find.text also matches the field's own text.
      await search(t, 'Cycl');
      await t.tap(find.text('Cycling'));
      await t.pumpAndSettle();
      expect(find.byType(ActivitySetup), findsOneWidget);
      expect(launcher.opened, isEmpty);
    });
  });

  group('Activity tab', () {
    testWidgets('For you: the run tile opens Run Supreme', (t) async {
      await openTab(t);
      await t.tap(find.byType(WorkoutQuickTile).first);
      await t.pumpAndSettle();
      expect(find.byType(ActivitySetup), findsNothing);
      expect(launcher.opened, ['app.runsupreme']);
    });

    testWidgets('For you: cycling still opens setup', (t) async {
      await openTab(t);
      await t.tap(find.byType(WorkoutQuickTile).at(2));
      await t.pumpAndSettle();
      expect(find.byType(ActivitySetup), findsOneWidget);
      expect(launcher.opened, isEmpty);
    });

    testWidgets('For you: a past run can still be logged', (t) async {
      await openTab(t);
      await t.tap(find.text('Log a past run'));
      await t.pumpAndSettle();
      final log = t.widget<LogWorkout>(find.byType(LogWorkout));
      expect(log.activity?.typeKey, 'running');
    });

    testWidgets('Activities: the Running row opens Run Supreme', (t) async {
      await openTab(t);
      await t.tap(find.text('Activities'));
      await t.pumpAndSettle();
      // The library row, below the quick-start tiles.
      await t.tap(find.text('Running').last);
      await t.pumpAndSettle();
      expect(find.byType(ActivitySetup), findsNothing);
      expect(launcher.opened, ['app.runsupreme']);
    });

    testWidgets('History: a run recorded in-app before still opens', (t) async {
      final start = DateTime.now().subtract(const Duration(days: 1));
      await openTab(t, [
        {
          'id': 'w1',
          'type': 'running',
          'start_ts': start.millisecondsSinceEpoch ~/ 1000,
          'duration_min': 32,
          'avg_hr': 151,
          'strain': 11.2,
        },
      ]);
      await t.tap(find.text('History'));
      await t.pumpAndSettle();
      await t.tap(find.text('Running').first);
      await t.pumpAndSettle();
      expect(find.byType(ActivitySummary), findsOneWidget);
      expect(launcher.opened, isEmpty);
    });

    testWidgets('no Run Supreme installed: its store page opens', (t) async {
      launcher = _Launcher({});
      hsRunLauncher = launcher;
      await openTab(t);
      await t.tap(find.byType(WorkoutQuickTile).first);
      await t.pumpAndSettle();
      expect(launcher.opened, isEmpty);
      expect(launcher.stores, ['app.runsupreme']);
      expect(find.byType(ActivitySetup), findsNothing);
    });
  });
}
