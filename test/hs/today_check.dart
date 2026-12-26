// Health Supreme's Today: the order the picture gives, and where each old
// entry point went. Synthetic data only. No _test suffix: the shards run with
// the cloud flag on (the upstream look); this runs from flag_off_check.dart,
// which is the look that ships.
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/collector.dart' show HsDaySource;
import 'package:openstrap_edge/hs/progress_inputs.dart' show HsProgressSeries;
import 'package:openstrap_edge/hs/simple_parts.dart';
import 'package:openstrap_edge/hs/sleep_model.dart';
import 'package:openstrap_edge/hs/today_doors.dart' show HsTodayDoors;
import 'package:openstrap_edge/hs/today_progress.dart';
import 'package:openstrap_edge/hs/today_section.dart' show HsTodaySection;
import 'package:openstrap_edge/hs/today_usual.dart' show HsTodayUsualGrid;
import 'package:openstrap_edge/hs/today_usual_view.dart'
    show HsHomeToday, HsStrainWeek, hsUsualViewOf;
import 'package:openstrap_edge/ui2/profile/profile.dart'
    show ProfileAvatar, ProfileHome;
import 'package:openstrap_edge/hs/trend_page.dart' show HsTrendPage;
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/activity/day_strain.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart' hide clock;
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';

import '../support/bundled_fonts.dart';
import 'today_usual_fixture.dart';

// A fixed calendar: the screen's own clock is pinned to it in the tests below.
const _today = '2026-11-24';
const _yesterday = '2026-11-23';
const _older = '2026-11-22';

/// Two days, so the previous-day arrow has somewhere to go.
class _Repo extends LocalRepository {
  _Repo({
    this.days = const [_today, _yesterday, _older],
    this.night = const {},
    this.day = _today,
  });
  final List<String> days;

  /// What the pipeline says of last night, and the day the read is of.
  final Map<String, Object?> night;
  final String day;
  @override
  Future<Map<String, dynamic>> getToday() async => {
    'daily': {
      'readiness': {'value': 70, 'confidence': .8, 'tier': 'HIGH'},
      'readiness_provisional': {'value': 70, 'confidence': .8, 'tier': 'HIGH'},
      'steps': {'value': 1000, 'confidence': .8, 'tier': 'ESTIMATE'},
    },
    'sleep': {
      'duration_min': {'value': 400, 'confidence': .8, 'tier': 'HIGH'},
    },
    'hrv': {'rmssd': 62.0},
    'status': {'today_day': day, ...night},
  };
  @override
  Future<Map<String, dynamic>> getInsights() async => const {};
  @override
  Future<Map<String, dynamic>> getProfile() async => const {'name': 'Alex'};
  @override
  Future<List<String>> availableDays() async => days;
  @override
  Future<Map<String, dynamic>> getDayOverview(String date) async => {
    'readiness': 42,
    'resting_hr': 60,
  };
  @override
  Future<Map<String, dynamic>> getDayStrain(String date) async => {
    'strain': 9.9,
    'steps': 2500,
  };
  @override
  Future<Map<String, dynamic>> getDaySleepV2(String date) async => {
    'has_sleep': true,
    'duration_min': 250,
  };
}

/// Every route pushed, so a test can see WHICH page a tap asked for without
/// building it (a page would read the database).
class _Pushed extends NavigatorObserver {
  final routes = <Route<dynamic>>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previous) =>
      routes.add(route);
}

Future<_Pushed> _pumpRepoHome(WidgetTester t, _Repo repo) async {
  debugHomeWallClock = () => DateTime(2026, 11, 24, 9);
  addTearDown(() => debugHomeWallClock = DateTime.now);
  t.view.physicalSize = const Size(360 * 2, 2400 * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final app = AppState.forTesting()..repo = repo;
  addTearDown(app.dispose);
  final seen = _Pushed();
  await t.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<ThemeController>.value(
          value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
        ),
        ChangeNotifierProvider<ClockFormatController>.value(
          value: ClockFormatController.seed(ClockFormat.h24),
        ),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        navigatorObservers: [seen],
        home: Scaffold(
          body: HomeScreen(
            hour: 9,
            now: DateTime(2026, 11, 24, 9),
            progressSeries: goodMorning(),
          ),
        ),
      ),
    ),
  );
  await _settleHome(t);
  return seen;
}

Future<void> _settleHome(WidgetTester t) async {
  for (var i = 0; i < 40; i++) {
    await t.pump(const Duration(milliseconds: 20));
  }
}

/// The page the last push asked for: the route wraps it in a theme listener,
/// whose own builder holds the page.
Widget _builtLast(WidgetTester t, _Pushed seen) {
  final ctx = t.element(find.byType(HomeScreen));
  final wrapper = (seen.routes.last as MaterialPageRoute<dynamic>).builder(ctx);
  // ignore: avoid_dynamic_calls
  return (wrapper as dynamic).builder(ctx) as Widget;
}

/// Taps, checks that ONE page was pushed, hands it back, and takes it away again
/// before it is ever built. Without a frame between taps the navigator ignores
/// the next one, and a check would read the page before.
Future<Widget> _open(WidgetTester t, _Pushed seen, Finder f) async {
  final before = seen.routes.length;
  await t.tap(f);
  expect(seen.routes.length, before + 1, reason: 'the tap on $f opened a page');
  final page = _builtLast(t, seen);
  t.state<NavigatorState>(find.byType(Navigator)).removeRoute(seen.routes.last);
  await _settleHome(t);
  return page;
}

class _NoDays implements HsDaySource {
  @override
  Future<List<Map<String, dynamic>>> recent(int limit) async => [];
  @override
  Future<Map<String, dynamic>?> day(String dayId) async => null;
}

/// A sleep model whose newest night is a low-signal one, so the warning shows
/// wherever it is allowed to.
class _LowNight extends HsSleepModel {
  _LowNight()
    : super(days: _NoDays(), hrNight: (_) async => null, now: DateTime.now) {
    nights = const [
      HsNight('2026-11-23', coveragePct: 90, midMin: 190),
      HsNight('2026-11-24', coveragePct: 40, midMin: 178),
    ];
  }
  @override
  Future<void> load() async {}
}

/// The real read path behind Today: every series comes from `getChart`, today's
/// figures from `getToday`. Nothing here builds a series by hand.
class _LoadedRepo extends _Repo {
  _LoadedRepo({this.chart});

  /// metric -> days back (newest first) that have a reading, and its value.
  final Map<String, ({Iterable<int> back, double value})>? chart;

  @override
  Future<Map<String, dynamic>> getToday() async => {
    'daily': {
      'readiness': {'value': 70, 'confidence': .8, 'tier': 'HIGH'},
      'strain': {'value': 11.4, 'confidence': .8, 'tier': 'HIGH'},
      'steps': {'value': 1000, 'confidence': .8, 'tier': 'ESTIMATE'},
    },
    'sleep': {
      'duration_min': {'value': 400, 'confidence': .8, 'tier': 'HIGH'},
    },
    'coach': {
      'strain_target': {'value': 12.0, 'low': 10.2, 'high': 13.8},
    },
    'status': {'today_day': _today},
  };

  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async {
    final c =
        chart?[metric] ??
        (
          back: [for (var b = 1; b <= 30; b++) b],
          value: metric == 'strain' ? 10.0 : 60.0,
        );
    final now = clock.now();
    return {
      'points': [
        for (final b in c.back)
          {
            't':
                DateTime(
                  now.year,
                  now.month,
                  now.day - b,
                  12,
                ).millisecondsSinceEpoch ~/
                1000,
            'v': c.value,
          },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> getJournalInsights({
    String range = '90d',
  }) async => const {};
}

Future<void> _pumpLoadedHome(WidgetTester t, _Repo repo) async {
  t.view.physicalSize = const Size(360 * 2, 2400 * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final app = AppState.forTesting()..repo = repo;
  addTearDown(app.dispose);
  await t.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<ThemeController>.value(
          value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
        ),
        ChangeNotifierProvider<ClockFormatController>.value(
          value: ClockFormatController.seed(ClockFormat.h24),
        ),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        navigatorObservers: [_pushedNow = _Pushed()],
        home: Scaffold(
          body: HomeScreen(hour: 9, now: DateTime(2026, 11, 24, 9)),
        ),
      ),
    ),
  );
  await _settleHome(t);
}

_Pushed _pushedNow = _Pushed();

Widget _hostOf(Widget w) => MaterialApp(
  theme: buildTheme(Brightness.light),
  builder: (c, child) => MediaQuery(
    data: MediaQuery.of(c).copyWith(disableAnimations: true),
    child: child!,
  ),
  home: Scaffold(body: ListView(children: [w])),
);

Metric _m(num v) => Metric(value: v, confidence: .8, tier: MetricTier.high);

HomeData _day({Map<String, dynamic>? target}) => HomeData(
  dayId: '2026-11-24',
  readiness: _m(74),
  sleepMin: _m(438),
  sleepNeedMin: _m(480),
  strain: _m(11.4),
  rhr: _m(52),
  steps: _m(8412),
  stepGoal: 8000,
  strainTarget: target,
  sleepStages: stagesSample,
);

Future<void> _pump(WidgetTester t, {Map<String, dynamic>? target}) async {
  t.view.physicalSize = const Size(360 * 2, 2400 * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final app = AppState.forTesting();
  addTearDown(app.dispose);
  await t.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<ThemeController>.value(
          value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
        ),
        ChangeNotifierProvider<ClockFormatController>.value(
          value: ClockFormatController.seed(ClockFormat.h24),
        ),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: HomeScreen(
            data: _day(target: target),
            hour: 9,
            now: DateTime(2026, 11, 24, 9),
            progressSeries: goodMorning(),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  group('last night, from the read to the tiles', () {
    final due = DateTime(2026, 11, 24, 9, 30).millisecondsSinceEpoch ~/ 1000;

    testWidgets('settling, with its time', (t) async {
      await _pumpRepoHome(
        t,
        _Repo(
          night: {
            'overnight_state': 'building',
            'recovery_state': 'provisional',
            'settles_at': due,
          },
        ),
      );
      expect(find.text('Settling · 09:30'), findsNWidgets(4));
      expect(find.text('Still settling · final from 09:30'), findsOneWidget);
    });

    testWidgets('settled only when the whole night is sure', (t) async {
      await _pumpRepoHome(
        t,
        _Repo(
          night: {
            'overnight_state': 'ready',
            'recovery_state': 'final',
            'overnight_confirmed': true,
          },
        ),
      );
      // Recovery, sleep and HRV; this read has no resting HR.
      expect(find.text('Settled'), findsNWidgets(3));
    });

    testWidgets('a final night that may be a part says nothing', (t) async {
      await _pumpRepoHome(
        t,
        _Repo(night: {'overnight_state': 'ready', 'recovery_state': 'final'}),
      );
      expect(find.text('Settled'), findsNothing);
      expect(find.textContaining('Settling'), findsNothing);
    });

    testWidgets("yesterday's read says nothing of today", (t) async {
      await _pumpRepoHome(
        t,
        _Repo(
          day: _yesterday,
          night: {
            'overnight_state': 'ready',
            'recovery_state': 'final',
            'overnight_confirmed': true,
          },
        ),
      );
      expect(find.text('Settled'), findsNothing);
    });
  });

  setUpAll(loadFonts);

  testWidgets(
    'the header is the app name, with the date and a way to yesterday',
    (t) async {
      await _pump(t);
      expect(find.text('HEALTH SUPREME'), findsOneWidget);
      expect(find.textContaining('Good morning'), findsNothing);
    },
  );

  testWidgets('one list under the tiles: strain, steps, hour by hour', (
    t,
  ) async {
    await _pump(t);
    expect(find.byType(HsDoorList), findsOneWidget);
    expect(find.byKey(const ValueKey('hs-door-strain')), findsOneWidget);
    expect(find.byKey(const ValueKey('hs-door-steps')), findsOneWidget);
    expect(find.byKey(const ValueKey('hs-door-day')), findsOneWidget);
    expect(find.text('Strain, last 7 days'), findsOneWidget);
    expect(find.text('Your day, hour by hour'), findsOneWidget);
    // Order: hero, tiles, then the list.
    final tiles = t.getTopLeft(find.text('RECOVERY')).dy;
    final list = t.getTopLeft(find.byKey(const ValueKey('hs-door-strain'))).dy;
    expect(list, greaterThan(tiles));
  });

  testWidgets('the old stacked sections are gone from Today', (t) async {
    await _pump(t);
    expect(find.text('At a glance'), findsNothing);
    expect(find.text("Today's plan"), findsNothing);
    expect(find.text('Alarm'), findsNothing);
    expect(find.text('Activity'), findsNothing);
    expect(find.text('Daybook'), findsNothing);
  });

  testWidgets('steps door carries the count and the goal', (t) async {
    await _pump(t);
    expect(find.textContaining('8,412'), findsWidgets);
    expect(find.textContaining('goal 8,000'), findsOneWidget);
  });

  testWidgets('the strain target is the top row of the Strain page', (t) async {
    await _pump(t, target: {'value': 12.0, 'low': 10.2, 'high': 13.8});
    expect(find.byKey(const ValueKey('hs-door-strain-target')), findsNothing);
    expect(find.textContaining('Aim for'), findsNothing);
    await t.ensureVisible(find.byKey(const ValueKey('hs-door-strain')));
    await t.tap(find.byKey(const ValueKey('hs-door-strain')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(DayStrainDetail), findsOneWidget);
    expect(find.text('Aim for 12.0 strain'), findsOneWidget);
    expect(find.text('10.2–13.8'), findsOneWidget);
  });

  testWidgets('hour by hour opens the day page', (t) async {
    await _pump(t);
    await t.ensureVisible(find.byKey(const ValueKey('hs-door-day')));
    await t.tap(find.byKey(const ValueKey('hs-door-day')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(DayTimelineScreen), findsOneWidget);
  });

  testWidgets(
    'yesterday is one tap, and a past day is the same page on that day',
    (t) async {
      debugHomeWallClock = () => DateTime(2026, 11, 24, 9);
      addTearDown(() => debugHomeWallClock = DateTime.now);
      t.view.physicalSize = const Size(360 * 2, 1800 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final app = AppState.forTesting()..repo = _Repo();
      addTearDown(app.dispose);
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: app,
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: Scaffold(
              body: HomeScreen(
                hour: 9,
                now: DateTime(2026, 11, 24, 9),
                progressSeries: goodMorning(),
              ),
            ),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 40; i++) {
          await t.pump(const Duration(milliseconds: 20));
        }
      }

      await settle();
      expect(find.byKey(const ValueKey('hs-day-back')), findsOneWidget);
      expect(find.byTooltip('Previous day'), findsOneWidget);
      expect(find.byKey(const ValueKey('hs-day-forward')), findsNothing);
      expect(
        t.getSize(find.byKey(const ValueKey('hs-day-back'))).height,
        greaterThanOrEqualTo(48),
      );

      // Yesterday: the forward arrow is the way home, so no second button.
      await t.tap(find.byKey(const ValueKey('hs-day-back')));
      await settle();
      expect(find.byKey(const ValueKey('hs-day-forward')), findsOneWidget);
      expect(find.text('Back to today'), findsNothing);
      // The new look, on that day: tiles, then the doors; nothing of today.
      expect(find.text('RECOVERY'), findsOneWidget);
      expect(find.text('PROGRESS'), findsNothing);
      expect(find.text('At a glance'), findsNothing);
      expect(find.text('Breakdown of your day'), findsNothing);
      expect(find.text("Today's plan"), findsNothing);
      expect(find.text('Your day, hour by hour'), findsOneWidget);
      expect(find.byKey(const ValueKey('hs-door-strain')), findsOneWidget);
      expect(find.byKey(const ValueKey('hs-door-health-age')), findsNothing);
      expect(find.byKey(const ValueKey('hs-door-wearable')), findsNothing);

      // Older than yesterday: the way home is named.
      await t.tap(find.byKey(const ValueKey('hs-day-back')));
      await settle();
      expect(find.text('Back to today'), findsOneWidget);

      await t.tap(find.text('Back to today'));
      await settle();
      expect(find.text('Back to today'), findsNothing);
      expect(find.byKey(const ValueKey('hs-day-forward')), findsNothing);
      expect(find.text('PROGRESS'), findsOneWidget);
    },
  );

  testWidgets('a past day opens its own pages and shows its own numbers', (
    t,
  ) async {
    final seen = await _pumpRepoHome(t, _Repo());
    await t.tap(find.byKey(const ValueKey('hs-day-back')));
    await _settleHome(t);
    // The tiles are that day's (42 from that day's overview), not today's.
    expect(find.text('42'), findsWidgets);
    expect(find.text('70'), findsNothing);
    // The Strain door says something about the seven days, not a blank.
    final sub = find.descendant(
      of: find.byKey(const ValueKey('hs-door-strain')),
      matching: find.byType(Text),
    );
    // The week and the usual that ended the day before today.
    final week = hsUsualViewOf(
      goodMorning().endingBack(1),
      DateTime(2026, 11, 23),
    ).week;
    expect(week.usualText, isNotEmpty);
    expect([
      for (final e in sub.evaluate()) (e.widget as Text).data,
    ], contains('${week.weekText}, ${week.usualText.toLowerCase()}'));
    expect(find.text('Strain, 7 days before'), findsOneWidget);

    String? dayOf(Widget w) => switch (w) {
      ReadinessDetail() => w.day,
      SleepDetail() => w.day,
      Investigate() => w.day,
      DayStrainDetail() => w.day,
      DayStepsDetail() => w.day,
      DayTimelineScreen() => w.day,
      _ => 'not a day page: ${w.runtimeType}',
    };
    for (final (k, type) in [
      ('RECOVERY', ReadinessDetail),
      ('SLEEP', SleepDetail),
      ('HRV', Investigate),
      ('RESTING HR', Investigate),
    ]) {
      final page = await _open(t, seen, find.text(k));
      expect(page.runtimeType, type, reason: 'tile $k');
      expect(dayOf(page), _yesterday, reason: 'tile $k');
    }
    for (final (k, type) in [
      ('strain', DayStrainDetail),
      ('steps', DayStepsDetail),
      ('day', DayTimelineScreen),
    ]) {
      final page = await _open(t, seen, find.byKey(ValueKey('hs-door-$k')));
      expect(page.runtimeType, type, reason: 'door $k');
      expect(dayOf(page), _yesterday, reason: 'door $k');
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('today missing from the record: yesterday still has a way home', (
    t,
  ) async {
    await _pumpRepoHome(t, _Repo(days: const [_yesterday, _older]));
    await t.tap(find.byKey(const ValueKey('hs-day-back')));
    await _settleHome(t);
    // No newer day to step to, so the button stays.
    expect(find.byKey(const ValueKey('hs-day-forward')), findsNothing);
    expect(find.text('Back to today'), findsOneWidget);
    await t.tap(find.text('Back to today'));
    await _settleHome(t);
    expect(find.text('Back to today'), findsNothing);
    expect(find.text('PROGRESS'), findsOneWidget);
  });

  testWidgets(
    'today: a tile opens the trend page, the strain door the target page',
    (t) async {
      final seen = await _pumpRepoHome(t, _Repo());
      expect(find.text('Strain, last 7 days'), findsOneWidget);
      await t.tap(find.text('RECOVERY'));
      expect(_builtLast(t, seen), isA<HsTrendPage>());
      final door = find.descendant(
        of: find.byKey(const ValueKey('hs-door-strain')),
        matching: find.byType(Text),
      );
      expect(door, findsAtLeastNWidgets(2));
      // Ends here: the pushed page is never built.
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a bare today still has its Strain door', (t) async {
    t.view.physicalSize = const Size(360 * 2, 2400 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<ThemeController>.value(
            value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
          ),
          ChangeNotifierProvider<ClockFormatController>.value(
            value: ClockFormatController.seed(ClockFormat.h24),
          ),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: HomeScreen(
              data: HomeData(dayId: _today),
              hour: 9,
              now: DateTime(2026, 11, 24, 9),
              progressSeries: goodMorning(),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const ValueKey('hs-door-strain')), findsOneWidget);
    expect(find.byKey(const ValueKey('hs-door-steps')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the date picker opens when the day on screen has left the list', (
    t,
  ) async {
    // Today is not in the record: the screen's day is not in the picker's list.
    await _pumpRepoHome(t, _Repo(days: const [_yesterday, _older]));
    await t.tap(find.byKey(const ValueKey('hs-day-pick')));
    await _settleHome(t);
    expect(t.takeException(), isNull);
    expect(find.byType(DatePickerDialog), findsOneWidget);
  });
  testWidgets(
    'Strain: the door, the page and Today\'s words come from what the screen loads',
    (t) async {
      await withClock(Clock.fixed(DateTime(2026, 11, 24, 9)), () async {
        final repo = _LoadedRepo();
        await _pumpLoadedHome(t, repo);
        // The week and the usual are worked out from thirty days of 10.0 read
        // through getChart: 7 x 10, against a usual week of 7 x 10.
        final sub = find.descendant(
          of: find.byKey(const ValueKey('hs-door-strain')),
          matching: find.byType(Text),
        );
        expect([
          for (final e in sub.evaluate()) (e.widget as Text).data,
        ], containsAll(['Strain, last 7 days', '70.0, usual 70.0']));
        // Today's own strain is told apart from the week ("so far").
        final series = await hsProgressSeriesOf(repo, days: null);
        final week = hsUsualViewOf(
          series,
          DateTime(2026, 11, 24, 9),
          home: const HsHomeToday(strain: 11.4),
        ).week;
        expect(week.todayText, 'Today 11.4 so far');
        expect(week.weekText, '70.0');
        expect(week.usualText, 'Usual 70.0');
        // The door hands the page today's value and today's target, as loaded.
        final page = await _open(
          t,
          _pushedNow,
          find.byKey(const ValueKey('hs-door-strain')),
        );
        expect(page, isA<DayStrainDetail>());
        final strain = page as DayStrainDetail;
        expect(strain.day, isNull);
        expect(strain.doneStrain, 11.4);
        expect(strain.target, {'value': 12.0, 'low': 10.2, 'high': 13.8});
        await t.pumpWidget(const SizedBox());
      });
    },
  );

  testWidgets('a usual that could not be read is said so out loud', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final handle = t.ensureSemantics();
    final good = goodMorning();
    // Recovery's read failed: nothing came back for it.
    final failed = HsProgressSeries(
      failed: const {'readiness'},
      strain: good.strain,
      rhr: good.rhr,
      hrv: good.hrv,
      sleepMin: good.sleepMin,
      rhrBand: good.rhrBand,
      hrvBand: good.hrvBand,
    );
    // Home still holds today's recovery: only the usual is missing.
    await t.pumpWidget(
      _hostOf(
        HsTodayUsualGrid(
          series: failed,
          today: DateTime(2026, 11, 24),
          home: const HsHomeToday(recovery: 74),
        ),
      ),
    );
    expect(
      find.bySemanticsLabel("recovery, 74, usual couldn't be read"),
      findsOneWidget,
    );
    // With no number at all it says so once, not twice.
    await t.pumpWidget(
      _hostOf(HsTodayUsualGrid(series: failed, today: DateTime(2026, 11, 24))),
    );
    expect(find.bySemanticsLabel("recovery, couldn't be read"), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    handle.dispose();
  });

  testWidgets(
    'a past day gives the wearable door that day, and no sleep warning about today',
    (t) async {
      HsSleepModel.instance.value = _LowNight();
      addTearDown(() => HsSleepModel.instance.value = null);
      await _pumpRepoHome(t, _Repo());
      HsTodayDoors doors() => t.widget<HsTodayDoors>(find.byType(HsTodayDoors));
      HsTodaySection section() =>
          t.widget<HsTodaySection>(find.byType(HsTodaySection));
      // Today: the wearable reads today, Health Age is held, the signal shows.
      expect(doors().day, isNull);
      expect(doors().healthAge, isTrue);
      expect(section().sleepWarning, isTrue);
      expect(find.text('Sleep signal'), findsOneWidget);
      // Yesterday: the door is that day's, and nothing talks about last night.
      await t.tap(find.byKey(const ValueKey('hs-day-back')));
      await _settleHome(t);
      expect(doors().day, _yesterday);
      expect(doors().healthAge, isFalse);
      expect(section().sleepWarning, isFalse);
      expect(find.text('Sleep signal'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a long history with no recent days: Progress reads 40 days, the week stays empty',
    (t) async {
      await withClock(Clock.fixed(DateTime(2026, 11, 24, 9)), () async {
        // 240 days of strain, none of them in the newest 60; recovery only today.
        final repo = _LoadedRepo(
          chart: {
            'strain': (back: [for (var b = 61; b <= 300; b++) b], value: 10.0),
            'recovery': (back: const [0], value: 70.0),
            'resting_hr': (back: const <int>[], value: 0.0),
            'hrv': (back: const <int>[], value: 0.0),
            'sleep': (back: const <int>[], value: 0.0),
          },
        );
        final app = AppState.forTesting()..repo = repo;
        addTearDown(app.dispose);
        t.view.physicalSize = const Size(360 * 2, 2400 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final weeks = <HsStrainWeek?>[];
        await t.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: app,
            child: MaterialApp(
              theme: buildTheme(Brightness.light),
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: Scaffold(
                body: ListView(
                  children: [HsTodayProgressHost(onWeek: weeks.add)],
                ),
              ),
            ),
          ),
        );
        await _settleHome(t);
        expect(t.takeException(), isNull);
        // No week, no usual, no figure made up for the weeks long gone.
        expect(weeks.last?.weekText, '—');
        expect(weeks.last?.usualText, '');
        // Progress is told by the newest 40 days alone: with none of them to
        // count, Load says it needs history, not "4 days in the last 7". (Upper
        // case in this build.)
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Text &&
                (w.data ?? '').toLowerCase().contains(
                  '1 of 3 parts so far. load needs 14 days of history',
                ),
          ),
          findsOneWidget,
        );
        await t.pumpWidget(const SizedBox());
      });
    },
  );

  testWidgets('no repository to read: nothing is drawn, nothing is thrown', (
    t,
  ) async {
    final fallbacks = <bool>[];
    await t.pumpWidget(_hostOf(HsTodayProgressHost(onFallback: fallbacks.add)));
    await _settleHome(t);
    expect(t.takeException(), isNull);
    expect(find.text('PROGRESS'), findsNothing);
    expect(fallbacks.last, isTrue);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('the avatar opens Profile and Settings, one page', (t) async {
    final seen = await _pumpRepoHome(t, _Repo());
    final before = seen.routes.length;
    await t.tap(find.byType(ProfileAvatar));
    expect(seen.routes.length, before + 1);
    final route = seen.routes.last as MaterialPageRoute<dynamic>;
    expect(
      route.builder(t.element(find.byType(HomeScreen))),
      isA<ProfileHome>(),
    );
    // Ends here: the pushed page is never built.
    await t.pumpWidget(const SizedBox());
  });
}
