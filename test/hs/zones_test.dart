// Zone minutes for the server's Health Age. Synthetic data.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/models.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';
import 'package:openstrap_edge/hs/zones.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

class _Server implements OverlayTransport {
  int status = 200;
  final List<(String, String, Map)> got = [];
  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    got.add((r.method, r.path, jsonDecode(r.body!) as Map));
    return OverlayReply(status, '{"status":"applied"}');
  }
}

const _bounds = [115, 134, 153, 172];
const Map<String, Object?> _on = {
  'caps': {'activity_zones': true},
  'zone_scale': {'bounds': _bounds, 'estimated': false},
};
const HsWindowZones _half = (zoneMin: {'z3': 25.0}, estimated: false, covered: 0.85, after: false);
const HsWindowZones _whole = (zoneMin: {'z3': 30.0}, estimated: false, covered: 1.0, after: true);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test("zones use the reply's bounds: a reading counts from the bound up", () {
    expect(hsZoneMinutes([114, 115, 153, 200], [60, 60, 120, 30], _bounds),
        {'z1': 1.0, 'z2': 1.0, 'z3': 0.0, 'z4': 2.0, 'z5': 0.5});
    expect(hsFallbackBounds(40), [108, 126, 144, 162]);
  });

  test('nothing is sent unless the server says it takes zones', () async {
    final z = HsZones(zoner: (a, b, c) async => _whole);
    z.see({'caps': {'plan_ownership': true}});
    expect(await z.fields(0, 1800), isEmpty);
    z.see(_on);
    expect(await z.fields(0, 1800), {'zone_min': {'z3': 30.0}, 'zones_estimated': false});
    z.see({'caps': {'activity_zones': true}, 'zone_scale': null});
    expect((await z.fields(0, 1800))['zones_estimated'], true);
    z.forget();
    expect(await z.fields(0, 1800), isEmpty);
  });

  test('a queued activity loses its zones if the server stops taking them', () async {
    final server = _Server();
    var allowed = false;
    final q = HsUploadQueue(
        transport: server, token: () => 't', onUnauthorized: () async {}, zonesAllowed: () => allowed);
    await q.addActivity({'op_id': 'a', 'zone_min': {'z2': 1.0}, 'zones_estimated': false});
    await q.addZones('1-2', {'start': 'x'});
    await q.flush();
    expect(server.got.single.$1, 'POST');
    expect(server.got.single.$3, {'op_id': 'a'});
    expect(q.length, 0);
    allowed = true;
    server.got.clear();
    await q.addZones('1-2', {'start': 'x'});
    await q.flush();
    expect((server.got.single.$1, server.got.single.$2), ('PUT', '/v1/overlay/session-zones'));
  });

  test('before any reply, what carries zones waits', () async {
    final server = _Server();
    bool? cap;
    final q = HsUploadQueue(
        transport: server, token: () => 't', onUnauthorized: () async {}, zonesAllowed: () => cap);
    await q.addActivity({'op_id': 'a', 'zone_min': {'z2': 1.0}});
    await q.addZones('1-2', {'start': 'x'});
    await q.addActivity({'op_id': 'b'});
    await q.flush();
    expect([for (final g in server.got) g.$3['op_id']], ['b']);
    expect(q.length, 2);
    cap = true;
    await q.flush();
    expect(server.got, hasLength(3));
    expect(server.got[1].$3['zone_min'], {'z2': 1.0});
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
