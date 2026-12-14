// A detected bout that Run or Gym already recorded is not asked about.
// Synthetic sessions only.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/hs/activity_changed.dart';
import 'package:openstrap_edge/hs/detection_gate.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/reset.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

class _Gate implements HsDetectionGate {
  List<HsSpan>? spans = [];
  Set<String> held = {};
  @override
  Future<List<HsSpan>?> known(DatabaseExecutor db, {bool wait = false}) async => spans;
  @override
  Future<List<HsRecorded>> sessions() async => const [];
  @override
  Future<Set<String>> heldIds() async => held;
  @override
  Future<void> setHeldIds(Set<String> ids) async => held = ids;
}

class _Tokens implements HsTokenStore {
  _Tokens(this.token);
  final String? token;
  @override
  Future<String?> read() async => token;
  @override
  Future<void> write(String token) async {}
  @override
  Future<void> delete() async {}
}

class _Locked implements HsTokenStore {
  @override
  Future<String?> read() async => throw StateError('keystore');
  @override
  Future<void> write(String token) async {}
  @override
  Future<void> delete() async {}
}

class _Server implements OverlayTransport {
  String? body;
  var calls = 0;
  OverlayRequest? last;
  Future<void>? delay;
  @override
  Future<OverlayReply> send(OverlayRequest request) async {
    calls++;
    last = request;
    await delay;
    if (body == null) throw const OverlayNetworkError();
    return OverlayReply(200, body!);
  }
}

void main() {
  late Database db;
  late ActivityStore store;
  late _Gate gate;
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  // A bout that ended an hour ago, and one that ended five minutes ago.
  final old = (start: now - 7200, end: now - 3600);
  final fresh = (start: now - 2100, end: now - 300);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  Future<void> wipe() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalDb.dbName = 'hs_detection_gate_test.db';
    await wipe();
    db = await LocalDb.instance;
    await db.update('activity_review_meta', {'activated_at': now - 86400});
    store = ActivityStore(db);
    gate = _Gate();
    ActivityStore.gate = gate;
  });
  tearDown(() async {
    ActivityStore.gate = null;
    await wipe();
  });

  Future<ActivitySuggestion> detect(HsSpan s) async => (await store.reconcile(ActivityKind.workout, [
        {'start': s.start, 'end': s.end, 'duration_min': (s.end - s.start) ~/ 60, 'sport': 'other'},
      ]))
          .single;

  test('at least half the bout and five minutes must be recorded', () {
    expect(hsAlreadyRecorded(0, 1800, [(start: 0, end: 1800)]), isTrue);
    expect(hsAlreadyRecorded(0, 1800, [(start: 900, end: 4000)]), isTrue);
    expect(hsAlreadyRecorded(0, 1800, [(start: 901, end: 4000)]), isFalse);
    // A short bout wholly inside a run, but under five minutes.
    expect(hsAlreadyRecorded(0, 240, [(start: 0, end: 1800)]), isFalse);
    // A run followed by a long game is still a question.
    expect(hsAlreadyRecorded(0, 7200, [(start: 0, end: 1800)]), isFalse);
    // The same stretch from two sources counts once.
    expect(hsAlreadyRecorded(0, 3600, [(start: 0, end: 1200), (start: 0, end: 1200)]), isFalse);
  });

  test('a bout Run recorded is not shown, counted or announced', () async {
    final bout = await detect(old);
    gate.spans = [(start: old.start + 60, end: old.end - 60)];
    expect(await store.toAnnounce([bout]), isEmpty);
    expect(await store.pending(), isEmpty);
    expect(await store.pendingCount(), 0);
    expect((await store.get(bout.id))!.status, ActivityReviewStatus.superseded);
    // Nor does detecting it again bring it back.
    expect(await store.reconcile(ActivityKind.workout, [{'start': old.start, 'end': old.end + 120}]), isEmpty);
    expect(await store.pending(), isEmpty);
  });

  test('a run that arrives late takes the question away', () async {
    final bout = await detect(old);
    expect((await store.pending()).single.id, bout.id);
    gate.spans = [old];
    expect(await store.pending(), isEmpty);
  });

  // Removing the strap copy leaves a confirmed suggestion behind.
  test('removing an accepted copy does not bring the question back', () async {
    final bout = await detect(old);
    gate.spans = [];
    await store.confirm(bout, startTs: old.start, endTs: old.end, session: {
      'id': 'suggestion:${bout.id}',
      'start_ts': old.start,
      'end_ts': old.end,
      'type': 'other',
      'status': 'done',
      'source': 'manual',
      'created_at': old.start * 1000,
    });
    await LocalDb.deleteSession('suggestion:${bout.id}');
    gate.spans = [old];
    final again = await store.reconcile(ActivityKind.workout, [{'start': old.start, 'end': old.end}]);
    expect(await store.toAnnounce(again), isEmpty);
    expect(await store.pending(), isEmpty);
  });

  test('a fresh bout waits half an hour, then is asked about once', () async {
    final bout = await detect(fresh);
    expect(await store.toAnnounce([bout]), isEmpty);
    expect(await store.pending(), isEmpty);
    expect(await store.pendingCount(), 0);
    // Tidying after a saved session still sees it.
    expect(await store.pending(held: true), hasLength(1));
    final later = fresh.end + kHsHoldSec;
    expect((await store.pending(nowTs: later)).single.id, bout.id);
    expect((await store.toAnnounce([], nowTs: later)).single.id, bout.id);
    expect(await store.toAnnounce([], nowTs: later + 60), isEmpty);
  });

  test('with neither Run nor Gym connected nothing changes', () async {
    gate.spans = null;
    final bout = await detect(fresh);
    expect((await store.toAnnounce([bout])).single.id, bout.id);
    expect((await store.pending()).single.id, bout.id);
  });

  group('what is known', () {
    String reply() {
      String iso(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000, isUtc: true).toIso8601String();
      Map<String, Object?> row(String source, int from) =>
          {'start': iso(from), 'end': iso(from + 600), 'kind': 'run', 'source': source, 'estimated': true};
      return '{"v":1,"sessions":[${[row('run', 1000), row('strap_auto', 9000)].map(_json).join(',')}]}';
    }

    test('server runs only, kept for when the phone is offline', () async {
      final server = _Server()..body = reply();
      var clock = DateTime(2026, 11, 24, 12);
      final stored = HsStoredGate(tokens: _Tokens('t'), transport: server, now: () => clock);
      final moved = hsActivityChanged.value;
      expect(await stored.known(db), [(start: 1000, end: 1600)]);
      // A new list tells the open pages once.
      expect(hsActivityChanged.value, moved + 1);
      // The same route the hub's own list reads, over the 31 days it shows.
      expect(server.last!.method, 'GET');
      expect(server.last!.path, '/v1/overlay/activities?from=2026-10-24&to=2026-11-24');
      expect(server.last!.headers['Authorization'], 'Bearer t');
      server.body = null;
      clock = clock.add(const Duration(minutes: 3));
      expect(await stored.known(db), [(start: 1000, end: 1600)]);
      expect(server.calls, 2);
      // Not asked again straight away.
      await stored.known(db);
      expect(server.calls, 2);
      // The same answer again tells nobody, or pages would read for ever.
      server.body = reply();
      clock = clock.add(const Duration(minutes: 3));
      await stored.known(db);
      expect(server.calls, 3);
      expect(hsActivityChanged.value, moved + 1);
    });

    test('a screen is not kept waiting by a slow server', () async {
      final answer = Completer<void>();
      final server = _Server()
        ..body = reply()
        ..delay = answer.future;
      final stored = HsStoredGate(tokens: _Tokens('t'), transport: server);
      final watch = Stopwatch()..start();
      expect(await stored.known(db), isEmpty);
      expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
      // The late answer is there next time.
      answer.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await stored.known(db), [(start: 1000, end: 1600)]);
    });

    const cached = {kHsKnownPref: '[[1000,1600,"run"]]', kHsKnownAtPref: 1, kHsHeldPref: ['b']};
    Future<Set<String>> left() async => (await SharedPreferences.getInstance())
        .getKeys()
        .intersection({kHsKnownPref, kHsKnownAtPref, kHsHeldPref});

    test('keeping the same copy twice stores it once', () async {
      SharedPreferences.setMockInitialValues({});
      await hsKeepBoth('suggestion:a');
      await hsKeepBoth('suggestion:a');
      expect(await hsKeptDoubles(), {'suggestion:a'});
      expect((await SharedPreferences.getInstance()).getStringList(kHsKeptPref), hasLength(1));
    });

    test('Delete everything forgets which doubles were kept', () async {
      SharedPreferences.setMockInitialValues({kHsKeptPref: ['suggestion:a']});
      hsTokenStore = MemoryTokens('t');
      addTearDown(() => hsTokenStore = null);
      await hsForgetOverlay();
      expect((await SharedPreferences.getInstance()).containsKey(kHsKeptPref), isFalse);
    });

    test('Delete everything forgets what was cached', () async {
      SharedPreferences.setMockInitialValues(cached);
      hsTokenStore = MemoryTokens('t');
      addTearDown(() => hsTokenStore = null);
      await hsForgetOverlay();
      expect(await left(), isEmpty);
    });

    test('so does unlinking', () async {
      SharedPreferences.setMockInitialValues(cached);
      final host = hostFor(FakeServer(), MemoryTokens('t'));
      await host.load();
      await host.forget();
      expect(await left(), isEmpty);
    });

    test('no link, nothing from the server to list', () async {
      SharedPreferences.setMockInitialValues(cached);
      expect(await HsStoredGate(tokens: _Tokens(null), transport: _Server()).sessions(), isEmpty);
      expect(await HsStoredGate(tokens: _Tokens('t'), transport: _Server()).sessions(), hasLength(1));
    });

    test('a token that cannot be read still holds once linked', () async {
      final stored = HsStoredGate(tokens: _Locked(), transport: _Server());
      expect(await stored.known(db), isNull);
      // An asked-at time alone can outlive an unlink: not proof of a link.
      SharedPreferences.setMockInitialValues({kHsKnownAtPref: 1});
      expect(await stored.known(db), isNull);
      SharedPreferences.setMockInitialValues({kHsKnownPref: '[]'});
      expect(await stored.known(db), isEmpty);
      SharedPreferences.setMockInitialValues(cached);
      expect(await stored.known(db), [(start: 1000, end: 1600)]);
      expect(await stored.sessions(), hasLength(1));
    });

    test('imported Gym and Run workouts count, other apps do not', () async {
      Future<void> put(String id, String source) => LocalDb.putImportedWorkouts([
            {'uuid': id, 'start_ts': 100, 'end_ts': 900, 'kind': 'x', 'source': source},
          ]);
      await put('a', 'com.example.watch');
      final stored = HsStoredGate(tokens: _Tokens(null), transport: _Server());
      expect(await stored.known(db), isNull);
      await put('b', 'app.gymsupreme');
      expect(await stored.known(db), [(start: 100, end: 900)]);
    });
  });
}

String _json(Map<String, Object?> m) =>
    '{${m.entries.map((e) => '"${e.key}":${e.value is String ? '"${e.value}"' : e.value}').join(',')}}';
