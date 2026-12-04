import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/server_settings.dart';
import 'package:openstrap_edge/hs/today_hero.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import 'hs_fakes.dart';

const HsHeroFigure _sleep = (kicker: 'Sleep', value: '7h 18m', unit: '', note: '', onTap: null);
const HsHeroFigure _recovery = (kicker: 'Recovery', value: '74', unit: '/ 100', note: '', onTap: null);

/// The dot of the slide on screen is the wide one.
int _active(WidgetTester t) => [0, 1, 2].firstWhere((i) =>
    t.getSize(find.descendant(of: find.byKey(ValueKey('hs-hero-dot-$i')), matching: find.byType(Container))).width == 18);

Future<void> _pump(WidgetTester t, {bool still = false}) => t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.dark),
      builder: (c, child) =>
          MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: still), child: child!),
      home: const Scaffold(body: HsTodayHero(figures: [_sleep, _recovery])),
    ));

const HsHeroFigure _third = (kicker: 'Third', value: '1', unit: '', note: '', onTap: null);

/// Three slides, so a hero that wrongly turned twice in 6 s is not back at 0.
const _three = HsTodayHero(figures: [_sleep, _recovery, _third]);

Widget _app(Widget home, {bool screenReader = false}) => MaterialApp(
      theme: buildTheme(Brightness.dark),
      builder: (c, child) =>
          MediaQuery(data: MediaQuery.of(c).copyWith(accessibleNavigation: screenReader), child: child!),
      home: home,
    );

void main() {
  testWidgets('no turning in a tab that is not showing', (t) async {
    final tab = ValueNotifier(0);
    addTearDown(tab.dispose);
    await t.pumpWidget(_app(Scaffold(
      body: ValueListenableBuilder(
        valueListenable: tab,
        builder: (_, i, _) => IndexedStack(index: i, children: const [_three, SizedBox()]),
      ),
    )));
    tab.value = 1;
    await t.pump();
    await t.pump(const Duration(seconds: 6));
    tab.value = 0;
    await t.pump();
    expect(_active(t), 0);
    await t.pump(const Duration(seconds: 3));
    expect(_active(t), 1);
  });

  testWidgets('no turning under a pushed route', (t) async {
    await t.pumpWidget(_app(const Scaffold(body: _three)));
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 6));
    nav.pop();
    await t.pumpAndSettle();
    expect(_active(t), 0);
  });

  testWidgets('no turning with a screen reader on', (t) async {
    await t.pumpWidget(_app(const Scaffold(body: _three), screenReader: true));
    await t.pump(const Duration(seconds: 6));
    expect(_active(t), 0);
  });

  testWidgets('no turning while the app is paused', (t) async {
    await t.pumpWidget(_app(const Scaffold(body: _three)));
    addTearDown(() => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump(const Duration(seconds: 6));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(_active(t), 0);
  });

  testWidgets('turns every 3 s; a touch holds it for 5 s', (t) async {
    await _pump(t);
    expect(_active(t), 0);
    await t.pump(const Duration(seconds: 3));
    expect(_active(t), 1);
    await t.tap(find.byKey(const ValueKey('hs-hero-dot-0')));
    await t.pump(const Duration(milliseconds: 4900));
    expect(_active(t), 0);
    await t.pump(const Duration(milliseconds: 200));
    expect(_active(t), 1);
  });

  testWidgets('reduce motion: no turning, swipe still works', (t) async {
    await _pump(t, still: true);
    await t.pump(const Duration(seconds: 12));
    expect(_active(t), 0);
    await t.drag(find.byKey(const ValueKey('hs-hero')), const Offset(-120, 0));
    await t.pump();
    expect(_active(t), 1);
  });

  testWidgets('the backfill offer shows straight after linking in Settings', (t) async {
    final host = hostFor(FakeServer(), MemoryTokens(), days: FakeDays.nights(12));
    await t.runAsync(host.load);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.dark),
      home: HsServerScreen(host: host, open: (_) async {}),
    ));
    expect(find.text('Send'), findsNothing);
    await t.tap(find.text('Link'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '123456');
    await t.tap(find.text('Confirm code'));
    await t.pumpAndSettle();
    expect(find.text('Send'), findsOneWidget);
  });
}
