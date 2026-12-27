// STORED STRAIN SCALE CONVERSION — move stored figures onto the recalibrated
// 0–21 scale (`strain_scale_v = 2`), once only and all-or-nothing.
//
// The 0–21 strain scale moved from `21 * ln(1 + 14 * net / 400) / ln(15)` to
// `21 * ln(1 + L / 4) / ln(101)`, with active minutes (>= 40 % HRR or measured
// walking cadence >= 60 spm) counted in full without subtracting the quiet
// level.
//
// Design:
//   - Every stored figure carries its own scale mark (`strain_scale_v = 2` on
//     `sessions`, `"strain_scale_v": 2` at top level of non-imported
//     `day_result` bundles, `baselines('crossday')`, and `wake_day_features`).
//     Nothing is ever judged by a list, a cutoff date, or a "done" flag.
//   - One SQLite transaction converts ALL unmarked non-imported days (bundles,
//     scalars, clinical envelope, intraday `strain_curve`, `metric_series`
//     strain), ALL unmarked non-imported finished sessions, the `crossday`
//     strain target, and `wake_day_features` using the plain monotone map
//     `oldStrainToNew` — raw data or not, all or nothing.
//   - No raw HR re-scoring happens inside this conversion: `algo_version` of
//     converted days is NOT raised, so days that still have raw HR on disk are
//     re-derived later by the normal version bump (recovering walking cadence),
//     and recent sessions with raw HR are re-scored by `rescoreRecentSessions`.
//     Days without raw data keep their mapped figure; their walking part cannot
//     be recovered without raw HR and step spans.
//   - Imported WHOOP and cloud days/sessions are NEVER converted, whatever mark
//     they carry. Already-marked rows are skipped, so running twice, two at
//     once, after a kill, or after restoring an old backup is always safe.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;

import '../data/db.dart';
import '../data/whoop_source.dart' show isImportedSession;
import 'derivation_engine.dart' show kAlgoVersion;
import 'strain_scale.dart'
    show
        kStrainScaleVersion,
        kStrainScaleVersionKey,
        mapOldStrainToNew,
        oldStrainToNew;

/// Substring match for Dart's compact `jsonEncode` representation of the
/// top-level scale mark (`"strain_scale_v":2`).
const String _kMarkNeedle = '"$kStrainScaleVersionKey":$kStrainScaleVersion';

/// Maximum serialized payload bytes queued per `txn.batch()` flush inside the
/// single SQLite transaction, keeping each platform-channel message well below
/// Android's Binder limit even on 400+ day histories.
const int _kBatchMaxBytes = 256 * 1024;

/// Maximum `IN (?, ?, ...)` bindings per SQLite query.
const int _kSqlChunkSize = 400;

class StrainBackfillResult {
  /// Days whose `metric_series` strain was updated.
  final int seriesDays;

  /// Days whose `day_result` bundle had a strain figure converted.
  final int bundleDays;

  /// Stored non-imported finished `sessions` rows converted onto scale v2.
  final int sessions;

  /// Whether `baselines('crossday')`'s stored `strain_coach` target was
  /// converted onto scale v2.
  final bool crossDay;

  /// Unmarked rows skipped because they were imported or unreadable.
  final int skipped;

  const StrainBackfillResult({
    required this.seriesDays,
    required this.bundleDays,
    required this.skipped,
    this.sessions = 0,
    this.crossDay = false,
  });

  bool get didWork =>
      seriesDays > 0 || bundleDays > 0 || sessions > 0 || crossDay;
}

/// Map one stored old-scale 0–21 strain figure onto the new scale.
///
/// Returns null when [oldStrain] is absent or non-finite so an abstaining day
/// is left alone and never silently turned into 0.
double? rescaledStrain(double? oldStrain) => mapOldStrainToNew(oldStrain);

/// Convert every unmarked non-imported day, session, cross-day strain target,
/// and wake-day feature row onto strain scale v2 in ONE SQLite transaction.
///
/// Costs one cheap SQL query when nothing is unmarked. Prepared outside the
/// transaction so the SQLite write lock stays brief, then re-checked (scale
/// mark, version/timestamp, session window/value) inside an exclusive
/// transaction. All-or-nothing: any failure or kill inside the transaction
/// rolls back completely.
Future<StrainBackfillResult> backfillStrainScale({
  @visibleForTesting
  Future<void> Function(String stage, String id)? debugAfterStep,
}) async {
  final db = await LocalDb.instance;

  // One cheap SQL check when everything is already marked.
  final need = await db.rawQuery(
    'SELECT 1 WHERE '
    'EXISTS ('
    '  SELECT 1 FROM sessions '
    "  WHERE status = 'done' AND strain IS NOT NULL AND strain_scale_v < ? "
    "    AND source NOT IN ('whoop', 'cloud') "
    "    AND substr(id, 1, 6) <> 'whoop_'"
    ') OR EXISTS ('
    '  SELECT 1 FROM baselines '
    "  WHERE key = 'crossday' "
    '    AND instr(payload_json, ?) = 0 '
    '    AND instr(payload_json, \'"strain_coach"\') > 0'
    ') OR EXISTS ('
    '  SELECT 1 FROM wake_day_features '
    '  WHERE instr(payload_json, ?) = 0'
    ') OR EXISTS ('
    '  SELECT 1 FROM day_result r '
    '  JOIN ('
    '    SELECT day_id, MAX(algo_version) AS mv FROM day_result '
    '    WHERE algo_version <= ? GROUP BY day_id'
    '  ) m ON r.day_id = m.day_id AND r.algo_version = m.mv '
    '  WHERE r.skipped = 0 '
    '    AND COALESCE(r.imported, 0) = 0 '
    '    AND instr(r.payload_json, \'"imported":true\') = 0 '
    '    AND instr(r.payload_json, \'"source":"whoop_export"\') = 0 '
    '    AND instr(r.payload_json, \'"source":"cloud_v2"\') = 0 '
    '    AND instr(r.payload_json, ?) = 0 '
    '    AND NOT EXISTS ('
    '      SELECT 1 FROM metric_series_version v '
    "      WHERE v.date = r.day_id AND v.source IN ('whoop_export', 'cloud_v2')"
    '    )'
    ') LIMIT 1',
    [
      kStrainScaleVersion,
      _kMarkNeedle,
      _kMarkNeedle,
      kAlgoVersion,
      _kMarkNeedle,
    ],
  );
  if (need.isEmpty) {
    return const StrainBackfillResult(
      seriesDays: 0,
      bundleDays: 0,
      skipped: 0,
    );
  }

  // ── Phase 1: prepare new JSON texts outside the transaction ────────────────

  final imported = {
    ...await LocalDb.importedDates(),
    ...await LocalDb.whoopImportedDayIds(),
  };

  final dayRows = await db.rawQuery(
    'SELECT r.day_id, r.algo_version, r.payload_json, r.computed_at, '
    '  r.partial, r.skipped, COALESCE(r.imported, 0) AS imported '
    'FROM day_result r '
    'JOIN ('
    '  SELECT day_id, MAX(algo_version) AS mv FROM day_result '
    '  WHERE algo_version <= ? GROUP BY day_id'
    ') m ON r.day_id = m.day_id AND r.algo_version = m.mv '
    'WHERE r.skipped = 0 '
    '  AND COALESCE(r.imported, 0) = 0 '
    '  AND instr(r.payload_json, \'"imported":true\') = 0 '
    '  AND instr(r.payload_json, \'"source":"whoop_export"\') = 0 '
    '  AND instr(r.payload_json, \'"source":"cloud_v2"\') = 0 '
    '  AND instr(r.payload_json, ?) = 0 '
    'ORDER BY r.day_id ASC',
    [kAlgoVersion, _kMarkNeedle],
  );

  var skipped = 0;
  final preparedDays = <_PreparedDay>[];
  for (final r in dayRows) {
    final dayId = r['day_id'];
    final algoVersion = (r['algo_version'] as num?)?.toInt();
    final origComputedAt = (r['computed_at'] as num?)?.toInt() ?? 0;
    final partial = (r['partial'] as num?)?.toInt() == 1;
    if (dayId is! String || algoVersion == null) {
      skipped++;
      continue;
    }
    if (imported.contains(dayId)) {
      skipped++;
      continue;
    }

    // Plain jsonDecode (NOT SeriesCodec.decodePayloadJson): leaves every other
    // curve (`hr_curve`, `hrv_timeline`, `zone_timeline`, `hypnogram`) in its
    // exact stored form, byte-for-byte unchanged and fast over 400+ days.
    final payload = _decodeRawMap(r['payload_json']);
    if (payload == null) {
      skipped++;
      continue;
    }
    if (payload[kStrainScaleVersionKey] == kStrainScaleVersion) continue;
    if (payload['imported'] == true ||
        payload['source'] == 'whoop_export' ||
        payload['source'] == 'cloud_v2') {
      skipped++;
      continue;
    }

    final converted = _convertDayBundle(payload);
    preparedDays.add(_PreparedDay(
      dayId: dayId,
      algoVersion: algoVersion,
      origComputedAt: origComputedAt,
      partial: partial,
      newPayloadJson: jsonEncode(converted.payload),
      nextScalarStrain: converted.nextScalarStrain,
      hasStrainFigure: converted.hasStrainFigure,
      strainChanged: converted.strainChanged,
    ));
  }

  final sessionRows = await db.rawQuery(
    'SELECT id, start_ts, end_ts, strain, source, status, strain_scale_v '
    'FROM sessions '
    "WHERE status = 'done' AND strain IS NOT NULL AND strain_scale_v < ? "
    "  AND source NOT IN ('whoop', 'cloud') "
    "  AND substr(id, 1, 6) <> 'whoop_' "
    'ORDER BY start_ts ASC, id ASC',
    [kStrainScaleVersion],
  );

  final preparedSessions = <_PreparedSession>[];
  for (final r in sessionRows) {
    final id = r['id'];
    final startTs = (r['start_ts'] as num?)?.toInt();
    final endTs = (r['end_ts'] as num?)?.toInt();
    final oldStrain = (r['strain'] as num?)?.toDouble();
    if (id is! String || startTs == null || oldStrain == null) continue;
    if (r['status']?.toString() != 'done' || isImportedSession(r)) continue;
    if ((r['strain_scale_v'] as num?)?.toInt() == kStrainScaleVersion) continue;
    final nextStrain = rescaledStrain(oldStrain);
    if (nextStrain == null) continue;
    preparedSessions.add(_PreparedSession(
      id: id,
      startTs: startTs,
      endTs: endTs,
      oldStrain: oldStrain,
      nextStrain: nextStrain,
    ));
  }

  _PreparedCrossDay? preparedCrossDay;
  final cdRows = await db.rawQuery(
    'SELECT payload_json, updated_at FROM baselines '
    "WHERE key = 'crossday' AND instr(payload_json, ?) = 0 "
    '  AND instr(payload_json, \'"strain_coach"\') > 0 LIMIT 1',
    [_kMarkNeedle],
  );
  if (cdRows.isNotEmpty) {
    final cd = _decodeRawMap(cdRows.first['payload_json']);
    if (cd != null && cd[kStrainScaleVersionKey] != kStrainScaleVersion) {
      final origUpdatedAt = (cdRows.first['updated_at'] as num?)?.toInt() ?? 0;
      final res = _convertCrossDay(cd);
      preparedCrossDay = _PreparedCrossDay(
        origUpdatedAt: origUpdatedAt,
        newPayloadJson: jsonEncode(res.payload),
        targetChanged: res.changed,
      );
    }
  }

  final wakeRows = await db.rawQuery(
    'SELECT day_id, algo_version, payload_json, computed_at '
    'FROM wake_day_features WHERE instr(payload_json, ?) = 0',
    [_kMarkNeedle],
  );
  final preparedWake = <_PreparedWake>[];
  for (final r in wakeRows) {
    final dayId = r['day_id'];
    final algoVersion = (r['algo_version'] as num?)?.toInt();
    final origComputedAt = (r['computed_at'] as num?)?.toInt() ?? 0;
    if (dayId is! String || algoVersion == null) continue;
    final w = _decodeRawMap(r['payload_json']);
    if (w == null || w[kStrainScaleVersionKey] == kStrainScaleVersion) continue;
    w[kStrainScaleVersionKey] = kStrainScaleVersion;
    final s = w['strain'];
    if (s is num) {
      final mapped = rescaledStrain(s.toDouble());
      if (mapped != null) w['strain'] = mapped;
    }
    preparedWake.add(_PreparedWake(
      dayId: dayId,
      algoVersion: algoVersion,
      origComputedAt: origComputedAt,
      newPayloadJson: jsonEncode(w),
    ));
  }

  if (preparedDays.isEmpty &&
      preparedSessions.isEmpty &&
      preparedCrossDay == null &&
      preparedWake.isEmpty) {
    return StrainBackfillResult(
      seriesDays: 0,
      bundleDays: 0,
      skipped: skipped,
    );
  }

  if (debugAfterStep != null) {
    await debugAfterStep('prepared', '');
  }

  // ── Phase 2: ONE all-or-nothing SQLite transaction with re-checks ──────────

  var seriesDays = 0;
  var bundleDays = 0;
  var sessionsUpdated = 0;
  var crossDayUpdated = false;

  await db.transaction((txn) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    // 1. Re-check every prepared day's served version, computed_at, and mark
    //    inside the transaction before writing.
    if (preparedDays.isNotEmpty) {
      final currentMeta = <String, _DayMeta>{};
      final dayIds = [for (final d in preparedDays) d.dayId];
      for (var i = 0; i < dayIds.length; i += _kSqlChunkSize) {
        final end = math.min(i + _kSqlChunkSize, dayIds.length);
        final chunk = dayIds.sublist(i, end);
        final marks = List.filled(chunk.length, '?').join(',');
        final rows = await txn.rawQuery(
          'SELECT r.day_id, r.algo_version, r.computed_at, r.skipped, '
          '  COALESCE(r.imported, 0) AS imported, '
          '  instr(r.payload_json, ?) AS marked '
          'FROM day_result r '
          'JOIN ('
          '  SELECT day_id, MAX(algo_version) AS mv FROM day_result '
          '  WHERE algo_version <= ? AND day_id IN ($marks) GROUP BY day_id'
          ') m ON r.day_id = m.day_id AND r.algo_version = m.mv',
          [_kMarkNeedle, kAlgoVersion, ...chunk],
        );
        for (final r in rows) {
          final id = r['day_id'];
          if (id is! String) continue;
          currentMeta[id] = _DayMeta(
            algoVersion: (r['algo_version'] as num?)?.toInt() ?? 0,
            computedAt: (r['computed_at'] as num?)?.toInt() ?? 0,
            skipped: (r['skipped'] as num?)?.toInt() == 1,
            imported: (r['imported'] as num?)?.toInt() == 1,
            marked: ((r['marked'] as num?)?.toInt() ?? 0) > 0,
          );
        }
      }

      // Partial days only update `metric_series` when a `strain` row already
      // exists, preserving `putDayResult`'s rule against seeding partial rows.
      final partialIds = [
        for (final d in preparedDays)
          if (d.partial && d.nextScalarStrain != null) d.dayId,
      ];
      final partialWithSeries = <String>{};
      for (var i = 0; i < partialIds.length; i += _kSqlChunkSize) {
        final end = math.min(i + _kSqlChunkSize, partialIds.length);
        final chunk = partialIds.sublist(i, end);
        final marks = List.filled(chunk.length, '?').join(',');
        final rows = await txn.rawQuery(
          "SELECT date FROM metric_series WHERE key = 'strain' "
          'AND date IN ($marks)',
          chunk,
        );
        for (final r in rows) {
          if (r['date'] is String) partialWithSeries.add(r['date'] as String);
        }
      }

      final verified = <_PreparedDay>[];
      for (final prep in preparedDays) {
        final cur = currentMeta[prep.dayId];
        if (cur == null ||
            cur.marked ||
            cur.skipped ||
            cur.imported ||
            cur.algoVersion != prep.algoVersion ||
            cur.computedAt != prep.origComputedAt) {
          continue;
        }
        verified.add(prep);
      }

      if (debugAfterStep == null) {
        var batch = txn.batch();
        var queuedBytes = 0;
        var queuedOps = 0;
        Future<void> flush() async {
          if (queuedOps == 0) return;
          await batch.commit(noResult: true);
          batch = txn.batch();
          queuedBytes = 0;
          queuedOps = 0;
        }

        for (final prep in verified) {
          final nextComputedAt = prep.strainChanged
              ? math.max(nowMs, prep.origComputedAt + 1)
              : prep.origComputedAt;
          batch.update(
            'day_result',
            {
              'payload_json': prep.newPayloadJson,
              if (prep.strainChanged) 'computed_at': nextComputedAt,
            },
            where: 'day_id = ? AND algo_version = ?',
            whereArgs: [prep.dayId, prep.algoVersion],
          );
          queuedBytes += prep.newPayloadJson.length;
          queuedOps++;

          final nextStrain = prep.nextScalarStrain;
          if (nextStrain != null) {
            if (!prep.partial) {
              batch.insert(
                'metric_series',
                {'date': prep.dayId, 'key': 'strain', 'value': nextStrain},
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
              queuedOps++;
              seriesDays++;
            } else if (partialWithSeries.contains(prep.dayId)) {
              batch.update(
                'metric_series',
                {'value': nextStrain},
                where: "date = ? AND key = 'strain'",
                whereArgs: [prep.dayId],
              );
              queuedOps++;
              seriesDays++;
            }
          }
          if (prep.hasStrainFigure) bundleDays++;
          if (queuedBytes >= _kBatchMaxBytes) await flush();
        }
        await flush();
      } else {
        for (final prep in verified) {
          final nextComputedAt = prep.strainChanged
              ? math.max(nowMs, prep.origComputedAt + 1)
              : prep.origComputedAt;
          await txn.update(
            'day_result',
            {
              'payload_json': prep.newPayloadJson,
              if (prep.strainChanged) 'computed_at': nextComputedAt,
            },
            where: 'day_id = ? AND algo_version = ?',
            whereArgs: [prep.dayId, prep.algoVersion],
          );
          final nextStrain = prep.nextScalarStrain;
          if (nextStrain != null) {
            if (!prep.partial) {
              await txn.insert(
                'metric_series',
                {'date': prep.dayId, 'key': 'strain', 'value': nextStrain},
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
              seriesDays++;
            } else if (partialWithSeries.contains(prep.dayId)) {
              await txn.update(
                'metric_series',
                {'value': nextStrain},
                where: "date = ? AND key = 'strain'",
                whereArgs: [prep.dayId],
              );
              seriesDays++;
            }
          }
          if (prep.hasStrainFigure) bundleDays++;
          await debugAfterStep('day', prep.dayId);
        }
      }
    }

    // 2. Re-check mark, status, window, and value of every session inside the
    //    transaction and stamp `strain_scale_v = 2` in the same UPDATE.
    if (preparedSessions.isNotEmpty) {
      if (debugAfterStep == null) {
        for (var i = 0; i < preparedSessions.length; i += 200) {
          final end = math.min(i + 200, preparedSessions.length);
          final batch = txn.batch();
          for (var j = i; j < end; j++) {
            final s = preparedSessions[j];
            batch.update(
              'sessions',
              {
                'strain': s.nextStrain,
                'strain_scale_v': kStrainScaleVersion,
              },
              where: s.endTs == null
                  ? "id = ? AND status = 'done' AND strain_scale_v < ? "
                      'AND start_ts = ? AND end_ts IS NULL AND strain = ? '
                      "AND source NOT IN ('whoop', 'cloud') "
                      "AND substr(id, 1, 6) <> 'whoop_'"
                  : "id = ? AND status = 'done' AND strain_scale_v < ? "
                      'AND start_ts = ? AND end_ts = ? AND strain = ? '
                      "AND source NOT IN ('whoop', 'cloud') "
                      "AND substr(id, 1, 6) <> 'whoop_'",
              whereArgs: s.endTs == null
                  ? [s.id, kStrainScaleVersion, s.startTs, s.oldStrain]
                  : [
                      s.id,
                      kStrainScaleVersion,
                      s.startTs,
                      s.endTs,
                      s.oldStrain,
                    ],
            );
          }
          final results = await batch.commit();
          for (final r in results) {
            if (r is num && r.toInt() > 0) sessionsUpdated += r.toInt();
          }
        }
      } else {
        for (final s in preparedSessions) {
          final n = await txn.update(
            'sessions',
            {
              'strain': s.nextStrain,
              'strain_scale_v': kStrainScaleVersion,
            },
            where: s.endTs == null
                ? "id = ? AND status = 'done' AND strain_scale_v < ? "
                    'AND start_ts = ? AND end_ts IS NULL AND strain = ? '
                    "AND source NOT IN ('whoop', 'cloud') "
                    "AND substr(id, 1, 6) <> 'whoop_'"
                : "id = ? AND status = 'done' AND strain_scale_v < ? "
                    'AND start_ts = ? AND end_ts = ? AND strain = ? '
                    "AND source NOT IN ('whoop', 'cloud') "
                    "AND substr(id, 1, 6) <> 'whoop_'",
            whereArgs: s.endTs == null
                ? [s.id, kStrainScaleVersion, s.startTs, s.oldStrain]
                : [
                    s.id,
                    kStrainScaleVersion,
                    s.startTs,
                    s.endTs,
                    s.oldStrain,
                  ],
          );
          if (n > 0) sessionsUpdated += n;
          await debugAfterStep('session', s.id);
        }
      }
    }

    // 3. Re-check and update `baselines('crossday')` strain target.
    final cdPrep = preparedCrossDay;
    if (cdPrep != null) {
      final rows = await txn.rawQuery(
        'SELECT updated_at, instr(payload_json, ?) AS marked '
        "FROM baselines WHERE key = 'crossday' LIMIT 1",
        [_kMarkNeedle],
      );
      if (rows.isNotEmpty) {
        final marked = ((rows.first['marked'] as num?)?.toInt() ?? 0) > 0;
        final curUpdated = (rows.first['updated_at'] as num?)?.toInt() ?? 0;
        if (!marked && curUpdated == cdPrep.origUpdatedAt) {
          await txn.update(
            'baselines',
            {
              'payload_json': cdPrep.newPayloadJson,
              'updated_at': math.max(nowMs, cdPrep.origUpdatedAt + 1),
            },
            where: "key = 'crossday'",
          );
          if (cdPrep.targetChanged) crossDayUpdated = true;
        }
      }
    }

    // 4. Re-check and update `wake_day_features` early-read rows.
    for (final w in preparedWake) {
      await txn.update(
        'wake_day_features',
        {
          'payload_json': w.newPayloadJson,
          'computed_at': math.max(nowMs, w.origComputedAt + 1),
        },
        where: 'day_id = ? AND algo_version = ? AND computed_at = ? '
            'AND instr(payload_json, ?) = 0',
        whereArgs: [w.dayId, w.algoVersion, w.origComputedAt, _kMarkNeedle],
      );
    }

    if (debugAfterStep != null) {
      await debugAfterStep('before_commit', '');
    }
  }, exclusive: true);

  return StrainBackfillResult(
    seriesDays: seriesDays,
    bundleDays: bundleDays,
    sessions: sessionsUpdated,
    crossDay: crossDayUpdated,
    skipped: skipped,
  );
}

({
  Map<String, dynamic> payload,
  double? nextScalarStrain,
  bool hasStrainFigure,
  bool strainChanged,
}) _convertDayBundle(Map<String, dynamic> payload) {
  payload[kStrainScaleVersionKey] = kStrainScaleVersion;

  double? nextScalarStrain;
  var hasStrainFigure = false;
  var strainChanged = false;

  final scalars = payload['scalars'];
  if (scalars is Map && scalars['strain'] is num) {
    final oldVal = (scalars['strain'] as num).toDouble();
    final next = rescaledStrain(oldVal);
    if (next != null) {
      scalars['strain'] = next;
      nextScalarStrain = next;
      hasStrainFigure = true;
      if (next != oldVal) strainChanged = true;
    }
  }

  final clinical = payload['clinical'];
  if (clinical is Map && clinical['strain'] is Map) {
    final env = clinical['strain'] as Map;
    if (env['value'] is num) {
      final oldVal = (env['value'] as num).toDouble();
      final next = rescaledStrain(oldVal);
      if (next != null) {
        env['value'] = next;
        hasStrainFigure = true;
        if (next != oldVal) strainChanged = true;
      }
    }
  }

  // Map any stored intraday curve points onto the same new scale without
  // touching any other curve in `series` (`hr_curve`, `hrv_timeline`, etc.).
  // Works on both legacy `[{t, v}]` lists and SeriesCodec columnar `{t0, ..., v}`
  // objects. Days without raw data cannot recover walking cadence.
  final series = payload['series'];
  if (series is Map && series['strain_curve'] != null) {
    final mapped = _mapStrainCurve(series['strain_curve']);
    if (mapped.changed) strainChanged = true;
    series['strain_curve'] = mapped.curve;
  }

  // Defensively map any strain target stored inside a bundle (if present).
  final sc = payload['strain_coach'];
  if (sc is Map && _mapStrainCoachInPlace(sc)) {
    hasStrainFigure = true;
    strainChanged = true;
  }
  final coach = payload['coach'];
  if (coach is Map && coach['strain_target'] is Map) {
    if (_mapCoachTargetInPlace(coach['strain_target'] as Map)) {
      hasStrainFigure = true;
      strainChanged = true;
    }
  }

  return (
    payload: payload,
    nextScalarStrain: nextScalarStrain,
    hasStrainFigure: hasStrainFigure,
    strainChanged: strainChanged,
  );
}

({Map<String, dynamic> payload, bool changed}) _convertCrossDay(
  Map<String, dynamic> cd,
) {
  cd[kStrainScaleVersionKey] = kStrainScaleVersion;
  var changed = false;
  final sc = cd['strain_coach'];
  if (sc is Map && _mapStrainCoachInPlace(sc)) changed = true;
  return (payload: cd, changed: changed);
}

bool _mapStrainCoachInPlace(Map sc) {
  final v = sc['value'];
  if (v is! Map) return false;
  final lo = v['target_min'];
  final hi = v['target_max'];
  if (lo is! num || hi is! num) return false;
  final oldLo = lo.toDouble();
  final oldHi = hi.toDouble();
  final nextLo = rescaledStrain(oldLo);
  final nextHi = rescaledStrain(oldHi);
  if (nextLo == null || nextHi == null) return false;
  v['target_min'] = nextLo;
  v['target_max'] = nextHi;
  return nextLo != oldLo || nextHi != oldHi;
}

bool _mapCoachTargetInPlace(Map target) {
  final lo = target['low'];
  final hi = target['high'];
  var changed = false;
  double? nextLo;
  double? nextHi;
  if (lo is num) {
    final oldLo = lo.toDouble();
    nextLo = rescaledStrain(oldLo);
    if (nextLo != null) {
      target['low'] = nextLo;
      if (nextLo != oldLo) changed = true;
    }
  }
  if (hi is num) {
    final oldHi = hi.toDouble();
    nextHi = rescaledStrain(oldHi);
    if (nextHi != null) {
      target['high'] = nextHi;
      if (nextHi != oldHi) changed = true;
    }
  }
  if (nextLo != null && nextHi != null) {
    final mid = (nextLo + nextHi) / 2;
    if (target['value'] is num && (target['value'] as num).toDouble() != mid) {
      changed = true;
    }
    target['value'] = mid;
  } else if (target['value'] is num) {
    final oldV = (target['value'] as num).toDouble();
    final nextV = rescaledStrain(oldV);
    if (nextV != null) {
      target['value'] = nextV;
      if (nextV != oldV) changed = true;
    }
  }
  return changed;
}

({Object? curve, bool changed}) _mapStrainCurve(Object? raw) {
  if (raw is List) {
    var changed = false;
    final out = <Object?>[];
    for (final p in raw) {
      if (p is! Map) {
        out.add(p);
        continue;
      }
      final v = p['v'];
      if (v is! num) {
        out.add(p);
        continue;
      }
      final oldV = v.toDouble();
      final mapped = (oldStrainToNew(oldV) * 100).round() / 100;
      if (mapped != oldV) changed = true;
      out.add({...p, 'v': mapped});
    }
    return (curve: out, changed: changed);
  }
  if (raw is Map) {
    final vs = raw['v'];
    if (vs is List) {
      var changed = false;
      final nextVs = <Object?>[];
      for (final v in vs) {
        if (v is num) {
          final oldV = v.toDouble();
          final mapped = (oldStrainToNew(oldV) * 100).round() / 100;
          if (mapped != oldV) changed = true;
          nextVs.add(mapped);
        } else {
          nextVs.add(v);
        }
      }
      return (curve: {...raw, 'v': nextVs}, changed: changed);
    }
  }
  return (curve: raw, changed: false);
}

Map<String, dynamic>? _decodeRawMap(Object? json) {
  if (json is! String || json.isEmpty) return null;
  try {
    final v = jsonDecode(json);
    return v is Map ? v.cast<String, dynamic>() : null;
  } catch (_) {
    return null;
  }
}

class _PreparedDay {
  final String dayId;
  final int algoVersion;
  final int origComputedAt;
  final bool partial;
  final String newPayloadJson;
  final double? nextScalarStrain;
  final bool hasStrainFigure;
  final bool strainChanged;

  const _PreparedDay({
    required this.dayId,
    required this.algoVersion,
    required this.origComputedAt,
    required this.partial,
    required this.newPayloadJson,
    required this.nextScalarStrain,
    required this.hasStrainFigure,
    required this.strainChanged,
  });
}

class _DayMeta {
  final int algoVersion;
  final int computedAt;
  final bool skipped;
  final bool imported;
  final bool marked;

  const _DayMeta({
    required this.algoVersion,
    required this.computedAt,
    required this.skipped,
    required this.imported,
    required this.marked,
  });
}

class _PreparedSession {
  final String id;
  final int startTs;
  final int? endTs;
  final double oldStrain;
  final double nextStrain;

  const _PreparedSession({
    required this.id,
    required this.startTs,
    required this.endTs,
    required this.oldStrain,
    required this.nextStrain,
  });
}

class _PreparedCrossDay {
  final int origUpdatedAt;
  final String newPayloadJson;
  final bool targetChanged;

  const _PreparedCrossDay({
    required this.origUpdatedAt,
    required this.newPayloadJson,
    required this.targetChanged,
  });
}

class _PreparedWake {
  final String dayId;
  final int algoVersion;
  final int origComputedAt;
  final String newPayloadJson;

  const _PreparedWake({
    required this.dayId,
    required this.algoVersion,
    required this.origComputedAt,
    required this.newPayloadJson,
  });
}
