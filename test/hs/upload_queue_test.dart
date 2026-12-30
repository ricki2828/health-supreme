import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

HsMeasured night(String source, {double coverage = 91, int? rhr = 57}) => HsMeasured(
      day: '2026-11-24',
      source: source,
      computedAt: DateTime.utc(2026, 11, 24, 7),
      coveragePct: coverage,
      rhr: rhr,
    );

class _Server implements OverlayTransport {
  int measuredStatus = 200;
  int deleteStatus = 200;
  Completer<void>? hold;
  final List<String> log = [];
  final List<Map<String, Object?>> bodies = [];

  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    final path = r.path.replaceFirst(RegExp('^/'), '');
    if (path == 'v1/overlay/measured') {
      bodies.add(Map<String, Object?>.from(jsonDecode(r.body!) as Map));
      await hold?.future;
      log.add('measured');
      return OverlayReply(measuredStatus, '{"status":"applied"}');
    }
    if (r.path.endsWith('revoke')) {
      log.add('revoke');
      return OverlayReply(deleteStatus, '{"status":"ok","app":"health"}');
    }
    if (r.method == 'DELETE') {
      log.add('delete');
      return OverlayReply(deleteStatus, '{"status":"ok","app":"health"}');
    }
    return const OverlayReply(500, '');
  }
}

void main() {
  test('every night carries coverage_pct, Health Connect included; unknown '
      'values are omitted, never null', () {
    for (final source in ['strap', 'health_connect']) {
      final j = night(source, rhr: null).toJson();
      expect(j['coverage_pct'], 91);
      expect(j.containsKey('rhr'), isFalse);
      expect(j.values, isNot(contains(null)));
    }
    expect(night('strap', rhr: 200).toJson().containsKey('rhr'), isFalse);
    expect(night('health_connect', coverage: double.nan).toJson()['coverage_pct'], 0);
  });

  test('switch-off drops the queue', () async {
    final server = _Server()..measuredStatus = 500;
    final host = hostFor(server, MemoryTokens('tok'));
    await host.load();
    await host.uploads.addMeasured(night('strap'));
    expect(host.uploads.length, 1);
    await host.switchOff();
    expect(host.uploads.length, 0);
  });

  test('a failed switch-off keeps the queue', () async {
    final server = _Server()
      ..deleteStatus = 500
      ..measuredStatus = 500;
    final host = hostFor(server, MemoryTokens('tok'));
    await host.load();
    await host.uploads.addMeasured(night('strap'));
    await host.switchOff();
    expect(host.uploads.length, 1);
    expect(host.linked, isTrue);
  });

  test('an upload in the air finishes before the delete goes out', () async {
    final server = _Server();
    final host = hostFor(server, MemoryTokens('tok'));
    await host.load();
    await host.uploads.addMeasured(night('strap'));
    server.hold = Completer<void>();
    final flushing = host.uploads.flush();
    final off = host.deleteFromServer();
    await Future<void>.delayed(Duration.zero);
    expect(server.log, isEmpty);
    server.hold!.complete();
    await Future.wait([flushing, off]);
    expect(server.log, ['measured', 'delete']);
  });

  test('a gate 404 drops the queue', () async {
    final server = _Server()..measuredStatus = 404;
    final host = hostFor(server, MemoryTokens('tok'));
    await host.load();
    await host.uploads.addMeasured(night('strap'));
    await host.uploads.addMeasured(night('health_connect'));
    await host.uploads.flush();
    expect(host.uploads.length, 0);
    expect(server.bodies, hasLength(1));
  });

  test('nothing is queued while unlinked', () async {
    final host = hostFor(_Server(), MemoryTokens());
    await host.load();
    await host.uploads.addMeasured(night('strap'));
    expect(host.uploads.length, 0);
  });
}
