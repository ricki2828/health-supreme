import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

class _Server extends FakeServer {
  final List<Map<String, Object?>> measured = [];
  int status = 200;

  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    if (!r.path.contains('v1/overlay/measured')) return super.send(r);
    measured.add(Map<String, Object?>.from(jsonDecode(r.body!) as Map));
    return OverlayReply(status, '{"status":"applied"}');
  }

  List<Object?> get days => [for (final m in measured) m['day']]..sort((a, b) => '$a'.compareTo('$b'));
}

void main() {
  final today = hsDay(kNow);
  String ago(int n) => hsDay(kNow, n);

  group('one day', () {
    test('maps Edge fields; coverage is a percentage', () {
      final j = hsMeasuredFromDay(fakeDayRow(ago(1)), today: today, now: kNow)!.toJson();
      expect(j['day'], ago(1));
      expect(j['source'], 'strap');
      expect(j['coverage_pct'], 91.0);
      expect(j['rhr'], 57);
      expect(j['hrv_ms'], 44.5);
      expect(j['sleep_min'], 431);
      expect(j['sleep_mid_min'], 3 * 60);
      expect(j['steps'], 9000);
      expect(
          j['computed_at'],
          DateTime.fromMillisecondsSinceEpoch(fakeDayRow(ago(1))['computed_at'] as int, isUtc: true)
              .toIso8601String());
    });

    test('today sends no steps; no night means no night key at all', () {
      expect(hsMeasuredFromDay(fakeDayRow(today), today: today, now: kNow)!.toJson(),
          isNot(contains('steps')));
      final j = hsMeasuredFromDay(fakeDayRow(ago(1), night: false), today: today, now: kNow)!.toJson();
      expect(j.keys, unorderedEquals(['day', 'source', 'computed_at', 'steps']));
      expect(hsMeasuredFromDay(fakeDayRow(today, night: false), today: today, now: kNow), isNull);
    });

    test('today\'s night waits until the data runs past the wake', () {
      final row = fakeDayRow(today);
      final wake = DateTime.parse('${today}T07:00:00').millisecondsSinceEpoch ~/ 1000;
      final payload = jsonDecode(row['payload_json'] as String) as Map<String, dynamic>;
      for (final edge in [wake, null]) {
        row['payload_json'] = jsonEncode({...payload, 'data_edge_sec': edge});
        expect(hsMeasuredFromDay(row, today: today, now: kNow), isNull, reason: '$edge');
      }
    });

    test('steps wait for a row computed after the day ended', () {
      final noon = DateTime.parse('${ago(1)}T12:00:00').millisecondsSinceEpoch;
      expect(
          hsMeasuredFromDay(fakeDayRow(ago(1), computedAt: noon), today: today, now: kNow)!.toJson(),
          isNot(contains('steps')));
    });

    test('imported, skipped and half-derived rows are never sent', () {
      for (final flag in ['imported', 'skipped', 'partial']) {
        expect(hsMeasuredFromDay({...fakeDayRow(ago(1)), flag: 1}, today: today, now: kNow), isNull, reason: flag);
      }
    });
  });

  group('first link', () {
    late _Server server;
    late FakeDays days;

    setUp(() {
      server = _Server();
      // 50 earlier nights and today's.
      days = FakeDays([for (var i = 0; i <= 50; i++) fakeDayRow(ago(i))]);
    });

    Future<HsOverlayHost> link() async {
      final host = hostFor(server, MemoryTokens(), days: days);
      await host.load();
      await host.startLink();
      await host.confirm('123456');
      return host;
    }

    test('offers the earlier nights; only today goes before the answer', () async {
      final host = await link();
      expect(host.backfillNights, 34);
      expect(server.days, [today]);
    });

    test('Send: 35 days at most, and nothing twice', () async {
      final host = await link();
      await host.answerBackfill(send: true);
      expect(host.backfillNights, 0);
      expect(server.days.toSet(), {for (var i = 0; i < 35; i++) ago(i)});
      expect(server.measured, hasLength(35));
      await host.collect();
      expect(server.measured, hasLength(35));
    });

    test('Not now: earlier nights never go', () async {
      final host = await link();
      await host.answerBackfill(send: false);
      await host.collect();
      expect(host.backfillNights, 0);
      expect(server.days, [today]);
    });

    test('switch off then link again asks again and sends nothing by itself', () async {
      final host = await link();
      await host.answerBackfill(send: true);
      await host.switchOff();
      expect(host.backfillNights, 0);
      server.measured.clear();
      await host.startLink();
      await host.confirm('123456');
      expect(host.backfillNights, 34);
      expect(server.days, [today]);
    });

    test('the gate going off drops the offer and the backfill', () async {
      final host = await link();
      server.status = 404;
      await host.answerBackfill(send: true);
      server
        ..status = 200
        ..measured.clear();
      await host.collect();
      expect(host.backfillNights, 0);
      expect(server.days, isEmpty, reason: 'still off: nothing is queued');
    });
  });

  test('approximate nights fill only days Edge scored no night, once', () async {
    final server = _Server();
    final queue = HsUploadQueue(transport: server, token: () => 'tok', onUnauthorized: () async {});
    // ago(4) gives the offer something to count: approximate nights are not.
    final days = FakeDays([fakeDayRow(today), fakeDayRow(ago(1), night: false), fakeDayRow(ago(4))]);
    HsMeasured approx(String day) => HsMeasured(
        day: day, source: 'strap', computedAt: DateTime.utc(2026, 11, 24), coveragePct: 70, rhr: 55);
    final collector = HsCollector(
        days: days,
        now: () => kNow,
        approx: (day) async => day == today || day == ago(1) || day == ago(3) ? approx(day) : null);
    await collector.begin();
    await collector.answer(send: true);
    await collector.collect(queue);
    await queue.flush();
    await collector.collect(queue);
    await queue.flush();
    final filled = [for (final m in server.measured) if (m['coverage_pct'] == 70) m];
    // ago(3) has no Edge row at all; today Edge scored, so Edge wins.
    expect(filled.map((m) => m['day']), unorderedEquals([ago(1), ago(3)]));
    expect(filled.firstWhere((m) => m['day'] == ago(1))['steps'], 9000);
  });

  test('an approximate night never stands in for a night still settling', () async {
    final server = _Server();
    final queue = HsUploadQueue(transport: server, token: () => 'tok', onUnauthorized: () async {});
    final row = fakeDayRow(today);
    final payload = jsonDecode(row['payload_json'] as String) as Map<String, dynamic>;
    row['payload_json'] = jsonEncode({...payload, 'data_edge_sec': null});
    final collector = HsCollector(
        days: FakeDays([row]),
        now: () => kNow,
        approx: (day) async => day == today
            ? HsMeasured(day: day, source: 'strap', computedAt: kNow, coveragePct: 70)
            : null);
    await collector.begin();
    await collector.collect(queue);
    expect(queue.length, 0);
  });

  test('a 404 empties the queue even if saving the gate-off fails', () async {
    final server = _Server()..status = 404;
    final queue = HsUploadQueue(
        transport: server,
        token: () => 'tok',
        onUnauthorized: () async {},
        onGateOff: () async => throw const FileSystemException('disk full'));
    await queue.addMeasured(hsMeasuredFromDay(fakeDayRow(today), today: today, now: kNow)!);
    await queue.flush();
    expect(queue.length, 0);
  });

  test('approximate nights are not counted in the offer', () async {
    final collector = HsCollector(
        days: FakeDays([]),
        now: () => kNow,
        approx: (day) async =>
            HsMeasured(day: day, source: 'strap', computedAt: kNow, coveragePct: 70));
    await collector.begin();
    expect(collector.offer, 0);
  });

  test('a permanent error drops that item instead of blocking the queue', () async {
    final server = _Server()..status = 413;
    final queue = HsUploadQueue(transport: server, token: () => 'tok', onUnauthorized: () async {});
    final days = FakeDays([fakeDayRow(today), fakeDayRow(ago(1))]);
    final collector = HsCollector(days: days, now: () => kNow);
    await collector.begin();
    await collector.answer(send: true);
    await collector.collect(queue);
    await queue.flush();
    expect(server.measured, hasLength(2));
    expect(queue.length, 0);
  });

  test('a re-send after a lost ledger carries the same computed_at', () async {
    final server = _Server();
    final days = FakeDays([fakeDayRow(today, computedAt: 123456789)]);
    for (var i = 0; i < 2; i++) {
      final queue = HsUploadQueue(transport: server, token: () => 'tok', onUnauthorized: () async {});
      await HsCollector(days: days, now: () => kNow).collect(queue);
      await queue.flush();
    }
    expect(server.measured, hasLength(2));
    expect(server.measured[0], server.measured[1]);
  });

  test('reads a row written by Edge\'s own day writer', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'hs_collector_test.db';
    final path = p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName);
    await databaseFactory.deleteDatabase(path);
    addTearDown(() async {
      await LocalDb.close();
      if (File(path).existsSync()) await databaseFactory.deleteDatabase(path);
    });
    final fake = fakeDayRow(ago(1));
    await LocalDb.putDayResult(
      dayId: ago(1),
      algoVersion: 1,
      payloadJson: fake['payload_json'] as String,
      windowJson: '{}',
      rhr: 57.4,
      rmssd: 44.5,
    );
    const source = HsLocalDays();
    expect((await source.recent(35)).single['day_id'], ago(1));
    final row = (await source.day(ago(1)))!;
    final j = hsMeasuredFromDay(row, today: today, now: kNow)!.toJson();
    expect(j['coverage_pct'], 91.0);
    expect(j['sleep_min'], 431);
    expect(j['rhr'], 57);
    expect(j['steps'], 9000);
  });
}
