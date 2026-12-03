import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/reset.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

void main() {
  test('enrols as the health app, keeps the token and turns the overlay on', () async {
    final server = FakeServer();
    final tokens = MemoryTokens();
    final host = hostFor(server, tokens);
    await host.load();
    expect(host.linked, isFalse);
    await host.startLink();
    expect(jsonDecode(server.sent.single.body!), {'app': 'health'});
    await host.confirm(' 123456 ');
    expect(tokens.value, 'tok');
    expect(host.controller.visible, isTrue);
    expect(server.sent.where((r) => r.path.contains('week-plan')), isEmpty);
  });

  test('a wrong code links nothing', () async {
    final server = FakeServer(confirmStatus: 403);
    final tokens = MemoryTokens();
    final host = hostFor(server, tokens);
    await host.load();
    await host.startLink();
    await host.confirm('000000');
    expect(tokens.value, isNull);
    expect(host.problem, 'Wrong code.');
  });

  test('a gate 404 hides everything and keeps the token', () async {
    final server = FakeServer(overlayStatus: 404);
    final tokens = MemoryTokens('tok');
    final host = hostFor(server, tokens);
    await host.load();
    expect(host.controller.visible, isFalse);
    expect(tokens.value, 'tok');
  });

  test('a 401 unlinks and forgets local data', () async {
    final server = FakeServer(overlayStatus: 401);
    final tokens = MemoryTokens('tok');
    final host = hostFor(server, tokens);
    await host.load();
    await Future<void>.delayed(Duration.zero);
    expect(tokens.value, isNull);
    expect(host.linked, isFalse);
  });

  test('network failure surfaces as OverlayNetworkError, not a crash', () async {
    final host = hostFor(FakeServer(offline: true), MemoryTokens());
    await host.load();
    await host.startLink();
    expect(host.enrolment, isNull);
    expect(host.problem, isNotNull);
  });

  test('switch-off keeps the link unless the server says ok', () async {
    for (final status in [404, 500]) {
      final tokens = MemoryTokens('tok');
      final host = hostFor(DeleteReplies(status), tokens);
      await host.load();
      await host.switchOff();
      expect(tokens.value, 'tok', reason: '$status');
      expect(host.problem, contains('Nothing was removed'));
    }
  });

  test('a 401 on switch-off says the server rows may remain', () async {
    final tokens = MemoryTokens('tok');
    final host = hostFor(DeleteReplies(401), tokens);
    await host.load();
    await host.switchOff();
    expect(tokens.value, isNull);
    expect(host.problem, contains('may still be on the server'));
  });

  test('delete everything forgets the token and the cached data', () async {
    final tokens = MemoryTokens('tok');
    final host = hostFor(FakeServer(), tokens);
    await host.load();
    HsOverlayHost.instance.value = host;
    addTearDown(() => HsOverlayHost.instance.value = null);
    expect(hsResetNote(), isNotEmpty);
    await hsForgetOverlay();
    expect(tokens.value, isNull);
    expect(host.linked, isFalse);
    expect(host.controller.snapshot, isNull);
    expect(hsResetNote(), isEmpty);
  });

  test('a server without this app says it needs an update', () async {
    final host = hostFor(_OldServer(), MemoryTokens());
    await host.load();
    await host.startLink();
    expect(host.problem, 'Your server needs an update. Try again later');
    expect(host.enrolment, isNull);
  });
}

class DeleteReplies extends FakeServer {
  DeleteReplies(this.status);
  final int status;

  @override
  Future<OverlayReply> send(OverlayRequest r) => r.method == 'DELETE'
      ? Future.value(OverlayReply(status, '{}'))
      : super.send(r);
}

/// The live v1 server: `app` must be run or gym.
class _OldServer extends FakeServer {
  @override
  Future<OverlayReply> send(OverlayRequest r) async => r.path.contains('enrol/start')
      ? const OverlayReply(422, '{"detail":[]}')
      : super.send(r);
}
