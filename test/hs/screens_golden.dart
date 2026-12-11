// Run by the CI "goldens" job: Health sub-tabs, detail screens and devices
// under the app theme. All figures are made up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/state/alarm_schedule.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/profile/alarm.dart';
import 'package:openstrap_edge/ui2/profile/devices.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';

import '../support/bundled_fonts.dart';

/// Relative to today, so the Today range has a reading.
int _noon(int daysAgo) =>
    DateTime.now()
        .copyWith(hour: 12, minute: 0)
        .subtract(Duration(days: daysAgo))
        .millisecondsSinceEpoch ~/
    1000;

void main() {
  setUpAll(loadFonts);

  final screens = <String, Widget Function()>{
    for (final (name, tab) in [
      ('explore', 1),
      ('trends', 2),
      ('vitals', 3),
      ('labs', 4),
    ])
      'health_$name': () => Scaffold(
        body: SafeArea(
          child: HealthScreen(
            data: const HealthData(),
            vitals: const VitalsData(),
            labs: const LabsData(),
            explore: const ExploreData(),
            tab: tab,
          ),
        ),
      ),
    'detail_metric': () => Scaffold(
      body: MetricDetail(
        'resting_hr',
        data: MetricData(
          daysAvailable: 40,
          series: [
            for (var i = 11; i >= 0; i--) (t: _noon(i), v: 50.0 + i % 5),
          ],
          wear: [for (var i = 11; i >= 0; i--) (t: _noon(i), v: 480.0)],
        ),
      ),
    ),
    'detail_readiness': () => const ReadinessDetail(
      data: ReadinessData(
        readiness: Metric(value: 74, confidence: .8, tier: MetricTier.high),
      ),
    ),
    'devices_none': () => const Scaffold(body: SafeArea(child: MyDevicesView())),
    'devices_band': () => Scaffold(
        body: SafeArea(
            child: MyDevicesView(
                sources: const [
                  HealthSource(
                      name: 'Sample band',
                      kind: 'Band',
                      tier: SourceTier.beatToBeat,
                      icon: LucideIcons.watch,
                      connected: true,
                      batteryPct: 64,
                      isBand: true),
                ],
                onPair: () {},
                onAddSensor: () {}))),
    'alarm': () => Scaffold(
        body: SafeArea(child: AlarmScreenView(now: DateTime(2026, 11, 24, 20)))),
    'alarm_set': () => Scaffold(
        body: SafeArea(
            child: AlarmScreenView(
                now: DateTime(2026, 11, 24, 20),
                connected: true,
                armedAt: DateTime(2026, 11, 25, 7),
                schedule: fillDefaultAlarmSchedule(const [
                  AlarmScheduleEntry(weekday: 2, hour: 7, minute: 0, enabled: true),
                ])))),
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
        await t.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: app,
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
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 200));
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/${screen.key}$suffix.png'),
        );
      });
    }
  }
}
