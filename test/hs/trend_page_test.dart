// Trend page behaviour. Synthetic nights only; today is pinned to 24 Nov 2026.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/loading_cards.dart';
import 'package:openstrap_edge/hs/today_usual_view.dart' show HsUsualKey;
import 'package:openstrap_edge/hs/trend_chart.dart' show HsTrendChart;
import 'package:openstrap_edge/hs/trend_page.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/screens/metric_detail.dart'
    show MetricData, MetricDetail;
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:provider/provider.dart';

import 'trend_fixtures.dart';

AppState? _app;

Widget host(Widget page) => ChangeNotifierProvider<AppState>.value(
  value: _app!,
  child: ChangeNotifierProvider<ThemeController>.value(
    value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
    child: MaterialApp(theme: buildTheme(Brightness.light), home: page),
  ),
);

HsTrendChart chart(WidgetTester t) =>
    t.widget<HsTrendChart>(find.byType(HsTrendChart));

Future<void> open(
  WidgetTester t,
  Map<String, MetricData> data, {
  String key = 'hrv',
  HsTrendLoader? loader,
}) async {
  t.view.physicalSize = const Size(412, 2600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    host(HsTrendPage(metricKey: key, data: data, loader: loader)),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  setUp(() => _app = AppState.forTesting());
  tearDown(() => _app?.dispose());

  testWidgets('opens on the measure asked for, with a chart', (t) async {
    await atFixtureDay(() async {
      await open(t, fixtureAll(120), key: 'resting_hr');
      expect(find.byType(HsTrendChart), findsOneWidget);
      expect(find.text('LAST 7 NIGHTS, AVERAGE'), findsOneWidget);
      // The pills name all five.
      for (final n in ['HRV', 'Resting HR', 'Sleep', 'Recovery', 'Breathing']) {
        expect(find.text(n), findsOneWidget, reason: n);
      }
    });
  });

  testWidgets('pills switch the measure in place', (t) async {
    await atFixtureDay(() async {
      await open(t, fixtureAll(120));
      expect(find.text('What made up last night’s score'), findsNothing);
      await t.ensureVisible(find.text('Recovery'));
      await t.pump();
      await t.tap(find.text('Recovery'));
      await t.pump();
      expect(find.text('What made up last night’s score'), findsOneWidget);
      expect(find.byType(HsTrendPage), findsOneWidget);
      await t.ensureVisible(find.text('Sleep'));
      await t.pump();
      await t.tap(find.text('Sleep'));
      await t.pump();
      expect(find.text('Last night’s sleep'), findsOneWidget);
      expect(find.text('What made up last night’s score'), findsNothing);
    });
  });

  testWidgets('a closed range stays closed and says why', (t) async {
    await atFixtureDay(() async {
      await open(t, fixtureAll(120));
      await t.tap(find.text('1Y'));
      await t.pump();
      expect(
        find.text('1Y opens at 365 days of history. You have 120.'),
        findsOneWidget,
      );
      // Still on 30D: 30 nights in the window.
      expect(find.textContaining(' of 30'), findsOneWidget);
      await t.tap(find.text('90D'));
      await t.pump();
      expect(find.textContaining(' of 90'), findsOneWidget);
      expect(find.textContaining('opens at'), findsNothing);
    });
  });

  testWidgets('1Y opens with a year of history', (t) async {
    await atFixtureDay(() async {
      await open(t, fixtureAll(420));
      await t.tap(find.text('1Y'));
      await t.pump();
      expect(find.textContaining(' of 365'), findsOneWidget);
    });
  });

  testWidgets('under 21 nights the usual is still building', (t) async {
    await atFixtureDay(() async {
      await open(t, fixtureAll(11));
      expect(find.text('BUILDING YOUR USUAL'), findsOneWidget);
      expect(
        find.text('Your usual appears after 21 nights. 11 so far.'),
        findsOneWidget,
      );
      expect(find.text('Your usual'), findsNothing);
    });
  });

  testWidgets('three nights this week: a dash, never a zero', (t) async {
    await atFixtureDay(() async {
      // Only 3 of the last 7 nights recorded.
      final d = fixtureData('hrv', 60, gaps: {0, 1, 2, 3});
      await open(t, {'hrv': d});
      expect(find.text('NOT ENOUGH NIGHTS'), findsOneWidget);
      expect(find.text('–'), findsWidgets);
      expect(find.text('0'), findsNothing);
    });
  });

  testWidgets('a missing night is a dash in last night', (t) async {
    await atFixtureDay(() async {
      await open(t, {
        'hrv': fixtureData('hrv', 60, gaps: {0}),
      });
      expect(find.text('Last night'), findsOneWidget);
      expect(find.text('–'), findsOneWidget);
    });
  });

  testWidgets('a tap on the chart reads that night, headline and date', (
    t,
  ) async {
    await atFixtureDay(() async {
      await open(t, fixtureAll(120));
      final tl = t.getTopLeft(find.byType(HsTrendChart));
      await t.tapAt(tl + const Offset(60, 100));
      await t.pump();
      expect(find.text('LAST 7 NIGHTS, AVERAGE'), findsNothing);
      expect(find.textContaining('7 NIGHTS TO '), findsOneWidget);
    });
  });

  testWidgets('a failed load does not read as no data', (t) async {
    await t.pumpWidget(
      host(HsTrendPage(loader: (k) async => throw StateError('synthetic'))),
    );
    await t.pumpAndSettle();
    expect(find.text('Couldn’t load HRV.'), findsOneWidget);
    expect(find.textContaining('No HRV yet'), findsNothing);
  });

  testWidgets('no nights at all: says so', (t) async {
    await t.pumpWidget(
      host(HsTrendPage(loader: (k) async => const MetricData())),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('No HRV yet'), findsOneWidget);
  });

  testWidgets('All the detail opens the old detail for that measure', (
    t,
  ) async {
    await atFixtureDay(() async {
      await open(t, fixtureAll(120), key: 'resting_hr');
      await t.tap(find.text('All the detail'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(MetricDetail), findsOneWidget);
    });
  });

  testWidgets('How this is worked out states the rule and the method', (
    t,
  ) async {
    await atFixtureDay(() async {
      await open(t, fixtureAll(120));
      await t.tap(find.text('How this is worked out'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('last 7 nights'), findsOneWidget);
      expect(find.textContaining('a quarter'), findsOneWidget);
      expect(find.textContaining('RMSSD'), findsOneWidget);
    });
  });

  test('a Today tile opens the page on its own measure', () {
    for (final e in {
      HsUsualKey.hrv: 'hrv',
      HsUsualKey.rhr: 'resting_hr',
      HsUsualKey.sleep: 'sleep',
      HsUsualKey.recovery: 'readiness',
    }.entries) {
      final w = hsTodayTileScreen(e.key) as HsTrendPage;
      expect(w.metricKey, e.value);
    }
  });

  testWidgets('a vertical scroll that starts on the chart selects nothing', (
    t,
  ) async {
    await atFixtureDay(() async {
      t.view.physicalSize = const Size(412, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(host(HsTrendPage(data: fixtureAll(120))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      final list = t.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(list.position.maxScrollExtent, greaterThan(100));
      final g = await t.startGesture(
        t.getTopLeft(find.byType(HsTrendChart)) + const Offset(60, 100),
      );
      // Held down for longer than a tap's press delay: still reads nothing.
      await t.pump(const Duration(milliseconds: 200));
      // Touching down alone reads nothing.
      expect(find.text('LAST 7 NIGHTS, AVERAGE'), findsOneWidget);
      await g.moveBy(const Offset(0, -60));
      await g.moveBy(const Offset(0, -60));
      await g.up();
      await t.pump();
      expect(list.position.pixels, greaterThan(50));
      expect(find.text('LAST 7 NIGHTS, AVERAGE'), findsOneWidget);
      expect(find.textContaining('7 NIGHTS TO '), findsNothing);
    });
  });

  testWidgets(
    'a horizontal drag on the chart, inside the page, reads a night',
    (t) async {
      await atFixtureDay(() async {
        t.view.physicalSize = const Size(412, 700);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(host(HsTrendPage(data: fixtureAll(120))));
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
        await t.drag(find.byType(HsTrendChart), const Offset(-150, 0));
        await t.pump();
        expect(find.textContaining('7 NIGHTS TO '), findsOneWidget);
      });
    },
  );

  testWidgets('no readiness yet: Recovery keeps its links', (t) async {
    await atFixtureDay(() async {
      t.view.physicalSize = const Size(412, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final all = fixtureAll(120);
      await t.pumpWidget(
        host(
          hsTodayTileScreen(
            HsUsualKey.recovery,
            loader: (k) async =>
                k == 'readiness' ? const MetricData() : all[k]!,
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(
        find.textContaining('No recovery score yet. It needs 14 nights'),
        findsOneWidget,
      );
      expect(find.text('What made up last night’s score'), findsOneWidget);
      expect(find.text('All the detail'), findsOneWidget);
    });
  });

  testWidgets('no sleep series: Sleep keeps its link', (t) async {
    await atFixtureDay(() async {
      await t.pumpWidget(
        host(
          hsTodayTileScreen(
            HsUsualKey.sleep,
            loader: (k) async => const MetricData(),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Last night’s sleep'), findsOneWidget);
      expect(find.text('All the detail'), findsOneWidget);
    });
  });

  testWidgets('a failed Recovery load keeps its links', (t) async {
    await t.pumpWidget(
      host(
        hsTodayTileScreen(
          HsUsualKey.recovery,
          loader: (k) async => throw StateError('synthetic'),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Couldn’t load Recovery.'), findsOneWidget);
    expect(find.text('What made up last night’s score'), findsOneWidget);
    expect(find.text('All the detail'), findsOneWidget);
  });

  testWidgets(
    'after a long gap the page does not count old nights as "so far"',
    (t) async {
      await atFixtureDay(() async {
        final nights = List<double?>.filled(420, null);
        for (var i = 0; i < 45; i++) {
          nights[i] = 60 + i % 4;
        }
        for (var i = 413; i < 420; i++) {
          nights[i] = 55;
        }
        await open(t, {'hrv': fixtureFrom(nights, 52)});
        expect(find.text('BUILDING YOUR USUAL'), findsOneWidget);
        expect(
          find.text('Not enough nights before this one for a usual.'),
          findsOneWidget,
        );
        expect(find.textContaining('so far'), findsNothing);
      });
    },
  );

  testWidgets('a zero-width usual and a 0.4 bpm move reads as in your usual', (
    t,
  ) async {
    await atFixtureDay(() async {
      final nights = [
        for (var i = 0; i < 420; i++)
          i >= 413 ? 50.4 : (i >= 385 ? 50.0 : null),
      ];
      await open(t, {'resting_hr': fixtureFrom(nights, 35)}, key: 'resting_hr');
      expect(find.text('IN YOUR USUAL'), findsOneWidget);
      expect(find.textContaining(RegExp(r'(^|\D)0 bpm')), findsNothing);
    });
  });

  testWidgets('a failed load can be tried again', (t) async {
    var fail = true;
    await t.pumpWidget(
      host(
        HsTrendPage(
          loader: (k) async =>
              fail ? throw StateError('synthetic') : fixtureData(k, 90),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Couldn’t load HRV.'), findsOneWidget);
    fail = false;
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.text('Couldn’t load HRV.'), findsNothing);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('LAST 7 NIGHTS, AVERAGE'), findsOneWidget);
  });

  testWidgets('a failed re-read keeps the nights already shown', (t) async {
    await atFixtureDay(() async {
      var fail = true;
      await t.pumpWidget(
        host(
          HsTrendPage(
            seed: fixtureAll(90),
            loader: (k) async =>
                fail ? throw StateError('synthetic') : fixtureData(k, 90),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Couldn’t load HRV.'), findsNothing);
      expect(
        find.text('Couldn’t refresh HRV. These nights may be old.'),
        findsOneWidget,
      );
      expect(find.text('LAST 7 NIGHTS, AVERAGE'), findsOneWidget);
      expect(find.byType(HsTrendChart), findsOneWidget);
      fail = false;
      await t.tap(find.text('Try again'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('Couldn’t refresh'), findsNothing);
      expect(find.text('LAST 7 NIGHTS, AVERAGE'), findsOneWidget);
    });
  });

  testWidgets('a new sync reads the page again', (t) async {
    await atFixtureDay(() async {
      var nights = 11;
      await t.pumpWidget(
        host(HsTrendPage(loader: (k) async => fixtureData(k, nights))),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('BUILDING YOUR USUAL'), findsOneWidget);
      nights = 90;
      _app!.insightsRevision.value++;
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('BUILDING YOUR USUAL'), findsNothing);
    });
  });

  testWidgets('open across midnight: read again, and the dates move', (
    t,
  ) async {
    var calls = 0;
    Future<MetricData> load(String k) async {
      calls++;
      return fixtureData(k, 90);
    }

    await withClock(Clock.fixed(DateTime(2026, 11, 24, 23, 50)), () async {
      await t.pumpWidget(host(HsTrendPage(loader: load)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    });
    expect(calls, 1);
    await withClock(Clock.fixed(DateTime(2026, 11, 25, 0, 10)), () async {
      await t.tap(find.text('7D'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    });
    expect(calls, 2);
  });

  testWidgets('opening on Recovery shows the selected pill whole', (t) async {
    await atFixtureDay(() async {
      t.view.physicalSize = const Size(360, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        host(HsTrendPage(metricKey: 'readiness', data: fixtureAll(90))),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      final r = t.getRect(find.text('Recovery'));
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(360 - 16));
      await t.tap(find.text('Breathing'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(
        t.getRect(find.text('Breathing')).right,
        lessThanOrEqualTo(360 - 16),
      );
    });
  });

  testWidgets('opened from the list: shows the seed, then reads again', (
    t,
  ) async {
    await atFixtureDay(() async {
      final calls = <String>[];
      await t.pumpWidget(
        host(
          HsTrendPage(
            seed: fixtureAll(11),
            loader: (k) async {
              calls.add(k);
              return fixtureData(k, 90);
            },
          ),
        ),
      );
      // The seed is on screen at once.
      expect(find.text('BUILDING YOUR USUAL'), findsOneWidget);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(calls, ['hrv']);
      expect(find.text('BUILDING YOUR USUAL'), findsNothing);
      // Another pill's seeded nights are read again when it is opened.
      await t.ensureVisible(find.text('Sleep'));
      await t.pump();
      await t.tap(find.text('Sleep'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(calls, ['hrv', 'sleep']);
      expect(find.text('BUILDING YOUR USUAL'), findsNothing);
    });
  });

  testWidgets('a sync drops a read of another measure that began before it', (
    t,
  ) async {
    await atFixtureDay(() async {
      final sleepReads = <Completer<MetricData>>[];
      var nights = 11;
      await t.pumpWidget(
        host(
          HsTrendPage(
            loader: (k) {
              if (k != 'sleep') return Future.value(fixtureData(k, nights));
              final c = Completer<MetricData>();
              sleepReads.add(c);
              return c.future;
            },
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.ensureVisible(find.text('Sleep'));
      await t.pump();
      await t.tap(find.text('Sleep'));
      await t.pump();
      expect(sleepReads, hasLength(1));
      await t.tap(find.text('HRV'));
      await t.pump();
      // A sync lands while the first Sleep read is still out.
      nights = 90;
      _app!.insightsRevision.value++;
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      // The old read finishes late, with the old nights.
      sleepReads.first.complete(fixtureData('sleep', 11));
      await t.pump();
      await t.tap(find.text('Sleep'));
      await t.pump();
      // It was dropped: Sleep is read again, not shown from the stale read.
      expect(sleepReads, hasLength(2));
      expect(find.byType(LoadingCards), findsOneWidget);
      sleepReads.last.complete(fixtureData('sleep', 90));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('BUILDING YOUR USUAL'), findsNothing);
    });
  });

  testWidgets('a night with a reading but under 4 nights says what is needed', (
    t,
  ) async {
    await atFixtureDay(() async {
      final h = t.ensureSemantics();
      await open(t, {'hrv': fixtureData('hrv', 2)});
      final node = t.getSemantics(find.bySemanticsLabel('Trend chart'));
      expect(node.value, contains('The average needs 4 nights'));
      expect(node.value, isNot(contains('no reading')));
      h.dispose();
    });
  });

  testWidgets(
    'the screen reader value carries the date, and moves with the day',
    (t) async {
      final h = t.ensureSemantics();
      await withClock(Clock.fixed(DateTime(2026, 11, 24, 23, 50)), () async {
        await t.pumpWidget(
          host(HsTrendPage(loader: (k) async => fixtureData(k, 90))),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
      });
      expect(
        t.getSemantics(find.bySemanticsLabel('Trend chart')).value,
        startsWith('24 Nov, '),
      );
      await withClock(Clock.fixed(DateTime(2026, 11, 25, 0, 10)), () async {
        await t.tap(find.text('7D'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
      });
      expect(
        t.getSemantics(find.bySemanticsLabel('Trend chart')).value,
        startsWith('25 Nov, '),
      );
      h.dispose();
    },
  );

  testWidgets('coming back after midnight re-reads and moves the dates', (
    t,
  ) async {
    final h = t.ensureSemantics();
    var calls = 0;
    await withClock(Clock.fixed(DateTime(2026, 11, 24, 23, 50)), () async {
      await t.pumpWidget(
        host(
          HsTrendPage(
            loader: (k) async {
              calls++;
              return fixtureData(k, 90);
            },
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    });
    expect(calls, 1);
    await withClock(Clock.fixed(DateTime(2026, 11, 25, 0, 10)), () async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    });
    expect(calls, 2);
    expect(
      t.getSemantics(find.bySemanticsLabel('Trend chart')).value,
      startsWith('25 Nov, '),
    );
    h.dispose();
  });

  testWidgets('each measure says what is true of why it is empty', (t) async {
    final want = {
      'hrv': 'beat timing recorded overnight',
      'resting_hr': 'lowest sleeping heart rate',
      'sleep': 'once a night’s sleep is detected',
      'readiness': 'at least 2 of HRV, resting heart rate and breathing',
      'resp_rate': 'No breathing rate yet',
    };
    for (final e in want.entries) {
      await t.pumpWidget(
        host(
          HsTrendPage(
            key: ValueKey(e.key),
            metricKey: e.key,
            loader: (k) async => const MetricData(),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining(e.value), findsOneWidget, reason: e.key);
      expect(find.textContaining('first night'), findsNothing, reason: e.key);
    }
  });

  testWidgets('"N over" is the step count the verdict used', (t) async {
    await atFixtureDay(() async {
      // Usual 50 flat, this week 50.6: 51 against 50 as shown, one bpm over.
      final nights = [
        for (var i = 0; i < 420; i++)
          i >= 413 ? 50.6 : (i >= 385 ? 50.0 : null),
      ];
      await open(t, {'resting_hr': fixtureFrom(nights, 35)}, key: 'resting_hr');
      expect(find.text('ABOVE YOUR USUAL'), findsOneWidget);
      expect(find.textContaining('1 bpm over your usual'), findsOneWidget);
    });
  });
}
