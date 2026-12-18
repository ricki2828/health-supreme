// The Trajectory card on Health, and the anchor line on the trend page.
// Synthetic nights; today is pinned to 24 Nov 2026.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/trajectory.dart';
import 'package:openstrap_edge/hs/trajectory_card.dart';
import 'package:openstrap_edge/hs/trajectory_data.dart';
import 'package:openstrap_edge/hs/trend_page.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/screens/metric_detail.dart' show MetricData;
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:provider/provider.dart';

import 'trend_fixtures.dart';

/// 420 slots (419 = today): [base] with a little wobble, [last] for the last
/// seven nights; only the newest [n] have a reading.
MetricData nights(double base, double last, {int n = 150}) => fixtureFrom([
  for (var k = 0; k < 420; k++)
    419 - k >= n
        ? null
        : k >= 413
        ? last
        : base + (k % 4 - 1.5) * 0.4,
], n);

Map<String, MetricData> improving() => {
  'hrv': nights(60, 75),
  'resting_hr': nights(54, 49),
  'sleep': nights(420, 421),
};

Future<void> show(
  WidgetTester t,
  Widget child, {
  double width = 412,
  double scale = 1.0,
}) async {
  t.view.physicalSize = Size(width, 2600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        builder: (c, w) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: w!,
        ),
        home: Scaffold(
          body: ListView(padding: const EdgeInsets.all(16), children: [child]),
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

Future<void> openTrend(WidgetTester t, Map<String, MetricData> data) async {
  final app = AppState.forTesting();
  addTearDown(app.dispose);
  t.view.physicalSize = const Size(412, 2600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: app,
      child: ChangeNotifierProvider<ThemeController>.value(
        value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: HsTrendPage(metricKey: 'hrv', data: data),
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('improving: the headline, the sentence and each pillar', (
    t,
  ) async {
    await atFixtureDay(() async {
      await show(t, HsTrajectoryCard(data: improving()));
      expect(find.text('GETTING BETTER'), findsOneWidget);
      expect(find.textContaining('HRV 15 ms higher'), findsWidgets);
      expect(find.text('Fitter'), findsOneWidget);
      expect(find.text('Faster'), findsOneWidget);
      expect(find.text('Healthier'), findsOneWidget);
      expect(find.textContaining('Improving'), findsNWidgets(2));
      // Faster has no runs: it says so and names the way to get them.
      expect(find.textContaining('Run Supreme'), findsOneWidget);
      expect(find.textContaining('Not enough yet'), findsOneWidget);
    });
  });

  testWidgets('steady data says steady, not better', (t) async {
    await atFixtureDay(() async {
      await show(
        t,
        HsTrajectoryCard(
          data: {
            'hrv': nights(60, 60),
            'resting_hr': nights(52, 52),
            'sleep': nights(420, 420),
          },
        ),
      );
      expect(find.text('HOLDING STEADY'), findsOneWidget);
      expect(find.text('GETTING BETTER'), findsNothing);
    });
  });

  testWidgets('a worse week reads slipping', (t) async {
    await atFixtureDay(() async {
      await show(
        t,
        HsTrajectoryCard(
          data: {
            'hrv': nights(60, 44),
            'resting_hr': nights(52, 59),
            'sleep': nights(420, 421),
          },
        ),
      );
      expect(find.text('SLIPPING'), findsOneWidget);
      expect(find.textContaining('Slipping'), findsNWidgets(2));
    });
  });

  testWidgets('three weeks of nights: building, no verdict invented', (
    t,
  ) async {
    await atFixtureDay(() async {
      await show(
        t,
        HsTrajectoryCard(
          data: {
            'hrv': nights(60, 80, n: 21),
            'resting_hr': nights(52, 45, n: 21),
            'sleep': nights(420, 300, n: 21),
          },
        ),
      );
      expect(find.text('BUILDING YOUR 90 DAYS'), findsOneWidget);
      expect(find.textContaining(kTrajectoryNeeds), findsWidgets);
      expect(find.textContaining('higher'), findsNothing);
      expect(find.textContaining('lower'), findsNothing);
    });
  });

  testWidgets('no nights at all: no card', (t) async {
    await atFixtureDay(() async {
      await show(
        t,
        HsTrajectoryCard(
          data: {
            'hrv': const MetricData(),
            'resting_hr': const MetricData(),
            'sleep': const MetricData(),
          },
        ),
      );
      expect(find.byKey(const ValueKey('hs-trajectory')), findsNothing);
    });
  });

  testWidgets('a live read with no nights shows no card', (t) async {
    await atFixtureDay(() async {
      await show(t, HsTrajectoryCard(loader: (_) async => const MetricData()));
      await t.pump();
      expect(find.byKey(const ValueKey('hs-trajectory')), findsNothing);
    });
  });

  testWidgets('new data handed to the card redraws it', (t) async {
    await atFixtureDay(() async {
      final holder = ValueNotifier<Map<String, MetricData>>({
        'hrv': nights(60, 60),
        'resting_hr': nights(52, 52),
        'sleep': nights(420, 420),
      });
      await show(
        t,
        ValueListenableBuilder(
          valueListenable: holder,
          builder: (_, d, _) => HsTrajectoryCard(data: d),
        ),
      );
      expect(find.text('HOLDING STEADY'), findsOneWidget);
      holder.value = improving();
      await t.pump();
      expect(find.text('GETTING BETTER'), findsOneWidget);
    });
  });

  testWidgets('Faster reads the splits Run Supreme stored', (t) async {
    await atFixtureDay(() async {
      int stamp(int back) =>
          kFixtureNow.subtract(Duration(days: back)).millisecondsSinceEpoch ~/
          1000;
      ({int startSec, RunSplitRow row}) split(int back, int sec) => (
        startSec: stamp(back),
        row: (meters: 1000.0, durationSec: sec, avgHr: 150.0, netElevM: 2.0),
      );
      final splits = [
        for (var d = 30; d < 118; d += 8)
          for (var i = 0; i < 3; i++) split(d, 330),
        for (var d = 2; d < 28; d += 6)
          for (var i = 0; i < 3; i++) split(d, 312),
      ];
      await show(
        t,
        HsTrajectoryCard(
          data: improving(),
          extras: TrajectoryExtras(splits: splits),
        ),
      );
      expect(find.textContaining('18 s/km faster at 150 bpm'), findsWidgets);
      expect(find.textContaining('Run Supreme'), findsNothing);
    });
  });

  for (final width in [320.0, 412.0]) {
    testWidgets('no overflow at ${width.round()} wide, text 1.3x', (t) async {
      await atFixtureDay(() async {
        for (final data in [
          improving(),
          {
            'hrv': nights(60, 80, n: 21),
            'resting_hr': nights(52, 45, n: 21),
            'sleep': nights(420, 300, n: 21),
          },
        ]) {
          await show(t, HsTrajectoryCard(data: data), width: width, scale: 1.3);
          expect(t.takeException(), isNull);
          expect(find.byKey(const ValueKey('hs-trajectory')), findsOneWidget);
        }
        // The longest strings the rules write, all three pillars at once.
        await show(
          t,
          const HsTrajectoryView(
            verdict: TrajectoryVerdict(
              direction: TrajectoryDirection.improving,
              sentence:
                  'Resting HR 12 bpm lower, HRV 31 ms higher and Heart-rate '
                  'recovery 14 bpm more than your 90-day normal.',
              pillars: [
                TrajectoryPillar(
                  id: TrajectoryPillarId.fitter,
                  direction: TrajectoryDirection.improving,
                  signals: [
                    TrajectorySignal(
                      key: 'resting_hr',
                      label: 'Resting HR',
                      direction: TrajectoryDirection.improving,
                      detail: '12 bpm lower',
                    ),
                    TrajectorySignal(
                      key: 'rebound',
                      label: 'HRV rebound',
                      direction: TrajectoryDirection.improving,
                      detail: '3 nights quicker',
                    ),
                  ],
                ),
                TrajectoryPillar(
                  id: TrajectoryPillarId.faster,
                  direction: TrajectoryDirection.insufficient,
                  reason:
                      'Connect Run Supreme and log a few runs with a '
                      'heart-rate strap to see pace at the same heart rate.',
                ),
                TrajectoryPillar(
                  id: TrajectoryPillarId.healthier,
                  direction: TrajectoryDirection.steady,
                  mixed: true,
                ),
              ],
            ),
          ),
          width: width,
          scale: 1.3,
        );
        expect(t.takeException(), isNull);
      });
    });
  }

  testWidgets('the trend page gives the 90-day anchor beside the usual', (
    t,
  ) async {
    await atFixtureDay(() async {
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      t.view.physicalSize = const Size(412, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: app,
          child: ChangeNotifierProvider<ThemeController>.value(
            value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
            child: MaterialApp(
              theme: buildTheme(Brightness.light),
              home: HsTrendPage(
                metricKey: 'hrv',
                data: {
                  for (final k in const [
                    'hrv',
                    'resting_hr',
                    'sleep',
                    'readiness',
                    'resp_rate',
                  ])
                    k: k == 'hrv' ? nights(60, 75, n: 150) : nights(50, 50),
                },
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('90-day anchor'), findsOneWidget);
      expect(find.textContaining('above your 90-day anchor'), findsOneWidget);
    });
  });

  testWidgets('the anchor line is measured from the median the bar shows', (
    t,
  ) async {
    await atFixtureDay(() async {
      // Anchor wobbles 58..62 (Q1 59, median 60, Q3 61); last week 70.
      final data = nights(60, 70);
      await openTrend(t, {
        for (final k in const [
          'hrv',
          'resting_hr',
          'sleep',
          'readiness',
          'resp_rate',
        ])
          k: k == 'hrv' ? data : nights(50, 50),
      });
      expect(find.text('90-day anchor'), findsOneWidget);
      // 70 - ~60 = 10 from the median, not 70 - 61 from the band's edge.
      expect(find.textContaining('10 ms above your 90-day anchor'), findsOne);
    });
  });

  testWidgets('a calculation change inside the window cuts the anchor', (
    t,
  ) async {
    await atFixtureDay(() async {
      int stamp(int slot) =>
          DateTime(
            kFixtureNow.year,
            kFixtureNow.month,
            kFixtureNow.day - (419 - slot),
            12,
          ).millisecondsSinceEpoch ~/
          1000;
      // 150 nights at 60; the calculation changed 25 nights ago.
      final base = nights(60, 60);
      final cut = MetricData(
        series: base.series,
        daysAvailable: 150,
        versionBreaks: [stamp(395)],
        algoBreaks: [stamp(395)],
      );
      await openTrend(t, {
        for (final k in const [
          'hrv',
          'resting_hr',
          'sleep',
          'readiness',
          'resp_rate',
        ])
          k: cut,
      });
      expect(find.text('90-day anchor'), findsNothing);
    });
  });

  testWidgets('latest nights an import supplied: no anchor beside them', (
    t,
  ) async {
    await atFixtureDay(() async {
      // The newest 40 nights are an export's; the band's 100 are older.
      final seam = fixtureSeam(own: 0, imported: 40);
      final older = fixtureSeam(own: 140, imported: 0);
      final merged = MetricData(
        series: [
          ...older.series.where((p) => seam.series.every((q) => q.t != p.t)),
          ...seam.series,
        ],
        importedDays: seam.importedDays,
        daysAvailable: 140,
      );
      await openTrend(t, {
        for (final k in const [
          'hrv',
          'resting_hr',
          'sleep',
          'readiness',
          'resp_rate',
        ])
          k: merged,
      });
      expect(find.text('90-day anchor'), findsNothing);
    });
  });

  testWidgets('under 52 nights: no anchor row, no anchor claim', (t) async {
    await atFixtureDay(() async {
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      t.view.physicalSize = const Size(412, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: app,
          child: ChangeNotifierProvider<ThemeController>.value(
            value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
            child: MaterialApp(
              theme: buildTheme(Brightness.light),
              home: HsTrendPage(
                metricKey: 'hrv',
                data: {
                  for (final k in const [
                    'hrv',
                    'resting_hr',
                    'sleep',
                    'readiness',
                    'resp_rate',
                  ])
                    k: nights(60, 75, n: 40),
                },
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('90-day anchor'), findsNothing);
      expect(find.textContaining('90-day anchor'), findsNothing);
    });
  });
}
