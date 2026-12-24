import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/server_settings.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import 'hs_fakes.dart';

void main() {
  testWidgets('linked with an unreachable server still offers Switch off', (t) async {
    final host = hostFor(FakeServer(offline: true), MemoryTokens('tok'));
    await t.runAsync(host.load);
    expect(host.linked, isTrue);
    expect(host.controller.visible, isFalse);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: HsServerScreen(host: host, open: (_) async {}),
    ));
    expect(find.text('Switch off'), findsOneWidget);
    expect(find.text('Turn on'), findsOneWidget);
  });

  testWidgets('says that some days are not sent, and only then', (t) async {
    for (final (held, text) in [
      (0, null),
      (1, '1 of the last 35 days is not sent now'),
      (12, '12 of the last 35 days are not sent now'),
    ]) {
      final host = hostFor(FakeServer(), MemoryTokens('tok'), heldDays: () async => held);
      await t.runAsync(host.load);
      expect(host.controller.visible, isTrue);
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: HsServerScreen(key: ValueKey(held), host: host, open: (_) async {}),
      ));
      expect(find.textContaining('steps stay on this phone'), findsOneWidget);
      if (text == null) {
        expect(find.textContaining('not sent'), findsNothing);
      } else {
        expect(find.textContaining(text), findsOneWidget);
      }
    }
  });

  testWidgets('not linked offers Link and no Switch off', (t) async {
    final host = hostFor(FakeServer(), MemoryTokens());
    await t.runAsync(host.load);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: HsServerScreen(host: host, open: (_) async {}),
    ));
    expect(find.text('Link'), findsOneWidget);
    expect(find.text('Switch off'), findsNothing);
  });
}
