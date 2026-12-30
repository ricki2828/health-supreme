import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/reset.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';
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

  test('switching off and deleting keep the link unless the server says ok', () async {
    for (final status in [404, 429, 500]) {
      final tokens = MemoryTokens('tok');
      final host = hostFor(DeleteReplies(status), tokens);
      await host.load();
      await host.deleteFromServer();
      expect(tokens.value, 'tok', reason: '$status');
      expect(host.problem, contains('Nothing was removed'));
      await host.switchOff();
      expect(tokens.value, 'tok', reason: '$status');
      expect(host.problem, contains('Nothing has changed'));
      expect(host.serverKept, isFalse);
    }
  });

  test('a 401 on delete says the server rows may remain; on switch-off it is simply off', () async {
    for (final delete in [true, false]) {
      final tokens = MemoryTokens('tok');
      final host = hostFor(DeleteReplies(401), tokens);
      await host.load();
      await (delete ? host.deleteFromServer() : host.switchOff());
      expect(tokens.value, isNull);
      expect(host.serverKept, isTrue);
      expect(host.problem, delete ? contains('may still be on the server') : isNull);
    }
  });

  test('switch-off deletes nothing, and says so until linked again', () async {
    final dir = Directory.systemTemp.createTempSync('kept');
    addTearDown(() => dir.deleteSync(recursive: true));
    final server = FakeServer();
    final tokens = MemoryTokens('tok');
    HsOverlayHost make() => HsOverlayHost(
        transport: server, tokens: tokens, dataDir: dir, now: () => kNow);
    final host = make();
    await host.load();
    await host.switchOff();
    expect((host.linked, host.serverKept, host.problem), (false, true, null));
    expect(server.sent.where((r) => r.method == 'DELETE'), isEmpty);
    expect(server.sent.last.path, '/v1/devices/self/revoke');

    final later = make(); // the app starts again
    await later.load();
    expect(later.serverKept, isTrue);
    HsOverlayHost.instance.value = later;
    addTearDown(() => HsOverlayHost.instance.value = null);
    expect(hsResetNote(), contains('Run Supreme'));
    await later.startLink();
    await later.confirm('123456');
    expect((later.linked, later.serverKept), (true, false));
    await later.deleteFromServer();
    expect((later.linked, later.serverKept), (false, false));
    expect(hsResetNote(), isEmpty);
    expect(server.sent.last.path, '/v1/overlay/app');
  });

  test('refused while a waiting answer goes: off, and the copy is still there', () async {
    final server = _NoHabits();
    final host = hostFor(server, MemoryTokens('tok'));
    await host.load();
    await host.controller.setHabit(DateTime(2026, 11, 23), HabitRow.food, 'no');
    server.status = 401;
    await host.switchOff();
    expect((host.linked, host.serverKept), (false, true));
  });

  test('refused by an upload still out when it is deleted: said as such', () async {
    final server = _SlowUpload();
    final tokens = MemoryTokens('tok');
    final host = hostFor(server, tokens);
    await host.load();
    final gate = server.gate = Completer<void>();
    final measured = host.uploads.addMeasured(
        HsMeasured(day: hsDay(kNow, 1), source: 'strap', computedAt: kNow, steps: 100));
    final sending = host.uploads.flush();
    final off = host.deleteFromServer();
    await pumpEventQueue();
    gate.complete();
    await Future.wait([measured, sending, off]);
    expect((host.linked, host.serverKept), (false, true));
    expect(host.problem, contains('may still be on the server'));
    expect(server.sent.where((r) => r.method == 'DELETE'), isEmpty);
  });

  test('switch-off right after a start still sees what waits in the files', () async {
    final dir = Directory.systemTemp.createTempSync('start');
    addTearDown(() => dir.deleteSync(recursive: true));
    final server = _NoHabits();
    HsOverlayHost make() => HsOverlayHost(
        transport: server, tokens: MemoryTokens('tok'), dataDir: dir, now: () => kNow);
    final first = make();
    await first.load();
    await first.controller.setHabit(DateTime(2026, 11, 23), HabitRow.food, 'no');

    final host = make();
    final loading = host.load();
    while (!host.linked) {
      await Future<void>.delayed(Duration.zero);
    }
    await host.switchOff();
    expect(host.linked, isTrue);
    expect(host.problem, contains('Still starting'));
    await loading;
    await host.switchOff();
    expect(host.linked, isTrue);
    expect(host.problem, contains('has not reached your server'));
  });

  test('switch-off sends a waiting answer first, and stays on while it cannot', () async {
    final server = _NoHabits();
    final host = hostFor(server, MemoryTokens('tok'));
    await host.load();
    await host.controller.setHabit(DateTime(2026, 11, 23), HabitRow.food, 'no');
    await host.switchOff();
    expect(host.linked, isTrue);
    expect(host.problem, contains('has not reached your server'));
    expect(server.sent.where((r) => r.path.endsWith('revoke')), isEmpty);
    await host.deleteFromServer(); // that one does not wait: it is to go anyway
    expect(host.linked, isFalse);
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
  Future<OverlayReply> send(OverlayRequest r) => r.method == 'DELETE' || r.path.endsWith('revoke')
      ? Future.value(OverlayReply(status, '{}'))
      : super.send(r);
}

/// Holds an upload, then refuses it.
class _SlowUpload extends FakeServer {
  Completer<void>? gate;
  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    if (!r.path.endsWith('overlay/measured')) return super.send(r);
    await gate?.future;
    return const OverlayReply(401, '');
  }
}

class _NoHabits extends FakeServer {
  int status = 503;
  @override
  Future<OverlayReply> send(OverlayRequest r) => r.path.endsWith('overlay/habits')
      ? Future.value(OverlayReply(status, ''))
      : super.send(r);
}

/// The live v1 server: `app` must be run or gym.
class _OldServer extends FakeServer {
  @override
  Future<OverlayReply> send(OverlayRequest r) async => r.path.contains('enrol/start')
      ? const OverlayReply(422, '{"detail":[]}')
      : super.send(r);
}
