// Health Supreme's Today: the order the picture gives, and where each old
// entry point went. Synthetic data only. No _test suffix: the shards run with
// the cloud flag on (the upstream look); this runs from flag_off_check.dart,
// which is the look that ships.
import 'package:flutter/material.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/simple_parts.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/activity/day_strain.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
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
  @override
  Future<Map<String, dynamic>> getToday() async => {
    'daily': {
      'readiness': {'value': 70, 'confidence': .8, 'tier': 'HIGH'},
      'steps': {'value': 1000, 'confidence': .8, 'tier': 'ESTIMATE'},
    },
    'sleep': {
      'duration_min': {'value': 400, 'confidence': .8, 'tier': 'HIGH'},
    },
    'status': {'today_day': _today},
  };
  @override
  Future<Map<String, dynamic>> getInsights() async => const {};
  @override
  Future<Map<String, dynamic>> getProfile() async => const {'name': 'Alex'};
  @override
  Future<List<String>> availableDays() async => [_today, _yesterday, _older];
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
}
