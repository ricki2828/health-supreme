// Run by the CI "goldens" job (no _test suffix): the whole Today tab with the
// hero and the usual grid, tall enough to see all of it, on synthetic series.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';

import '../support/bundled_fonts.dart';
import 'today_usual_fixture.dart';

Metric _m(num v) => Metric(value: v, confidence: .8, tier: MetricTier.high);

final _day = HomeData(
  dayId: '2026-11-24',
  readiness: _m(74),
  sleepMin: _m(438),
  sleepNeedMin: _m(480),
  strain: _m(11.4),
  rhr: _m(52),
  steps: _m(8412),
  sleepStages: stagesSample,
);

// The same morning before and after its night is final.
HomeData _night(String state, {DateTime? settles}) => HomeData(
  dayId: '2026-11-24',
  readiness: _m(61),
  sleepMin: _m(408),
  sleepNeedMin: _m(480),
  strain: _m(1.4),
  rhr: state == 'final' ? _m(54) : Metric.empty,
  steps: _m(312),
  sleepStages: stagesSample,
  recoveryState: state,
  sleepProvisional: state != 'final',
  nightConfirmed: state == 'final',
  hrv: state == 'final' ? _m(62) : Metric.empty,
  settlesAtSec: settles == null ? null : settles.millisecondsSinceEpoch ~/ 1000,
);

void main() {
  setUpAll(loadFonts);

  final scenes = <String, HsProgressSeries Function()>{
    'today_full_good': goodMorning,
    'today_full_early': earlyDays,
  };
  final nights = <String, HomeData>{
    'today_full_settling': _night(
      'provisional',
      settles: DateTime(2026, 11, 24, 9, 30),
    ),
    'today_full_settling_late': _night(
      'provisional',
      settles: DateTime(2026, 11, 24, 8, 30),
    ),
    'today_full_settled': _night('final'),
  };
  scenes.addAll({
    for (final k in nights.keys)
      // The app keeps today's recovery out of the series until it is final.
      k: k == 'today_full_settled'
          ? goodMorning
          : () {
              final s = goodMorning();
              return HsProgressSeries(
                recovery: [...s.recovery.take(39), null],
                strain: s.strain,
                rhr: s.rhr,
                hrv: s.hrv,
                sleepMin: s.sleepMin,
                rhrBand: s.rhrBand,
                hrvBand: s.hrvBand,
              );
            },
  });
  const variants = {
    '': (1.0, false),
    '_x13': (1.3, false),
    '_still': (1.0, true),
  };

  for (final scene in scenes.entries) {
    for (final v in variants.entries) {
      testWidgets('${scene.key}${v.key}', (t) async {
        t.view.physicalSize = const Size(360 * 2, 1700 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final app = AppState.forTesting();
        addTearDown(app.dispose);
        final (scale, still) = v.value;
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
                data: MediaQuery.of(c).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: still,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: HomeScreen(
                  data: nights[scene.key] ?? _day,
                  hour: 9,
                  now: DateTime(2026, 11, 24, 9),
                  progressSeries: scene.value(),
                ),
              ),
            ),
          ),
        );
        // Not pumpAndSettle: the count-ups finish well inside a second.
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(milliseconds: 200));
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/${scene.key}${v.key}.png'),
        );
      });
    }
  }
}
