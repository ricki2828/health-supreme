// Health > Trends: the five measures on one screen. Synthetic nights; today is
// pinned to 24 Nov 2026.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/loading_cards.dart';
import 'package:openstrap_edge/hs/trend_page.dart' show HsTrendPage;
import 'package:openstrap_edge/hs/trends_list.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/screens/metric_detail.dart' show MetricData;
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:provider/provider.dart';

import 'trend_fixtures.dart';

Future<void> show(WidgetTester t, Map<String, MetricData> data) async {
  t.view.physicalSize = const Size(412, 2600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [HsTrendsList(data: data)],
          ),
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

double top(WidgetTester t, String label) => t.getTopLeft(find.text(label)).dy;

void main() {
  testWidgets('two of five have moved, and they come first', (t) async {
    await atFixtureDay(() async {
      await show(t, fixtureAll(90));
      expect(find.text('2 OF 5 HAVE MOVED'), findsOneWidget);
      expect(find.text('Below your usual'), findsOneWidget);
      expect(find.text('Above your usual'), findsOneWidget);
      expect(find.text('In your usual'), findsNWidgets(3));
    });
  });

  testWidgets('a later measure that moved jumps the queue', (t) async {
    await atFixtureDay(() async {
      final sleep = fixtureNights('sleep', 90);
      for (var i = 413; i < 420; i++) {
        sleep[i] = sleep[i]! - 120;
      }
      final data = fixtureAll(90)..['sleep'] = fixtureFrom(sleep, 90);
      await show(t, data);
      expect(find.text('3 OF 5 HAVE MOVED'), findsOneWidget);
      expect(top(t, 'SLEEP'), lessThan(top(t, 'RECOVERY')));
      expect(top(t, 'SLEEP'), lessThan(top(t, 'BREATHING')));
      expect(top(t, 'HRV'), lessThan(top(t, 'SLEEP')));
    });
  });

  testWidgets('a measure with no nights still has its card', (t) async {
    await atFixtureDay(() async {
      final data = fixtureAll(90)..['resp_rate'] = const MetricData();
      await show(t, data);
      expect(find.text('BREATHING'), findsOneWidget);
      expect(find.text('No nights yet'), findsOneWidget);
      expect(find.text('2 OF 4 HAVE MOVED'), findsOneWidget);
    });
  });

  testWidgets('every card opens the page on its own measure', (t) async {
    await atFixtureDay(() async {
      await show(t, fixtureAll(90));
      await t.tap(find.text('SLEEP'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final page = t.widget<HsTrendPage>(find.byType(HsTrendPage));
      expect(page.metricKey, 'sleep');
    });
  });

  testWidgets('a closed range stays closed and says why', (t) async {
    await atFixtureDay(() async {
      await show(t, fixtureAll(90));
      await t.tap(find.text('1Y'));
      await t.pump();
      expect(
        find.text('1Y opens at 365 days of history. You have 90.'),
        findsOneWidget,
      );
    });
  });

  testWidgets('under 21 nights: building, not a made-up verdict', (t) async {
    await atFixtureDay(() async {
      await show(t, fixtureAll(11));
      expect(find.text('BUILDING YOUR USUAL'), findsOneWidget);
      expect(find.text('Building your usual'), findsNWidgets(5));
    });
  });

  testWidgets('a new sync moves the list to the new night', (t) async {
    await atFixtureDay(() async {
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      var nights = 11;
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
              home: Scaffold(
                body: ListView(
                  children: [
                    HsTrendsList(loader: (k) async => fixtureData(k, nights)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('BUILDING YOUR USUAL'), findsOneWidget);
      nights = 90;
      app.insightsRevision.value++;
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('2 OF 5 HAVE MOVED'), findsOneWidget);
    });
  });

  testWidgets('loading stays one steady state until all five have settled', (
    t,
  ) async {
    await atFixtureDay(() async {
      final gates = {
        for (final k in [
          'hrv',
          'resting_hr',
          'sleep',
          'readiness',
          'resp_rate',
        ])
          k: Completer<MetricData>(),
      };
      t.view.physicalSize = const Size(412, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: Scaffold(
              body: ListView(
                children: [HsTrendsList(loader: (k) => gates[k]!.future)],
              ),
            ),
          ),
        ),
      );
      await t.pump();
      final all = fixtureAll(90);
      void steady() {
        expect(find.byType(LoadingCards), findsOneWidget);
        expect(find.text('No nights yet'), findsNothing);
        expect(find.textContaining(' OF '), findsNothing);
        expect(find.text('BUILDING YOUR USUAL'), findsNothing);
      }

      steady();
      for (final k in ['hrv', 'sleep', 'resp_rate', 'readiness']) {
        gates[k]!.complete(all[k]!);
        await t.pump();
        steady();
      }
      gates['resting_hr']!.complete(all['resting_hr']!);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.byType(LoadingCards), findsNothing);
      expect(find.text('2 OF 5 HAVE MOVED'), findsOneWidget);
    });
  });

  testWidgets(
    'the list moves with the day: a week with no new nights is not a verdict',
    (t) async {
      await withClock(Clock.fixed(DateTime(2026, 11, 24, 23, 50)), () async {
        await show(t, fixtureAll(90));
      });
      expect(find.text('Below your usual'), findsOneWidget);
      // Four days on, only 3 of the last 7 nights have a reading.
      await withClock(Clock.fixed(DateTime(2026, 11, 28, 8)), () async {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
      });
      expect(find.text('Below your usual'), findsNothing);
      expect(find.text('Not enough nights'), findsNWidgets(5));
    },
  );

  testWidgets('a measure with nothing kept says its new read failed', (
    t,
  ) async {
    await atFixtureDay(() async {
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      var broken = false;
      t.view.physicalSize = const Size(412, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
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
          ],
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: Scaffold(
              body: ListView(
                children: [
                  HsTrendsList(
                    loader: (k) async {
                      if (broken) throw StateError('read');
                      return k == 'readiness'
                          ? const MetricData()
                          : fixtureData(k, 90);
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      final failed = find.textContaining('Couldn’t load');
      expect(failed, findsNothing);
      expect(find.text('Below your usual'), findsOneWidget);
      broken = true;
      app.insightsRevision.value++;
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      // Only the empty one: the four with nights keep them.
      expect(failed, findsWidgets);
      expect(find.textContaining('No nights yet'), findsNothing);
      expect(find.text('Above your usual'), findsOneWidget);
    });
  });
}
