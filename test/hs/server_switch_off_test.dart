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
