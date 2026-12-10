import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/server_settings.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import 'hs_fakes.dart';

void main() {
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
