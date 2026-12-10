// The daily Progress score to the server. Synthetic values only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/progress_score.dart';
import 'package:openstrap_edge/hs/progress_upload.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

/// Recovery and Load: (80 x .40 + 100 x .35) / .75 = 89.
HsProgressSeries scored([double recovery = 80]) => HsProgressSeries(
  recovery: List<double?>.filled(40, recovery),
  strain: List<double?>.filled(40, 10),
);

class _Hub extends FakeServer {
  _Hub({super.overlayStatus});
  int progressStatus = 200;
  bool down = false;
  String answer = 'applied';
  final List<OverlayRequest> puts = [];

  List<Map<String, Object?>> get bodies => [
    for (final r in puts) Map<String, Object?>.from(jsonDecode(r.body!) as Map),
  ];

  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    final path = r.path.replaceFirst(RegExp('^/'), '');
    if (path == 'v1/overlay/measured') return const OverlayReply(500, '');
    if (path != 'v1/overlay/progress') return super.send(r);
    if (down) throw const OverlayNetworkError();
    puts.add(r);
    return OverlayReply(
      progressStatus,
      progressStatus == 200 ? '{"status":"$answer"}' : '{}',
    );
  }
}

void main() {
  test(
    'sends today\'s score and the contract\'s six keys, nothing else',
    () async {
      final hub = _Hub();
      final host = hostFor(
        hub,
        MemoryTokens('tok'),
        progress: () async => scored(),
      );
      await host.load();
      expect(hub.puts.map((r) => r.method), ['PUT']);
      expect(hub.puts.single.headers['Authorization'], 'Bearer tok');
      expect(hub.bodies.single, {
        'day': hsDay(kNow),
        'score': 89,
        'parts': 2,
        'of': 3,
        'formula_v': kHsProgressFormulaV,
        'computed_at': kNow.toUtc().toIso8601String(),
      });
    },
  );

  test('too little data sends an explicit null score', () async {
    final hub = _Hub();
    final host = hostFor(
      hub,
      MemoryTokens('tok'),
      progress: () async =>
          HsProgressSeries(recovery: List<double?>.filled(40, 80)),
    );
    await host.load();
    expect(hub.bodies.single.containsKey('score'), isTrue);
    expect(hub.bodies.single['score'], isNull);
    expect(hub.bodies.single['parts'], 1);
  });

  test('an unchanged score is sent once, a changed one again', () async {
    var recovery = 80.0;
    final hub = _Hub();
    final host = hostFor(
      hub,
      MemoryTokens('tok'),
      progress: () async => scored(recovery),
    );
    await host.load();
    await host.collect();
    expect(hub.puts, hasLength(1));
    recovery = 20;
    await host.collect();
    expect(hub.bodies.map((b) => b['score']), [89, 57]);
  });

  test('unlinked reads nothing and sends nothing', () async {
    var reads = 0;
    final hub = _Hub();
    final host = hostFor(
      hub,
      MemoryTokens(),
      progress: () async {
        reads++;
        return scored();
      },
    );
    await host.load();
    await host.collect();
    expect(reads, 0);
    expect(hub.puts, isEmpty);
  });

  test('the server gate off sends nothing', () async {
    final hub = _Hub(overlayStatus: 404);
    final host = hostFor(
      hub,
      MemoryTokens('tok'),
      progress: () async => scored(),
    );
    await host.load();
    await host.collect();
    expect(hub.puts, isEmpty);
    expect(host.scores.length, 0);
  });

  test('a failed read or a read across midnight sends nothing', () async {
    final hub = _Hub();
    final failed = hostFor(
      hub,
      MemoryTokens('tok'),
      progress: () async => const HsProgressSeries(failed: {'strain'}),
    );
    await failed.load();
    var now = DateTime(2026, 11, 24, 23, 59);
    final straddle = hostFor(
      hub,
      MemoryTokens('tok'),
      now: () => now,
      progress: () async {
        now = DateTime(2026, 11, 25, 0, 1);
        return scored();
      },
    );
    await straddle.load();
    expect(hub.puts, isEmpty);
  });

  test('a server without the route keeps the link and the queues, and gets '
      'the score once it has it', () async {
    final hub = _Hub()..progressStatus = 404;
    final tokens = MemoryTokens('tok');
    final host = hostFor(hub, tokens, progress: () async => scored());
    await host.load();
    await host.uploads.addMeasured(
      HsMeasured(
        day: hsDay(kNow, 1),
        source: 'strap',
        computedAt: kNow,
        steps: 100,
      ),
    );
    await host.collect();
    expect(tokens.value, 'tok');
    expect(host.problem, isNull);
    expect(host.controller.visible, isTrue);
    expect(host.uploads.length, 1);
    expect(host.scores.length, 1);
    hub.progressStatus = 200;
    await host.collect();
    expect(host.scores.length, 0);
    expect(hub.bodies.last['score'], 89);
  });

  test('offline keeps one entry per day, newest wins, and replays', () async {
    var recovery = 80.0;
    final hub = _Hub()..down = true;
    final host = hostFor(
      hub,
      MemoryTokens('tok'),
      progress: () async => scored(recovery),
    );
    await host.load();
    recovery = 20;
    await host.collect();
    expect(host.scores.length, 1);
    hub.down = false;
    await host.resume();
    expect(hub.bodies.map((b) => b['score']), [57]);
  });

  test('a queued score survives a restart', () async {
    final dir = Directory.systemTemp.createTempSync('hs_progress');
    addTearDown(() => dir.deleteSync(recursive: true));
    final hub = _Hub()..down = true;
    HsProgressQueue queue() => HsProgressQueue(
      transport: hub,
      token: () => 'tok',
      onUnauthorized: () async {},
      file: File('${dir.path}/progress_queue.json'),
    );
    final first = queue();
    await first.add(hsDay(kNow), hsProgressAt(scored(), 0), kNow);
    await first.flush();
    hub.down = false;
    final second = queue();
    await second.load();
    await second.flush();
    expect(hub.bodies.single['score'], 89);
    expect(second.length, 0);
  });

  test('a refused body is dropped', () async {
    final hub = _Hub()..progressStatus = 422;
    final host = hostFor(
      hub,
      MemoryTokens('tok'),
      progress: () async => scored(),
    );
    await host.load();
    expect(hub.puts, hasLength(1));
    expect(host.scores.length, 0);
  });

  test('a day the server rejects is kept and sent again', () async {
    final hub = _Hub()..answer = 'rejected';
    final host = hostFor(
      hub,
      MemoryTokens('tok'),
      progress: () async => scored(),
    );
    await host.load();
    expect(hub.puts, hasLength(1));
    expect(host.scores.length, 1);
    hub.answer = 'applied';
    await host.collect();
    expect(hub.bodies.map((b) => b['score']), [89, 89]);
    expect(host.scores.length, 0);
  });

  test(
    'a cleared queue stays cleared when its file cannot be deleted',
    () async {
      final dir = Directory.systemTemp.createTempSync('hs_progress');
      addTearDown(() {
        Process.runSync('chmod', ['700', dir.path]);
        dir.deleteSync(recursive: true);
      });
      final hub = _Hub()..down = true;
      HsProgressQueue queue() => HsProgressQueue(
        transport: hub,
        token: () => 'tok',
        onUnauthorized: () async {},
        file: File('${dir.path}/progress_queue.json'),
      );
      final first = queue();
      await first.add(hsDay(kNow), hsProgressAt(scored(), 0), kNow);
      // No delete in a read-only folder; the file itself can still be written.
      Process.runSync('chmod', ['500', dir.path]);
      await first.clear();
      final second = queue();
      await second.load();
      expect(second.length, 0);
    },
    testOn: 'linux',
  );

  test('a 401 unlinks and drops the score', () async {
    final hub = _Hub()..progressStatus = 401;
    final tokens = MemoryTokens('tok');
    final host = hostFor(hub, tokens, progress: () async => scored());
    await host.load();
    expect(tokens.value, isNull);
    expect(host.scores.length, 0);
  });

  test('switch-off drops a queued score', () async {
    final hub = _Hub()..down = true;
    final host = hostFor(
      hub,
      MemoryTokens('tok'),
      progress: () async => scored(),
    );
    await host.load();
    expect(host.scores.length, 1);
    await host.switchOff();
    expect(host.linked, isFalse);
    expect(host.scores.length, 0);
  });
}
