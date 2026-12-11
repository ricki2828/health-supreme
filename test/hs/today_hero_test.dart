import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/server_settings.dart';
import 'package:openstrap_edge/hs/today_hero.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import 'hs_fakes.dart';

void main() {
  testWidgets('Health Age shows today and not on a past day', (t) async {
    final host = hostFor(
      FakeServer(healthAge: {'value': 47.2, 'computed_on': '2026-11-23'}),
      MemoryTokens('tok'),
    );
    await t.runAsync(host.load);
    for (final today in [true, false]) {
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
              child: HsTodayHero(host: host, healthAge: today)),
        ),
      ));
      expect(find.text('47.2'), today ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('coming back to the app refreshes Health Age on its own', (t) async {
    final server = FakeServer(healthAge: {'value': 47.2, 'computed_on': '2026-11-23'});
    final host = hostFor(server, MemoryTokens('tok'));
    await t.runAsync(host.load);
    // As on a bare day: the hero stands without the Today section.
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(body: HsTodayHero(host: host)),
    ));
    final before = server.sent.length;
    await t.runAsync(() async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    expect(server.sent.skip(before).map((r) => r.path),
        contains(endsWith('v1/overlay')));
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
