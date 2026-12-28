// Run's post-run picture, pushed after the strain push: partial then final, once
// each, never to Gym, never stale. Synthetic sessions and rows only. Run with
// --dart-define=HS_CLOUD_FEATURES=true (CI's mode).
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/hs/detection_gate.dart';
import 'package:openstrap_edge/hs/run_strain.dart';
import 'package:openstrap_edge/hs/session_synthesis.dart';
import 'package:openstrap_edge/hs/session_synthesis_push.dart';
import 'package:openstrap_edge/hs/sibling_strain_push.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  // Recent: the session ended 5 minutes ago, inside the final cutoff.
  final start = now - 3900, end = now - 300;
  final zones = ana.HeartRateZones.zonesFromMaxHr(200);

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    HsStrainPush.resetForTest();
    HsSynthesisPush.resetForTest();
    ResetGate.resetForTest();
    LocalDb.dbName = 'hs_synthesis_push_test.db';
    await LocalDb.close();
    await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    db = await LocalDb.instance;
  });

  tearDown(ResetGate.resetForTest);

  Future<void> session(String app, String id, {int? s, int? e, int deleted = 0, int open = 0}) => db.insert('sibling_session', {
        'id': id,
        'app': app,
        'kind': app,
        'start_ts': s ?? start,
        'end_ts': e ?? end,
        'open': open,
        'deleted': deleted,
        'sent_at': now - 5000,
      });

  // Stored 1 Hz: steady 150 to the end, then 1 bpm a second down, to [lastTs].
  List<Map<String, dynamic>> storedRows(int from, int to, {int endAt = 0, int lastTs = 0}) {
    final e = endAt == 0 ? end : endAt;
    final last = lastTs == 0 ? e + 120 : lastTs;
    return [
      for (var t = from; t <= to && t <= last; t++) {'rec_ts': t, 'hr': t <= e ? 150 : 150 - (t - e)},
    ];
  }

  var rowsLast = 0; // newest second stored
  final strainCalls = <({String pkg, Map<String, Object> extras})>[];
  final calls = <({String pkg, Map<String, Object> extras})>[];
  var strainResult = HsStrainResult.sent;
  var result = HsStrainResult.sent;
  var perPkg = <String, HsStrainResult>{};
  var installed = <String>{'app.runsupreme'};
  var rowReads = 0;
  Future<void> Function()? duringRead;
  var hasZones = true;

  setUp(() {
    strainCalls.clear();
    calls.clear();
    strainResult = HsStrainResult.sent;
    result = HsStrainResult.sent;
    perPkg = {};
    installed = {'app.runsupreme'};
    rowsLast = end + 1;
    rowReads = 0;
    duringRead = null;
    hasZones = true;
  });

  Future<HsStrainResult> strainTransport(String pkg, Map<String, Object> extras) async {
    strainCalls.add((pkg: pkg, extras: extras));
    return strainResult;
  }

  Future<HsStrainResult> transport(String pkg, Map<String, Object> extras) async {
    calls.add((pkg: pkg, extras: extras));
    return perPkg[pkg] ?? result;
  }

  HsWindowScorer scorer(({double? strain, double covered, bool after}) Function() v) => (a, b) async => v();

  Future<void> synth({int? at}) => HsSynthesisPush.run(
        db: db,
        nowSec: at ?? now,
        transport: transport,
        installed: () async => installed,
        rows: (a, b) async {
          rowReads++;
          await duringRead?.call();
          return storedRows(a, b, lastTs: rowsLast);
        },
        zones: () async => (zones: hasZones ? zones : null, age: 30, ready: hasZones),
      );

  /// The strain push, then the post-run picture, as one derive-time pass runs them.
  Future<void> pass(
    ({double? strain, double covered, bool after}) Function() v, {
    int? at,
    int? synthesisAt,
  }) async {
    await HsStrainPush.run(
      db: db,
      score: scorer(v),
      nowSec: at ?? now,
      transport: strainTransport,
      installed: () async => installed,
    );
    await synth(at: synthesisAt ?? at);
  }

  ({double? strain, double covered, bool after}) partialFig() => (strain: 11.37, covered: 0.86, after: false);
  ({double? strain, double covered, bool after}) finalFig() => (strain: 11.42, covered: 0.99, after: true);

  void bandSyncs() {
    rowsLast = end + 130;
  }

  group('partial then final', () {
    test('at Finish: one partial, with what is computable and the strain push\'s own figure', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      expect(strainCalls, hasLength(1));
      expect(calls, hasLength(1));
      final x = calls.single.extras;
      expect(calls.single.pkg, 'app.runsupreme');
      expect(x['final'], false);
      expect(x['strain'], strainCalls.single.extras['strain']);
      expect(x['covered'], strainCalls.single.extras['covered']);
      expect(x['id'], 'run-0001-abcd');
      expect(x['app'], 'run');
      expect(x['start_ts'], start);
      expect(x['end_ts'], end);
      expect(x['avg_hr'], isA<int>());
      expect(x['max_hr'], isA<int>());
      expect(x['max_hr'] as int, greaterThanOrEqualTo(x['avg_hr'] as int));
      expect(x['zone_s'], isA<List<int>>());
      expect((x['zone_s'] as List<int>), hasLength(5));
      // The band has only synced a second past the end: no recovery yet.
      expect(x.containsKey('hrr60_bpm'), isFalse);
      expect(x.containsKey('recovery_eta_h'), isFalse);
      expect(hsSynthesisPayloadValid(x, now: now), isTrue);
    });

    test('the partial is sent once, however many passes run', () async {
      await session('run', 'run-0001-abcd');
      for (var i = 0; i < 4; i++) {
        await pass(partialFig);
      }
      expect(calls, hasLength(1));
    });

    test('after band sync: the final, once, with recovery; the partial is not repeated', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      bandSyncs();
      await pass(finalFig, at: now + 5);
      expect(calls, hasLength(2));
      expect(calls[0].extras['final'], false);
      final f = calls[1].extras;
      expect(f['final'], true);
      expect(f['hrr60_bpm'], isA<int>());
      expect(f['hrr60_bpm'], 58);
      expect(f['scored_at'] as int, greaterThanOrEqualTo(calls[0].extras['scored_at'] as int));
      expect(f['strain'], strainCalls.last.extras['strain']);
      expect(hsSynthesisPayloadValid(f, now: now + 5), isTrue);
      for (var i = 0; i < 3; i++) {
        await pass(finalFig, at: now + 10 + i);
      }
      expect(calls, hasLength(2));
    });

    test('a final that is ready on the first pass goes out alone, no partial first', () async {
      await session('run', 'run-0001-abcd');
      bandSyncs();
      await pass(finalFig);
      expect(calls, hasLength(1));
      expect(calls.single.extras['final'], true);
    });

    test('a partial never follows a final, and a later strain move does not resend it', () async {
      await session('run', 'run-0001-abcd');
      bandSyncs();
      await pass(finalFig);
      await pass(partialFig, at: now + 5);
      await synth(at: now + 6);
      expect(calls, hasLength(1));
      expect(calls.single.extras['final'], true);
    });

    test('the final waits for the strain push to be final too', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      bandSyncs();
      // The strain push did not go out this time (its provider call failed).
      strainResult = HsStrainResult.error;
      await pass(finalFig, at: now + 5);
      expect(calls.where((c) => c.extras['final'] == true), isEmpty);
      strainResult = HsStrainResult.sent;
      await pass(finalFig, at: now + 10);
      expect(calls.where((c) => c.extras['final'] == true), hasLength(1));
    });

    test('settled means the window\'s own rows reach past the tail: 99 s is not enough, a hole after the end waits for the cutoff', () async {
      await session('run', 'run-0001-abcd');
      rowsLast = end + 99;
      await pass(finalFig);
      expect(calls.single.extras['final'], false);
      // Rows stop at the end (strap off): not settled, nothing more before the cutoff.
      rowsLast = end;
      await synth(at: now + 5);
      expect(calls, hasLength(1));
      // Past the cutoff the final goes anyway, with recovery absent, not guessed.
      await synth(at: end + kHsSynthesisFinalCutoffSec + 10);
      expect(calls, hasLength(2));
      expect(calls.last.extras['final'], true);
      expect(calls.last.extras.containsKey('hrr60_bpm'), isFalse);
    });

    test('the cutoff sends the final even when the strain figure is not final, once', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      final at = end + kHsSynthesisFinalCutoffSec + 10;
      await synth(at: at);
      await synth(at: at + 5);
      expect(calls, hasLength(2));
      expect(calls.last.extras['final'], true);
      expect(calls.last.extras['strain'], strainCalls.single.extras['strain']);
      expect(hsSynthesisPayloadValid(calls.last.extras, now: at), isTrue);
    });

    test('a session first seen past the cutoff gets a final alone', () async {
      await session('run', 'run-0001-abcd');
      final at = end + kHsSynthesisFinalCutoffSec + 10;
      await pass(partialFig, at: at);
      expect(calls, hasLength(1));
      expect(calls.single.extras['final'], true);
    });

    test('just before the cutoff it is still a partial', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig, at: end + kHsSynthesisFinalCutoffSec - 1);
      expect(calls.single.extras['final'], false);
    });
  });

  group('agreement with the strain push', () {
    test('strain and cover are the strain push\'s, within 0.05 (here exactly), partial and final', () async {
      await session('run', 'run-0001-abcd');
      // The strain push skips a change under 0.1, so its record can sit 0.09 off
      // what scoring says now; this push follows what was SENT.
      await pass(() => (strain: 11.00, covered: 0.86, after: false));
      await pass(() => (strain: 11.09, covered: 0.87, after: false), at: now + 3);
      expect(strainCalls, hasLength(1));
      expect(calls, hasLength(1));
      expect((calls.single.extras['strain'] as double) - (strainCalls.single.extras['strain'] as double), 0.0);
      bandSyncs();
      await pass(() => (strain: 11.20, covered: 0.99, after: true), at: now + 6);
      expect((calls.last.extras['strain'] as double) - (strainCalls.last.extras['strain'] as double), 0.0);
      expect(calls.last.extras['covered'], strainCalls.last.extras['covered']);
    });

    test('nothing is sent for a window the strain push never sent (under 80% cover)', () async {
      await session('run', 'run-0001-abcd');
      await pass(() => (strain: null, covered: 0.6, after: false));
      expect(strainCalls, isEmpty);
      expect(calls, isEmpty);
    });
  });

  group('who gets it', () {
    test('a Gym session and the Gym packages never receive it', () async {
      installed = {'app.gymsupreme', 'app.gymsupreme.dogfood', 'app.runsupreme'};
      await session('gym', 'gym-0001-abcd');
      bandSyncs();
      await pass(finalFig);
      expect(strainCalls.map((c) => c.pkg).toSet(), {'app.gymsupreme', 'app.gymsupreme.dogfood'});
      expect(calls, isEmpty);
    });

    test('a Run session goes to the Run packages only, each its own pair', () async {
      installed = {'app.gymsupreme', 'app.runsupreme', 'app.runsolo.dogfood'};
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      bandSyncs();
      await pass(finalFig, at: now + 5);
      expect(calls.map((c) => c.pkg).toSet(), {'app.runsupreme', 'app.runsolo.dogfood'});
      for (final pkg in ['app.runsupreme', 'app.runsolo.dogfood']) {
        expect(calls.where((c) => c.pkg == pkg).map((c) => c.extras['final']).toList(), [false, true]);
      }
    });

    test('Gym packages alone installed: nothing is sent, nothing is read', () async {
      installed = {'app.gymsupreme'};
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      expect(calls, isEmpty);
      expect(rowReads, 0);
    });

    test('not installed at all: nothing, and a later install gets it', () async {
      installed = {};
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      expect(calls, isEmpty);
      installed = {'app.runsupreme'};
      await pass(partialFig, at: now + 5);
      expect(calls, hasLength(1));
    });

    test('an id that is not a session id is never pushed', () async {
      await session('run', 'a/b-1234');
      await session('run', 'x');
      await pass(partialFig);
      expect(strainCalls, isEmpty);
      expect(calls, isEmpty);
    });
  });

  group('restart and replay', () {
    test('after a restart the partial is not sent again', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      HsStrainPush.resetForTest();
      HsSynthesisPush.resetForTest();
      await pass(partialFig, at: now + 5);
      expect(calls, hasLength(1));
    });

    test('after a restart the final is not sent twice', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      bandSyncs();
      await pass(finalFig, at: now + 5);
      HsStrainPush.resetForTest();
      HsSynthesisPush.resetForTest();
      await pass(finalFig, at: now + 10);
      await synth(at: now + 11);
      expect(calls.where((c) => c.extras['final'] == true), hasLength(1));
    });

    test('the state is written right after a send, not at the end of the pass', () async {
      await session('run', 'run-0001-abcd');
      await session('run', 'run-0002-abcd');
      var n = 0;
      Map<dynamic, dynamic>? onDiskAtSecondSend;
      final prefs = await SharedPreferences.getInstance();
      await HsStrainPush.run(
        db: db,
        score: scorer(partialFig),
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      await HsSynthesisPush.run(
        db: db,
        nowSec: now,
        transport: (pkg, extras) async {
          n++;
          // A throw in here would be swallowed as a failed send: capture instead.
          if (n == 2) onDiskAtSecondSend = jsonDecode(prefs.getString(kHsSynthesisPushPref) ?? '{}') as Map;
          return HsStrainResult.sent;
        },
        installed: () async => installed,
        rows: (a, b) async => storedRows(a, b, lastTs: end + 1),
        zones: () async => (zones: zones, age: 30, ready: true),
      );
      // The first send is already on disk when the second goes out.
      expect(onDiskAtSecondSend, isNotNull);
      expect(onDiskAtSecondSend!.length, 1);
      expect((onDiskAtSecondSend!.values.single as Map)['p'], true);
      expect(n, 2);
    });

    test('state is dropped with "forget everything" and then nothing stale remains', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kHsSynthesisPushPref), isNotNull);
      await hsForgetKnown();
      expect((await SharedPreferences.getInstance()).getString(kHsSynthesisPushPref), isNull);
    });

    test('state of windows past the 31 day look-back is pruned', () async {
      await session('run', 'run-0001-abcd', s: now - 40 * 86400, e: now - 40 * 86400 + 3600);
      await session('run', 'run-0002-abcd');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kHsSynthesisPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {'st': now - 40 * 86400, 'e': now - 40 * 86400 + 3600, 'p': true},
        }),
      );
      await pass(partialFig);
      final saved = jsonDecode(prefs.getString(kHsSynthesisPushPref)!) as Map;
      expect(saved.keys.any((k) => '$k'.contains('run-0001-abcd')), isFalse);
      expect(saved.keys.any((k) => '$k'.contains('run-0002-abcd')), isTrue);
    });
  });

  group('a session that changed', () {
    test('deleted: nothing is sent, before or after the partial', () async {
      await session('run', 'run-0001-abcd', deleted: 1);
      await session('run', 'run-0002-abcd', open: 1);
      await db.update('sibling_session', {'end_ts': null}, where: "id = 'run-0002-abcd'");
      await pass(partialFig);
      expect(calls, isEmpty);
    });

    test('deleted while its rows are being read: the call is not made', () async {
      await session('run', 'run-0001-abcd');
      await HsStrainPush.run(
        db: db,
        score: scorer(partialFig),
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      duringRead = () async => db.update('sibling_session', {'deleted': 1}, where: "id = 'run-0001-abcd'");
      await synth();
      expect(calls, isEmpty);
    });

    test('moved while its rows are being read: the call is not made', () async {
      await session('run', 'run-0001-abcd');
      await HsStrainPush.run(
        db: db,
        score: scorer(partialFig),
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      duringRead = () async => db.update('sibling_session', {'end_ts': end + 60}, where: "id = 'run-0001-abcd'");
      await synth();
      expect(calls, isEmpty);
    });

    test('changed after the final: the old window is not pushed again, nothing stale', () async {
      await session('run', 'run-0001-abcd');
      bandSyncs();
      await pass(finalFig);
      expect(calls, hasLength(1));
      await db.update('sibling_session', {'end_ts': end - 600}, where: "id = 'run-0001-abcd'");
      // The strain push keeps a final as the last word, so there is no figure for
      // the new window to build on: nothing goes out for it, and not the old one.
      await pass(partialFig, at: now + 10);
      await synth(at: now + 20);
      expect(calls, hasLength(1));
      expect(calls.single.extras['end_ts'], end);
    });

    test('changed after the partial: the new window gets its own partial, once, never the old end', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      expect(calls, hasLength(1));
      await db.update('sibling_session', {'end_ts': end - 100}, where: "id = 'run-0001-abcd'");
      // Scored again for the new window (a different figure, so the strain push sends it).
      await pass(() => (strain: 12.5, covered: 0.9, after: false), at: now + 10);
      expect(calls, hasLength(2));
      expect(calls.last.extras['end_ts'], end - 100);
      expect(calls.last.extras['strain'], 12.5);
      expect(calls.last.extras['final'], false);
      await pass(() => (strain: 12.5, covered: 0.9, after: false), at: now + 20);
      expect(calls, hasLength(2));
    });

    test('a session edited again and again stops after a few windows', () async {
      await session('run', 'run-0001-abcd');
      for (var i = 0; i < 8; i++) {
        await db.update('sibling_session', {'end_ts': end - i * 60}, where: "id = 'run-0001-abcd'");
        // Scored fresh each time so the strain push follows the new window.
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(kHsStrainPushPref);
        await pass(partialFig, at: now + i * 10);
      }
      expect(calls.length, lessThanOrEqualTo(kHsSynthesisMaxWindows));
    });
  });

  group('a reset underneath', () {
    test('a reset that starts while rows are read: no call, no state written back', () async {
      await session('run', 'run-0001-abcd');
      await HsStrainPush.run(
        db: db,
        score: scorer(partialFig),
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      duringRead = () async {
        ResetGate.enter();
        ResetGate.leave();
      };
      await synth();
      expect(calls, isEmpty);
      expect((await SharedPreferences.getInstance()).getString(kHsSynthesisPushPref), isNull);
    });

    test('a reset in flight at the start: nothing is read or sent', () async {
      await session('run', 'run-0001-abcd');
      await HsStrainPush.run(
        db: db,
        score: scorer(partialFig),
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      ResetGate.enter();
      await synth();
      ResetGate.leave();
      expect(calls, isEmpty);
      expect(rowReads, 0);
    });

    test('a reset after the send, before its state is written: nothing is written back', () async {
      await session('run', 'run-0001-abcd');
      await HsStrainPush.run(
        db: db,
        score: scorer(partialFig),
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      await HsSynthesisPush.run(
        db: db,
        nowSec: now,
        transport: (pkg, extras) async {
          ResetGate.enter();
          ResetGate.leave();
          return HsStrainResult.sent;
        },
        installed: () async => installed,
        rows: (a, b) async => storedRows(a, b, lastTs: end + 1),
        zones: () async => (zones: zones, age: 30, ready: true),
      );
      expect((await SharedPreferences.getInstance()).getString(kHsSynthesisPushPref), isNull);
    });
  });

  group('what is not sent', () {
    test('no stored heart rate for the window (pruned): nothing, so a partial\'s fields are never wiped', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      bandSyncs();
      await HsStrainPush.run(
        db: db,
        score: scorer(finalFig),
        nowSec: now + 5,
        transport: strainTransport,
        installed: () async => installed,
      );
      await HsSynthesisPush.run(
        db: db,
        nowSec: now + 5,
        transport: transport,
        installed: () async => installed,
        rows: (a, b) async => const [],
        zones: () async => (zones: zones, age: 30, ready: true),
      );
      expect(calls, hasLength(1));
      expect(calls.single.extras['final'], false);
    });

    test('no profile: no zone split, the rest is sent', () async {
      hasZones = false;
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      expect(calls.single.extras.containsKey('zone_s'), isFalse);
      expect(calls.single.extras['avg_hr'], isA<int>());
    });

    test('recovery_eta_h has no source in HS and is never sent', () async {
      await session('run', 'run-0001-abcd');
      bandSyncs();
      await pass(finalFig);
      expect(calls.single.extras.containsKey('recovery_eta_h'), isFalse);
    });

    test('every payload that leaves passes the contract validator', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      bandSyncs();
      await pass(finalFig, at: now + 5);
      expect(calls, isNotEmpty);
      for (final c in calls) {
        expect(hsSynthesisPayloadValid(c.extras, now: now + 5), isTrue);
        expect(c.extras.keys.toSet().difference({
          'v', 'app', 'id', 'start_ts', 'end_ts', 'strain', 'covered', 'avg_hr', 'max_hr', 'zone_s',
          'hrr60_bpm', 'recovery_eta_h', 'final', 'scored_at', 'sent_at',
        }), isEmpty);
      }
    });
  });

  group('the sibling', () {
    test('error or not installed from the call: retried after a back-off, then given up', () async {
      // Ended long ago: past the cutoff, so every try is the same kind (the final).
      await session('run', 'run-0001-abcd', s: now - 103600, e: now - 100000);
      await HsStrainPush.run(
        db: db,
        score: scorer(partialFig),
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      result = HsStrainResult.error;
      await synth();
      expect(calls, hasLength(1));
      // Straight away again: inside the back-off.
      await synth(at: now + 1);
      expect(calls, hasLength(1));
      // Later passes keep trying, up to the cap and no further.
      for (var i = 1; i <= 20; i++) {
        await synth(at: now + i * 1000);
      }
      expect(calls, hasLength(kHsSynthesisMaxFails));
      result = HsStrainResult.sent;
      await synth(at: now + 99999);
      expect(calls, hasLength(kHsSynthesisMaxFails));
    });

    test('a failure then success sends once and stops', () async {
      await session('run', 'run-0001-abcd');
      await HsStrainPush.run(
        db: db,
        score: scorer(partialFig),
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      result = HsStrainResult.notInstalled;
      await synth();
      result = HsStrainResult.sent;
      await synth(at: now + 1000);
      await synth(at: now + 2000);
      expect(calls, hasLength(2));
    });

    test('a thrown transport does not escape', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      await HsSynthesisPush.run(
        db: db,
        nowSec: now + 5,
        transport: (p, e) async => throw StateError('channel'),
        installed: () async => installed,
        rows: (a, b) async => throw StateError('db'),
        zones: () async => throw StateError('db'),
      );
    });

    test('rejectedPayload is not retried for that kind', () async {
      await session('run', 'run-0001-abcd');
      result = HsStrainResult.rejectedPayload;
      await pass(partialFig);
      await synth(at: now + 100);
      await synth(at: now + 200);
      expect(calls, hasLength(1));
    });

    test('rejectedCaller stops that package for this app run, the other still gets it', () async {
      installed = {'app.runsupreme', 'app.runsolo.dogfood'};
      await session('run', 'run-0001-abcd');
      perPkg = {'app.runsupreme': HsStrainResult.rejectedCaller};
      await pass(partialFig);
      await synth(at: now + 100);
      expect(calls.where((c) => c.pkg == 'app.runsupreme'), hasLength(1));
      expect(calls.where((c) => c.pkg == 'app.runsolo.dogfood'), hasLength(1));
    });

    test('a failing package does not stop the other', () async {
      installed = {'app.runsupreme', 'app.runsolo.dogfood'};
      await session('run', 'run-0001-abcd');
      perPkg = {'app.runsupreme': HsStrainResult.error};
      await pass(partialFig);
      expect(calls.map((c) => c.pkg).toSet(), {'app.runsupreme', 'app.runsolo.dogfood'});
    });
  });

  group('review fixes', () {
    test('cold start: a final waits for the profile, a partial may go without zones, and the final then carries them', () async {
      hasZones = false; // profile not loaded yet
      await session('run', 'run-0001-abcd');
      bandSyncs();
      await pass(finalFig);
      expect(calls, isEmpty, reason: 'a final must not go without a field a later read supplies');
      hasZones = true;
      await synth(at: now + 5);
      expect(calls, hasLength(1));
      expect(calls.single.extras['final'], true);
      expect(calls.single.extras['zone_s'], isA<List<int>>());
    });

    test('cold start: the partial goes out without zones, the final later has them', () async {
      hasZones = false;
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      expect(calls.single.extras['final'], false);
      expect(calls.single.extras.containsKey('zone_s'), isFalse);
      hasZones = true;
      bandSyncs();
      await pass(finalFig, at: now + 5);
      expect(calls, hasLength(2));
      expect(calls.last.extras['zone_s'], isA<List<int>>());
    });

    test('only the start edited: the old strain figure is not paired with the new window', () async {
      await session('run', 'run-0001-abcd');
      bandSyncs();
      await pass(finalFig);
      expect(calls, hasLength(1));
      await db.update('sibling_session', {'start_ts': start + 600}, where: "id = 'run-0001-abcd'");
      await pass(finalFig, at: now + 10);
      await synth(at: now + 20);
      expect(calls, hasLength(1));
    });

    test('start edited after a partial: nothing until the strain push has the new window, then its own partial', () async {
      await session('run', 'run-0001-abcd');
      await pass(partialFig);
      await db.update('sibling_session', {'start_ts': start + 600}, where: "id = 'run-0001-abcd'");
      // Same figure: the strain push sends nothing, so its record is still of the old window.
      await pass(partialFig, at: now + 10);
      expect(calls, hasLength(1));
      await pass(() => (strain: 12.5, covered: 0.9, after: false), at: now + 20);
      expect(calls, hasLength(2));
      expect(calls.last.extras['start_ts'], start + 600);
      expect(calls.last.extras['strain'], 12.5);
    });

    test('a strain record without a start (older build) is not trusted', () async {
      await session('run', 'run-0001-abcd');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kHsStrainPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {'s': 9.0, 'f': false, 'c': 0.9, 'e': end},
        }),
      );
      await synth();
      expect(calls, isEmpty);
    });

    test('a window reset that sent nothing is not written to disk by another session\'s send', () async {
      await session('run', 'run-0001-abcd');
      await session('run', 'run-0002-abcd');
      bandSyncs();
      await pass(finalFig);
      expect(calls, hasLength(2));
      await db.update('sibling_session', {'end_ts': end - 600}, where: "id = 'run-0001-abcd'");
      await session('run', 'run-0003-abcd');
      await pass(finalFig, at: now + 10);
      expect(calls.where((c) => c.extras['id'] == 'run-0003-abcd'), hasLength(1));
      final saved = jsonDecode((await SharedPreferences.getInstance()).getString(kHsSynthesisPushPref)!) as Map;
      final one = saved['app.runsupreme|run:run-0001-abcd'] as Map;
      expect(one['f'], true);
      expect(one['e'], end);
      expect(one['w'], 1);
    });

    test('the clock going back does not stall a retry', () async {
      await session('run', 'run-0001-abcd');
      await HsStrainPush.run(
        db: db,
        score: scorer(partialFig),
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      result = HsStrainResult.error;
      await synth();
      expect(calls, hasLength(1));
      await synth(at: now - 500);
      expect(calls, hasLength(2));
    });

    test('one session whose rows cannot be read does not stop the others', () async {
      await session('run', 'run-0001-abcd');
      await session('run', 'run-0002-abcd', s: start + 100);
      await HsStrainPush.run(
        db: db,
        score: scorer(partialFig),
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      await HsSynthesisPush.run(
        db: db,
        nowSec: now,
        transport: transport,
        installed: () async => installed,
        rows: (a, b) async {
          if (a == start) throw StateError('read');
          return storedRows(a, b, lastTs: end + 1);
        },
        zones: () async => (zones: zones, age: 30, ready: true),
      );
      expect(calls.map((c) => c.extras['id']), ['run-0002-abcd']);
    });
  });

  group('the real start path', () {
    const ch = MethodChannel('openstrap/sibling_strain');
    final native = <String>[];
    var present = <String>['app.runsupreme'];

    setUp(() {
      native.clear();
      present = ['app.runsupreme'];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
        native.add(call.method);
        if (call.method == 'installed') return present;
        return 'sent';
      });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
    });

    test('with the scorer wired at startup a derive-time pass scores and sends the strain figure', () async {
      await session('run', 'run-0001-abcd');
      HsStrainPush.scorer = scorer(partialFig);
      await HsStrainPush.runDefault();
      expect(native.where((m) => m == 'pushStrain'), hasLength(1));
    });

    test('without it nothing is scored, which is why startup wires it', () async {
      await session('run', 'run-0001-abcd');
      await HsStrainPush.runDefault();
      expect(native, isEmpty);
    });

    test('only Gym packages installed: the post-run pass does nothing', () async {
      present = ['app.gymsupreme'];
      await session('run', 'run-0001-abcd');
      await HsSynthesisPush.runDefault();
      expect(native.where((m) => m == 'pushSynthesis'), isEmpty);
    });

    test('derive-time nudges: the first runs a pass at once, one inside the minute does not', () async {
      present = [];
      HsStrainPush.scorer = scorer(partialFig);
      HsSynthesisPush.onDayComputed(nowSec: 1000000);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(native.where((m) => m == 'installed'), hasLength(1));
      HsSynthesisPush.onDayComputed(nowSec: 1000010);
      HsSynthesisPush.onDayComputed(nowSec: 1000020);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(native.where((m) => m == 'installed'), hasLength(1), reason: 'inside the 60 s gap');
      HsSynthesisPush.resetForTest(); // cancels the trailing pass
    });

    test('the gap: waits out the rest of the minute, runs at once after it or when the clock went back', () {
      expect(hsSynthesisDeriveWaitSec(lastPass: 1000, now: 1010), 50);
      expect(hsSynthesisDeriveWaitSec(lastPass: 1000, now: 1060), 0);
      expect(hsSynthesisDeriveWaitSec(lastPass: 1000, now: 5000), lessThan(0));
      expect(hsSynthesisDeriveWaitSec(lastPass: 1000, now: 900), 0);
      expect(hsSynthesisDeriveWaitSec(lastPass: 0, now: 1766000000), lessThan(0));
    });
  });

  group('reset and start ordering', () {
    const ch = MethodChannel('openstrap/sibling_strain');
    final native = <String>[];

    setUp(() {
      native.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
        native.add(call.method);
        return call.method == 'installed' ? ['app.runsupreme'] : 'sent';
      });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
    });

    test('a reset entered while the strain pass scores: nothing is sent, nothing is written', () async {
      await session('run', 'run-0001-abcd');
      await HsStrainPush.run(
        db: db,
        score: (a, b) async {
          ResetGate.enter();
          ResetGate.leave();
          return partialFig();
        },
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      expect(strainCalls, isEmpty);
      expect((await SharedPreferences.getInstance()).getString(kHsStrainPushPref), isNull);
    });

    test('a reset in flight at the start of a strain pass: nothing is read', () async {
      await session('run', 'run-0001-abcd');
      var scored = 0;
      ResetGate.enter();
      await HsStrainPush.run(
        db: db,
        score: (a, b) async {
          scored++;
          return partialFig();
        },
        nowSec: now,
        transport: strainTransport,
        installed: () async => installed,
      );
      ResetGate.leave();
      expect(scored, 0);
      expect(strainCalls, isEmpty);
    });

    test('a derive during a reset starts nothing; one pending when it begins is dropped', () async {
      HsSynthesisPush.onDayComputed(nowSec: 1000000);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(native.where((m) => m == 'installed'), isEmpty, reason: 'no scorer wired: nothing runs');
      HsStrainPush.scorer = scorer(partialFig);
      HsSynthesisPush.resetForTest();
      HsSynthesisPush.onDayComputed(nowSec: 2000000);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final base = native.where((m) => m == 'installed').length;
      expect(base, 1);
      // A second derive inside the minute waits on the timer.
      HsSynthesisPush.onDayComputed(nowSec: 2000001, waitOverride: const Duration(milliseconds: 50));
      expect(HsSynthesisPush.hasPending, isTrue);
      ResetGate.enter();
      ResetGate.leave();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(native.where((m) => m == 'installed').length, base, reason: 'the pass waiting across a reset is dropped');
      // During a reset a derive does nothing at all.
      ResetGate.enter();
      HsSynthesisPush.resetForTest();
      HsStrainPush.scorer = scorer(partialFig);
      HsSynthesisPush.onDayComputed(nowSec: 3000000);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      ResetGate.leave();
      expect(native.where((m) => m == 'installed').length, base);
    });

    test('the trailing pass does fire when no reset came', () async {
      HsStrainPush.scorer = scorer(partialFig);
      HsSynthesisPush.onDayComputed(nowSec: 2000000);
      HsSynthesisPush.onDayComputed(nowSec: 2000001, waitOverride: const Duration(milliseconds: 50));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(native.where((m) => m == 'installed').length, 2);
      expect(HsSynthesisPush.hasPending, isFalse);
    });

    test('"forget everything" drops a pending pass', () async {
      HsStrainPush.scorer = scorer(partialFig);
      HsSynthesisPush.onDayComputed(nowSec: 2000000);
      HsSynthesisPush.onDayComputed(nowSec: 2000001, waitOverride: const Duration(seconds: 30));
      expect(HsSynthesisPush.hasPending, isTrue);
      await hsForgetKnown();
      expect(HsSynthesisPush.hasPending, isFalse);
    });

    test('before the scorer is wired (profile and sensor sources not loaded) a pass makes no native call at all', () async {
      await session('run', 'run-0001-abcd');
      await HsStrainPush.runDefault();
      expect(native, isEmpty);
      HsStrainPush.scorer = scorer(partialFig);
      await HsStrainPush.runDefault();
      expect(native.first, 'installed');
      expect(native.indexOf('pushStrain'), greaterThan(0));
    });

    test('rejectedCaller leaves no state behind', () async {
      await session('run', 'run-0001-abcd');
      result = HsStrainResult.rejectedCaller;
      await pass(partialFig);
      expect(calls, hasLength(1));
      expect((await SharedPreferences.getInstance()).getString(kHsSynthesisPushPref), isNull);
    });
  });

  group('the decision', () {
    test('hsSynthesisNext: one send worth making, or none', () {
      HsSynthesisKind n({bool sent = true, bool sf = false, bool settled = false, bool c = false, bool p = false, bool f = false}) =>
          hsSynthesisNext(strainSent: sent, strainFinal: sf, settled: settled, cutoff: c, partialSent: p, finalSent: f);
      expect(n(sent: false), HsSynthesisKind.none);
      expect(n(), HsSynthesisKind.partial);
      expect(n(p: true), HsSynthesisKind.none);
      expect(n(sf: true, settled: true), HsSynthesisKind.finalPush);
      expect(n(sf: true, settled: true, p: true), HsSynthesisKind.finalPush);
      expect(n(sf: true, settled: true, f: true), HsSynthesisKind.none);
      expect(n(sf: true, settled: true, p: true, f: true), HsSynthesisKind.none);
      // Settled but the strain figure is not final yet: wait, at most a partial.
      expect(n(settled: true), HsSynthesisKind.partial);
      expect(n(settled: true, p: true), HsSynthesisKind.none);
      // Strain final but the tail is not settled: the partial only.
      expect(n(sf: true, p: true), HsSynthesisKind.none);
      expect(n(f: true), HsSynthesisKind.none);
      // The cutoff: a final whatever the strain or the tail say, but only for a sent window, once.
      expect(n(c: true), HsSynthesisKind.finalPush);
      expect(n(c: true, p: true), HsSynthesisKind.finalPush);
      expect(n(c: true, f: true), HsSynthesisKind.none);
      expect(n(c: true, sent: false), HsSynthesisKind.none);
    });

    test('back-off grows and is capped', () {
      expect(hsSynthesisBackoffSec(0), 0);
      expect(hsSynthesisBackoffSec(1), 30);
      expect(hsSynthesisBackoffSec(2), 60);
      expect(hsSynthesisBackoffSec(3), 120);
      expect(hsSynthesisBackoffSec(6), 600);
      expect(hsSynthesisBackoffSec(50), 600);
    });

    test('the Run packages are the strain push\'s Run packages', () {
      expect(kHsSynthesisTargets, kHsStrainTargets['run']);
    });
  });

  group('strain scale v2 re-push', () {
    test('re-pushes final once when sibling strain is v2 and synthesis entry is not', () async {
      await session('run', 'run-0001-abcd');
      bandSyncs();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kHsStrainPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {
            's': 14.3, 'f': true, 'c': 0.99, 'st': start, 'e': end, 'v': kHsStrainPushScaleVersion,
          },
        }),
      );
      await prefs.setString(
        kHsSynthesisPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {'st': start, 'e': end, 'w': 1, 'f': true},
        }),
      );
      await synth();
      expect(calls, hasLength(1));
      expect(calls.single.extras['final'], true);
      expect(calls.single.extras['strain'], 14.3);
      final saved = jsonDecode(prefs.getString(kHsSynthesisPushPref)!) as Map;
      expect((saved['app.runsupreme|run:run-0001-abcd'] as Map)['v'], kHsStrainPushScaleVersion);
      // Next pass does not push again.
      await synth();
      expect(calls, hasLength(1));
    });

    test('does not re-push when raw heart rate is pruned', () async {
      await session('run', 'run-0001-abcd');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kHsStrainPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {
            's': 14.3, 'f': true, 'c': 0.99, 'st': start, 'e': end, 'v': kHsStrainPushScaleVersion,
          },
        }),
      );
      await prefs.setString(
        kHsSynthesisPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {'st': start, 'e': end, 'w': 1, 'f': true},
        }),
      );
      await HsSynthesisPush.run(
        db: db,
        nowSec: now,
        transport: transport,
        installed: () async => installed,
        rows: (a, b) async => const [],
        zones: () async => (zones: zones, age: 30, ready: true),
      );
      expect(calls, isEmpty);
    });

    test('does not re-push when a legacy strain entry settled without a new push', () async {
      await session('run', 'run-0001-abcd');
      bandSyncs();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kHsStrainPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {
            's': 10.0, 'f': true, 'c': 0.98, 'st': start, 'e': end,
          },
        }),
      );
      await prefs.setString(
        kHsSynthesisPushPref,
        jsonEncode({
          'app.runsupreme|run:run-0001-abcd': {'st': start, 'e': end, 'w': 1, 'f': true},
        }),
      );
      await pass(() => (strain: 12.1, covered: 0.85, after: true));
      expect(strainCalls, isEmpty);
      expect(calls, isEmpty);
    });
  });
}
