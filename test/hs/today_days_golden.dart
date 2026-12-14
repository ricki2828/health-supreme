// Run by the CI "goldens" job (no _test suffix): Today with earlier days, so
// the previous-day arrow is on screen, and a past day with the forward arrow.
// Synthetic data only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';

import '../support/bundled_fonts.dart';
import 'today_usual_fixture.dart';

// A fixed calendar, with the screen's clock pinned to it, so a shot never
// changes with the date it is taken on.
const _today = '2026-11-24';
const _yesterday = '2026-11-23';
const _older = '2026-11-22';

class _Repo extends LocalRepository {
  @override
  Future<Map<String, dynamic>> getToday() async => {
    'daily': {
      'readiness': {'value': 70, 'confidence': .8, 'tier': 'HIGH'},
      'resting_hr': {'value': 50, 'confidence': .8, 'tier': 'HIGH'},
      'strain': {'value': 5.0, 'confidence': .8, 'tier': 'ESTIMATE'},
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
    'calories': 300,
    'calories_total': 2000,
  };
  @override
  Future<Map<String, dynamic>> getDaySleepV2(String date) async => {
    'has_sleep': true,
    'duration_min': 250,
  };
}

void main() {
  setUpAll(loadFonts);

  // (name, past day, scale, series)
  final scenes = <(String, bool, double, HsProgressSeries Function())>[
    for (final past in [false, true])
      for (final scale in [1.0, 1.3])
        (
          'today_${past ? 'past_day' : 'with_arrow'}${scale == 1 ? '' : '_x13'}',
          past,
          scale,
          goodMorning,
        ),
    // The read failed: the page says so rather than showing tiles of dashes.
    (
      'today_failed_read',
      false,
      1.0,
      () => const HsProgressSeries(
        failed: {'readiness', 'sleep', 'hrv', 'resting_hr'},
      ),
    ),
  ];

  for (final (name, past, scale, series) in scenes) {
    testWidgets(name, (t) async {
      debugHomeWallClock = () => DateTime(2026, 11, 24, 9);
      addTearDown(() => debugHomeWallClock = DateTime.now);
      t.view.physicalSize = const Size(360 * 2, 1700 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final app = AppState.forTesting()..repo = _Repo();
      addTearDown(app.dispose);
      await t.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppState>.value(value: app),
            ChangeNotifierProvider<ThemeController>.value(
              value: ThemeController.seed(
                AppThemeChoice.light,
                Brightness.light,
              ),
            ),
            ChangeNotifierProvider<ClockFormatController>.value(
              value: ClockFormatController.seed(ClockFormat.h24),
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
            home: Scaffold(
              body: HomeScreen(
                hour: 9,
                now: DateTime(2026, 11, 24, 9),
                progressSeries: series(),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 40; i++) {
        await t.pump(const Duration(milliseconds: 20));
      }
      // The subject first: no shot of a screen that is not the one asked for.
      expect(find.byKey(const ValueKey('hs-day-back')), findsOneWidget);
      if (past) {
        await t.tap(find.byKey(const ValueKey('hs-day-back')));
        for (var i = 0; i < 40; i++) {
          await t.pump(const Duration(milliseconds: 20));
        }
        expect(find.byKey(const ValueKey('hs-day-forward')), findsOneWidget);
        expect(find.text('RECOVERY'), findsOneWidget);
      } else {
        expect(find.byKey(const ValueKey('hs-day-forward')), findsNothing);
      }
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }
}
