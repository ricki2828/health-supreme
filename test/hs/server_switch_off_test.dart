import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/reset.dart';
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
    expect(find.text('Delete from server'), findsOneWidget);
    expect(find.text('Turn on'), findsOneWidget);
  });

  for (final (button, says, confirm, path) in [
    ('Switch off', 'stays private on your server', 'Switch off', '/v1/devices/self/revoke'),
    ('Delete from server', 'deletes for good', 'Delete for good', '/v1/overlay/app'),
  ]) {
    testWidgets('$button asks first, says what it does and does only that', (t) async {
      final server = FakeServer();
      final host = hostFor(server, MemoryTokens('tok'));
      await t.runAsync(host.load);
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: HsServerScreen(host: host, open: (_) async {}),
      ));
      bool asked(String p) => server.sent.any((r) => r.path == p);
      Future<void> press(String answer) async {
        await t.scrollUntilVisible(find.text(button), 200, scrollable: find.byType(Scrollable).first);
        await t.tap(find.text(button));
        await t.pumpAndSettle();
        expect(find.textContaining(says), findsOneWidget);
        await t.tap(find.widgetWithText(TextButton, answer));
        await t.pumpAndSettle();
      }

      await press(button == 'Switch off' ? 'Keep on' : 'Keep my data');
      expect(asked(path), isFalse);
      await press(confirm);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pumpAndSettle();
      expect(asked(path), isTrue);
      expect(server.sent.where((r) => r.method == 'DELETE'), hasLength(button == 'Switch off' ? 0 : 1));
      expect(host.linked, isFalse);
      expect(find.text(kHsServerKept), button == 'Switch off' ? findsOneWidget : findsNothing);
    });
  }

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
