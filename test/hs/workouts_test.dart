import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/activities.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';
import 'package:openstrap_edge/hs/workouts.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

class _Rows implements HsSessionSource {
  final List<Map<String, dynamic>> rows = [];
  bool fails = false;
  @override
  Future<List<Map<String, dynamic>>> since(DateTime from) async => fails
      ? throw StateError('database')
      : [for (final r in rows) if ((r['start_ts'] as int) >= from.millisecondsSinceEpoch ~/ 1000) r];
}

void main() {
  var now = kNow;
  late _Rows rows;
  late HsWorkouts w;
  late HsUploadQueue q;
  late List<String> deleted;

  Future<bool> delete(String op) async {
    deleted.add(op);
    await q.dropActivity(op);
    return true;
  }

  Map<String, dynamic> row(String id, DateTime start, {num? strain = 8.5, String source = 'manual'}) => {
        'source': source,
        'id': id,
        'status': 'done',
        'start_ts': start.millisecondsSinceEpoch ~/ 1000,
        'end_ts': start.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
        'type': 'hockey',
        'strain': strain,
        'avg_hr': 131,
      };

  Future<void> run() => w.collect(q, delete);

  setUp(() async {
    now = kNow;
    rows = _Rows();
    deleted = [];
    w = HsWorkouts(source: rows, now: () => now);
    q = HsUploadQueue(transport: FakeServer(), token: () => 'tok', onUnauthorized: () async {});
    await w.begin();
    now = kNow.add(const Duration(hours: 5));
  });

  test('only detections that start after the link are sent, once', () async {
    rows.rows.addAll([
      row('suggestion:old', kNow.subtract(const Duration(hours: 2))),
      row('suggestion:new', kNow.add(const Duration(hours: 1))),
      row('manual:123', kNow.add(const Duration(hours: 3))),
      row('imported', kNow.add(const Duration(hours: 4)), source: 'whoop'),
    ]);
    await run();
    await run();
    final sent = q.pendingActivities.toList();
    expect(sent, hasLength(1));
    expect(sent.single['source'], 'strap_auto');
    expect(sent.single['kind'], 'hockey');
    expect(sent.single['strain'], 8.5);
    expect(sent.single['avg_hr'], 131);
    expect(sent.single['estimated'], false);
  });

  test('a live recording goes as manual with its measured values', () async {
    rows.rows.add(row('w1795600000000', kNow.add(const Duration(hours: 1))));
    await run();
    final sent = q.pendingActivities.single;
    expect(sent['source'], 'manual');
    expect(sent['estimated'], false);
    expect(sent['strain'], 8.5);
  });

  test('without a strain it is marked estimated', () async {
    rows.rows.add(row('suggestion:a', kNow.add(const Duration(hours: 1)), strain: null));
    await run();
    expect(q.pendingActivities.single['estimated'], true);
    expect(q.pendingActivities.single.containsKey('strain'), false);
  });

  test('deleting it on the phone sends a tombstone for the same op_id', () async {
    rows.rows.add(row('suggestion:a', kNow.add(const Duration(hours: 1))));
    await run();
    final op = q.pendingActivities.single['op_id'];
    rows.rows.clear();
    await run();
    expect(deleted, [op]);
    expect(q.pendingActivities, isEmpty);
  });

  test('private sessions and invented end times are never sent', () async {
    rows.rows.addAll([
      row('suggestion:p', kNow.add(const Duration(hours: 1)))..['private'] = 1,
      row('w1', kNow.add(const Duration(hours: 2)))..['end_ts_fabricated'] = 1,
    ]);
    await run();
    expect(q.pendingActivities, isEmpty);
  });

  test('marking a sent one private deletes it', () async {
    rows.rows.add(row('suggestion:a', kNow.add(const Duration(hours: 1))));
    await run();
    final op = q.pendingActivities.single['op_id'];
    rows.rows.single['private'] = 1;
    await run();
    expect(deleted, [op]);
  });

  test('a retime after off and on is deleted and sent again', () async {
    rows.rows.add(row('suggestion:a', kNow.add(const Duration(hours: 1))));
    await run();
    final first = q.pendingActivities.single['op_id'];
    await q.clear(); // it reached the server
    await w.setEnabled(false, q);
    now = now.add(const Duration(hours: 1));
    await w.setEnabled(true, q);
    rows.rows.single['end_ts'] = (rows.rows.single['end_ts'] as int) - 600;
    await run();
    expect(deleted, [first]);
    expect(q.pendingActivities.single['op_id'], isNot(first));
  });

  test('a lost queue is filled again under the same op_id', () async {
    rows.rows.add(row('suggestion:a', kNow.add(const Duration(hours: 1))));
    await run();
    final op = q.pendingActivities.single['op_id'];
    await q.clear();
    await w.requeue();
    await run();
    expect(q.pendingActivities.single['op_id'], op);
  });

  test('switching off while a collect runs leaves nothing to send', () async {
    rows.rows.add(row('suggestion:a', kNow.add(const Duration(hours: 1))));
    final running = run();
    await w.setEnabled(false, q);
    await running;
    expect(q.pendingActivities, isEmpty);
  });

  test('switch-off waits until a workout taken back is deleted', () async {
    final server = _Activities();
    final host = hostFor(server, MemoryTokens('tok'), sessions: rows);
    await host.load();
    final w = host.workouts!;
    await w.tombstone('op-x');
    await host.switchOff();
    expect(host.linked, isTrue);
    expect(host.problem, contains('a workout you took back'));
    server.status = 200;
    await host.switchOff();
    expect((host.linked, host.serverKept), (false, true));
  });

  test('one the server does not hold holds up neither the rest nor the switch', () async {
    final server = _Activities()
      ..status = 200
      ..unknown = 'op-unknown';
    final host = hostFor(server, MemoryTokens('tok'), sessions: rows);
    await host.load();
    final w = host.workouts!;
    await w.tombstone('op-unknown');
    await w.tombstone('op-kept');
    await host.switchOff();
    expect((host.linked, host.problem), (false, null));
    expect(server.asked.toSet(), {'op-unknown', 'op-kept'});
    await w.collect(q, delete); // the first goes with the next link
    expect(deleted, ['op-unknown']);
  });

  test('withdraw finds one made private with the gate off, and queues nothing', () async {
    rows.rows.addAll([
      row('suggestion:a', kNow.add(const Duration(hours: 1))),
      row('suggestion:b', kNow.add(const Duration(hours: 2))),
    ]);
    await run();
    final op = q.pendingActivities.first['op_id'];
    await q.clear();
    await w.gateOff();
    rows.rows.first['private'] = 1;
    rows.rows.add(row('suggestion:c', kNow.add(const Duration(hours: 3))));
    expect(await w.withdraw(q, delete), isTrue);
    expect(deleted, [op]);
    expect(q.pendingActivities, isEmpty);
  });

  test('withdraw is not done while one fails or the sessions cannot be read', () async {
    rows.rows.add(row('suggestion:a', kNow.add(const Duration(hours: 1))));
    await run();
    rows.fails = true;
    await expectLater(w.withdraw(q, delete), throwsStateError);
    rows.fails = false;
    rows.rows.clear();
    expect(await w.withdraw(q, (_) async => false), isFalse);
    expect(await w.withdraw(q, delete), isTrue);
  });

  test('withdraw also sends one taken back while it runs, and waits for a pass', () async {
    await w.tombstone('op-1');
    final gate = Completer<void>();
    final asked = <String>[];
    final running = w.collect(q, (op) async {
      asked.add(op);
      await gate.future;
      return false;
    });
    final done = w.withdraw(q, (op) async {
      if (asked.length == 1) await w.tombstone('op-2');
      asked.add(op);
      return true;
    });
    await pumpEventQueue();
    gate.complete();
    await running;
    expect(await done, isTrue);
    expect(asked, ['op-1', 'op-1', 'op-2']);
  });

  test('a failed delete is tried again', () async {
    await w.tombstone('op-x');
    await w.collect(q, (_) async => false);
    await run();
    expect(deleted, ['op-x']);
  });

  test('a figure vanishing changes nothing; one appearing is resent', () async {
    rows.rows.add(row('suggestion:a', kNow.add(const Duration(hours: 1)))..['avg_hr'] = null);
    await run();
    final first = q.pendingActivities.single['op_id'];
    await q.clear();
    rows.rows.single['avg_hr'] = 130;
    await run();
    expect(deleted, [first]);
    final second = q.pendingActivities.single['op_id'];
    await q.clear();
    rows.rows.single['avg_hr'] = null;
    rows.rows.single['strain'] = null;
    await run();
    expect(deleted, [first]);
    expect(q.pendingActivities, isEmpty);
    expect(second, isNot(first));
  });

  test('a lost queue after a gate cycle backfills nothing', () async {
    rows.rows.add(row('suggestion:a', kNow.add(const Duration(hours: 1))));
    await run();
    await w.gateOff();
    await q.clear();
    await w.gateOn();
    await w.requeue();
    await run();
    expect(q.pendingActivities, isEmpty);
  });

  test('off sends nothing, and switching on again does not backfill', () async {
    rows.rows.add(row('suggestion:a', kNow.add(const Duration(hours: 1))));
    await w.setEnabled(false, q);
    await run();
    expect(q.pendingActivities, isEmpty);
    await w.setEnabled(true, q);
    await run();
    expect(q.pendingActivities, isEmpty);
  });

  test('a gate that went off and on again does not backfill', () async {
    await w.gateOff();
    rows.rows.add(row('suggestion:a', kNow.add(const Duration(hours: 1))));
    await run();
    expect(q.pendingActivities, isEmpty);
    await w.gateOn();
    await run();
    expect(q.pendingActivities, isEmpty);
  });

  test('already-sent workout missing strain_v resends once with scale 2 and stamps strain_v: 2', () async {
    final dir = Directory.systemTemp.createTempSync('hs_workouts_v2');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/workouts.json');
    final r = row('suggestion:v1', kNow.add(const Duration(hours: 1)), strain: 12.6);
    file.writeAsStringSync(jsonEncode({
      'on': true, 'from': kNow.millisecondsSinceEpoch ~/ 1000, 'off': false, 'del': [],
      'sent': {
        'suggestion:v1': {
          'op': 'old-op-v1', 'start': r['start_ts'], 'sig': '${r['start_ts']}-${r['end_ts']}-hockey',
          'sport': 'hockey', 'kind': 'hockey', 'hr': true, 'strain': true, 'queued': true,
        },
      },
    }));
    w = HsWorkouts(source: rows, now: () => now, file: file);
    rows.rows.add(r);
    await run();
    expect(deleted, ['old-op-v1']);
    expect(q.pendingActivities.single['strain'], 12.6);
    final saved = jsonDecode(file.readAsStringSync()) as Map;
    expect(((saved['sent'] as Map)['suggestion:v1'] as Map)['strain_v'], 2);
    // Second pass does not resend.
    await q.clear();
    await run();
    expect(q.pendingActivities, isEmpty);
  });
}

class _Activities extends FakeServer {
  int status = 503;
  String? unknown;
  final asked = <String>[];
  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    if (!r.path.contains('overlay/activities/')) return super.send(r);
    final op = r.path.split('/').last;
    asked.add(op);
    return op == unknown
        ? const OverlayReply(404, '{"detail":"not found"}')
        : OverlayReply(status, '{"status":"deleted"}');
  }
}
