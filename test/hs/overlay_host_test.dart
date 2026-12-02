import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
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
}
