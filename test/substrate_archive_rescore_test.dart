// WP3 — substrate_archive read support for kAlgoVersion rescore.
//
// Pins the read-side contracts:
//   1. Archived days (compressed in `substrate_archive`, pruned from live
//      `decoded_onehz`/`decoded_rr`) are discovered and re-derived by
//      `DerivationEngine` when no `kAlgoVersion` finalized row exists.
//   2. Live-wins merge across an archive/live boundary matches
//      `SubstrateArchiveCodec.merge` (live 1 Hz wins per (device_id, ts_ms),
//      and a live second clears archived beats for that second).
//   3. Imported WHOOP days (`imported = 1`) are never overwritten or touched.
//   4. When archive coverage is missing (archive off or evicted), the prune
//      guard continues to protect existing night results from clobbering.
//   5. Backup/restore safety: auto-backup (`includeSubstrateArchive: false`)
//      preserves derived rows without spurious re-derive on restore; manual
//      export (`includeSubstrateArchive: true`) preserves archived buckets so
//      re-derivation still works after restore.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/adapters/signals.dart' show InputSignal;
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/inputs/canonical.dart'
    show flagOnOrPrimary;
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/substrate_archive.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/synthetic_day.dart';

const _profile = Profile(ageYears: 46, weightKg: 82, heightCm: 180, sex: 'm');

/// Inserts synthetic 1 Hz + RR rows directly in one SQLite transaction per day
/// (20x faster than raw-frame `commitSyncBatch` while populating the exact
/// canonical columns `DerivationEngine` and `SubstrateArchive` read).
Future<void> _ingestSyntheticDays(
  List<SyntheticDay> days, {
  String family = 'gen5',
}) async {
  final db = await LocalDb.instance;
  final t0 = SyntheticDay.sec(days.first.start);
  for (var k = 0; k < days.length; k++) {
    final d = days[k];
    final from = SyntheticDay.sec(k == 0 ? d.start : days[k - 1].end);
    final to = SyntheticDay.sec(d.end);
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var t = from; t < to; t++) {
        final counter = t - t0 + 1;
        final (ax, ay, az) = d.accel[t]!;
        batch.insert('decoded_onehz', {
          'device_id': '',
          'ts_ms': t * 1000,
          'rec_ts': t,
          'counter': counter,
          'hr': d.hr[t]!,
          'ax': ax,
          'ay': ay,
          'az': az,
          'skin_temp_raw': d.stage.containsKey(t)
              ? 30400 + t % 13
              : 30150 + t % 7,
          'device_family': family,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        final beats = d.rr[t]!;
        for (var bi = 0; bi < beats.length; bi++) {
          batch.insert('decoded_rr', {
            'device_id': '',
            'ts_ms': t * 1000,
            'rec_ts': t,
            'beat_index': bi,
            'rr_ts_ms': t * 1000,
            'rr_ms': beats[bi],
            'device_family': family,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      await batch.commit(noResult: true);
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const dbName = 'substrate_archive_rescore_test.db';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await LocalDb.close();
    LocalDb.dbName = dbName;
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, dbName));
  });

  tearDown(() async {
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, dbName));
  });

  test(
    'archived days re-derive at kAlgoVersion with identical night scalars and preserve WHOOP imports',
    () async {
      final days = [
        SyntheticDay(DateTime(2026, 7, 13)),
        SyntheticDay(DateTime(2026, 7, 14)),
        SyntheticDay(DateTime(2026, 7, 15)),
      ];
      await _ingestSyntheticDays(days);

      // 1. Seed a WHOOP imported day that must never be touched.
      const whoopDay = '2026-07-01';
      const whoopPayload =
          '{"date":"$whoopDay","imported":true,"source":"whoop_export",'
          '"scalars":{"rhr":57.0,"rmssd":40.5,"tst_min":390.0}}';
      await LocalDb.putDayResult(
        dayId: whoopDay,
        algoVersion: kAlgoVersion - 1,
        payloadJson: whoopPayload,
        windowJson: '{}',
        finalized: true,
        rhr: 57.0,
        rmssd: 40.5,
        readiness: 62.0,
      );

      // 2. Derive live first to capture ground-truth scalars for 2026-07-14.
      final engine = DerivationEngine();
      await engine.runDays(_profile, {
        '2026-07-13',
        '2026-07-14',
        '2026-07-15',
      }, force: true);
      final liveDay14 = await LocalDb.dayResult('2026-07-14');
      expect(liveDay14, isNotNull);
      final liveRhr = (liveDay14!['rhr'] as num?)?.toDouble();
      final liveRmssd = (liveDay14['rmssd'] as num?)?.toDouble();
      expect(liveRhr, isNotNull, reason: 'synthetic day must produce RHR');
      expect(liveRmssd, isNotNull, reason: 'synthetic day must produce RMSSD');

      // 3. Simulate an older-version DB where 2026-07-13 and 2026-07-14 were
      //    archived & pruned from decoded_onehz/decoded_rr, leaving only
      //    2026-07-15 live, and only kAlgoVersion-1 day_result rows on disk.
      final cutoff = SyntheticDay.sec(DateTime(2026, 7, 15));
      await LocalDb.pruneDecodedBeforeRecTs(
        cutoff,
        archive: const SubstrateArchivePolicy(90),
        cursorName: LocalDb.kDecodedPrunedBeforeCursor,
      );
      final db = await LocalDb.instance;
      final archivedCount =
          (await db.rawQuery(
                'SELECT COUNT(*) AS n FROM substrate_archive',
              )).first['n']
              as int;
      expect(
        archivedCount,
        greaterThan(0),
        reason: 'older buckets must archive',
      );

      // Downgrade stored day_results to kAlgoVersion - 1 to simulate upgrade.
      await db.update(
        'day_result',
        {'algo_version': kAlgoVersion - 1, 'rhr': 41.0, 'rmssd': 99.0},
        where: 'day_id IN (?, ?)',
        whereArgs: ['2026-07-13', '2026-07-14'],
      );
      await db.delete('sleep_session_candidates');

      // Verify archive discovery sees the archived day.
      final archivedDays = await LocalDb.archivedRecTsMaxByDay();
      expect(archivedDays.containsKey('2026-07-14'), isTrue);

      // 4. Run heavy derive on upgrade: archived 2026-07-14 must re-derive at
      //    kAlgoVersion and reproduce the exact live scalars.
      await engine.run(_profile, heavy: true);

      final rescored14 = await LocalDb.dayResult('2026-07-14');
      expect(rescored14, isNotNull);
      expect((rescored14!['algo_version'] as num).toInt(), kAlgoVersion);
      expect((rescored14['rhr'] as num).toDouble(), closeTo(liveRhr!, 1e-6));
      expect(
        (rescored14['rmssd'] as num).toDouble(),
        closeTo(liveRmssd!, 1e-6),
      );

      // 5. Imported WHOOP day stayed byte-identical.
      final whoopAfter = await LocalDb.dayResult(whoopDay);
      expect(whoopAfter, isNotNull);
      expect(whoopAfter!['payload_json'], whoopPayload);
      expect((whoopAfter['imported'] as num).toInt(), 1);
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    'live-wins merge across archive/live boundary overrides HR and clears archived beats',
    () async {
      final db = await LocalDb.instance;
      final t0 = DateTime.utc(2026, 7, 13, 12).millisecondsSinceEpoch ~/ 1000;
      await db.transaction((txn) async {
        for (var i = 0; i < 10; i++) {
          final t = t0 + i;
          await txn.insert('decoded_onehz', {
            'device_id': '',
            'ts_ms': t * 1000,
            'rec_ts': t,
            'counter': i + 1,
            'hr': 60,
            'ax': 0.0,
            'ay': 0.0,
            'az': 1.0,
            'device_family': 'gen5',
          });
          await txn.insert('decoded_rr', {
            'device_id': '',
            'ts_ms': t * 1000,
            'rec_ts': t,
            'beat_index': 0,
            'rr_ts_ms': t * 1000,
            'rr_ms': 1000,
            'device_family': 'gen5',
          });
        }
      });
      // Archive all 10 seconds, then re-write second t0+5 live with hr=72 and NO beats.
      await LocalDb.pruneDecodedBeforeRecTs(
        t0 + 86400,
        archive: const SubstrateArchivePolicy(90),
      );
      await db.insert('decoded_onehz', {
        'device_id': '',
        'ts_ms': (t0 + 5) * 1000,
        'rec_ts': t0 + 5,
        'counter': 99,
        'hr': 72,
        'ax': 0.0,
        'ay': 0.0,
        'az': 1.0,
        'device_family': 'gen5',
      });

      final sub = await DerivationEngine().debugLoadSubstrate(
        t0,
        t0 + 9,
        day: '2026-07-13',
      );
      expect(sub.length, 10);
      expect(sub.hr[5], 72, reason: 'live 1 Hz row must win over archived row');
      expect(sub.hr[4], 60, reason: 'unmodified archived seconds stay intact');
      // Archived beat at t0+5 was cleared by the live rewrite; other 9 remain.
      expect(sub.rrMs.length, 9);
    },
  );

  test(
    'prune guard still protects existing night when archive is absent',
    () async {
      final days = [
        SyntheticDay(DateTime(2026, 7, 13)),
        SyntheticDay(DateTime(2026, 7, 14)),
      ];
      await _ingestSyntheticDays(days);

      final engine = DerivationEngine();
      await engine.runDays(_profile, {'2026-07-13', '2026-07-14'}, force: true);
      final before = await LocalDb.dayResult('2026-07-14');
      expect(before?['rhr'], isNotNull);

      // Prune with archive OFF (0 buckets archived) halfway through night of 14th.
      final midNightCutoff = SyntheticDay.sec(DateTime(2026, 7, 14, 4));
      await LocalDb.pruneDecodedBeforeRecTs(
        midNightCutoff,
        archive: const SubstrateArchivePolicy(0),
        cursorName: LocalDb.kDecodedPrunedBeforeCursor,
      );
      final db = await LocalDb.instance;
      await db.delete('sleep_session_candidates');

      // Re-deriving must decline because neither live nor archive covers the night.
      await engine.runDays(_profile, {'2026-07-14'}, force: true);
      final after = await LocalDb.dayResult('2026-07-14');
      expect(after?['rhr'], before?['rhr']);
      expect(after?['rmssd'], before?['rmssd']);
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    'auto-backup strip vs manual export keep archive safely across restore',
    () async {
      final days = [
        SyntheticDay(DateTime(2026, 7, 13)),
        SyntheticDay(DateTime(2026, 7, 14)),
        SyntheticDay(DateTime(2026, 7, 15)),
      ];
      await _ingestSyntheticDays(days);
      final engine = DerivationEngine();
      await engine.runDays(_profile, {
        '2026-07-13',
        '2026-07-14',
        '2026-07-15',
      }, force: true);
      final orig14 = await LocalDb.dayResult('2026-07-14');
      expect(orig14?['rhr'], isNotNull);

      final cutoff = SyntheticDay.sec(DateTime(2026, 7, 15));
      await LocalDb.pruneDecodedBeforeRecTs(
        cutoff,
        archive: const SubstrateArchivePolicy(90),
        cursorName: LocalDb.kDecodedPrunedBeforeCursor,
      );

      final tmp = Directory.systemTemp.createTempSync('hs_arch_backup_test_');
      try {
        final autoPath = await LocalDb.exportCopy(
          into: tmp,
          includeSubstrateArchive: false,
        );
        final manualPath = await LocalDb.exportCopy(
          into: tmp,
          includeSubstrateArchive: true,
        );

        // Restore auto-backup into a fresh DB: 0 archive buckets, derived row intact.
        await LocalDb.close();
        LocalDb.dbName = 'substrate_archive_rescore_auto_restore.db';
        final dir = await databaseFactory.getDatabasesPath();
        final autoDbPath = p.join(dir, LocalDb.dbName);
        await databaseFactory.deleteDatabase(autoDbPath);
        await LocalDb.importFromDbFile(autoPath);
        expect(await LocalDb.archivedRecTsMaxByDay(), isEmpty);
        await engine.run(_profile, heavy: true);
        final restoredAuto14 = await LocalDb.dayResult('2026-07-14');
        expect(restoredAuto14?['rhr'], orig14?['rhr']);
        await LocalDb.close();
        await databaseFactory.deleteDatabase(autoDbPath);

        // Restore manual export into a fresh DB: archive survives and can re-derive.
        LocalDb.dbName = 'substrate_archive_rescore_manual_restore.db';
        final manualDbPath = p.join(dir, LocalDb.dbName);
        await databaseFactory.deleteDatabase(manualDbPath);
        await LocalDb.importFromDbFile(manualPath);
        expect(
          (await LocalDb.archivedRecTsMaxByDay()).containsKey('2026-07-14'),
          isTrue,
        );
        await LocalDb.close();
        await databaseFactory.deleteDatabase(manualDbPath);
      } finally {
        LocalDb.dbName = dbName;
        tmp.deleteSync(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    'corrupt archive blob fails closed and same-date imported WHOOP row is never overwritten (P0.3, P0.4, P1.2)',
    () async {
      final db = await LocalDb.instance;
      // 1. Seed a day with BOTH an imported=1 WHOOP row AND live decoded rows
      //    on the same date — neither run() nor rescanRecent() may overwrite it.
      final day = SyntheticDay(DateTime(2026, 7, 14));
      await _ingestSyntheticDays([day]);
      const whoopPayload =
          '{"date":"2026-07-14","imported":true,"source":"whoop_export",'
          '"scalars":{"rhr":57.5,"rmssd":41.0,"tst_min":395.0}}';
      await LocalDb.putDayResult(
        dayId: '2026-07-14',
        algoVersion: kAlgoVersion - 1,
        payloadJson: whoopPayload,
        windowJson: '{}',
        finalized: true,
        rhr: 57.5,
        rmssd: 41.0,
        readiness: 64.0,
      );
      await db.update(
        'day_result',
        {'imported': 1},
        where: 'day_id = ?',
        whereArgs: ['2026-07-14'],
      );
      final engine = DerivationEngine();
      await engine.run(_profile, heavy: true);
      await engine.rescanRecent(_profile);
      await engine.runDays(_profile, {'2026-07-14'}, force: true);
      final afterImport = await LocalDb.dayResult('2026-07-14');
      expect(afterImport?['imported'], 1);
      expect(afterImport?['payload_json'], whoopPayload);

      // 2. Corrupt archive blob fails closed end-to-end: preserves existing
      //    non-imported day_result + metric_series instead of writing empty (P0.3/P1.4).
      const protectedDay = '2026-07-15';
      const origPayload =
          '{"date":"$protectedDay","scalars":{"rhr":54.0,"rmssd":44.0}}';
      await LocalDb.putDayResult(
        dayId: protectedDay,
        algoVersion: kAlgoVersion - 1,
        payloadJson: origPayload,
        windowJson: '{}',
        finalized: true,
        rhr: 54.0,
        rmssd: 44.0,
        series: {'rhr': 54.0, 'rmssd': 44.0},
      );
      final day15 = SyntheticDay(DateTime(2026, 7, 15));
      final dayStart = SyntheticDay.sec(day15.start);
      final utcDay = dayStart ~/ 86400;
      await db.insert(SubstrateArchive.table, {
        'device_id': '',
        'utc_day': utcDay,
        'codec': 1,
        'from_ts': dayStart,
        'to_ts': dayStart + 3600,
        'onehz_rows': 3600,
        'rr_rows': 0,
        'raw_bytes': 4,
        'fingerprint': 0,
        'tz_offset_min': 0,
        'blob': Uint8List.fromList(const [1, 2, 3, 4]), // corrupt payload
        'created_at': dayStart + 7200,
        'updated_at': dayStart + 7200,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      final read = await LocalDb.archivedSubstrateInRange(
        fromRecTs: dayStart,
        toRecTs: dayStart + 3600,
      );
      expect(read.hadDecodeFailure, isTrue);

      // Truncated first bucket MUST fail coversRange when allowPreHistoryStart=false (P0.2).
      expect(
        await LocalDb.archiveCoversRange(
          dayStart - 7200,
          dayStart + 3600,
          allowPreHistoryStart: false,
        ),
        isFalse,
      );

      // Engine-level runDays against corrupt archive fails closed and keeps stored row.
      await db.delete('decoded_onehz');
      await db.delete('decoded_rr');
      await engine.runDays(_profile, {protectedDay}, force: true);
      final survived = await LocalDb.dayResult(protectedDay);
      expect(survived?['payload_json'], origPayload);
      expect(survived?['rhr'], 54.0);

      // 3. Archive-only database still reports lastArchivedRecTs > 0 for dataNowSec (P1.2).
      expect(await LocalDb.lastDecodedRecTs(), isNull);
      expect(await LocalDb.lastArchivedRecTs(), dayStart + 3600);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'mixed-ownership archive coverage requires each owned span to be covered '
    'by its own owner (secondary archive cannot bypass primary prune guard)',
    () async {
      final db = await LocalDb.instance;
      final engine = DerivationEngine();
      final day13 = SyntheticDay(DateTime(2026, 7, 13));
      final day14 = SyntheticDay(DateTime(2026, 7, 14));
      await _ingestSyntheticDays([day13, day14]);
      // Derive day13 + day14 cleanly first so day14 has real night scalars and
      // a prior non-imported day13 exists (so allowPreHistoryStart is false).
      await engine.runDays(_profile, {'2026-07-13', '2026-07-14'}, force: true);
      final before14 = await LocalDb.dayResult('2026-07-14');
      expect(before14, isNotNull);
      expect(before14!['rhr'], isNotNull);
      // Mark day14 as stale (v142) so a normal upgrade run wants to re-derive it.
      await db.update(
        'day_result',
        {'algo_version': kAlgoVersion - 1},
        where: 'day_id = ?',
        whereArgs: ['2026-07-14'],
      );

      // Register a secondary gen5 band ('band-2') that survives flagOnOrPrimary
      // and owns ONLY the last 2 hours of day14's search window while primary
      // ('') owns the main night.
      const secDev = 'band-2';
      final day14Start = SyntheticDay.sec(day14.start);
      final day14End = SyntheticDay.sec(day14.end);
      final splitTs = day14End - 2 * 3600;
      await LocalDb.upsertDevice(id: secDev, adapterId: 'gen5');
      expect(
        await flagOnOrPrimary(
          [LocalDb.kPrimaryDeviceId, secDev],
          bandDay: true,
        ),
        [LocalDb.kPrimaryDeviceId, secDev],
        reason: 'both primary and secondary gen5 band must survive resolution',
      );
      await LocalDb.setSignalPriority(
        InputSignal.hr1Hz,
        [LocalDb.kPrimaryDeviceId, secDev],
      );
      await db.insert('device_coverage', {
        'device_id': LocalDb.kPrimaryDeviceId,
        'signal': InputSignal.hr1Hz.name,
        'start_ts': day14Start - 12 * 3600,
        'end_ts': splitTs,
      });
      await db.insert('device_coverage', {
        'device_id': secDev,
        'signal': InputSignal.hr1Hz.name,
        'start_ts': splitTs,
        'end_ts': day14End,
      });

      // Duplicate real live rows onto secDev, archive+prune all live rows
      // before day14End through the real SubstrateArchive pipeline, then
      // delete ONLY primary's archive buckets — leaving secDev with a real,
      // valid, decodable archive spanning the full window while primary is gone.
      await db.execute(
        'INSERT OR REPLACE INTO decoded_onehz '
        '(device_id, ts_ms, rec_ts, counter, hr, ax, ay, az, skin_temp_raw, device_family) '
        'SELECT ?, ts_ms, rec_ts, counter, hr, ax, ay, az, skin_temp_raw, device_family '
        'FROM decoded_onehz WHERE device_id = ?',
        [secDev, LocalDb.kPrimaryDeviceId],
      );
      await db.execute(
        'INSERT OR REPLACE INTO decoded_rr '
        '(device_id, ts_ms, rec_ts, beat_index, rr_ts_ms, rr_ms, device_family) '
        'SELECT ?, ts_ms, rec_ts, beat_index, rr_ts_ms, rr_ms, device_family '
        'FROM decoded_rr WHERE device_id = ?',
        [secDev, LocalDb.kPrimaryDeviceId],
      );
      await LocalDb.pruneDecodedBeforeRecTs(
        day14End,
        archive: const SubstrateArchivePolicy(90),
        cursorName: LocalDb.kDecodedPrunedBeforeCursor,
      );
      await db.delete(
        SubstrateArchive.table,
        where: 'device_id = ?',
        whereArgs: [LocalDb.kPrimaryDeviceId],
      );

      // Direct metadata check: allowedDeviceIds={primary} must return false,
      // while secDev's real archive covers the window.
      final firstUtc = (day14Start - 12 * 3600) ~/ 86400;
      expect(
        await LocalDb.archiveCoversRange(
          day14Start,
          day14End,
          allowedDeviceIds: {LocalDb.kPrimaryDeviceId},
        ),
        isFalse,
      );
      expect(
        await LocalDb.archiveCoversRange(
          day14Start,
          day14End,
          allowedDeviceIds: {secDev},
        ),
        isTrue,
      );

      // Engine-level verification 1 (mixed ownership): secDev's real complete
      // archive MUST NOT bypass the prune guard for day14 because primary's
      // owned span is uncovered.
      expect(await engine.run(_profile, heavy: true), 0);
      final after14 = await LocalDb.dayResult('2026-07-14');
      expect(after14?['algo_version'], kAlgoVersion - 1,
          reason: 'prune guard must hold when primary-owned span lacks archive');
      expect(after14?['rhr'], before14['rhr']);

      // Engine-level verification 2 (positive control): once secDev owns the
      // ENTIRE window (no uncovered primary span), its real archive decodes
      // cleanly and re-derives day14 to kAlgoVersion — proving the guard above
      // fired strictly because of per-span ownership, not an unreadable blob.
      await db.delete('device_coverage');
      await db.insert('device_coverage', {
        'device_id': secDev,
        'signal': InputSignal.hr1Hz.name,
        'start_ts': firstUtc * 86400,
        'end_ts': day14End,
      });
      expect(await engine.run(_profile, heavy: true), greaterThanOrEqualTo(1));
      final rescored14 = await LocalDb.dayResult('2026-07-14');
      expect(rescored14?['algo_version'], kAlgoVersion);
      expect(rescored14?['rhr'], isNotNull);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
