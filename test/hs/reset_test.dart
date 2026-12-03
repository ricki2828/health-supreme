import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/reset.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

class _Server extends FakeServer {
  _Server({this.status = 200, this.drop = false});
  final int status;
  final bool drop;
  int deletes = 0;

  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    if (r.method != 'DELETE') return super.send(r);
    deletes++;
    expect(r.path, '/v1/overlay/app');
    if (drop) throw const OverlayNetworkError();
    return OverlayReply(status, '{"status":"ok","app":"health"}');
  }
}

void main() {
  /// Presses a button that runs the server-delete step; returns its answer.
  Future<({List<bool> answers, MemoryTokens tokens, HsOverlayHost host})> start(
      WidgetTester t, _Server server) async {
    final tokens = MemoryTokens('tok');
    final host = hostFor(server, tokens);
    await t.runAsync(host.load);
    HsOverlayHost.instance.value = host;
    addTearDown(() => HsOverlayHost.instance.value = null);
    final answers = <bool>[];
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () async => answers.add(await hsDeleteServerCopy(c)),
          child: const Text('go'),
        ),
      ),
    ));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    return (answers: answers, tokens: tokens, host: host);
  }

  for (final status in [200, 404]) {
    testWidgets('$status: server first, then the token goes; no question asked',
        (t) async {
      final server = _Server(status: status);
      final r = await start(t, server);
      expect(server.deletes, 1);
      expect(find.byType(AlertDialog), findsNothing);
      expect(r.answers, [true]);
      expect(r.tokens.value, isNull);
      expect(r.host.controller.snapshot, isNull);
    });
  }

  for (final (name, server) in [
    ('no network', () => _Server(drop: true)),
    ('a 503', () => _Server(status: 503)),
  ]) {
    testWidgets('$name then Cancel: nothing is wiped', (t) async {
      final r = await start(t, server());
      expect(find.text(kHsUnreachableOnReset), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(r.answers, [false]);
      expect(r.tokens.value, 'tok');
    });

    testWidgets('$name then Wipe phone anyway: the wipe drops the token',
        (t) async {
      final r = await start(t, server());
      await t.tap(find.text('Wipe phone anyway'));
      await t.pumpAndSettle();
      expect(r.answers, [true]);
      await t.runAsync(hsForgetOverlay);
      expect(r.tokens.value, isNull);
    });
  }

  test('a reset before the overlay started still drops the token', () async {
    final tokens = MemoryTokens('tok');
    hsTokenStore = tokens;
    addTearDown(() => hsTokenStore = null);
    await hsForgetOverlay();
    expect(tokens.value, isNull);
  });
}
