// The doors that exist only when they apply: Health Age, wearable readings,
// and the sleep signal's warning. Synthetic data only.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/collector.dart' show HsDaySource;
import 'package:openstrap_edge/hs/simple_parts.dart';
import 'package:openstrap_edge/hs/sleep_card.dart';
import 'package:openstrap_edge/hs/sleep_model.dart';
import 'package:openstrap_edge/hs/today_doors.dart';
import 'package:openstrap_edge/hs/today_section.dart' show HsTodaySection;
import 'package:openstrap_edge/ui2/profile/wearable_numbers.dart'
    show WearableCells;
import 'package:openstrap_edge/ui2/theme.dart';

import 'hs_fakes.dart';

class _NoDays implements HsDaySource {
  @override
  Future<List<Map<String, dynamic>>> recent(int limit) async => [];
  @override
  Future<Map<String, dynamic>?> day(String dayId) async => null;
}

class _Nights extends HsSleepModel {
  _Nights(List<HsNight> n)
    : super(days: _NoDays(), hrNight: (_) async => null, now: DateTime.now) {
    nights = n;
  }
  @override
  Future<void> load() async {}
}

Widget _app(Widget w) => MaterialApp(
  theme: buildTheme(Brightness.light),
  home: Scaffold(body: ListView(children: [w])),
);

void main() {
  const base = [HsDoor(title: 'Steps')];

  testWidgets(
    'no Health Age door without a number to show, no wearable door without a wearable',
    (t) async {
      await t.pumpWidget(
        _app(
          HsTodayDoors(
            doors: base,
            wearable: true,
            wearableProbe: () async => null,
          ),
        ),
      );
      await t.pump();
      expect(find.text('Steps'), findsOneWidget);
      expect(find.byKey(const ValueKey('hs-door-health-age')), findsNothing);
      expect(find.byKey(const ValueKey('hs-door-wearable')), findsNothing);
    },
  );

  testWidgets('a wearable adds a door that opens its readings', (t) async {
    await t.pumpWidget(
      _app(HsTodayDoors(doors: base, wearableProbe: () async => 'Test ring')),
    );
    await t.pump();
    expect(find.byKey(const ValueKey('hs-door-wearable')), findsOneWidget);
    expect(find.text('Test ring'), findsOneWidget);
  });

  testWidgets(
    'Health Age shows as a door when its number shows, and opens the tile',
    (t) async {
      final host = hostFor(
        FakeServer(healthAge: {'value': 47.2, 'computed_on': '2026-11-23'}),
        MemoryTokens('tok'),
      );
      await t.runAsync(host.load);
      await t.pumpWidget(
        _app(HsTodayDoors(doors: base, host: host, wearable: false)),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('hs-door-health-age')), findsOneWidget);
      expect(find.text('47.2'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('hs-door-health-age')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('hs-health-age-tile')), findsOneWidget);
    },
  );

  testWidgets('a low sleep signal stays on Today; a good one does not', (
    t,
  ) async {
    HsSleepModel.instance.value = _Nights(const [
      HsNight('2026-11-23', coveragePct: 90, midMin: 190),
      HsNight('2026-11-24', coveragePct: 40, midMin: 178),
    ]);
    addTearDown(() => HsSleepModel.instance.value = null);
    await t.pumpWidget(_app(const HsSleepWarning()));
    await t.pump();
    expect(find.text('Sleep signal'), findsOneWidget);
    expect(find.textContaining('Low:'), findsOneWidget);

    HsSleepModel.instance.value = _Nights(const [
      HsNight('2026-11-24', coveragePct: 92, midMin: 178),
    ]);
    await t.pump();
    expect(find.text('Sleep signal'), findsNothing);
  });

  testWidgets('a failed re-probe keeps the wearable door', (t) async {
    var calls = 0;
    await t.pumpWidget(
      _app(
        HsTodayDoors(
          doors: base,
          wearableProbe: () async {
            if (++calls > 1) throw StateError('read failed');
            return 'Test ring';
          },
        ),
      ),
    );
    await t.pump();
    expect(find.byKey(const ValueKey('hs-door-wearable')), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await t.pump();
    expect(calls, 2);
    expect(find.byKey(const ValueKey('hs-door-wearable')), findsOneWidget);
  });

  testWidgets('a past day does not carry last night\'s sleep warning', (
    t,
  ) async {
    HsSleepModel.instance.value = _Nights(const [
      HsNight('2026-11-23', coveragePct: 90, midMin: 190),
      HsNight('2026-11-24', coveragePct: 40, midMin: 178),
    ]);
    addTearDown(() => HsSleepModel.instance.value = null);
    await t.pumpWidget(
      _app(const HsTodaySection(checkinOnly: true, sleepWarning: false)),
    );
    await t.pump();
    expect(find.text('Sleep signal'), findsNothing);
    await t.pumpWidget(_app(const HsTodaySection(checkinOnly: true)));
    await t.pump();
    expect(find.text('Sleep signal'), findsOneWidget);
  });

  testWidgets('on a past day the wearable door opens the readings of that day', (
    t,
  ) async {
    final routes = <Route<dynamic>>[];
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        navigatorObservers: [_Pushed(routes)],
        home: Scaffold(
          body: ListView(
            children: [
              HsTodayDoors(
                doors: base,
                day: '2026-11-23',
                healthAge: false,
                wearableProbe: () async => 'Test ring',
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.byKey(const ValueKey('hs-door-health-age')), findsNothing);
    await t.tap(find.byKey(const ValueKey('hs-door-wearable')));
    // The page is read off the route, not mounted: it would read the database.
    final ctx = t.element(find.byType(HsTodayDoors));
    final page =
        (routes.last as MaterialPageRoute<dynamic>).builder(ctx) as Scaffold;
    final cells = (page.body! as ListView).childrenDelegate;
    final built = (cells as SliverChildListDelegate).children.single;
    expect((built as WearableCells).date, '2026-11-23');
  });

  testWidgets('an older wearable answer landing late changes nothing', (
    t,
  ) async {
    final answers = [Completer<String?>(), Completer<String?>()];
    var calls = 0;
    await t.pumpWidget(
      _app(
        HsTodayDoors(doors: base, wearableProbe: () => answers[calls++].future),
      ),
    );
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(calls, 2);
    answers[1].complete('Test ring');
    await t.pump();
    answers[0].complete(null);
    await t.pump();
    expect(find.byKey(const ValueKey('hs-door-wearable')), findsOneWidget);
  });
}

class _Pushed extends NavigatorObserver {
  _Pushed(this.routes);
  final List<Route<dynamic>> routes;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previous) =>
      routes.add(route);
}
