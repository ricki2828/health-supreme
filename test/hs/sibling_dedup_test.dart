// Run and Gym tell HS what they recorded. A detection that touches it is not
// asked about, an accepted one is hidden (never deleted), a typed one only asks.
// Synthetic sessions only. Run with --dart-define=HS_CLOUD_FEATURES=true (CI's
// mode): the gate is then null until a test sets it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/hs/detection_gate.dart';
import 'package:openstrap_edge/hs/sibling_index.dart';
import 'package:openstrap_edge/hs/strap_copy.dart';
import 'package:openstrap_edge/hs/sibling_sync.dart';
import 'package:openstrap_edge/hs/activity_changed.dart';
import 'package:openstrap_edge/hs/timeline.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:openstrap_edge/hs/sibling_reconcile.dart';
import 'package:openstrap_edge/hs/sibling_signal.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _NoToken implements HsTokenStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String token) async {}
  @override
  Future<void> delete() async {}
}

void main() {
  late Database db;
  late ActivityStore store;
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  // A run that ended two hours ago, and the bout the band saw around it.
  final run = (start: now - 9000, end: now - 5400);

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  Future<void> wipe() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalDb.dbName = 'hs_sibling_dedup_test.db';
    await wipe();
    db = await LocalDb.instance;
    await db.update('activity_review_meta', {'activated_at': now - 86400});
    store = ActivityStore(db);
    ActivityStore.gate = HsStoredGate(tokens: _NoToken());
  });
  tearDown(() async {
    ActivityStore.gate = null;
    await wipe();
  });

  Future<void> signal(String event, {String app = 'run', String id = 'run-0001-abcd', int? start, int? end, int? sent}) async {
    final s = hsParseSiblingSignal({
      'v': 1,
      'app': app,
      'id': id,
      'event': event,
      'kind': app,
      'start_ts': start ?? run.start,
      if (event != 'start' && (end ?? run.end) > 0) 'end_ts': end ?? run.end,
      'sent_at': sent ?? now,
    });
    expect(s, isNotNull, reason: event);
    await hsApplySiblingSignal(db, s!);
  }

  Future<ActivitySuggestion> detect(HsSpan s) async => (await store.reconcile(ActivityKind.workout, [
        {'start': s.start, 'end': s.end, 'duration_min': (s.end - s.start) ~/ 60, 'sport': 'other'},
      ]))
          .single;

  Future<void> accepted(String id, HsSpan s, {String source = 'manual'}) => LocalDb.putSession({
        'id': id,
        'start_ts': s.start,
        'end_ts': s.end,
        'type': 'running',
        'status': 'done',
        'source': source,
        'created_at': now,
        'strain': 8.0,
        'duration_min': (s.end - s.start) ~/ 60,
      });

  Future<Object?> hiddenBy(String id) async =>
      (await db.query('sessions', columns: ['superseded_by'], where: 'id = ?', whereArgs: [id])).single['superseded_by'];

  group('the rule', () {
    test('overlap, or within five minutes either side, touches', () {
      final w = [(start: 1000, end: 2000)];
      expect(hsTouchesSibling(1500, 1600, w), isTrue);
      expect(hsTouchesSibling(2200, 3000, w), isTrue, reason: 'starts 3 min after the end');
      expect(hsTouchesSibling(100, 800, w), isTrue, reason: 'ends 3 min before the start');
      expect(hsTouchesSibling(2301, 3000, w), isFalse);
      expect(hsTouchesSibling(100, 699, w), isFalse);
      // A short slice of a long bout: the old half-the-bout rule said no.
      expect(hsTouchesSibling(0, 7200, w), isTrue);
    });
    test('saved workouts need a real overlap to be a copy', () {
      final w = [(start: 1000, end: 2000)];
      expect(hsOverlapsSibling(2000, 3000, w), isFalse);
      expect(hsOverlapsSibling(1999, 3000, w), isTrue);
    });
  });

  group('the signal contract', () {
    final fixture = jsonDecode(File('test/fixtures/sibling_signal_v1.json').readAsStringSync()) as Map;
    for (final c in fixture['cases'] as List) {
      test('${c['name']}', () {
        expect(hsParseSiblingSignal((c['extras'] as Map).cast<String, Object?>()) != null, c['valid']);
      });
    }
    test('an id with a slash, an unknown event and a non-number are refused', () {
      final base = {'v': 1, 'app': 'run', 'id': 'run-0001-abcd', 'event': 'start', 'kind': 'run', 'start_ts': 5, 'sent_at': 5};
      expect(hsParseSiblingSignal(base), isNotNull);
      expect(hsParseSiblingSignal({...base, 'id': 'a/../b-0001'}), isNull);
      expect(hsParseSiblingSignal({...base, 'id': 'short'}), isNull);
      expect(hsParseSiblingSignal({...base, 'event': 'pause'}), isNull);
      expect(hsParseSiblingSignal({...base, 'start_ts': '5'}), isNull);
      expect(hsParseSiblingSignal({...base, 'start': 5, 'start_ts': null}), isNull);
      // A start never carries an end.
      expect(hsParseSiblingSignal({...base, 'end_ts': 9}), isNull);
    });
  });

  group('Gym undo and discard', () {
    Future<Map<String, Object?>> row(String id) async =>
        (await db.query('sibling_session', where: 'id = ?', whereArgs: [id])).single;

    test('undo-delete resends end (or edit) for a deleted id and revives it', () async {
      await signal('end', app: 'gym', id: 'gym-0001-abcd', sent: 10);
      await signal('delete', app: 'gym', id: 'gym-0001-abcd', sent: 20);
      expect((await row('gym-0001-abcd'))['deleted'], 1);
      await signal('end', app: 'gym', id: 'gym-0001-abcd', sent: 30);
      expect((await row('gym-0001-abcd'))['deleted'], 0);
      await signal('delete', app: 'gym', id: 'gym-0001-abcd', sent: 40);
      await signal('edit', app: 'gym', id: 'gym-0001-abcd', sent: 50);
      expect((await row('gym-0001-abcd'))['deleted'], 0);
      expect((await row('gym-0001-abcd'))['end_ts'], run.end);
      // ...and a late copy of the old delete does not kill it again.
      await signal('delete', app: 'gym', id: 'gym-0001-abcd', sent: 40);
      expect((await row('gym-0001-abcd'))['deleted'], 0);
    });

    test('delete closes a session that is still open and has no end_ts', () async {
      await signal('start', app: 'gym', id: 'gym-0002-abcd', start: now - 600, sent: now - 590);
      expect((await row('gym-0002-abcd'))['open'], 1);
      final d = hsParseSiblingSignal({
        'v': 1, 'app': 'gym', 'id': 'gym-0002-abcd', 'event': 'delete', 'kind': 'gym',
        'start_ts': now - 600, 'sent_at': now - 100,
      });
      expect(d, isNotNull, reason: 'a discard has no end');
      await hsApplySiblingSignal(db, d!);
      final r = await row('gym-0002-abcd');
      expect([r['deleted'], r['open'], r['end_ts']], [1, 0, null]);
      expect(await HsSiblingIndex.local(db, nowSec: now), isEmpty, reason: 'no longer suppresses detection');
    });
  });

  group('plausible reports only', () {
    Map<String, Object?> m({int? start, int? end, int? sent}) => {
          'v': 1, 'app': 'run', 'id': 'run-0009-abcd', 'event': end == null ? 'start' : 'end', 'kind': 'run',
          'start_ts': start ?? now - 100, 'end_ts': ?end, 'sent_at': sent ?? now - 90,
        };
    test('the future, and a window over a day long, are refused', () {
      expect(hsParseSiblingSignal(m(), nowSec: now), isNotNull);
      expect(hsParseSiblingSignal(m(start: now + 3600), nowSec: now), isNull);
      expect(hsParseSiblingSignal(m(sent: now + 3600), nowSec: now), isNull);
      expect(hsParseSiblingSignal(m(start: now - 200000, end: now - 100), nowSec: now), isNull);
      expect(hsParseSiblingSignal(m(start: now - 3000, end: now - 100), nowSec: now), isNotNull);
    });
  });

  group('the sibling_session table', () {
    test('start opens, end closes, edit moves, delete is kept as a tombstone', () async {
      await signal('start', sent: 10);
      var rows = await db.query('sibling_session');
      expect(rows.single['open'], 1);
      expect(rows.single['end_ts'], isNull);
      await signal('end', sent: 20);
      rows = await db.query('sibling_session');
      expect(rows.single['open'], 0);
      expect(rows.single['end_ts'], run.end);
      await signal('edit', end: run.end + 60, sent: 30);
      expect((await db.query('sibling_session')).single['end_ts'], run.end + 60);
      await signal('delete', sent: 40);
      rows = await db.query('sibling_session');
      expect(rows.single['deleted'], 1);
      // A late end cannot bring it back.
      await signal('end', sent: 35);
      expect((await db.query('sibling_session')).single['deleted'], 1);
    });

    test('a replayed start does not reopen a finished session', () async {
      await signal('start', sent: 10);
      await signal('end', sent: 10);
      await signal('start', sent: 10);
      expect((await db.query('sibling_session')).single['open'], 0);
    });

    test('Run and Gym ids do not collide', () async {
      await signal('start', sent: 10);
      await signal('start', app: 'gym', sent: 10);
      expect(await db.query('sibling_session'), hasLength(2));
    });
  });

  group('what the gate knows', () {
    test('a local signal is known with no link, no server and no import', () async {
      expect(await ActivityStore.gate!.known(db), isNull);
      await signal('end', sent: 10);
      expect(await ActivityStore.gate!.known(db), [(start: run.start, end: run.end)]);
    });

    test('an open session counts up to now, and a deleted one not at all', () async {
      await db.insert('sibling_session', {
        'id': 'run-open-0001', 'app': 'run', 'kind': 'run', 'start_ts': now - 600, 'open': 1, 'deleted': 0,
        'sent_at': now, 'source': 'signal',
      });
      final known = (await ActivityStore.gate!.known(db))!.single;
      expect(known.start, now - 600);
      expect(known.end, greaterThanOrEqualTo(now));
      await signal('delete', id: 'run-open-0001', start: now - 600, end: now, sent: now + 1);
      expect(await ActivityStore.gate!.known(db), isNull);
    });

    test('an open session older than twelve hours stops suppressing', () async {
      await db.insert('sibling_session', {
        'id': 'run-open-0002', 'app': 'run', 'kind': 'run', 'start_ts': now - 13 * 3600, 'open': 1, 'deleted': 0,
        'sent_at': now, 'source': 'signal',
      });
      expect(await ActivityStore.gate!.known(db), isNull);
    });
  });

  group('a detection near a sibling session', () {
    test('overlapping: retired, and a re-detection of the same time stays retired', () async {
      await signal('end', sent: 10);
      final bout = await detect((start: run.start + 60, end: run.end - 60));
      expect(await store.pending(), isEmpty);
      expect((await store.get(bout.id))!.status, ActivityReviewStatus.superseded);
      // The band sees the stretch again, grown, and again, twice.
      for (var i = 0; i < 2; i++) {
        final again = await store.reconcile(ActivityKind.workout, [
          {'start': run.start + 60, 'end': run.end + 120 * (i + 1), 'duration_min': 55, 'sport': 'other'},
        ]);
        expect(again, isEmpty, reason: 'nothing new to ask about');
        expect(await store.pending(), isEmpty);
      }
      expect(await db.query('activity_suggestions', where: "status = 'pending'"), isEmpty);
    });

    test('three minutes after the end is still the run (warm-down)', () async {
      await signal('end', sent: 10);
      await detect((start: run.end + 180, end: run.end + 1500));
      expect(await store.pending(), isEmpty);
    });

    test('a bout that only overlaps the last minutes of a long one is not asked about', () async {
      await signal('end', sent: 10);
      await detect((start: run.start - 7000, end: run.start + 240));
      expect(await store.pending(), isEmpty);
    });

    test('six minutes after the end is a separate bout', () async {
      await signal('end', sent: 10);
      await detect((start: run.end + 360, end: run.end + 2200));
      expect(await store.pending(), hasLength(1));
    });

    test('a bout during a session still running is held back', () async {
      await db.insert('sibling_session', {
        'id': 'run-open-0003', 'app': 'run', 'kind': 'run', 'start_ts': now - 1800, 'open': 1, 'deleted': 0,
        'sent_at': now, 'source': 'signal',
      });
      await detect((start: now - 1700, end: now - 100));
      expect(await store.pending(nowTs: now + 7200), isEmpty);
    });

    test('with no sibling session nothing changes: the bout is asked about', () async {
      await detect(run);
      expect(await store.pending(nowTs: now + 7200), hasLength(1));
    });
  });

  group('reconcileSiblings', () {
    test('an accepted detection is hidden, not deleted, and the heart rate stays', () async {
      await accepted('suggestion:a1', (start: run.start + 30, end: run.end - 30));
      await db.insert('decoded_onehz', {'device_id': '', 'ts_ms': (run.start + 100) * 1000, 'rec_ts': run.start + 100, 'hr': 150, 'counter': 1});
      await signal('end', sent: 10);
      expect((await LocalDb.sessionsInRange(run.start - 99, run.end)), hasLength(1), reason: 'before: both would be counted');
      final r = await hsReconcileSiblings(db);
      expect(r.hidden, 1);
      expect(await hiddenBy('suggestion:a1'), 'run:run-0001-abcd');
      expect(await LocalDb.sessionsInRange(run.start - 99, run.end), isEmpty);
      expect(await LocalDb.sessionsInRange(run.start - 99, run.end, includeSuperseded: true), hasLength(1));
      expect(await LocalDb.finishedSessionCount(), 0);
      expect(await db.query('v_sessions'), isEmpty);
      expect(await db.query('decoded_onehz'), hasLength(1));
      // Again: nothing more to do.
      expect((await hsReconcileSiblings(db)).hidden, 0);
    });

    test('a workout the person logged is never hidden, only asked about', () async {
      await accepted('manual:m1', (start: run.start, end: run.end));
      await accepted('live-0001', (start: run.start, end: run.end));
      await signal('end', sent: 10);
      final r = await hsReconcileSiblings(db);
      expect(r.hidden, 0);
      expect(r.askManual, unorderedEquals(['manual:m1', 'live-0001']));
      expect(await LocalDb.sessionsInRange(run.start - 99, run.end), hasLength(2));
    });

    test('a workout next to the run but not over it is left alone', () async {
      await accepted('suggestion:next', (start: run.end + 60, end: run.end + 1800));
      await signal('end', sent: 10);
      expect((await hsReconcileSiblings(db)).hidden, 0);
    });

    test('keep both survives the next pass', () async {
      await accepted('suggestion:a2', run);
      await signal('end', sent: 10);
      await hsReconcileSiblings(db);
      expect(await hiddenBy('suggestion:a2'), isNotNull);
      expect(await hsKeepSessionBoth(db, 'suggestion:a2'), isTrue);
      expect(await LocalDb.sessionsInRange(run.start - 99, run.end), hasLength(1));
      expect((await hsReconcileSiblings(db)).hidden, 0);
      expect(await hiddenBy('suggestion:a2'), '');
    });

    test('deleting the run in Run brings the workout back', () async {
      await accepted('suggestion:a3', run);
      await signal('end', sent: 10);
      await hsReconcileSiblings(db);
      await signal('delete', sent: 20);
      expect((await hsReconcileSiblings(db)).restored, 1);
      expect(await LocalDb.sessionsInRange(run.start - 99, run.end), hasLength(1));
    });

    test('a hide for a server run is not lifted when the cache moves on', () async {
      await accepted('suggestion:a4', run);
      final srv = <HsRecorded>[(start: run.start, end: run.end, app: 'run', strain: 5.0, estimated: true)];
      await hsReconcileSiblings(db, serverRuns: srv);
      expect(await hiddenBy('suggestion:a4'), 'srv:run:${run.start}');
      expect((await hsReconcileSiblings(db)).restored, 0);
      expect(await LocalDb.sessionsInRange(run.start - 99, run.end), isEmpty);
    });

    test('a pending detection near a Health Connect run is retired', () async {
      await LocalDb.putImportedWorkouts([
        {'uuid': 'u1', 'start_ts': run.start, 'end_ts': run.end, 'kind': 'x', 'source': 'app.gymsupreme'},
      ]);
      final bout = await detect((start: run.start + 100, end: run.end + 100));
      // reconcile() does not look at the gate; the pass does.
      expect((await hsReconcileSiblings(db)).suggestions, 1);
      expect((await store.get(bout.id))!.status, ActivityReviewStatus.superseded);
    });
  });

  group('draining the native queue', () {
    const ch = MethodChannel('openstrap/sibling_signals');
    late List<Map<String, Object?>> queue;
    int? acked;
    setUp(() {
      queue = [];
      acked = null;
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
        if (call.method == 'peek') return queue;
        if (call.method == 'ack') {
          acked = (call.arguments as Map)['seq'] as int;
          queue.removeWhere((e) => (e['seq'] as int) <= acked!);
          return null;
        }
        return null;
      });
    });
    tearDown(() => TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null));

    String line(String event, {String id = 'run-0001-abcd', int sent = 100, bool end = true}) => jsonEncode({
          'v': 1, 'app': 'run', 'id': id, 'event': event, 'kind': 'run', 'start_ts': run.start,
          if (end) 'end_ts': run.end, 'sent_at': sent,
        });

    test('writes the windows, then acks what it stored', () async {
      queue = [
        {'seq': 5, 'json': line('start', end: false, sent: 90)},
        {'seq': 6, 'json': line('end')},
      ];
      expect(await hsDrainSiblingSignals(db), 2);
      expect(acked, 6);
      expect(queue, isEmpty);
      expect((await db.query('sibling_session')).single['end_ts'], run.end);
    });

    test('a bad line, a stale one and a tampered one are dropped, the good one lands', () async {
      queue = [
        {'seq': 1, 'json': 'not json'},
        {'seq': 2, 'json': jsonEncode({'v': 1, 'app': 'run', 'id': '../x', 'event': 'start', 'kind': 'run', 'start_ts': 5, 'sent_at': 5})},
        {'seq': 3, 'json': line('end', sent: 200)},
        {'seq': 4, 'json': line('end', sent: 100)},
      ];
      expect(await hsDrainSiblingSignals(db), 1);
      expect(acked, 4, reason: 'nothing is retried for ever');
      expect((await db.query('sibling_session')).single['sent_at'], 200);
    });

    test('replaying the same queue changes nothing', () async {
      queue = [{'seq': 1, 'json': line('end')}];
      await hsDrainSiblingSignals(db);
      queue = [{'seq': 1, 'json': line('end')}];
      expect(await hsDrainSiblingSignals(db), 0);
      expect(await db.query('sibling_session'), hasLength(1));
    });

    test('no queue (not Android) is no signals, not an error', () async {
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
      expect(await hsDrainSiblingSignals(db), 0);
    });

    test('a bout derived while HS was closed is not asked about: the gate drains first', () async {
      queue = [{'seq': 1, 'json': line('end')}];
      // Nothing was drained by the foreground: the band sync asks the gate.
      final bout = await detect((start: run.start + 60, end: run.end + 60));
      expect(await store.toAnnounce([bout]), isEmpty);
      expect(acked, 1);
    });

    test('a failed database write keeps that line, and the ones after it, queued', () async {
      queue = [
        {'seq': 1, 'json': line('end', id: 'run-0001-abcd')},
        {'seq': 2, 'json': line('end', id: 'run-0002-abcd')},
      ];
      await db.execute('DROP TABLE sibling_session');
      expect(await hsDrainSiblingSignals(db), 0);
      expect(acked, isNull, reason: 'nothing was stored, so nothing is forgotten');
      expect(queue, hasLength(2));
    });

    test('a pass after a report hides the copy and tells the pages', () async {
      await accepted('suggestion:d1', run);
      queue = [{'seq': 1, 'json': line('end')}];
      await hsDrainSiblingSignals(db);
      final r = await store.reconcileSiblings();
      expect(r.hidden, 1);
    });
  });

  group('review fixes', () {
    test('with two windows over a session the hide key is the earlier one, every time', () async {
      await signal('end', id: 'run-zzzz-abcd', sent: 10);
      await signal('end', id: 'run-aaaa-abcd', start: run.start - 200, end: run.end - 100, sent: 10);
      await accepted('suggestion:two', run);
      await hsReconcileSiblings(db);
      expect(await hiddenBy('suggestion:two'), 'run:run-aaaa-abcd');
    });

    test('Keep both on a typed workout (HsManualCard) is remembered: it is not asked about again', () async {
      await signal('end', sent: 10);
      await accepted('manual:typed', run);
      expect((await hsReconcileSiblings(db)).askManual, ['manual:typed']);
      await hsShowHidden('manual:typed');
      expect(await hiddenBy('manual:typed'), '');
      expect((await hsReconcileSiblings(db)).askManual, isEmpty);
    });

    test('Keep both on a double that is still visible (HsDoubleCard) stops a later hide', () async {
      await accepted('suggestion:vis', run);
      await hsShowHidden('suggestion:vis');
      await signal('end', sent: 10);
      await hsReconcileSiblings(db);
      expect(await hiddenBy('suggestion:vis'), '');
    });

    test('a package that only starts with the prefix is not a sibling', () async {
      expect(hsPackageUnder('app.runsolo.dogfood', 'app.runsolo'), isTrue);
      expect(hsPackageUnder('app.runsolo2', 'app.runsolo'), isFalse);
      expect(hsSiblingPackage('app.gymsupreme'), isTrue);
      expect(hsSiblingPackage('app.gymsupremeevil'), isFalse);
    });

    test('concurrent drains apply each line once and ack in order', () async {
      const ch = MethodChannel('openstrap/sibling_signals');
      final queue = [
        {'seq': 1, 'json': jsonEncode({'v': 1, 'app': 'run', 'id': 'run-0001-abcd', 'event': 'end', 'kind': 'run', 'start_ts': run.start, 'end_ts': run.end, 'sent_at': now - 100})},
      ];
      final acks = <int>[];
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
        if (call.method == 'peek') return [...queue];
        if (call.method == 'ack') {
          final n = (call.arguments as Map)['seq'] as int;
          acks.add(n);
          queue.removeWhere((e) => (e['seq'] as int) <= n);
        }
        return null;
      });
      addTearDown(() => TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null));
      final r = await Future.wait([hsDrainSiblingSignals(db), hsDrainSiblingSignals(db), hsDrainSiblingSignals(db)]);
      expect(r.fold<int>(0, (a, b) => a + b), 1, reason: 'one change, however many callers');
      expect(acks, [1]);
    });
  });

  group('full-diff review', () {
    test('the phone\'s own report is the hide key, even with an earlier Health Connect copy', () async {
      await signal('end', sent: 10);
      await LocalDb.putImportedWorkouts([
        {'uuid': 'hc-first', 'start_ts': run.start - 5, 'end_ts': run.end, 'kind': 'x', 'source': 'app.runsupreme'},
      ]);
      await accepted('suggestion:w', run);
      await hsReconcileSiblings(db);
      expect(await hiddenBy('suggestion:w'), 'run:run-0001-abcd');
    });

    test('deleting the report lifts the hide and a lingering Health Connect copy does not re-hide it', () async {
      await signal('end', sent: 10);
      await LocalDb.putImportedWorkouts([
        {'uuid': 'hc-stay', 'start_ts': run.start, 'end_ts': run.end, 'kind': 'x', 'source': 'app.runsupreme'},
      ]);
      await accepted('suggestion:w', run);
      await hsReconcileSiblings(db);
      await signal('delete', sent: 20);
      final r = await hsReconcileSiblings(db);
      expect(await hiddenBy('suggestion:w'), isNull);
      expect(r.restored, 1);
      expect((await hsReconcileSiblings(db)).hidden, 0);
    });

    test('a drained report tells the Activity pages even when it hid nothing', () async {
      const ch = MethodChannel('openstrap/sibling_signals');
      final queue = [
        {'seq': 1, 'json': jsonEncode({'v': 1, 'app': 'gym', 'id': 'gym-0001-abcd', 'event': 'end', 'kind': 'gym', 'start_ts': run.start, 'end_ts': run.end, 'sent_at': now - 100})},
      ];
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
        if (call.method == 'peek') return [...queue];
        if (call.method == 'ack') queue.clear();
        return null;
      });
      addTearDown(() => TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null));
      final before = hsActivityChanged.value;
      await HsSiblingSync.run();
      expect(hsActivityChanged.value, greaterThan(before));
    });

    test('an edit that moves the start more than a day before the end is refused; non-finite numbers are not a crash', () async {
      await signal('end', sent: 10);
      final far = hsParseSiblingSignal({
        'v': 1, 'app': 'run', 'id': 'run-0001-abcd', 'event': 'edit', 'kind': 'run',
        'start_ts': run.end - 90000, 'sent_at': now - 5,
      });
      expect(await hsApplySiblingSignal(db, far!), isFalse);
      expect(hsParseSiblingSignal({'v': 1, 'app': 'run', 'id': 'run-0001-abcd', 'event': 'start', 'kind': 'run', 'start_ts': double.nan, 'sent_at': 5}), isNull);
    });
  });

  group('deleted reports in every reader', () {
    Future<void> staleHc() => LocalDb.putImportedWorkouts([
          {'uuid': 'hc-old', 'start_ts': run.start, 'end_ts': run.end, 'kind': 'x', 'source': 'app.runsupreme'},
        ]);

    test('the gate and the index leave out a Health Connect copy of a deleted report', () async {
      await signal('end', sent: 10);
      await staleHc();
      expect(await HsSiblingIndex.imported(db), isEmpty, reason: 'the live local report stands for it');
      await signal('delete', sent: 20);
      expect(await HsSiblingIndex.imported(db), isEmpty);
      expect(await HsSiblingIndex.all(db), isEmpty);
      expect(await HsStoredGate(tokens: _NoToken()).known(db), isNull, reason: 'nothing known: nothing held');
      expect(await hsPhoneSiblingSessions(), isEmpty);
    });

    test('a deleted report no longer retires a pending bout; one with a live report still does', () async {
      await signal('end', sent: 10);
      await staleHc();
      await signal('delete', sent: 20);
      final bout = await detect((start: run.start + 60, end: run.end - 60));
      expect((await store.get(bout.id))!.status, ActivityReviewStatus.pending);
      expect(await store.toAnnounce([bout]), isNotEmpty);
    });

    test('a drain inside the gate hands the after-work to the sync', () async {
      const ch = MethodChannel('openstrap/sibling_signals');
      final queue = [
        {'seq': 1, 'json': jsonEncode({'v': 1, 'app': 'run', 'id': 'run-0001-abcd', 'event': 'end', 'kind': 'run', 'start_ts': run.start, 'end_ts': run.end, 'sent_at': now - 100})},
      ];
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
        if (call.method == 'peek') return [...queue];
        if (call.method == 'ack') queue.clear();
        return null;
      });
      var told = 0;
      HsStoredGate.onSignals = () => told++;
      addTearDown(() {
        HsStoredGate.onSignals = null;
        TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
      });
      await HsStoredGate(tokens: _NoToken()).known(db, wait: true);
      expect(told, 1);
    });
  });

  group('gemini round 3', () {
    test('a hide made under a Health Connect copy is lifted when the report is deleted', () async {
      await LocalDb.putImportedWorkouts([
        {'uuid': 'hc-first', 'start_ts': run.start, 'end_ts': run.end, 'kind': 'x', 'source': 'app.runsupreme'},
      ]);
      await accepted('suggestion:w', run);
      await hsReconcileSiblings(db);
      expect(await hiddenBy('suggestion:w'), 'hc:hc-first');
      // The cache moving on is not a delete: still hidden.
      await db.delete('imported_workout');
      await hsReconcileSiblings(db);
      expect(await hiddenBy('suggestion:w'), 'hc:hc-first');
      // The Run report arrives and is deleted; the copy comes back from Health Connect.
      await LocalDb.putImportedWorkouts([
        {'uuid': 'hc-first', 'start_ts': run.start, 'end_ts': run.end, 'kind': 'x', 'source': 'app.runsupreme'},
      ]);
      await signal('end', sent: 10);
      await signal('delete', sent: 20);
      expect((await hsReconcileSiblings(db)).restored, 1);
      expect(await hiddenBy('suggestion:w'), isNull);
      expect((await hsReconcileSiblings(db)).hidden, 0);
    });

    test('a corrected re-log over a deleted report is not shadowed by the old tombstone', () async {
      await signal('end', sent: 10);
      await signal('delete', sent: 20);
      expect(await HsSiblingIndex.tombstones(db), hasLength(1));
      await signal('end', id: 'run-0002-abcd', start: run.start + 60, end: run.end - 60, sent: 30);
      expect(await HsSiblingIndex.tombstones(db), isEmpty);
    });

    test('a delete cannot keep a span that no longer fits its start', () async {
      await signal('end', sent: 10);
      final d = hsParseSiblingSignal({
        'v': 1, 'app': 'run', 'id': 'run-0001-abcd', 'event': 'delete', 'kind': 'run',
        'start_ts': run.end + 100, 'sent_at': now - 50,
      });
      await hsApplySiblingSignal(db, d!);
      final r = (await db.query('sibling_session')).single;
      expect([r['deleted'], r['end_ts']], [1, null]);
    });

    test('Run and Gym that overlap by a second are both listed; the phone list says nothing is estimated', () async {
      await signal('end', sent: 10);
      await signal('end', app: 'gym', id: 'gym-0001-abcd', start: run.end - 1, end: run.end + 1800, sent: 10);
      final list = await hsPhoneSiblingSessions();
      expect(list.map((s) => s.from).toSet(), {HsFrom.run, HsFrom.gym});
      expect(list.any((s) => s.estimated), isFalse);
    });
  });

  group('review round 5', () {
    const ch = MethodChannel('openstrap/sibling_signals');
    String line() => jsonEncode({
          'v': 1, 'app': 'run', 'id': 'run-0001-abcd', 'event': 'end', 'kind': 'run',
          'start_ts': run.start, 'end_ts': run.end, 'sent_at': now - 100,
        });
    tearDown(() {
      ResetGate.resetForTest();
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
    });

    test('a reset while a drain is in flight: nothing from before it is written', () async {
      final peek = Completer<Object?>();
      final calls = <String>[];
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
        calls.add(call.method);
        if (call.method == 'peek') return peek.future;
        return null;
      });
      final drain = hsDrainSiblingSignals(db);
      await Future<void>.delayed(Duration.zero);
      ResetGate.enter();
      peek.complete([{'seq': 1, 'json': line()}]);
      expect(await drain, 0);
      expect(await db.query('sibling_session'), isEmpty);
      expect(calls, ['peek'], reason: 'no ack either: the queue is cleared by the reset');
      // And a drain that starts during the reset does not even look.
      calls.clear();
      expect(await hsDrainSiblingSignals(db), 0);
      expect(calls, isEmpty);
    });

    test('the strain push skips a pass a reset began or finished during', () async {
      var pushed = 0;
      Future<void> push() async => pushed++;
      var gen = ResetGate.generation;
      await HsSiblingSync.pushStrainIfCurrent(gen, push: push);
      expect(pushed, 1);
      ResetGate.enter();
      await HsSiblingSync.pushStrainIfCurrent(gen, push: push);
      expect(pushed, 1, reason: 'a reset is running');
      ResetGate.leave();
      await HsSiblingSync.pushStrainIfCurrent(gen, push: push);
      expect(pushed, 1, reason: 'a reset finished since this pass began');
      gen = ResetGate.generation;
      await HsSiblingSync.pushStrainIfCurrent(gen, push: push);
      expect(pushed, 2);
    });

    test('clearing the queue waits for a drain in flight', () async {
      final peek = Completer<Object?>();
      final order = <String>[];
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
        order.add(call.method);
        if (call.method == 'peek') return peek.future;
        return null;
      });
      final drain = hsDrainSiblingSignals(db);
      final clear = hsClearSiblingQueue();
      await Future<void>.delayed(Duration.zero);
      expect(order, ['peek'], reason: 'clear has not run ahead of the drain');
      peek.complete(const []);
      await drain;
      await clear;
      expect(order, ['peek', 'clear']);
    });

    test('an ack that never answers does not wedge later drains', () async {
      var peeks = 0;
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
        if (call.method == 'peek') {
          peeks++;
          return [{'seq': peeks, 'json': line()}];
        }
        if (call.method == 'ack') {
          await Completer<void>().future; // never
        }
        return null;
      });
      expect(await hsDrainSiblingSignals(db), 1);
      expect(await hsDrainSiblingSignals(db), 0, reason: 'the second drain ran, and found nothing new');
      expect(peeks, 2);
    });

    test('Run in both the report table and Health Connect is one entry on the Activity page; HC alone is listed', () async {
      await LocalDb.putImportedWorkouts([
        {'uuid': 'hc-a', 'start_ts': run.start + 30, 'end_ts': run.end + 30, 'kind': 'x', 'source': 'app.runsupreme'},
        {'uuid': 'hc-b', 'start_ts': run.start - 20000, 'end_ts': run.start - 18000, 'kind': 'x', 'source': 'app.gymsupreme'},
      ]);
      await signal('end', sent: 10);
      final list = await hsPhoneSiblingSessions();
      expect(list.map((s) => s.from).toSet(), {HsFrom.run, HsFrom.gym});
      expect(list, hasLength(2));
    });
  });

  group('review round 3', () {
    test('rewriting a session row keeps its hide and its keep-both', () async {
      await signal('end', sent: 10);
      await accepted('suggestion:h', run);
      await accepted('suggestion:k', run);
      await hsReconcileSiblings(db);
      await hsKeepSessionBoth(db, 'suggestion:k');
      for (final id in ['suggestion:h', 'suggestion:k']) {
        await LocalDb.putSession({
          'id': id, 'start_ts': run.start, 'end_ts': run.end, 'type': 'running',
          'status': 'done', 'source': 'manual', 'created_at': now, 'strain': 9.0,
        });
      }
      expect(await hiddenBy('suggestion:h'), 'run:run-0001-abcd');
      expect(await hiddenBy('suggestion:k'), '');
    });

    test('a pass is idempotent when a window moved: the lift and the re-hide happen together', () async {
      await signal('end', sent: 10);
      await accepted('suggestion:m', run);
      await hsReconcileSiblings(db);
      // The run is re-timed to another stretch and a second report covers the session.
      await signal('edit', start: run.start - 40000, end: run.start - 39000, sent: 20);
      await signal('end', id: 'run-0002-abcd', sent: 20);
      await hsReconcileSiblings(db);
      expect(await hiddenBy('suggestion:m'), 'run:run-0002-abcd');
      final again = await hsReconcileSiblings(db);
      expect([again.hidden, again.restored, again.suggestions], [0, 0, 0]);
    });

    test('same-second edit after an end lands; an edit that inverts the window does not', () async {
      await signal('end', sent: 10);
      await signal('edit', end: run.end + 120, sent: 10);
      expect((await db.query('sibling_session')).single['end_ts'], run.end + 120);
      final bad = hsParseSiblingSignal({
        'v': 1, 'app': 'run', 'id': 'run-0001-abcd', 'event': 'edit', 'kind': 'run',
        'start_ts': run.end + 500, 'sent_at': 30,
      });
      expect(await hsApplySiblingSignal(db, bad!), isFalse);
      expect((await db.query('sibling_session')).single['start_ts'], run.start);
    });

    test('a day export carries the reports, and deleting the day removes them', () async {
      await signal('end', sent: 10);
      final day = DateTime.fromMillisecondsSinceEpoch(run.start * 1000).toUtc();
      expect(await db.query('sibling_session'), hasLength(1));
      await LocalDb.deleteDays({
        '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
        '${DateTime.fromMillisecondsSinceEpoch(run.start * 1000).year}-'
            '${DateTime.fromMillisecondsSinceEpoch(run.start * 1000).month.toString().padLeft(2, '0')}-'
            '${DateTime.fromMillisecondsSinceEpoch(run.start * 1000).day.toString().padLeft(2, '0')}',
      });
      expect(await db.query('sibling_session'), isEmpty);
    });

    test('on a restore, a delete beats a live report with the same stamp', () async {
      await signal('end', sent: 10);
      final dir = await databaseFactory.getDatabasesPath();
      final path = p.join(dir, 'hs_sibling_tie.db');
      if (File(path).existsSync()) File(path).deleteSync();
      await signal('delete', sent: 10);
      await db.execute("VACUUM INTO '$path'");
      await db.update('sibling_session', {'deleted': 0});
      await LocalDb.importFromDbFile(path);
      expect((await (await LocalDb.instance).query('sibling_session')).single['deleted'], 1);
      File(path).deleteSync();
    });
  });

  group('backup and restore', () {
    test('windows and hides survive a real export and restore; a newer local delete beats an older backup', () async {
      await signal('end', sent: 10);
      await signal('end', id: 'gym-0001-abcd', app: 'gym', start: run.start - 20000, end: run.start - 17000, sent: 10);
      await accepted('suggestion:hid', run);
      await accepted('suggestion:kept', run);
      await hsReconcileSiblings(db);
      await hsKeepSessionBoth(db, 'suggestion:kept');
      expect(await hiddenBy('suggestion:hid'), 'run:run-0001-abcd');
      final dir = await databaseFactory.getDatabasesPath();
      final path = p.join(dir, 'hs_sibling_backup.db');
      if (File(path).existsSync()) File(path).deleteSync();
      await db.execute("VACUUM INTO '$path'");

      // Lose everything, then a newer local fact: the gym report was deleted.
      await db.delete('sessions');
      await db.delete('sibling_session');
      await signal('end', id: 'gym-0001-abcd', app: 'gym', start: run.start - 20000, end: run.start - 17000, sent: 50);
      await signal('delete', id: 'gym-0001-abcd', app: 'gym', start: run.start - 20000, end: run.start - 17000, sent: 60);

      await LocalDb.importFromDbFile(path);
      final back = await LocalDb.instance;
      final windows = {
        for (final r in await back.query('sibling_session')) r['id']: r['deleted'],
      };
      expect(windows['run-0001-abcd'], 0, reason: 'the report came back');
      expect(windows['gym-0001-abcd'], 1, reason: 'the older backup does not undo a newer delete');
      expect(await hiddenBy('suggestion:hid'), 'run:run-0001-abcd');
      expect(await hiddenBy('suggestion:kept'), '');
      File(path).deleteSync();
    });
  });

  group('gemini round 4', () {
    Future<void> hc(String uuid, int a, int b) => LocalDb.putImportedWorkouts([
          {'uuid': uuid, 'start_ts': a, 'end_ts': b, 'kind': 'x', 'source': 'app.runsupreme'},
        ]);

    test('a shortened local report supersedes the stale server and Health Connect copies', () async {
      await signal('end', sent: 10, end: run.end - 600);
      await hc('hc-long', run.start, run.end);
      final server = [(start: run.start, end: run.end, app: 'run', strain: null, estimated: false)];
      final all = await HsSiblingIndex.all(db, serverRuns: server);
      expect(all.map((w) => w.source), ['signal']);
      expect(await HsSiblingIndex.withoutDeleted(db, server), isEmpty);
      // The other app's copy over the same time is not covered by a Run report.
      final gym = [(start: run.start, end: run.end, app: 'gym', strain: null, estimated: false)];
      expect(await HsSiblingIndex.withoutDeleted(db, gym), hasLength(1));
    });

    test('a server row with the same bounds as the local report keeps its figures', () async {
      await signal('end', sent: 10);
      final srv = (start: run.start, end: run.end, app: 'run', strain: 11.5, estimated: true);
      final kept = await HsSiblingIndex.withoutDeleted(db, [srv]);
      expect(kept, [srv]);
      final row = HsSession(
        start: DateTime.fromMillisecondsSinceEpoch(run.start * 1000),
        end: DateTime.fromMillisecondsSinceEpoch(run.end * 1000),
        kind: 'run',
        from: HsFrom.run,
        strain: 11.5,
      );
      expect(await hsDropSiblingCopies([row]), [row]);
      // Re-logged with other bounds: the stale copy goes.
      await signal('end', sent: 20, end: run.end - 600);
      expect(await HsSiblingIndex.withoutDeleted(db, [srv]), isEmpty);
    });

    test('a hide on a server window that is still live but trimmed away lifts', () async {
      final srv = (start: run.start, end: run.end, app: 'run', strain: null, estimated: false);
      await accepted('suggestion:t', (start: run.start + 60, end: run.end - 60), source: 'strap');
      await db.update('sessions', {'superseded_by': 'srv:run:${run.start}'}, where: 'id = ?', whereArgs: ['suggestion:t']);
      // Same key, window now ends before the session starts.
      final trimmed = (start: run.start, end: run.start + 30, app: 'run', strain: null, estimated: false);
      await hsReconcileSiblings(db, serverRuns: [srv]);
      expect(await hiddenBy('suggestion:t'), 'srv:run:${run.start}', reason: 'still overlapping');
      await hsReconcileSiblings(db, serverRuns: [trimmed]);
      expect(await hiddenBy('suggestion:t'), isNull);
    });

    test('a zero-length Health Connect row is not a window', () async {
      await hc('hc-bad', run.start, run.start);
      expect(await HsSiblingIndex.imported(db), isEmpty);
    });

    test('a legacy Keep both choice is backfilled before the first reconcile', () async {
      await signal('end', sent: 10);
      await accepted('suggestion:legacy', (start: run.start + 60, end: run.end - 60), source: 'strap');
      SharedPreferences.setMockInitialValues({kHsKeptPref: ['suggestion:legacy']});
      await store.reconcileSiblings();
      expect(await hiddenBy('suggestion:legacy'), '');
    });

    test('a private typed workout is never hidden', () async {
      await signal('end', sent: 10);
      await accepted('manual:priv', (start: run.start + 60, end: run.end - 60));
      await db.update('sessions', {'private': 1}, where: 'id = ?', whereArgs: ['manual:priv']);
      await store.reconcileSiblings();
      expect(await hiddenBy('manual:priv'), isNull);
    });

    test('the Activity list drops a server row a deleted report replaced', () async {
      await signal('end', sent: 10);
      await signal('delete', sent: 20);
      final row = HsSession(
        start: DateTime.fromMillisecondsSinceEpoch(run.start * 1000),
        end: DateTime.fromMillisecondsSinceEpoch(run.end * 1000),
        kind: 'run',
        from: HsFrom.run,
      );
      expect(await hsDropSiblingCopies([row]), isEmpty);
    });

    test('an overlapping pair of listed rows counts once toward a watch row', () {
      final a = DateTime(2026, 12, 18, 9);
      HsSession s(int m0, int m1, HsFrom f) =>
          HsSession(start: a.add(Duration(minutes: m0)), end: a.add(Duration(minutes: m1)), kind: 'run', from: f);
      // Two 40-minute entries over the same 40 minutes of a 100-minute watch row:
      // 40, not 80, is covered, so the watch row stays.
      final out = hsMergeTimeline(
        server: [s(0, 40, HsFrom.run)],
        pending: const [],
        strap: const [],
        kept: [s(0, 40, HsFrom.strap)],
        watch: [s(0, 100, HsFrom.watch)],
      );
      expect(out.any((e) => e.from == HsFrom.watch), isTrue);
    });
  });

  group('the schema', () {
    test('a version-62 database migrates in place: rows kept, nothing hidden, nothing rebuilt', () async {
      // A representative old install: accepted and typed sessions, a pending
      // and a decided suggestion, an import, band heart rate, and a settings row.
      await accepted('suggestion:old1', run);
      await accepted('manual:old2', (start: run.start - 90000, end: run.start - 88000));
      await db.insert('decoded_onehz', {'device_id': '', 'ts_ms': run.start * 1000, 'rec_ts': run.start, 'hr': 140, 'counter': 1});
      await detect((start: now - 3000, end: now - 1200));
      await LocalDb.putImportedWorkouts([
        {'uuid': 'u-old', 'start_ts': run.start, 'end_ts': run.end, 'kind': 'x', 'source': 'app.gymsupreme'},
      ]);
      final before = {
        for (final t in ['sessions', 'activity_suggestions', 'imported_workout', 'decoded_onehz'])
          t: await db.query(t, orderBy: 'rowid')
      };
      // Put it back to what 62 wrote: no window table, no column.
      await db.execute('DROP TABLE sibling_session');
      await db.execute('DROP VIEW IF EXISTS v_sessions');
      await db.execute('ALTER TABLE sessions DROP COLUMN superseded_by');
      await db.setVersion(62);
      await LocalDb.close();
      db = await LocalDb.instance;
      expect(LocalDb.lastRebuild, isNull, reason: 'migrated, not quarantined');
      expect(await db.getVersion(), 63);
      expect(await db.query('sibling_session'), isEmpty);
      for (final t in before.keys) {
        final now = await db.query(t, orderBy: 'rowid');
        if (t == 'sessions') {
          expect([for (final r in now) {...r}..remove('superseded_by')],
              [for (final r in before[t]!) {...r}..remove('superseded_by')]);
          expect(now.every((r) => r['superseded_by'] == null), isTrue);
        } else {
          expect(now, before[t], reason: t);
        }
      }
      expect(await LocalDb.sessionsInRange(0, 1 << 40), hasLength(2));
      expect(await db.query('v_sessions'), hasLength(2));
      // The pass runs on the migrated file, and a second open changes nothing.
      // The imported Gym workout is a window: the accepted copy goes, the typed one stays.
      final r = await hsReconcileSiblings(db);
      expect(r.hidden, 1);
      expect(r.askManual, isEmpty);
      expect(await LocalDb.sessionsInRange(0, 1 << 40), hasLength(1));
      await LocalDb.close();
      db = await LocalDb.instance;
      expect(await db.getVersion(), 63);
      expect(await hiddenBy('suggestion:old1'), 'hc:u-old', reason: 'the hide survives a reopen');
    });

    test('a fresh database has the table and the column', () async {
      expect(LocalDb.schemaVersion, 63);
      final cols = {for (final c in await db.rawQuery('PRAGMA table_info(sibling_session)')) c['name']};
      expect(cols, {'id', 'app', 'kind', 'start_ts', 'end_ts', 'open', 'deleted', 'sent_at', 'source'});
      expect({for (final c in await db.rawQuery('PRAGMA table_info(sessions)')) c['name']}, contains('superseded_by'));
    });
  });

  test('finishedGym: closed Gym sessions of the day, one per session', () async {
    Future<List<HsSpan>> day() => HsSiblingIndex.finishedGym(db, fromSec: now - 20000, toSec: now);
    await signal('end');
    expect(await day(), isEmpty, reason: 'a run is not lifting');
    await signal('start', app: 'gym', id: 'gym-0001-abcd', start: now - 4000);
    expect(await day(), isEmpty, reason: 'still running');
    await signal('end', app: 'gym', id: 'gym-0001-abcd', start: now - 4000, end: now - 1000);
    expect(await day(), [(start: now - 4000, end: now - 1000)]);
    expect(await HsSiblingIndex.finishedGym(db, fromSec: now - 1000, toSec: now), isEmpty);
    await signal('delete', app: 'gym', id: 'gym-0001-abcd', start: now - 4000, end: now - 1000, sent: now + 1);
    expect(await day(), isEmpty, reason: 'deleted in Gym');
  });
}
