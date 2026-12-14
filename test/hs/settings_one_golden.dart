// Run by the CI "goldens" job (flag off: the shipped look): Settings top page in
// three band states, and each group page, at 1.0 and 1.3. Synthetic data only;
// the clock is pinned to 14 Dec 2026, noon.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/settings_one.dart';
import 'package:openstrap_edge/health/health_export.dart' show HealthLinkState;
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/profile/profile.dart';
import 'package:openstrap_edge/ui2/profile/settings.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

import '../support/bundled_fonts.dart';
import 'hs_fakes.dart';

final _now = DateTime(2026, 12, 14, 12);

Widget _app(Widget home, double scale, AppState app) => MultiProvider(
  providers: [
    ChangeNotifierProvider<AppState>.value(value: app),
    ChangeNotifierProvider<UnitsController>.value(
      value: UnitsController.seed(UnitSystem.metric),
    ),
    ChangeNotifierProvider<ThemeController>.value(
      value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
    ),
    ChangeNotifierProvider<ClockFormatController>.value(
      value: ClockFormatController.seed(ClockFormat.system),
    ),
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
      data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: home,
  ),
);

const _facts = (
  hasBand: true,
  hrBroadcast: true,
  healthShare: true,
  updateChecks: true,
);

MoreSettingsView _page(HsSettingsPage p) => MoreSettingsView(
  simple: true,
  page: p,
  version: '0.13.0 (1357)',
  zoneAlertEnabled: true,
  zoneAlertZone: 3,
  showHrBroadcast: true,
  backgroundExempt: false,
  showOemAutostart: true,
  showHealthShare: true,
  showUpdateChecks: true,
  healthStore: 'Health Connect',
  healthSync: true,
  healthState: HealthLinkState.ready,
  units: 'Metric',
);

void main() {
  setUpAll(loadFonts);

  final tops = <String, HsBandInfo>{
    // The picture.
    'connected': HsBandInfo(
      kind: HsBandKind.connected,
      battery: 64,
      charging: false,
      lastData: _now.subtract(const Duration(minutes: 4)),
    ),
    'noband': const HsBandInfo(kind: HsBandKind.none),
    'stale': HsBandInfo(
      kind: HsBandKind.notConnected,
      battery: 12,
      charging: false,
      lastData: _now.subtract(const Duration(days: 3)),
    ),
    // The longest fault title there is.
    'fault': HsBandInfo(
      kind: HsBandKind.fault,
      faultTitle: 'One batch of recordings will not finish transferring',
      battery: 64,
      lastData: _now.subtract(const Duration(hours: 5)),
    ),
  };

  for (final e in tops.entries) {
    for (final scale in [1.0, 1.3]) {
      final suffix = scale == 1 ? '' : '_x13';
      testWidgets('settings_top_${e.key}$suffix', (t) async {
        t.view.physicalSize = Size(360 * 2, (scale == 1 ? 800 : 1100) * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final app = AppState.forTesting();
        addTearDown(app.dispose);
        await t.pumpWidget(
          _app(
            HsSettingsTop(
              version: '0.13.0 (1357)',
              band: e.value,
              facts: e.key == 'noband'
                  ? (
                      hasBand: false,
                      hrBroadcast: false,
                      healthShare: true,
                      updateChecks: true,
                    )
                  : _facts,
              tick: false,
              now: () => _now,
            ),
            scale,
            app,
          ),
        );
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('hs-settings-about')), findsOneWidget);
        expect(find.text('0.13.0 (1357)'), findsOneWidget);
        final word = hsBandWord(e.value);
        expect(find.text(word.toUpperCase()), findsOneWidget);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/settings_top_${e.key}$suffix.png'),
        );
      });
    }
  }

  const subject = {
    HsSettingsPage.you: 'Cycle tracking',
    HsSettingsPage.alerts: 'Manage notifications',
    HsSettingsPage.display: 'Map on workouts',
    HsSettingsPage.data: 'Reset all data',
    HsSettingsPage.privacy: 'Check for updates',
    HsSettingsPage.advanced: 'Tasker and Shortcuts',
    HsSettingsPage.about: 'Notices and licences',
  };

  for (final p in HsSettingsPage.values) {
    for (final scale in [1.0, 1.3]) {
      final suffix = scale == 1 ? '' : '_x13';
      testWidgets('settings_${p.name}$suffix', (t) async {
        t.view.physicalSize = Size(360 * 2, (scale == 1 ? 800 : 1300) * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final app = AppState.forTesting();
        addTearDown(app.dispose);
        if (p == HsSettingsPage.data) {
          final host = hostFor(FakeServer(), MemoryTokens('tok'));
          await t.runAsync(host.load);
          HsOverlayHost.instance.value = host;
          addTearDown(() => HsOverlayHost.instance.value = null);
        }
        await t.pumpWidget(_app(_page(p), scale, app));
        await t.pump(const Duration(milliseconds: 300));
        expect(find.text(subject[p]!), findsOneWidget);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/settings_${p.name}$suffix.png'),
        );
      });
    }
  }

  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1 ? '' : '_x13';
    testWidgets('settings_profile$suffix', (t) async {
      t.view.physicalSize = Size(360 * 2, (scale == 1 ? 700 : 1000) * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      await t.pumpWidget(
        _app(
          const ProfileHomeView(
            simple: true,
            stats: ProfileStats(
              name: 'Sam',
              sources: 2,
              storageBytes: 48 * 1024 * 1024,
            ),
          ),
          scale,
          app,
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('My devices'), findsOneWidget);
      expect(find.text('48 MB'), findsOneWidget);
      expect(find.text('Help'), findsNothing);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/settings_profile$suffix.png'),
      );
    });
  }
}
