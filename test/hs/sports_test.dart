import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/sports.dart';
import 'package:openstrap_edge/hs/timeline.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';
import 'package:openstrap_edge/hs/workouts.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';

import 'coach_fakes.dart';
import 'hs_fakes.dart';

void main() {
  late DateTime now;
  late CoachRows rows;
  late HsSports sports;
  late HsWorkouts w;
  late HsUploadQueue q;
  late CoachServer server;
  late List<String> deleted;

  Map<String, dynamic> row(String type, {String id = 'suggestion:a'}) {
    final start = kNow.add(const Duration(hours: 1));
    return {
      'source': 'auto', 'id': id, 'status': 'done', 'type': type, 'strain': 8.5, 'avg_hr': 131,
      'start_ts': start.millisecondsSinceEpoch ~/ 1000,
      'end_ts': start.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
    };
  }

  Future<void> run() async {
    await w.collect(q, (op) async {
      deleted.add(op);
      await q.dropActivity(op);
      return true;
    });
    await q.flush();
  }

  setUp(() async {
    now = kNow;
    rows = CoachRows();
    sports = HsSports()
      ..known = true
      ..on = true;
    server = CoachServer();
    deleted = [];
    w = HsWorkouts(source: rows, sports: sports, now: () => now);
    q = HsUploadQueue(transport: server, token: () => 'tok', onUnauthorized: () async {})
      ..onSportsRefused = sports.refused;
    await w.begin();
    now = kNow.add(const Duration(hours: 5));
  });

  test('every sport of the picker becomes a kind the server takes', () {
    for (final a in allActivities) {
      final sport = hsSportOf(a.typeKey);
      expect({...kHsPlainKinds, ...kHsCoachKinds}, contains(hsWireKind(sport, coach: true)), reason: a.typeKey);
      expect(kHsPlainKinds, contains(hsWireKind(sport, coach: false)), reason: a.typeKey);
    }
    expect({
      for (final k in ['hockey', 'weight_training', 'crossfit', 'swimming', 'football', 'running', 'yoga']) k: hsWireKind(hsSportOf(k), coach: true),
    }, {
      'hockey': 'hockey', 'weight_training': 'gym', 'crossfit': 'gym', 'swimming': 'swim', 'football': 'football',
      'running': 'other', 'yoga': 'other',
    });
  });

  test('with the server ready, the sport and how hard it was go along', () async {
    rows.rows.add(row('swimming'));
    await w.setHard('suggestion:a', true, startTs: rows.rows.single['start_ts'] as int);
    await run();
    expect([server.stored.single['kind'], server.stored.single['hard']], ['swim', true]);
  });

  test('without it, a workout goes exactly as before', () async {
    sports.on = false;
    rows.rows.add(row('swimming'));
    await w.setHard('suggestion:a', true, startTs: rows.rows.single['start_ts'] as int);
    await run();
    expect(server.stored.single['kind'], 'other');
    expect(server.stored.single.containsKey('hard'), isFalse);
  });

  test('the server switching on or off sends nothing again', () async {
    rows.rows.addAll([row('swimming')]);
    for (final on in [true, false, true, false]) {
      sports.on = on;
      await run();
    }
    expect(server.stored, hasLength(1));
    expect(deleted, isEmpty);
  });

  test('a ledger from before sports sends nothing again, a later change does', () async {
    final dir = Directory.systemTemp.createTempSync('hs_sports');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/workouts.json');
    final r = row('weight_training');
    file.writeAsStringSync(jsonEncode({
      'on': true, 'from': kNow.millisecondsSinceEpoch ~/ 1000, 'off': false, 'del': [],
      'sent': {
        'suggestion:a': {
          'op': 'old-op-0001', 'start': r['start_ts'], 'sig': '${r['start_ts']}-${r['end_ts']}-other',
          'hr': true, 'strain': true, 'strain_v': 2, 'queued': true,
        },
      },
    }));
    w = HsWorkouts(source: rows, sports: sports, now: () => now, file: file);
    rows.rows.add(r);
    await run();
    expect(server.stored, isEmpty);
    r['type'] = 'swimming';
    await run();
    expect(deleted, ['old-op-0001']);
    expect(server.stored.single['kind'], 'swim');
    await run();
    expect(server.stored, hasLength(1));
  });

  test('started offline: a swim waits until the server has said, and stays a swim', () async {
    sports.clear();
    rows.rows.add(row('swimming'));
    await run();
    expect(server.stored, isEmpty);
    sports
      ..known = true
      ..on = true;
    await run();
    expect(server.stored.single['kind'], 'swim');
    // A sport every server takes never waits.
    sports.clear();
    rows.rows.add({...row('hockey', id: 'suggestion:b'), 'start_ts': rows.rows.first['start_ts'], 'end_ts': rows.rows.first['end_ts']});
    await run();
    expect(server.stored.last['kind'], 'hockey');
  });

  test('changed while the switch was off: going on sends nothing again', () async {
    sports.on = server.coach = false;
    rows.rows.add(row('weight_training'));
    await run();
    rows.rows.single['type'] = 'swimming';
    await w.setHard('suggestion:a', true, startTs: rows.rows.single['start_ts'] as int);
    await run();
    expect(server.stored, hasLength(1));
    sports.on = server.coach = true;
    await run();
    expect(server.stored, hasLength(1));
    expect(deleted, isEmpty);
    // A change from now on does count.
    rows.rows.single['type'] = 'weight_training';
    await run();
    expect(server.stored.last['kind'], 'gym');
  });

  test('how hard, told after it was sent, sends it again once', () async {
    rows.rows.add(row('hockey'));
    await run();
    await w.setHard('suggestion:a', false, startTs: rows.rows.single['start_ts'] as int);
    await run();
    await run();
    expect([for (final s in server.stored) s['hard']], [null, false]);
    expect(deleted, hasLength(1));
  });

  test('how hard survives a restart and goes with the link', () async {
    final dir = Directory.systemTemp.createTempSync('hs_sports');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/workouts.json');
    HsWorkouts make() => HsWorkouts(source: rows, sports: sports, now: () => now, file: file);
    rows.rows.add(row('hockey'));
    w = make();
    await w.setHard('suggestion:a', true, startTs: rows.rows.single['start_ts'] as int);
    expect(file.readAsStringSync(), contains('effort'));
    await make().reset();
    expect(file.readAsStringSync(), isNot(contains('effort')));
  });

  for (final old in [false, true]) {
    test('a server that stopped taking sports (${old ? 'older' : 'switched off'}) still gets the workout', () async {
      server
        ..coach = false
        ..old = old;
      rows.rows.add(row('swimming'));
      await w.setHard('suggestion:a', true, startTs: rows.rows.single['start_ts'] as int);
      await run();
      expect(server.stored.single['kind'], 'other');
      expect(server.stored.single.containsKey('hard'), isFalse);
      expect(q.refused, isNull);
      expect(q.length, 0);
      expect(sports.on, isFalse);
      await run();
      expect(server.stored, hasLength(1));
      expect(deleted, isEmpty);
    });
  }

  test('a fixed day goes back the way it came, and "missed" stays out', () {
    final d = hsFixedDays({'fixed_slots': [kCoachDay]})!.single;
    expect(d.toJson(), {
      'slot_id': 'legs', 'weekday': 0, 'time': '07:00', 'title': 'Gym', 'match': false, 'kind': 'gym', 'legs': true,
    });
    expect(d.missed, {'2026-11-23'});
    expect(d.slotOn(DateTime(2026, 11, 23)), 'fx-legs-20261123');
    expect(d.startOn(DateTime(2026, 11, 23)), DateTime(2026, 11, 23, 7));
  });

  test('a list that cannot be read in full is no list', () {
    expect(hsFixedDays({'v': 1}), isNull);
    expect(hsFixedDays({'fixed_slots': [kCoachDay, {...kCoachDay, 'time': '7 pm'}]}), isNull);
    expect(hsFixedDays({'fixed_slots': []}), isEmpty);
  });

  test('the host reads the capability and the fixed days, and forgets them when unlinked', () async {
    server.fixed = [kCoachDay];
    final host = hostFor(server, MemoryTokens('tok'));
    await host.load();
    expect(host.sports.on, isTrue);
    expect(host.sports.fixed.single.id, 'legs');
    expect((await host.fixedDays())!.single.title, 'Gym');
    expect(await host.saveFixedDays(await host.fixedDays() ?? []), isTrue);
    expect(server.puts.single.path, '/v1/overlay/fixed-slots');
    expect((jsonDecode(server.puts.single.body!) as Map)['slots'], hasLength(1));
    await host.forget();
    expect([host.sports.on, host.sports.fixed.length], [false, 0]);
  });

  test('"No" is only done when the server took it', () async {
    server.fixed = [kCoachDay];
    final host = hostFor(server, MemoryTokens('tok'));
    await host.load();
    expect(await host.slotMissed('fx-legs-20261123'), isTrue);
    expect(jsonDecode(server.puts.single.body!), {'slot_id': 'fx-legs-20261123', 'missed': true});
    server.offline = true;
    expect(await host.slotMissed('fx-legs-20261123'), isFalse);
    expect(await host.fixedDays(), isNull);
    server
      ..offline = false
      ..coach = false;
    expect(await host.slotMissed('fx-legs-20261123'), isFalse);
  });

  test('what the screens called these sports has not changed', () {
    expect([hsKindOf('swimming'), hsKindOf('football')], ['other', 'other']);
  });
}
