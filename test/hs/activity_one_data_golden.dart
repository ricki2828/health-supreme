// Run by the CI "goldens" job, WITHOUT the cloud flag: the Activity pages with
// real-looking data behind them: Training load with fitness, form, kilos
// lifted and the morning after, and the Activity page with a detected effort,
// a doubled strap copy and no body weight. All figures are made up and the
// clock is pinned to Tuesday 24 Nov 2026.
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/detection_gate.dart';
import 'package:openstrap_edge/hs/suggest_policy.dart';
import 'package:openstrap_edge/hs/suggestion_cards.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../support/bundled_fonts.dart';
import 'hs_fakes.dart';

// A Tuesday well in the past: chart labels read the real clock, so a date near
// the real one would turn into "Today" on some days.
final DateTime _now = DateTime(2026, 11, 24, 12);

DateTime _at(int daysAgo, int hour, [int minute = 0]) =>
    DateTime(_now.year, _now.month, _now.day - daysAgo, hour, minute);

int _secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

Map<String, Object?> _row(
  String id,
  String type,
  DateTime start,
  int minutes,
  double? strain,
) => {
  'id': id,
  'type': type,
  'start_ts': _secs(start),
  'duration_min': minutes,
  'strain': ?strain,
};

class _Offline implements OverlayTransport {
  @override
  Future<OverlayReply> send(OverlayRequest request) async =>
      throw const OverlayNetworkError();
}

class _Repo extends LocalRepository {
  _Repo(
    this.rows, {
    this.weight = 70.0,
    this.insights = const {},
    this.placed = const [],
  });
  final List<Map<String, Object?>> rows;
  final double? weight;
  final Map<String, dynamic> insights;
  final List<HsPlaced> placed;
  @override
  Future<Map<String, dynamic>> getProfile() async => {
    if (weight != null) 'weight_kg': weight,
  };
  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async => {
    'workouts': rows,
  };
  @override
  Future<Map<String, dynamic>> getInsights() async => insights;
  @override
  Future<Map<String, dynamic>> getRecords() async => {'workouts_tracked': 128};
  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async => {
    'points': [
      if (metric == 'trimp')
        for (final e in {6: 38.0, 5: 112.0, 3: 64.0, 2: 20.0, 1: 150.0}.entries)
          {'t': _secs(_at(e.key, 12)), 'v': e.value},
    ],
  };
  @override
  Future<List<HsPlaced>> reviewedSuggestions() async => placed;
}

HsBoutFacts _bout(String id, DateTime start, int minutes) => HsBoutFacts(
  read: true,
  suggestion: ActivitySuggestion(
    id: id,
    kind: ActivityKind.workout,
    startTs: _secs(start),
    endTs: _secs(start.add(Duration(minutes: minutes))),
    revision: 0,
  ),
  id: id,
  start: start,
  end: start.add(Duration(minutes: minutes)),
  covered: .96,
  elevated: .9,
  avgBpm: 142,
  restingBpm: 54,
  maxBpm: 188,
  sport: 'cycling',
  trace: [
    for (var i = 0; i < minutes; i++)
      i == 20
          ? null
          : 96 +
                50 *
                    (i < 6
                        ? i / 6
                        : i > minutes - 6
                        ? (minutes - i) / 6
                        : 1) +
                i % 5,
  ],
);

Finder _text(String s) => find.byWidgetPredicate(
  (w) => w is Text && (w.data ?? '').toLowerCase().contains(s.toLowerCase()),
);

void main() {
  setUpAll(() async {
    await loadFonts();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    await LocalDb.close();
    LocalDb.dbName = 'hs_activity_one_golden.db';
    await databaseFactory.deleteDatabase(
      p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName),
    );
    await LocalDb.instance;
    // Two sets on the weights session: 640 + 500 = 1140 kg.
    await LocalDb.saveStrengthSets('lift', [
      {
        'exercise_key': 'squat',
        'set_index': 0,
        'reps': 8,
        'load_kg': 80.0,
        'at_ts': _secs(_at(1, 18)),
      },
      {
        'exercise_key': 'squat',
        'set_index': 1,
        'reps': 5,
        'load_kg': 100.0,
        'at_ts': _secs(_at(1, 18, 10)),
      },
    ]);
  });
  tearDownAll(() async {
    ActivityStore.gate = null;
    await LocalDb.close();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => ActivityStore.gate = null);

  Future<void> mount(
    WidgetTester t,
    _Repo repo,
    double scale, {
    double height = 2200,
  }) async {
    t.view.physicalSize = Size(360 * 2, height * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    app.repo = repo;
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<LocaleController>.value(
            value: LocaleController.seed(null),
          ),
          ChangeNotifierProvider<UnitsController>(
            create: (_) => UnitsController.seed(UnitSystem.metric),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: const Scaffold(body: WorkoutScreen()),
        ),
      ),
    );
    await _settle(t);
  }

  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1 ? '' : '_x13';

    testWidgets('load_data$suffix: Training load with data', (t) async {
      await withClock(Clock.fixed(_now), () async {
        final repo = _Repo(
          [
            _row('lift', 'weight_training', _at(1, 18), 78, 16.4),
            _row('walk', 'walking', _at(3, 9), 40, 4.2),
          ],
          insights: {
            'load': {
              'value': {'ctl': 42.0, 'atl': 51.0, 'tsb': -9.0},
            },
            'overreaching': {
              'value': {
                'both_point_same_way': true,
                'load_ratio': 1.6,
                'nights_elevated': 4,
                'nights_considered': 5,
              },
            },
            'session_cost': {
              'rhr': {
                'value': [
                  {
                    'session_type': 'cycling',
                    'n': 14,
                    'median_delta': 3.2,
                    'exceeds_mdc': true,
                  },
                ],
              },
            },
          },
        );
        await mount(t, repo, scale);
        await t.tap(find.byKey(const ValueKey('hs-act-door-load')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        await _settle(t);
        // Fitness, fatigue and form are on the page, with real numbers.
        expect(find.text('42'), findsOneWidget);
        expect(find.text('51'), findsOneWidget);
        expect(find.text('−9'), findsOneWidget);
        // Two charts: heart effort and kilos lifted.
        expect(find.byType(ChartFrame), findsNWidgets(2));
        expect(_text('1.6'), findsWidgets);
        expect(_text('morning after'), findsWidgets);
        // The imported-workout line is there, and the strain door.
        expect(find.byKey(const ValueKey('hs-act-gym-note')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('hs-act-door-strain')),
          findsOneWidget,
        );
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/activity_one_load_data$suffix.png'),
        );
        await _end(t);
      });
    });

    testWidgets('answers$suffix: detected effort, a double, no weight', (
      t,
    ) async {
      await withClock(Clock.fixed(_now), () async {
        final spanStart = _at(1, 7);
        SharedPreferences.setMockInitialValues({
          kHsKnownPref:
              '[[${_secs(spanStart)},${_secs(spanStart.add(const Duration(minutes: 30)))},"run",5.2,true]]',
        });
        await Prefs.ensureLoaded();
        ActivityStore.gate = HsStoredGate(
          tokens: MemoryTokens('t'),
          transport: _Offline(),
        );
        final repo = _Repo(
          [
            _row('own', 'cycling', _at(1, 18), 78, 16.4),
            _row('suggestion:dbl', 'running', spanStart, 30, null),
          ],
          weight: null,
          placed: hsPlace([_bout('strong', _at(1, 12), 42)], _now),
        );
        await mount(t, repo, scale);
        expect(find.byType(HsSuggestionSection), findsOneWidget);
        expect(find.text('Looks like a double'), findsOneWidget);
        // 78 minutes of cycling and the run's 30, the strap's copy not added.
        expect(find.text('1h 48'), findsOneWidget);
        expect(find.text('Add weight in profile'), findsOneWidget);
        // All three sit above Sessions.
        final sessions = t.getTopLeft(_text('sessions').first).dy;
        expect(
          t.getTopLeft(find.byType(HsSuggestionSection)).dy,
          lessThan(sessions),
        );
        expect(
          t.getTopLeft(find.text('Looks like a double')).dy,
          lessThan(sessions),
        );
        expect(
          t.getTopLeft(find.text('Add weight in profile')).dy,
          lessThan(sessions),
        );
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/activity_one_answers$suffix.png'),
        );
        await _end(t);
      });
    });
  }
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 30));
}
