// Health on one page: the five trend rows and the two door cards. Synthetic
// nights; today is pinned to 24 Nov 2026.
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/health_one.dart';
import 'package:openstrap_edge/hs/trend_page.dart' show HsTrendPage;
import 'package:openstrap_edge/hs/trends_list.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/screens/metric_detail.dart' show MetricData;
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:provider/provider.dart';

import 'trend_fixtures.dart';

const _keys = ['hrv', 'resting_hr', 'sleep', 'readiness', 'resp_rate'];

Future<void> host(WidgetTester t, Widget child, {double scale = 1}) async {
  t.view.physicalSize = const Size(360, 2400);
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

Future<void> rows(
  WidgetTester t,
  Map<String, MetricData> d, {
  double scale = 1,
}) => host(t, HsTrendsList(rows: true, data: d), scale: scale);

/// The heading in either case: capitals only in the Health Supreme build.
Finder heading(String s) => find.byWidgetPredicate(
  (w) => w is Text && (w.data ?? '').toLowerCase() == s.toLowerCase(),
);

Finder state(String k) => find.byKey(ValueKey('hs-row-state-$k'));

void main() {
  rowsKeepTests();
  testWidgets('rows: two of five have moved, moved first, in words', (t) async {
    await atFixtureDay(() async {
      await rows(t, fixtureAll(90));
      expect(find.text('2 OF 5 HAVE MOVED'), findsOneWidget);
      expect(find.text('30 days'), findsOneWidget);
      expect(find.text('Below'), findsOneWidget);
      expect(find.text('Above'), findsOneWidget);
      expect(find.text('In usual'), findsNWidgets(3));
      // One card, five rows: no per-row cards.
      expect(find.byKey(const ValueKey('hs-rows-card')), findsOneWidget);
      for (final k in _keys) {
        expect(state(k), findsOneWidget, reason: k);
      }
      final moved = [
        for (final k in _keys)
          if ((t.widget<Text>(state(k)).data ?? '') != 'In usual') k,
      ];
      final tops = {for (final k in _keys) k: t.getTopLeft(state(k)).dy};
      for (final m in moved) {
        for (final k in _keys.where((k) => !moved.contains(k))) {
          expect(tops[m]!, lessThan(tops[k]!), reason: '$m before $k');
        }
      }
    });
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('rows: one right edge for the state text at $scale', (t) async {
      await atFixtureDay(() async {
        await rows(t, fixtureAll(90), scale: scale);
        final edges = {for (final k in _keys) k: t.getRect(state(k)).right};
        final first = edges.values.first;
        for (final e in edges.entries) {
          expect(e.value, closeTo(first, .01), reason: '${e.key} right edge');
        }
        // The card's own right edge is the same line, inside its padding.
        final card = t.getRect(find.byKey(const ValueKey('hs-rows-card')));
        expect(first, lessThan(card.right));
        expect(card.right - first, lessThanOrEqualTo(20));
        // No shrunk text anywhere in the rows.
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('hs-rows-card')),
            matching: find.byType(FittedBox),
          ),
          findsNothing,
        );
        // Nothing overflowed or was cut to an ellipsis.
        expect(t.takeException(), isNull);
      });
    });
  }

  testWidgets('rows: a young history says what it needs', (t) async {
    await atFixtureDay(() async {
      await rows(t, fixtureAll(11));
      expect(find.text('BUILDING YOUR USUAL'), findsOneWidget);
      expect(find.text('Building'), findsNWidgets(5));
    });
  });

  testWidgets('rows: no data at all keeps all five rows', (t) async {
    await atFixtureDay(() async {
      await rows(t, {for (final k in _keys) k: const MetricData()});
      for (final k in _keys) {
        expect(state(k), findsOneWidget, reason: k);
      }
      expect(find.text('No nights yet'), findsNWidgets(5));
    });
  });

  testWidgets('rows: every row opens the page on its own measure', (t) async {
    await atFixtureDay(() async {
      await rows(t, fixtureAll(90));
      await t.tap(find.text('SLEEP'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(
        t.widget<HsTrendPage>(find.byType(HsTrendPage)).metricKey,
        'sleep',
      );
    });
  });

  testWidgets('rows: coming back after midnight reads all five again', (
    t,
  ) async {
    var calls = 0;
    Future<MetricData> load(String k) async {
      calls++;
      return fixtureData(k, 90);
    }

    await withClock(Clock.fixed(DateTime(2026, 11, 24, 23, 50)), () async {
      await host(t, HsTrendsList(rows: true, loader: load));
    });
    expect(calls, 5);
    // The same day: back from the background is not a reason to read again.
    await withClock(Clock.fixed(DateTime(2026, 11, 24, 23, 55)), () async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    });
    expect(calls, 5);
    await withClock(Clock.fixed(DateTime(2026, 11, 25, 0, 10)), () async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    });
    expect(calls, 10);
    expect(find.text('RESTING HR'), findsOneWidget);
  });

  testWidgets('rows: a new sync reads again, keeping the rows until it lands', (
    t,
  ) async {
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    var calls = 0;
    await atFixtureDay(() async {
      t.view.physicalSize = const Size(360, 2400);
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
                    HsTrendsList(
                      rows: true,
                      loader: (k) async {
                        calls++;
                        return fixtureData(k, 90);
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(calls, 5);
      app.insightsRevision.value++;
      await t.pump();
      expect(calls, 10);
      expect(find.text('2 OF 5 HAVE MOVED'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('2 OF 5 HAVE MOVED'), findsOneWidget);
    });
  });

  group('doors', () {
    Widget doors(Map<String, int> hits, {int? count = 23}) => HsHealthDoors(
      measureCount: count,
      logSub: 'Breathing, mood, journal, habits, medication',
      onLog: () => hits['log'] = (hits['log'] ?? 0) + 1,
      onLabs: () => hits['labs'] = (hits['labs'] ?? 0) + 1,
      onMeasures: () => hits['measures'] = (hits['measures'] ?? 0) + 1,
      onAdvanced: () => hits['advanced'] = (hits['advanced'] ?? 0) + 1,
      onReport: () => hits['report'] = (hits['report'] ?? 0) + 1,
    );

    testWidgets('five doors, the count comes from the list', (t) async {
      await host(t, doors({}));
      expect(heading('Log'), findsOneWidget);
      expect(heading('Look closer'), findsOneWidget);
      expect(find.text('Today’s log'), findsOneWidget);
      expect(find.text('Lab results'), findsOneWidget);
      expect(find.text('All 23 measures'), findsOneWidget);
      expect(find.text('Advanced charts'), findsOneWidget);
      expect(find.text('Report for your doctor'), findsOneWidget);
    });

    testWidgets('until the list is read the title has no number', (t) async {
      await host(t, doors({}, count: null));
      expect(find.text('All measures'), findsOneWidget);
    });

    testWidgets('each door fires its own action once', (t) async {
      final hits = <String, int>{};
      await host(t, doors(hits));
      final byKey = {
        'log': kHsDoorLog,
        'labs': kHsDoorLabs,
        'measures': kHsDoorMeasures,
        'advanced': kHsDoorAdvanced,
        'report': kHsDoorReport,
      };
      for (final e in byKey.entries) {
        await t.tap(find.byKey(e.value));
        await t.pump();
        expect(hits[e.key], 1, reason: e.key);
      }
      expect(hits.values.fold<int>(0, (a, b) => a + b), 5);
    });

    testWidgets('doors wrap at 1.3 and stay 48 high', (t) async {
      await host(t, doors({}), scale: 1.3);
      for (final k in [
        kHsDoorLog,
        kHsDoorLabs,
        kHsDoorMeasures,
        kHsDoorAdvanced,
        kHsDoorReport,
      ]) {
        expect(t.getSize(find.byKey(k)).height, greaterThanOrEqualTo(48));
      }
      expect(t.takeException(), isNull);
    });
  });
}

void rowsKeepTests() {
  testWidgets(
    'rows: one failed re-read keeps the good row, a bare failure retries',
    (t) async {
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      var fail = false;
        await atFixtureDay(() async {
        t.view.physicalSize = const Size(360, 2400);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: app,
            child: ChangeNotifierProvider<ThemeController>.value(
              value: ThemeController.seed(
                AppThemeChoice.light,
                Brightness.light,
              ),
              child: MaterialApp(
                theme: buildTheme(Brightness.light),
                home: Scaffold(
                  body: ListView(
                    children: [
                      HsTrendsList(
                        rows: true,
                        loader: (k) async {
                            if (fail && k == 'sleep') throw StateError('x');
                          return fixtureData(k, 90);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
        expect(find.text('In usual'), findsNWidgets(3));
        fail = true;
        app.insightsRevision.value++;
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
        // The sleep row is still the good one: its figure and state stay.
        expect(find.text('7h 16m'), findsOneWidget);
        expect(find.text('In usual'), findsNWidgets(3));
        expect(find.text('Couldn’t load'), findsNothing);
        // Tapping it still opens its page.
        await t.tap(find.text('SLEEP'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.byType(HsTrendPage), findsOneWidget);
      });
    },
  );

  testWidgets('rows: a row that never loaded says so and a tap reads again', (
    t,
  ) async {
    var fail = true;
    var calls = 0;
    await atFixtureDay(() async {
      await host(
        t,
        HsTrendsList(
          rows: true,
          loader: (k) async {
            calls++;
            if (fail && k == 'sleep') throw StateError('x');
            return fixtureData(k, 90);
          },
        ),
      );
      expect(find.text('Couldn’t load'), findsOneWidget);
      final before = calls;
      fail = false;
      await t.tap(find.text('SLEEP'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(calls, before + 5);
      expect(find.text('Couldn’t load'), findsNothing);
      expect(find.text('In usual'), findsNWidgets(3));
    });
  });
}
