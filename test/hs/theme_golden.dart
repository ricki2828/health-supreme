// Contact sheet for the light theme. Run by the CI "goldens" job (no _test
// suffix). All figures are made up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/sleep_model.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/profile/gallery.dart';
import 'package:openstrap_edge/ui2/profile/settings.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';

import '../support/bundled_fonts.dart';
import 'hs_fakes.dart';

Metric _m(num v) => Metric(value: v, confidence: .8, tier: MetricTier.high);

final _day = HomeData(
  dayId: '2026-11-24',
  readiness: _m(74),
  sleepMin: _m(438),
  sleepNeedMin: _m(480),
  strain: _m(11.4),
  rhr: _m(52),
  calories: _m(640),
);

class _Sleep extends HsSleepModel {
  _Sleep()
      : super(days: FakeDays(const []), hrNight: (_) async => null, now: () => kNow) {
    nights = const [
      HsNight('2026-11-18', coveragePct: 92, midMin: 185),
      HsNight('2026-11-19', coveragePct: 88, midMin: 200),
      HsNight('2026-11-20'),
      HsNight('2026-11-21', coveragePct: 95, midMin: 170),
      HsNight('2026-11-22', coveragePct: 71, midMin: 232),
      HsNight('2026-11-23', coveragePct: 90, midMin: 190),
      HsNight('2026-11-24', coveragePct: 87, midMin: 178),
    ];
  }
  @override
  Future<void> load() async {}
}

void main() {
  setUpAll(loadFonts);

  const variants = {
    '': (1.0, false),
    '_x13': (1.3, false),
    '_still': (1.0, true),
  };

  Widget shell(Widget today) =>
      AppShell(builder: (c, d) => d == ShellDomain.today ? today : const SizedBox());

  final screens = <String, Widget Function()>{
    'theme_today': () => shell(HomeScreen(data: _day, hour: 9)),
    'theme_today_lower': () => shell(HomeScreen(data: _day, hour: 9)),
    'theme_today_sleep': () => shell(HomeScreen(data: _day, hour: 9)),
    'theme_today_recovery': () => shell(HomeScreen(data: _day, hour: 9)),
    'theme_settings': () => const MoreSettingsView(),
    'theme_gallery': () => const GalleryScreen(),
  };

  for (final screen in screens.entries) {
    for (final v in variants.entries) {
      testWidgets('${screen.key}${v.key}', (t) async {
        t.view.physicalSize = const Size(360 * 2, 800 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final app = AppState.forTesting();
        addTearDown(app.dispose);
        final (scale, still) = v.value;
        // A linked server, so Today shows all three hero slides.
        final host = hostFor(
            FakeServer(healthAge: const {
              'value': 43.8, 'chrono_age': 45, 'offset_y': -1.2, 'band_y': 2,
              'change_28d': -0.4, 'trend': true, 'computed_on': '2026-11-24',
              'factors': [
                {'key': 'rhr', 'years': -0.8, 'status': 'ok'},
                {'key': 'vo2', 'years': -1.5, 'status': 'estimated'},
                {'key': 'alcohol', 'years': 0.6, 'status': 'ok'},
              ],
            }),
            MemoryTokens('tok'));
        await t.runAsync(host.load);
        HsOverlayHost.instance.value = host;
        addTearDown(() => HsOverlayHost.instance.value = null);
        // The sleep signal card and its Daybook row.
        HsSleepModel.instance.value = _Sleep();
        addTearDown(() => HsSleepModel.instance.value = null);
        await t.pumpWidget(MultiProvider(
          providers: [
            ChangeNotifierProvider<AppState>.value(value: app),
            ChangeNotifierProvider<ThemeController>.value(
                value: ThemeController.seed(AppThemeChoice.light, Brightness.light)),
            ChangeNotifierProvider<ClockFormatController>.value(
                value: ClockFormatController.seed(ClockFormat.h24)),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildTheme(Brightness.light),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(c).copyWith(
                  textScaler: TextScaler.linear(scale), disableAnimations: still),
              child: child!,
            ),
            home: screen.value(),
          ),
        ));
        // Not pumpAndSettle: some gallery components tick.
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 200));
        }
        final slide = switch (screen.key) {
          'theme_today_sleep' => 1,
          'theme_today_recovery' => 2,
          _ => 0,
        };
        if (slide > 0) {
          await t.ensureVisible(find.byKey(ValueKey('hs-hero-dot-$slide')));
          await t.pump();
          await t.tap(find.byKey(ValueKey('hs-hero-dot-$slide')));
          await t.pump(const Duration(milliseconds: 300));
          // Back up so the slide, not just its dots, is in the picture.
          await t.ensureVisible(find.byKey(const ValueKey('hs-hero')));
          await t.pump(const Duration(milliseconds: 300));
        }
        if (screen.key == 'theme_today_lower') {
          await t.scrollUntilVisible(find.text('Daybook'), 300,
              scrollable: find.byType(Scrollable).first);
          await t.pump(const Duration(milliseconds: 300));
        }
        // The four tab labels stay on one line at 1.3x.
        if (screen.key == 'theme_today' && v.key == '_x13') {
          for (final label in ['Today', 'Sleep', 'Activity', 'Health']) {
            for (final e in find.text(label).evaluate()) {
              expect((e.renderObject! as RenderBox).size.height, lessThan(36), reason: label);
            }
          }
        }
        await expectLater(find.byType(MaterialApp),
            matchesGoldenFile('goldens/${screen.key}${v.key}.png'));
      });
    }
  }
}
