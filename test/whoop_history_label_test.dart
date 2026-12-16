// A WHOOP workout in History: the row and the summary it opens both say the
// zone minutes are WHOOP's own. The row's label comes off the list row's
// `source`; the summary's off the opened session's, so each is tested with the
// other unavailable. SYNTHETIC data only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart';
import 'package:openstrap_edge/ui2/screens/workout_screen.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Repo extends LocalRepository {
  _Repo({required this.listSource, this.opened, this.id = 'whoop_1'});

  /// The list row's id: the `whoop_` prefix alone already marks a WHOOP row.
  final String id;

  /// `source` on the list row, or null for a row that carries none.
  final String? listSource;

  /// What opening the session returns; null makes the open fail.
  final Map<String, dynamic>? opened;

  @override
  Future<Map<String, dynamic>> getProfile() async => {'weight_kg': 70.0};
  @override
  Future<Map<String, dynamic>> getInsights() async => {};
  @override
  Future<Map<String, dynamic>> getRecords() async => {'workouts_tracked': 1};
  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async => {'points': []};

  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async => {
    'workouts': [
      {
        'id': id,
        'type': 'running',
        'start_ts':
            DateTime.now()
                .subtract(const Duration(days: 1))
                .millisecondsSinceEpoch ~/
            1000,
        'duration_min': 42,
        'strain': 8.1,
        'calories': 410,
        'max_hr': 171,
        'zone_min': [5, 10, 20, 15, 10],
        'source': ?listSource,
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> getWorkout(String id) async =>
      opened ?? (throw StateError('cannot open'));
}

void main() {
  final l = lookupAppLocalizations(const Locale('en'));

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    await LocalDb.close();
    LocalDb.dbName = 'whoop_history_label_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    await LocalDb.instance;
  });
  tearDownAll(() async => LocalDb.close());

  Future<void> openHistory(WidgetTester t, LocalRepository repo) async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.ensureLoaded();
    t.view.physicalSize = const Size(390, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = AppState.forTesting()..repo = repo;
    addTearDown(app.dispose);
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<UnitsController>(
            create: (_) => UnitsController.seed(UnitSystem.metric),
          ),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: WorkoutScreen()),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.text(l.workoutTabHistory));
    await t.pumpAndSettle();
    await t.tap(find.text(l.workoutTabHistory));
    await t.pumpAndSettle();
  }

  testWidgets('the row and the summary it opens are labelled WHOOP zones '
      '(session cannot be opened: the list row alone says so)', (t) async {
    await openHistory(t, _Repo(listSource: 'whoop'));
    expect(find.text('WHOOP zones'), findsOneWidget);
    expect(find.text('Time in zones'), findsNothing);
    await t.tap(find.text('WHOOP zones'));
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ActivitySummary),
        matching: find.text('WHOOP zones'),
      ),
      findsOneWidget,
    );
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the summary says WHOOP zones off the opened session alone', (
    t,
  ) async {
    await openHistory(
      t,
      _Repo(
        listSource: null,
        id: 'session_1',
        opened: {
          'id': 'session_1',
          'source': 'whoop',
          'zone_min': [5, 10, 20, 15, 10],
          // No `zone_min_rebinned` key: a missing key reads as rebinned, so the
          // card must tell WHOOP's minutes apart by `source` alone.
          // Bands that would name a ceiling and edges if the card trusted them.
          'zone_bands': [
            for (var i = 0; i < 5; i++)
              {'lo': 100 + i * 15, 'hi': 190, 'min': 1, 'source': 'karvonen'},
          ],
        },
      ),
    );
    // The list row carries no source, so the row itself cannot say it.
    expect(find.text('Time in zones'), findsOneWidget);
    await t.tap(find.text('Time in zones'));
    await t.pumpAndSettle();
    final inSummary = find.descendant(
      of: find.byType(ActivitySummary),
      matching: find.text('WHOOP zones'),
    );
    expect(inSummary, findsOneWidget);
    // No ceiling or bpm edges of this app's are named for WHOOP's minutes.
    expect(
      find.descendant(
        of: find.byType(ActivitySummary),
        matching: find.textContaining('190'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(ActivitySummary),
        matching: find.textContaining(
          RegExp(r'\d+–\d+ bpm|\d+\+ bpm'),
          findRichText: true,
        ),
      ),
      findsNothing,
    );
    await t.pumpWidget(const SizedBox());
  });
}
