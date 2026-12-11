// Run by the CI "goldens" job: wellness, nutrition, workouts, naps, journal,
// ECG, onboarding and pairing under the app theme. All figures are made up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/ui2/onboarding/pairing.dart';
import 'package:openstrap_edge/ui2/onboarding/profile_setup.dart';
import 'package:openstrap_edge/ui2/onboarding/welcome.dart';
import 'package:openstrap_edge/ui2/screens/detected_activities.dart';
import 'package:openstrap_edge/ui2/screens/log_workout.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/bundled_fonts.dart';

class _Repo extends LocalRepository {
  @override
  Future<Map<String, dynamic>> getToday() async => const {};
  @override
  Future<Map<String, dynamic>> getProfile() async => const {'weight_kg': 70};
  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async =>
      const {};
  @override
  Future<Map<String, dynamic>> getDayStress(String date) async => const {};
  @override
  Future<Map<String, dynamic>> getInsights() async => const {};
  @override
  Future<Map<String, dynamic>> getDayHeart(String date) async => const {};
  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async => const {'points': []};
  @override
  Future<Map<String, JournalMetricValue>> getJournalMetrics(
    String date,
  ) async => {};
  @override
  Future<List<JournalFieldSpec>> getJournalFields() async => const [];
  @override
  Future<List<Map<String, dynamic>>> getJournal({
    String range = 'week',
  }) async => const [];
  @override
  Future<List<String>> availableDays() async => const ['2026-11-24'];
  @override
  Future<Map<String, dynamic>> getDayNaps(String date) async => {
    'nap_min': 34,
    'naps': [
      {
        'start_ts':
            DateTime(2026, 11, 24, 13, 5).millisecondsSinceEpoch ~/ 1000,
        'end': DateTime(2026, 11, 24, 13, 39).millisecondsSinceEpoch ~/ 1000,
        'duration_min': 34,
      },
    ],
  };
}

final _suggestion = ActivitySuggestion(
  id: 'sample',
  kind: ActivityKind.workout,
  revision: 1,
  startTs: DateTime(2026, 11, 24, 8).millisecondsSinceEpoch ~/ 1000,
  endTs: DateTime(2026, 11, 24, 8, 42).millisecondsSinceEpoch ~/ 1000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await loadFonts();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'hs_wave3_golden.db';
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDownAll(LocalDb.close);

  Widget page(Widget w) => Scaffold(body: SafeArea(child: w));

  final screens = <String, Widget Function()>{
    'welcome': () => WelcomeView(onNew: () {}, onImport: () {}),
    'pairing_idle': () =>
        PairingView(phase: PairPhase.idle, onPair: () {}, onSkip: () {}),
    'pairing_not_found': () =>
        PairingView(phase: PairPhase.notFound, onPair: () {}, onSkip: () {}),
    'profile_setup': () => ProfileSetupView(
      initial: const {'sex': 'f', 'age': 34, 'weight_kg': 61.5},
      onSave: (_) async {},
    ),
    'wellness_mind': () => page(const WellnessScreen()),
    'wellness_habits': () => page(const WellnessScreen(initialTab: 2)),
    'wellness_meds': () => page(const WellnessScreen(initialTab: 3)),
    'journal_compose': () => const JournalCompose(date: '2026-11-24'),
    'calm_breathing': () => const CalmBreathing(),
    'nutrition': () => const NutritionScreen(page: true),
    'workout_tab': () => page(const WorkoutScreen()),
    'log_workout': () => LogWorkout(now: DateTime(2026, 11, 24, 20)),
    'detected': () => DetectedActivitiesScreen(preloaded: [_suggestion]),
    'naps_day': () => const NapsScreen(day: '2026-11-24'),
    'ecg_home': () => const EcgHomeScreen(),
  };

  for (final screen in screens.entries) {
    for (final scale in [1.0, 1.3]) {
      final suffix = scale == 1 ? '' : '_x13';
      testWidgets('${screen.key}$suffix', (t) async {
        t.view.physicalSize = const Size(360 * 2, 800 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final app = AppState.forTesting();
        addTearDown(app.dispose);
        app.repo = _Repo();
        await t.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AppState>.value(value: app),
              ChangeNotifierProvider<LocaleController>.value(
                value: LocaleController.seed(null),
              ),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(Brightness.light),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: screen.value(),
            ),
          ),
        );
        // sqflite runs on a real event loop, so real time has to pass.
        for (var i = 0; i < 25; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await t.pump(const Duration(milliseconds: 200));
        }
        for (final image in find.byType(Image).evaluate().toList()) {
          await t.runAsync(
            () => precacheImage((image.widget as Image).image, image),
          );
        }
        await t.pump();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/w3_${screen.key}$suffix.png'),
        );
        // Let screen timers finish before the framework checks for them.
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 30));
      });
    }
  }
}
