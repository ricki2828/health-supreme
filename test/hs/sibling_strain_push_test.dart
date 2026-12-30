// HS tells Run and Gym what the band measured for their sessions. Synthetic
// sessions only. Run with --dart-define=HS_CLOUD_FEATURES=true (CI's mode).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/hs/run_strain.dart';
import 'package:openstrap_edge/hs/sibling_strain_push.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final start = now - 9000, end = now - 5400;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    HsStrainPush.resetForTest();
    LocalDb.dbName = 'hs_strain_push_test.db';
    await LocalDb.close();
    await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    db = await LocalDb.instance;
  });

  Future<void> session(String app, String id, {int? s, int? e, int deleted = 0, int open = 0}) =>
      db.insert('sibling_session', {
        'id': id,
        'app': app,
        'kind': app,
        'start_ts': s ?? start,
        'end_ts': e ?? end,
        'open': open,
        'deleted': deleted,
        'sent_at': now - 5000,
      });

  final calls = <({String pkg, Map<String, Object> extras})>[];
  var result = HsStrainResult.sent;
  Map<String, HsStrainResult> perPkg = {};
  var installed = <String>{'app.runsupreme'};

  setUp(() {
    calls.clear();
    result = HsStrainResult.sent;
    perPkg = {};
    installed = {'app.runsupreme'};
  });

  Future<HsStrainResult> transport(String pkg, Map<String, Object> extras) async {
    calls.add((pkg: pkg, extras: extras));
    return perPkg[pkg] ?? result;
  }

  HsWindowScorer scorer(({double? strain, double covered, bool after}) Function() v) =>
      (a, b) async => v();

  Future<void> push(HsWindowScorer s) =>
      HsStrainPush.run(db: db, score: s, nowSec: now, transport: transport, installed: () async => installed);

  group('fixture parity', () {
    final fx = jsonDecode(File('test/fixtures/session_strain_v1.json').readAsStringSync()) as Map<String, dynamic>;
    final cases = (fx['cases'] as List).cast<Map<String, dynamic>>();

    Map<String, Object?> decode(Map<String, dynamic> x) => {for (final e in x.entries) e.key: e.value};

    test('the validator accepts and rejects exactly what the contract says', () {
      for (final c in cases) {
        final x = decode(c['extras'] as Map<String, dynamic>);
        final sent = (x['sent_at'] as num).toInt();
        expect(hsStrainPayloadValid(x, now: sent), c['valid'], reason: c['name'] as String);
      }
    });

    test('a valid case is built key for key (avg_hr is not sent)', () {
      for (final c in cases.where((c) => c['valid'] == true)) {
        final x = decode(c['extras'] as Map<String, dynamic>);
        final built = hsBuildStrainPayload(
          app: x['app'] as String,
          id: x['id'] as String,
          start: x['start_ts'] as int,
          end: x['end_ts'] as int,
          strain: (x['strain'] as num).toDouble(),
          covered: (x['covered'] as num).toDouble(),
          isFinal: x['final'] as bool,
          scoredAt: x['scored_at'] as int,
          now: x['sent_at'] as int,
        );
        final want = {...x}..remove('avg_hr');
        expect(built, want, reason: c['name'] as String);
        for (final k in want.keys) {
          expect(built![k].runtimeType, want[k].runtimeType, reason: '${c['name']} $k');
        }
      }
    });

    test('what an invalid case describes is never producible', () {
      for (final c in cases.where((c) => c['valid'] == false)) {
        final x = decode(c['extras'] as Map<String, dynamic>);
        final s = x['strain'];
        final built = hsBuildStrainPayload(
          app: x['app'] as String,
          id: x['id'] as String,
          start: x['start_ts'] as int,
          end: x['end_ts'] as int,
          strain: s is num ? s.toDouble() : double.nan,
          covered: (x['covered'] as num).toDouble(),
          isFinal: (x['final'] as bool?) ?? false,
          scoredAt: x['scored_at'] as int,
          now: x['sent_at'] as int,
        );
        if (built != null) {
          expect(hsStrainPayloadValid(built, now: x['sent_at'] as int), isTrue, reason: c['name'] as String);
        }
      }
      // The ones that are plainly unsendable come back null.
      Map<String, Object>? b({String id = 'run-0001-abcd', int e = 1766043600, double? s = 11.4, double c = 0.99}) =>
          hsBuildStrainPayload(
            app: 'run',
            id: id,
            start: 1766040000,
            end: e,
            strain: s,
            covered: c,
            isFinal: true,
            scoredAt: 1766044000,
            now: 1766044001,
          );
      expect(b(c: 0.79), isNull);
      expect(b(s: double.nan), isNull);
      expect(b(s: null), isNull);
      expect(b(e: 1766039000), isNull);
      expect(b(e: 1766040000 + 86400 + 1), isNull);
      expect(b(id: 'a b'), isNull);
      expect(b(s: 21.5)!['strain'], 21.0);
      expect(b(s: -0.0)!['strain'].toString(), '0.0');
    });

    test('scored_at in the future is held back to now, nothing passes now + 300', () {
      final built = hsBuildStrainPayload(
        app: 'run',
        id: 'run-0001-abcd',
        start: 1766040000,
        end: 1766043600,
        strain: 5,
        covered: 1,
        isFinal: true,
        scoredAt: 4102444800,
        now: 1766044001,
      )!;
      expect(built['scored_at'], 1766044001);
      expect(built['sent_at'], 1766044001);
    });
  });

  group('what is sent', () {
    test('100% cover: sent, final', () async {
      await session('run', 'run-0001-abcd');
      await push(scorer(() => (strain: 11.4, covered: 1.0, after: false)));
      expect(calls, hasLength(1));
      expect(calls.single.pkg, 'app.runsupreme');
      expect(calls.single.extras['final'], true);
      expect(calls.single.extras['strain'], 11.4);
      expect(calls.single.extras['app'], 'run');
      expect(calls.single.extras['start_ts'], start);
      expect(calls.single.extras['end_ts'], end);
      expect(hsStrainPayloadValid(calls.single.extras, now: now), isTrue);
    });

    test('85% cover: sent, not final until heart rate lands after the window', () async {
      await session('run', 'run-0001-abcd');
      await push(scorer(() => (strain: 9.0, covered: 0.85, after: false)));
      expect(calls.single.extras['covered'], 0.85);
      expect(calls.single.extras['final'], false);
    });

    test('85% cover with heart rate after the window: final', () async {
      await session('run', 'run-0001-abcd');
      await push(scorer(() => (strain: 9.0, covered: 0.85, after: true)));
      expect(calls.single.extras['final'], true);
    });

    test('60% cover or no figure: nothing is sent, no duration estimate', () async {
      await session('run', 'run-0001-abcd');
      await push(scorer(() => (strain: null, covered: 0.6, after: false)));
      await push(scorer(() => (strain: 7.0, covered: 0.6, after: false)));
      expect(calls, isEmpty);
    });

    test('a null score, a thrown scorer, deleted, open and over-24h windows send nothing', () async {
      await session('run', 'run-0001-abcd', deleted: 1);
      await session('run', 'run-0002-abcd', open: 1);
      await db.update('sibling_session', {'end_ts': null}, where: "id = 'run-0002-abcd'");
      await session('run', 'run-0003-abcd', s: now - 100000, e: now - 100000 + 86401);
      await push(scorer(() => (strain: 5.0, covered: 1.0, after: false)));
      expect(calls, isEmpty);
      await session('run', 'run-0004-abcd');
      await push((a, b) async => throw StateError('no db'));
      await push((a, b) async => null);
      expect(calls, isEmpty);
    });

    test('Gym sessions go to the Gym packages, every installed one', () async {
      installed = {'app.gymsupreme', 'app.gymsupreme.dogfood', 'app.runsupreme'};
      await session('gym', 'gym-0001-abcd');
      await push(scorer(() => (strain: 6.0, covered: 1.0, after: false)));
      expect(calls.map((c) => c.pkg).toSet(), {'app.gymsupreme', 'app.gymsupreme.dogfood'});
      expect(calls.every((c) => c.extras['app'] == 'gym'), isTrue);
    });
  });

  group('dedup', () {
    var v = (strain: 9.0, covered: 0.85, after: false);
    setUp(() => v = (strain: 9.0, covered: 0.85, after: false));

    test('the same figure is never sent twice', () async {
      await session('run', 'run-0001-abcd');
      await push(scorer(() => v));
      await push(scorer(() => v));
      expect(calls, hasLength(1));
    });

    test('a change under 0.1 stays quiet, 0.1 or more is sent', () async {
      await session('run', 'run-0001-abcd');
      await push(scorer(() => v));
      v = (strain: 9.05, covered: 0.86, after: false);
      await push(scorer(() => v));
      expect(calls, hasLength(1));
      v = (strain: 9.1, covered: 0.86, after: false);
      await push(scorer(() => v));
      expect(calls, hasLength(2));
      v = (strain: 9.1, covered: 0.9, after: false);
      await push(scorer(() => v));
      expect(calls, hasLength(2));
    });

    test('final flipping false to true is sent even with the same figure', () async {
      await session('run', 'run-0001-abcd');
      await push(scorer(() => v));
      v = (strain: 9.0, covered: 0.85, after: true);
      await push(scorer(() => v));
      expect(calls, hasLength(2));
      expect(calls.last.extras['final'], true);
      // And a final one is not scored or sent again.
      v = (strain: 12.0, covered: 1.0, after: true);
      await push(scorer(() => v));
      expect(calls, hasLength(2));
    });

    test('the state survives a restart', () async {
      await session('run', 'run-0001-abcd');
      await push(scorer(() => v));
      HsStrainPush.resetForTest();
      await push(scorer(() => v));
      expect(calls, hasLength(1));
    });

    test('a sent figure is kept as long as Run shows it, 120 days', () async {
      await session('run', 'run-0001-abcd', s: now - 40 * 86400, e: now - 40 * 86400 + 3600);
      await session('run', 'run-0002-abcd');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kHsStrainPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {'s': 5.0, 'f': true, 'e': now - 40 * 86400},
          'app.runsupreme|run:run-0003-abcd': {'s': 6.0, 'f': true, 'e': now - 122 * 86400},
        }),
      );
      await push(scorer(() => v));
      final saved = jsonDecode(prefs.getString(kHsStrainPushPref)!) as Map;
      expect(saved.keys.any((k) => '$k'.contains('run-0001-abcd')), isTrue);
      expect(saved.keys.any((k) => '$k'.contains('run-0002-abcd')), isTrue);
      expect(saved.keys.any((k) => '$k'.contains('run-0003-abcd')), isFalse);
    });
  });

  group('the sibling', () {
    test('not installed: nothing is sent or recorded, a later install gets it', () async {
      installed = {};
      await session('run', 'run-0001-abcd');
      await push(scorer(() => (strain: 9.0, covered: 1.0, after: false)));
      expect(calls, isEmpty);
      installed = {'app.runsupreme'};
      await push(scorer(() => (strain: 9.0, covered: 1.0, after: false)));
      expect(calls, hasLength(1));
    });

    test('notInstalled or error from the call is retried on the next pass', () async {
      await session('run', 'run-0001-abcd');
      for (final r in [HsStrainResult.notInstalled, HsStrainResult.error]) {
        result = r;
        await push(scorer(() => (strain: 9.0, covered: 1.0, after: false)));
      }
      expect(calls, hasLength(2));
      result = HsStrainResult.sent;
      await push(scorer(() => (strain: 9.0, covered: 1.0, after: false)));
      expect(calls, hasLength(3));
      await push(scorer(() => (strain: 9.0, covered: 1.0, after: false)));
      expect(calls, hasLength(3));
    });

    test('a thrown transport does not escape', () async {
      await session('run', 'run-0001-abcd');
      await HsStrainPush.run(
        db: db,
        score: scorer(() => (strain: 9.0, covered: 1.0, after: false)),
        nowSec: now,
        transport: (p, e) async => throw StateError('channel'),
        installed: () async => installed,
      );
    });

    test('rejectedPayload is not retried for the same payload, a new figure is', () async {
      await session('run', 'run-0001-abcd');
      result = HsStrainResult.rejectedPayload;
      await push(scorer(() => (strain: 9.0, covered: 0.85, after: false)));
      await push(scorer(() => (strain: 9.0, covered: 0.85, after: false)));
      expect(calls, hasLength(1));
      await push(scorer(() => (strain: 10.0, covered: 0.9, after: false)));
      expect(calls, hasLength(2));
    });

    test('rejectedCaller stops that package for this app run, the other still gets it', () async {
      installed = {'app.runsupreme', 'app.runsolo.dogfood'};
      perPkg = {'app.runsupreme': HsStrainResult.rejectedCaller};
      await session('run', 'run-0001-abcd');
      await push(scorer(() => (strain: 9.0, covered: 0.85, after: false)));
      expect(calls.map((c) => c.pkg).toSet(), {'app.runsupreme', 'app.runsolo.dogfood'});
      calls.clear();
      await push(scorer(() => (strain: 11.0, covered: 0.9, after: false)));
      expect(calls.map((c) => c.pkg), ['app.runsolo.dogfood']);
    });
  });

  group('review round 1', () {
    test('a package that fails is not asked again for the other rows of the pass', () async {
      for (var i = 1; i <= 4; i++) {
        await session('run', 'run-000$i-abcd', s: start - i * 4000, e: end - i * 4000);
      }
      result = HsStrainResult.error;
      await push(scorer(() => (strain: 9.0, covered: 1.0, after: false)));
      expect(calls, hasLength(1));
      HsStrainPush.resetForTest();
      calls.clear();
      result = HsStrainResult.notInstalled;
      await push(scorer(() => (strain: 9.0, covered: 1.0, after: false)));
      expect(calls, hasLength(1));
    });

    test('a package that already has the final figure is never sent again', () async {
      installed = {'app.runsupreme', 'app.runsolo.dogfood'};
      await session('run', 'run-0001-abcd');
      perPkg = {'app.runsolo.dogfood': HsStrainResult.error};
      await push(scorer(() => (strain: 10.0, covered: 0.98, after: false)));
      expect(calls.where((c) => c.pkg == 'app.runsupreme'), hasLength(1));
      calls.clear();
      perPkg = {};
      await push(scorer(() => (strain: 10.5, covered: 1.0, after: false)));
      expect(calls.map((c) => c.pkg), ['app.runsolo.dogfood']);
      expect(hsStrainShouldPush(lastStrain: 10.0, lastFinal: true, strain: 12.0, isFinal: true), isFalse);
    });

    test('a window that can never reach 80% is settled: scored once', () async {
      await session('run', 'run-0001-abcd');
      var asked = 0;
      Future<HsWindowScore?> low(int a, int b) async {
        asked++;
        return (strain: null, covered: 0.3, after: true);
      }

      await push(low);
      await push(low);
      expect(asked, 1);
      expect(calls, isEmpty);
    });

    test('a window still waiting for the band is scored again', () async {
      await session('run', 'run-0001-abcd');
      var asked = 0;
      Future<HsWindowScore?> wait(int a, int b) async {
        asked++;
        return (strain: null, covered: 0.3, after: false);
      }

      await push(wait);
      await push(wait);
      expect(asked, 2);
    });

    test('a bad id is not scored', () async {
      await session('run', 'a b');
      var asked = 0;
      await push((a, b) async {
        asked++;
        return (strain: 5.0, covered: 1.0, after: false);
      });
      expect(asked, 0);
    });

    test('the figure turning final goes out even when cover dipped', () async {
      await session('run', 'run-0001-abcd');
      await push(scorer(() => (strain: 9.0, covered: 0.9, after: false)));
      await push(scorer(() => (strain: 9.0, covered: 0.85, after: true)));
      expect(calls, hasLength(2));
      expect(calls.last.extras['final'], true);
    });

    test('an open session is left alone', () async {
      await session('run', 'run-0001-abcd', open: 1);
      await push(scorer(() => (strain: 9.0, covered: 1.0, after: false)));
      expect(calls, isEmpty);
    });

    test('a refused figure stays refused over a restart and over jitter', () async {
      await session('run', 'run-0001-abcd');
      result = HsStrainResult.rejectedPayload;
      await push(scorer(() => (strain: 9.0, covered: 0.85, after: false)));
      HsStrainPush.resetForTest();
      await push(scorer(() => (strain: 9.04, covered: 0.85, after: false)));
      expect(calls, hasLength(1));
      await push(scorer(() => (strain: 9.5, covered: 0.9, after: false)));
      expect(calls, hasLength(2));
    });

    test('legacy pre-v145 finalized entry re-scores and pushes once when raw HR is present', () async {
      await session('run', 'run-0001-abcd');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kHsStrainPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {
            's': 10.0,
            'f': true,
            'c': 1.0,
            'st': start,
            'e': end,
          },
        }),
      );

      await push(scorer(() => (strain: 14.5, covered: 1.0, after: true)));
      expect(calls, hasLength(1));
      expect(calls.single.extras['strain'], 14.5);
      expect(calls.single.extras['final'], true);

      final saved = jsonDecode(prefs.getString(kHsStrainPushPref)!) as Map;
      expect(
        (saved['app.runsupreme|run:run-0001-abcd'] as Map)['v'],
        kHsStrainPushScaleVersion,
      );

      // Next pass does not push again.
      await push(scorer(() => (strain: 14.5, covered: 1.0, after: true)));
      expect(calls, hasLength(1));
    });

    test('legacy pre-v145 finalized entry without raw HR is not pushed and settles', () async {
      await session('run', 'run-0001-abcd');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kHsStrainPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {
            's': 10.0,
            'f': true,
            'c': 1.0,
            'st': start,
            'e': end,
          },
        }),
      );

      var asked = 0;
      Future<HsWindowScore?> pruned(int a, int b) async {
        asked++;
        return (strain: null, covered: 0.0, after: true);
      }

      await push(pruned);
      await push(pruned);
      expect(calls, isEmpty);
      expect(asked, 1);
    });

    test('kill in the middle of kHsStrainPushPref migration never pushes a session twice or drops any', () async {
      final s1 = start - 7200, e1 = end - 7200;
      await session('run', 'run-0001-abcd', s: s1, e: e1);
      await session('run', 'run-0002-abcd', s: start, e: end);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kHsStrainPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {
            's': 9.0,
            'f': true,
            'c': 1.0,
            'st': s1,
            'e': e1,
          },
          'app.runsupreme|run:run-0002-abcd': {
            's': 11.0,
            'f': true,
            'c': 1.0,
            'st': start,
            'e': end,
          },
        }),
      );

      // Fail on the 2nd transport call (simulating a mid-pass crash after 1st sent).
      var attempt = 0;
      await HsStrainPush.run(
        db: db,
        score: (a, b) async => a == s1
            ? (strain: 13.4, covered: 1.0, after: true)
            : (strain: 15.1, covered: 1.0, after: true),
        nowSec: now,
        transport: (pkg, extras) async {
          attempt++;
          if (attempt == 2) throw StateError('simulated mid-pass kill');
          calls.add((pkg: pkg, extras: extras));
          return HsStrainResult.sent;
        },
        installed: () async => installed,
      );
      expect(calls, hasLength(1));
      final firstId = calls.single.extras['id'] as String;
      final mid = jsonDecode(prefs.getString(kHsStrainPushPref)!) as Map;
      expect((mid['app.runsupreme|run:$firstId'] as Map)['v'], kHsStrainPushScaleVersion);

      // Resume: the already-sent session is skipped, the remaining one is pushed once.
      await push(
        (a, b) async => a == s1
            ? (strain: 13.4, covered: 1.0, after: true)
            : (strain: 15.1, covered: 1.0, after: true),
      );
      expect(calls, hasLength(2));
      expect(calls.map((c) => c.extras['id']).toSet(), {'run-0001-abcd', 'run-0002-abcd'});
    });

    test('D6: legacy pre-v145 entry whose raw HR shrank settles and stops re-scoring', () async {
      await session('run', 'run-0001-abcd');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kHsStrainPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {
            's': 10.0,
            'f': true,
            'c': 0.98,
            'st': start,
            'e': end,
          },
        }),
      );

      var asked = 0;
      Future<HsWindowScore?> shrunk(int a, int b) async {
        asked++;
        // Still >= 0.80 so it reaches the cover < lastCover branch, but below 0.98.
        return (strain: 12.1, covered: 0.85, after: true);
      }

      await push(shrunk);
      await push(shrunk);
      expect(calls, isEmpty);
      expect(asked, 1);

      final saved = jsonDecode(prefs.getString(kHsStrainPushPref)!) as Map;
      final entry = saved['app.runsupreme|run:run-0001-abcd'] as Map;
      expect(entry['v'], 1);
      expect(entry['f'], isTrue);
      // Previously sent figure stands untouched.
      expect(entry['s'], 10.0);
    });
  });
}
