// Zone minutes for the server's Health Age. Synthetic data.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/models.dart';
import 'package:openstrap_edge/hs/activities.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';
import 'package:openstrap_edge/hs/zones.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

/// Takes no sessions: only the switch matters here.
class _NoSessions implements HsSessionSource {
  @override
  Future<List<Map<String, dynamic>>> since(DateTime from) async => const [];
}

class _Server implements OverlayTransport {
  int status = 200;
  bool rejectZones = false;
  final List<(String, String, Map)> got = [];
  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    final body = jsonDecode(r.body ?? '{}') as Map;
    got.add((r.method, r.path, body));
    if (rejectZones && body.containsKey('zone_min')) return const OverlayReply(422);
    return OverlayReply(status, '{"status":"applied"}');
  }
}

/// A server that takes zones.
class _ZonesServer extends FakeServer {
  bool revoked = false;

  /// The overlay answers 404 (switched off for this runner).
  bool gateOff = false;

  /// The withdrawal does not get through.
  bool failDelete = false;
  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    if (failDelete && r.method == 'DELETE' && r.path.endsWith('session-zones')) {
      throw const OverlayNetworkError();
    }
    if (gateOff && r.method == 'GET') return const OverlayReply(404);
    final reply = await super.send(r);
    if (revoked) return const OverlayReply(401);
    if (r.method != 'GET') return reply;
    return OverlayReply(200, jsonEncode({...jsonDecode(reply.body) as Map, ..._on}));
  }
}

const _bounds = [115, 134, 153, 172];
const Map<String, Object?> _on = {
  'v': 1,
  'caps': {'activity_zones': true},
  'zone_scale': {'bounds': _bounds, 'estimated': false},
};
const HsWindowZones _half = (zoneMin: {'z3': 25.0}, estimated: false, covered: 0.85, after: false);
const HsWindowZones _whole = (zoneMin: {'z3': 30.0}, estimated: false, covered: 1.0, after: true);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    hsZoner = null;
  });

  test("zones use the reply's bounds: a reading counts from the bound up", () {
    expect(hsZoneMinutes([114, 115, 153, 200], [60, 60, 120, 30], _bounds),
        {'z1': 1.0, 'z2': 1.0, 'z3': 0.0, 'z4': 2.0, 'z5': 0.5});
    expect(hsFallbackBounds(40), [108, 126, 144, 162]);
  });

  test('nothing is sent unless the server says it takes zones', () async {
    final z = HsZones(zoner: (a, b, c) async => _whole);
    z.see({'v': 1, 'caps': {'plan_ownership': true}});
    expect(await z.fields(0, 1800), isEmpty);
    z.see(_on);
    expect(await z.fields(0, 1800), {'zone_min': {'z3': 30.0}, 'zones_estimated': false});
    z.see({'v': 1, 'caps': {'activity_zones': true}, 'zone_scale': null});
    expect((await z.fields(0, 1800))['zones_estimated'], true);
    z.forget();
    expect(await z.fields(0, 1800), isEmpty);
  });

  test('zones join an activity as it is sent; a window waits, then obeys', () async {
    final server = _Server();
    final z = HsZones(zoner: (a, b, c) async => _whole);
    final q = HsUploadQueue(
        transport: server,
        token: () => 't',
        onUnauthorized: () async {},
        zonesAllowed: () => z.usable,
        zoneFields: z.fields);
    Map<String, Object?> activity(String op) =>
        {'op_id': op, 'start': '2023-11-14T22:00:00Z', 'end': '2023-11-14T22:30:00Z'};
    await q.addZones('1-2', {'start': 'x'});
    await q.addActivity(activity('a'));
    await q.flush();
    expect(server.got, isEmpty);
    expect(q.length, 2);
    z.see(_on);
    await q.flush();
    expect((server.got.first.$1, server.got.first.$2), ('PUT', '/v1/overlay/session-zones'));
    expect(server.got.last.$3['zone_min'], {'z3': 30.0});
    z.see({'v': 1, 'caps': {'plan_ownership': true}});
    server.got.clear();
    await q.addZones('1-2', {'start': 'x'});
    await q.addActivity(activity('b'));
    await q.flush();
    expect(server.got.map((g) => g.$2), ['/v1/overlay/activities']);
    expect(server.got.single.$3.containsKey('zone_min'), isFalse);
    expect(q.length, 0);
  });

  test('Send workouts off: no zone fields on an activity, no windows', () async {
    var on = false;
    final z = HsZones(zoner: (a, b, c) async => _whole, sending: () => on)..see(_on);
    expect(await z.fields(0, 1800), isEmpty);
    final q = HsUploadQueue(
        transport: _Server(), token: () => 't', onUnauthorized: () async {}, zonesAllowed: () => true);
    final run = (start: 1000, end: 2800, app: 'run', strain: 4.0, estimated: true);
    await z.collectWindows(q, [run]);
    expect(q.length, 0);
    on = true;
    expect(await z.fields(0, 1800), isNotEmpty);
  });

  test('Send workouts off: the zones already sent are withdrawn once, then none go', () async {
    final server = _ZonesServer();
    final start = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 7200;
    final host = HsOverlayHost(
        transport: server,
        tokens: MemoryTokens('tok'),
        dataDir: null,
        stateStore: MemoryOverlayStateStore(),
        sessions: _NoSessions(),
        zoner: (a, b, c) async => _whole,
        recorded: () async => [(start: start, end: start + 1800, app: 'run', strain: 4.0, estimated: true)]);
    await host.load();
    await host.collect();
    Iterable<String> sent(String m) =>
        server.sent.where((r) => r.method == m && r.path.endsWith('session-zones')).map((r) => r.method);
    expect(sent('PUT'), hasLength(1));
    server.sent.clear();
    await host.setSendWorkouts(false);
    await host.collect();
    expect(sent('DELETE'), hasLength(1));
    await host.uploads.addActivity(
        {'op_id': 'm', 'start': '2023-11-14T22:00:00Z', 'end': '2023-11-14T22:30:00Z'});
    await host.collect();
    final post = server.sent.lastWhere((r) => r.path.endsWith('overlay/activities'));
    expect(jsonDecode(post.body!), isNot(contains('zone_min')));
    expect(sent('PUT'), isEmpty);
    server.sent.clear();
    await host.setSendWorkouts(true);
    await host.collect();
    expect(sent('DELETE'), isEmpty);
    expect(sent('PUT'), hasLength(1));
  });

  test('Send workouts off: a queued window is dropped, an activity goes without waiting', () async {
    var on = true;
    final server = _Server();
    final z = HsZones(zoner: (a, b, c) async => _whole, sending: () => on);
    final q = HsUploadQueue(
        transport: server,
        token: () => 't',
        onUnauthorized: () async {},
        zonesAllowed: () => z.usable,
        zoneFields: z.fields);
    on = false;
    await q.addZones('1-2', {'start': 'x'});
    await q.addActivity({'op_id': 'a', 'start': '2023-11-14T22:00:00Z', 'end': '2023-11-14T22:30:00Z'});
    await q.flush();
    expect(server.got.map((g) => g.$2), ['/v1/overlay/activities']);
    expect(server.got.single.$3.containsKey('zone_min'), isFalse);
    expect(q.length, 0);
  });

  test('the switch going off while the zones are being worked out: nothing is queued', () async {
    var on = true;
    final z = HsZones(zoner: (a, b, c) async {
      on = false;
      return _whole;
    }, sending: () => on)
      ..see(_on);
    final q = HsUploadQueue(
        transport: _Server(), token: () => 't', onUnauthorized: () async {}, zonesAllowed: () => true);
    await z.collectWindows(q, [(start: 1000, end: 2800, app: 'run', strain: 4.0, estimated: true)]);
    expect(q.length, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kHsZonesSentPref), isNull);
    expect(await z.fields(0, 1800), isEmpty);
  });

  test('a withdrawal that was waiting survives the overlay being switched off', () async {
    final server = _ZonesServer();
    final host = HsOverlayHost(
        transport: server,
        tokens: MemoryTokens('tok'),
        dataDir: null,
        stateStore: MemoryOverlayStateStore(),
        sessions: _NoSessions(),
        zoner: (a, b, c) async => _whole,
        recorded: () async => const []);
    await host.load();
    server.failDelete = true;
    await host.setSendWorkouts(false);
    server.gateOff = true;
    await host.controller.refresh();
    await host.collect();
    server
      ..failDelete = false
      ..gateOff = false
      ..sent.clear();
    await host.controller.refresh();
    await host.collect();
    expect(server.sent.where((r) => r.method == 'DELETE' && r.path.endsWith('session-zones')), hasLength(1));
  });

  test('cap known but no zoner yet: the activity waits, then goes with its zones', () async {
    final server = _Server();
    final z = HsZones()..see(_on);
    final q = HsUploadQueue(
        transport: server,
        token: () => 't',
        onUnauthorized: () async {},
        zonesAllowed: () => z.usable,
        zoneFields: z.fields);
    await q.addActivity({'op_id': 'a', 'start': '2023-11-14T22:00:00Z', 'end': '2023-11-14T22:30:00Z'});
    await q.flush();
    expect(server.got, isEmpty);
    expect(q.length, 1);
    hsZoner = (a, b, c) async => _whole;
    await q.flush();
    expect(server.got.single.$3['zone_min'], {'z3': 30.0});
  });

  test('bounds that are not four rising plausible numbers are not used', () async {
    final seen = <List<int>?>[];
    final z = HsZones(zoner: (a, b, c) async {
      seen.add(c);
      return _whole;
    });
    for (final bad in [
      [172, 153, 134, 115],
      [115, 134, 153],
      [40, 134, 153, 172],
      [115, 134, 153, 500],
    ]) {
      z.see({'v': 1, 'caps': {'activity_zones': true}, 'zone_scale': {'bounds': bad, 'estimated': false}});
      expect((await z.fields(0, 1800))['zones_estimated'], true, reason: '$bad');
    }
    expect(seen.every((b) => b == null), isTrue);
  });

  test('a 422 on an activity with zones is tried once without them', () async {
    final server = _Server()..rejectZones = true;
    final z = HsZones(zoner: (a, b, c) async => _whole)..see(_on);
    final q = HsUploadQueue(
        transport: server,
        token: () => 't',
        onUnauthorized: () async {},
        zonesAllowed: () => z.usable,
        zoneFields: z.fields);
    await q.addActivity({'op_id': 'a', 'start': '2023-11-14T22:00:00Z', 'end': '2023-11-14T22:30:00Z'});
    await q.flush();
    expect(server.got.map((g) => g.$3.containsKey('zone_min')), [true, false]);
    expect(q.length, 0);
  });

  test('the sent ledger is cleared when the server starts taking zones again', () async {
    SharedPreferences.setMockInitialValues({kHsZonesSentPref: '{"1-2":{"c":1.0,"f":true}}'});
    final z = HsZones()..see({'v': 1, 'caps': {}});
    z.see(_on);
    await Future<void>.delayed(Duration.zero);
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    expect(prefs.getString(kHsZonesSentPref), isNull);
  });

  test('a missing zones route does not switch the overlay off', () async {
    var gateOff = false;
    final q = HsUploadQueue(
        transport: _Server()..status = 404,
        token: () => 't',
        onUnauthorized: () async {},
        onGateStop: () => gateOff = true,
        zonesAllowed: () => true);
    await q.addZones('1-2', {'start': 'x'});
    await q.flush();
    expect((gateOff, q.length), (false, 0));
  });

  test('a window is sent again only while more of it arrives', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final run = (start: now - 7200, end: now - 5400, app: 'run', strain: 4.0, estimated: true);
    var seen = _half;
    final z = HsZones(zoner: (a, b, c) async => seen)..see(_on);
    final server = _Server();
    final q = HsUploadQueue(
        transport: server, token: () => 't', onUnauthorized: () async {}, zonesAllowed: () => true);
    Future<void> look() async {
      await z.collectWindows(q, [run]);
      await q.flush();
    }

    await look();
    await look();
    expect(server.got, hasLength(1));
    seen = _whole;
    await look();
    await look();
    expect(server.got, hasLength(2));
    expect(server.got.last.$3['zone_min'], {'z3': 30.0});
  });

  test('the host learns the cap, sends both kinds, and forgets on unlink', () async {
    final server = _ZonesServer();
    final start = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 7200;
    final host = HsOverlayHost(
        transport: server,
        tokens: MemoryTokens('tok'),
        dataDir: null,
        stateStore: MemoryOverlayStateStore(),
        sessions: _NoSessions(),
        zoner: (a, b, c) async => _whole,
        recorded: () async => [(start: start, end: start + 1800, app: 'run', strain: 4.0, estimated: true)]);
    await host.load();
    await host.uploads.addActivity(
        {'op_id': 'a', 'start': '2023-11-14T22:00:00Z', 'end': '2023-11-14T22:30:00Z'});
    await host.collect();
    Map body(String method, String path) => jsonDecode(
        server.sent.lastWhere((r) => r.method == method && r.path.endsWith(path)).body!) as Map;
    expect(body('POST', 'overlay/activities')['zone_min'], {'z3': 30.0});
    expect(body('PUT', 'overlay/session-zones')['zone_min'], {'z3': 30.0});
    server.revoked = true;
    await host.controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(host.zones.cap, isNull);
  });

  group('from stored heart rate', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      await LocalDb.close();
      LocalDb.dbName = 'hs_zones_test.db';
      await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
      await LocalDb.commitSyncBatch([
        for (var ts = 1700000000; ts < 1700001800; ts++)
          RawRecord(counter: ts, packetType: 47, hex: 'z$ts', capturedAt: ts * 1000, recTs: ts),
      ], [
        for (var ts = 1700000000; ts < 1700001800; ts++)
          Sample(
              tsEpoch: ts, counter: ts, hr: 150, rrIntervalsMs: const [],
              ax: 0, ay: 0, az: 0, spo2RedRaw: 0, spo2IrRaw: 0, skinTempRaw: 0),
      ], deviceFamily: 'gen4');
    });
    tearDownAll(() async => LocalDb.close());
    final repo = LocalRepositoryImpl(getProfileMap: () => {'age': 40});

    test("half an hour at 150 is zone 3 on the server's scale", () async {
      final got = (await repo.windowZones(1700000000, 1700001800, _bounds))!;
      expect(got.zoneMin['z3'], closeTo(30, 0.2));
      expect(got.estimated, isFalse);
    });

    test("with no scale the app's own is used and marked", () async {
      final got = (await repo.windowZones(1700000000, 1700001800, null))!;
      expect((got.zoneMin['z4']! > 29, got.estimated), (true, true));
    });

    test('under four fifths covered: nothing', () async {
      expect(await repo.windowZones(1700000000, 1700003600, _bounds), isNull);
    });
  });
}
