// A Run session the strap also measured is scored from the strap's heart rate.
// Synthetic data.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/strain_scale.dart' show oldStrainToNew;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/models.dart';
import 'package:openstrap_edge/hs/detection_gate.dart';
import 'package:openstrap_edge/hs/run_strain.dart';
import 'package:openstrap_edge/hs/timeline.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 1 Hz HR at 150 bpm from [start].
Future<void> _seedHr(int start, int seconds) => LocalDb.commitSyncBatch([
      for (var ts = start; ts < start + seconds; ts++)
        RawRecord(counter: ts, packetType: 47, hex: 'run$ts', capturedAt: ts * 1000, recTs: ts),
    ], [
      for (var ts = start; ts < start + seconds; ts++)
        Sample(
          tsEpoch: ts,
          counter: ts,
          hr: 150,
          rrIntervalsMs: const [],
          ax: 0,
          ay: 0,
          az: 0,
          spo2RedRaw: 0,
          spo2IrRaw: 0,
          skinTempRaw: 0,
        ),
    ], deviceFamily: 'gen4');

void main() {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final run = (start: now - 7200, end: now - 5400, app: 'run', strain: 4.0, estimated: true);
  final key = '${run.start}-${run.end}';

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await LocalDb.close();
    LocalDb.dbName = 'hs_run_strain_test.db';
    await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    for (var d = 1; d <= 7; d++) {
      await LocalDb.putMetricSeriesValue('2023-01-0$d', 'quiet_hrr', 0.20);
    }
  });
  tearDownAll(() async => LocalDb.close());
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('scoring a window', () {
    final repo = LocalRepositoryImpl(
        getProfileMap: () => {'age': 30, 'weight_kg': 75.0, 'height_cm': 180.0, 'sex': 'm', 'resting_hr': 55});

    test('covered by heart rate: a strain, and nothing saved', () async {
      await _seedHr(1700000000, 1800);
      final got = (await repo.windowScore(1700000000, 1700001800))!;
      expect(got.strain, greaterThan(0));
      expect(got.covered, closeTo(1, 0.01));
      expect(await LocalDb.sessionsInRange(0, 1 << 40), isEmpty);
    });

    test('under four fifths covered: no figure', () async {
      await _seedHr(1700100000, 900);
      final got = (await repo.windowScore(1700100000, 1700101800))!;
      expect(got.strain, isNull);
      expect(got.covered, closeTo(0.5, 0.01));
    });

    test('no heart rate: no figure', () async {
      expect((await repo.windowScore(1700200000, 1700201800))?.strain, isNull);
    });

    test('a partly synced run is scored again until heart rate lands after it', () async {
      final start = now - 20000, end = start + 1800;
      final row = (start: start, end: end, app: 'run', strain: 4.0, estimated: true);
      Future<HsRecorded> look() async => (await hsMeasuredRecorded([row], repo.windowScore)).single;

      await _seedHr(start, 1530); // 85%
      final partial = await look();
      expect(partial.strain, isNot(4.0));
      expect(partial.estimated, isTrue); // gaps: still marked
      await _seedHr(start + 1530, 270);
      final whole = await look();
      expect(whole.strain, greaterThan(partial.strain!));
      expect(whole.estimated, isFalse);
    });

    test('once heart rate lands after the run the figure is frozen', () async {
      final start = now - 12000, end = start + 1800;
      final row = (start: start, end: end, app: 'run', strain: 4.0, estimated: true);
      Future<HsRecorded> look() async => (await hsMeasuredRecorded([row], repo.windowScore)).single;

      await _seedHr(start, 1530);
      await _seedHr(end + 60, 10);
      final first = await look();
      await _seedHr(start + 1530, 270);
      expect(await look(), first);
    });
  });

  group('on recorded sessions', () {
    Future<HsWindowScore?> nine(int a, int b) async => (strain: 9.0, covered: 1.0, after: false);
    Future<HsWindowScore?> none(int a, int b) async => null;

    test('a Run takes the measured figure, a Gym session keeps its own', () async {
      final gym = (start: run.start, end: run.end, app: 'gym', strain: 3.0, estimated: true);
      expect(await hsMeasuredRecorded([run, gym], nine), [
        (start: run.start, end: run.end, app: 'run', strain: 9.0, estimated: false),
        gym,
      ]);
    });

    test('a window the phone was only told about (no figure) is scored, so hiding its strap copy keeps the load', () async {
      final told = (start: run.start, end: run.end, app: 'gym', strain: null, estimated: true);
      expect((await hsMeasuredRecorded([told], nine)).single.strain, 9.0);
    });

    test('no figure: the estimate stands', () async {
      expect(await hsMeasuredRecorded([run], none), [run]);
    });

    test('the figure outlives the raw heart rate', () async {
      await hsMeasuredRecorded([run], nine);
      expect((await hsMeasuredRecorded([run], none)).single.strain, 9.0);
    });

    test('a fully covered figure is not replaced', () async {
      await hsMeasuredRecorded([run], nine);
      final later = await hsMeasuredRecorded([run], (a, b) async => (strain: 12.0, covered: 1.0, after: true));
      expect(later.single.strain, 9.0);
    });

    test('less heart rate than before never replaces a figure', () async {
      await hsMeasuredRecorded([run], (a, b) async => (strain: 8.0, covered: 0.9, after: false));
      final pruned = await hsMeasuredRecorded([run], (a, b) async => (strain: null, covered: 0.0, after: true));
      expect(pruned.single.strain, 8.0);
    });

    test('no heart rate with later data is remembered, so it is not queried again', () async {
      var asked = 0;
      Future<HsWindowScore?> empty(int a, int b) async {
        asked++;
        return (strain: null, covered: 0.0, after: true);
      }

      await hsMeasuredRecorded([run], empty);
      expect(await hsMeasuredRecorded([run], empty), [run]);
      expect(asked, 1);
    });

    test('a scorer that throws costs nothing', () async {
      expect(await hsMeasuredRecorded([run], (a, b) => throw StateError('no table')), [run]);
    });

    test('old figures are dropped, and unlinking forgets them all', () async {
      SharedPreferences.setMockInitialValues({kHsRunStrainPref: '{"1000-2000":{"s":5.0,"c":1.0,"f":true}}'});
      await hsMeasuredRecorded([run], nine);
      final prefs = await SharedPreferences.getInstance();
      expect((jsonDecode(prefs.getString(kHsRunStrainPref)!) as Map).keys, [key]);
      await hsForgetKnown();
      expect(prefs.containsKey(kHsRunStrainPref), isFalse);
    });

    test('the Activity list row is measured too', () async {
      DateTime at(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000);
      final row = HsSession(
          start: at(run.start), end: at(run.end), kind: 'run', from: HsFrom.run, strain: 4.0, estimated: true);
      final got = (await hsMeasuredTimeline([row], nine)).single;
      expect((got.strain, got.estimated, got.from), (9.0, false, HsFrom.run));
    });

    test('legacy pre-v145 finalized entry with raw HR is re-scored once and stamped v2', () async {
      SharedPreferences.setMockInitialValues({
        kHsRunStrainPref: jsonEncode({
          key: {'s': 10.0, 'c': 1.0, 'f': true},
        }),
      });
      var asked = 0;
      Future<HsWindowScore?> rescore(int a, int b) async {
        asked++;
        return (strain: 14.6, covered: 1.0, after: true);
      }

      final first = await hsMeasuredRecorded([run], rescore);
      expect(first.single.strain, closeTo(14.6, 1e-9));
      expect(asked, 1);

      final prefs = await SharedPreferences.getInstance();
      final stored =
          (jsonDecode(prefs.getString(kHsRunStrainPref)!) as Map)[key] as Map;
      expect(stored['v'], kHsRunStrainScaleVersion);

      // Second call skips the already-finalized v2 entry.
      final second = await hsMeasuredRecorded([run], rescore);
      expect(second.single.strain, closeTo(14.6, 1e-9));
      expect(asked, 1);
    });

    test('legacy pre-v145 finalized entry without raw HR is mapped once and never twice', () async {
      SharedPreferences.setMockInitialValues({
        kHsRunStrainPref: jsonEncode({
          key: {'s': 10.0, 'c': 1.0, 'f': true},
        }),
      });
      final expected = oldStrainToNew(10.0);

      final first = await hsMeasuredRecorded([run], none);
      expect(first.single.strain, closeTo(expected, 1e-9));

      // Second call must not map a second time.
      final second = await hsMeasuredRecorded([run], none);
      expect(second.single.strain, closeTo(expected, 1e-9));
    });

    test('kill in the middle of kHsRunStrainPref migration never converts twice or drops any', () async {
      final run1 = (start: now - 14400, end: now - 12600, app: 'run', strain: 4.0, estimated: true);
      final run2 = (start: now - 10800, end: now - 9000, app: 'run', strain: 4.0, estimated: true);
      final k1 = '${run1.start}-${run1.end}';
      final k2 = '${run2.start}-${run2.end}';
      SharedPreferences.setMockInitialValues({
        kHsRunStrainPref: jsonEncode({
          k1: {'s': 10.0, 'c': 1.0, 'f': true},
          k2: {'s': 14.0, 'c': 1.0, 'f': true},
        }),
      });

      hsRunStrainDebugAfterMigrate = (k) async {
        if (k == k1) throw StateError('simulated kill after run1');
      };
      addTearDown(() => hsRunStrainDebugAfterMigrate = null);

      // Aborted mid-pass after run1 is persisted with v2.
      await hsMeasuredRecorded([run1, run2], none);
      final prefs = await SharedPreferences.getInstance();
      final mid = jsonDecode(prefs.getString(kHsRunStrainPref)!) as Map;
      expect((mid[k1] as Map)['v'], kHsRunStrainScaleVersion);
      expect(((mid[k1] as Map)['s'] as num).toDouble(), closeTo(oldStrainToNew(10.0), 1e-9));
      expect((mid[k2] as Map)['v'], isNull);
      expect(((mid[k2] as Map)['s'] as num).toDouble(), closeTo(14.0, 1e-9));

      // Resume after restart: run1 is untouched, run2 is migrated once.
      hsRunStrainDebugAfterMigrate = null;
      final after = await hsMeasuredRecorded([run1, run2], none);
      expect(after[0].strain, closeTo(oldStrainToNew(10.0), 1e-9));
      expect(after[1].strain, closeTo(oldStrainToNew(14.0), 1e-9));

      final done = jsonDecode(prefs.getString(kHsRunStrainPref)!) as Map;
      expect((done[k1] as Map)['v'], kHsRunStrainScaleVersion);
      expect((done[k2] as Map)['v'], kHsRunStrainScaleVersion);
    });

    test('D6: missing or throwing scorer never mutates or stamps v2 on legacy entries', () async {
      SharedPreferences.setMockInitialValues({
        kHsRunStrainPref: jsonEncode({
          key: {'s': 10.0, 'c': 1.0, 'f': true},
        }),
      });
      final prefs = await SharedPreferences.getInstance();

      // Missing scorer (`null`): legacy entry must stay untouched and unstamped.
      await hsMeasuredRecorded([run], null);
      var stored = (jsonDecode(prefs.getString(kHsRunStrainPref)!) as Map)[key] as Map;
      expect(stored['v'], isNull);
      expect((stored['s'] as num).toDouble(), 10.0);

      // Throwing scorer (transient DB error): still untouched and unstamped.
      await hsMeasuredRecorded([run], (a, b) async => throw StateError('db busy'));
      stored = (jsonDecode(prefs.getString(kHsRunStrainPref)!) as Map)[key] as Map;
      expect(stored['v'], isNull);
      expect((stored['s'] as num).toDouble(), 10.0);

      // Live scorer arrives later and re-scores from raw HR with walking cadence.
      final live = await hsMeasuredRecorded(
        [run],
        (a, b) async => (strain: 15.3, covered: 1.0, after: true),
      );
      expect(live.single.strain, closeTo(15.3, 1e-9));
      stored = (jsonDecode(prefs.getString(kHsRunStrainPref)!) as Map)[key] as Map;
      expect(stored['v'], kHsRunStrainScaleVersion);
      expect((stored['s'] as num).toDouble(), closeTo(15.3, 1e-9));
    });

    test('D6: concurrent _measure calls serialize without clobbering each other', () async {
      final run1 = (start: now - 14400, end: now - 12600, app: 'run', strain: 4.0, estimated: true);
      final run2 = (start: now - 10800, end: now - 9000, app: 'run', strain: 4.0, estimated: true);
      final k1 = '${run1.start}-${run1.end}';
      final k2 = '${run2.start}-${run2.end}';
      SharedPreferences.setMockInitialValues({
        kHsRunStrainPref: jsonEncode({
          k1: {'s': 10.0, 'c': 1.0, 'f': true},
          k2: {'s': 12.0, 'c': 1.0, 'f': true},
        }),
      });

      final gate = Completer<void>();
      final first = hsMeasuredRecorded([run1], (a, b) async {
        await gate.future;
        return (strain: 14.2, covered: 1.0, after: true);
      });
      final second = hsMeasuredRecorded([run2], (a, b) async {
        return (strain: 16.4, covered: 1.0, after: true);
      });
      gate.complete();
      await Future.wait([first, second]);

      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString(kHsRunStrainPref)!) as Map;
      expect((saved[k1] as Map)['v'], kHsRunStrainScaleVersion);
      expect(((saved[k1] as Map)['s'] as num).toDouble(), closeTo(14.2, 1e-9));
      expect((saved[k2] as Map)['v'], kHsRunStrainScaleVersion);
      expect(((saved[k2] as Map)['s'] as num).toDouble(), closeTo(16.4, 1e-9));
    });

    test('D6: ResetGate stops a call in flight from writing wiped entries back', () async {
      addTearDown(ResetGate.resetForTest);
      SharedPreferences.setMockInitialValues({
        kHsRunStrainPref: jsonEncode({
          key: {'s': 10.0, 'c': 1.0, 'f': true},
        }),
      });
      final prefs = await SharedPreferences.getInstance();

      await hsMeasuredRecorded([run], (a, b) async {
        // Simulate a data reset completing while the scorer is awaiting DB.
        ResetGate.enter();
        await prefs.remove(kHsRunStrainPref);
        ResetGate.leave();
        return (strain: 14.8, covered: 1.0, after: true);
      });

      expect(prefs.containsKey(kHsRunStrainPref), isFalse);
    });
  });
}
