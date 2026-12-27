// ONE-SHOT BACKFILL — map stored strain onto the recalibrated 0–21 scale.
//
// The 0–21 strain scale moved from `21 * ln(1 + 14 * net / 400) / ln(15)` to
// `21 * ln(1 + L / 4) / ln(101)`, with active minutes (>= 40 % HRR or measured
// walking cadence >= 60 spm) counted in full without subtracting the quiet
// level. Days whose raw heart rate is still on the phone are re-derived from
// substrate by the normal `kAlgoVersion` bump.
//
// Days without raw data have no per-second HR or step-cadence spans left to
// re-derive from. Their walking part cannot be recovered, so this one-shot
// maps each stored non-imported day's 0–21 strain figure once onto the new
// curve via `oldStrainToNew` (and maps any stored `strain_curve` points by the
// same function so curve and headline stay on one scale).
//
// Imported WHOOP days are NEVER rescaled and keep their existing markers and
// values untouched. Each mapped day is stamped at `kAlgoVersion` so a repeat
// run (even with `force: true`) never maps a day twice.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../data/day_label.dart';
import '../data/db.dart';
import '../data/series_codec.dart';
import '../data/whoop_source.dart' show isImportedSession;
import 'derivation_engine.dart' show kAlgoVersion, rawRetentionDays;
import 'hr_max.dart' show estimatedMaxHr;
import 'inputs/garmin_inputs.dart' show kHrCadenceSec;
import 'manual_session.dart' show computeManualSessionStats;
import 'profile.dart' show Profile;
import 'quiet_level.dart' show personalQuietLevelBefore;
import 'strain_scale.dart' show mapOldStrainToNew, oldStrainToNew;

/// `compute_freshness` key marking the day rescale as already applied. Bumped
/// with the algo version so a future rescale is a new one-shot rather than a
/// no-op.
const String kStrainRescaleKey = 'strain_rescale_v145';

/// `compute_freshness` key tracking the one-shot `sessions.strain` rescale.
///
/// Stores either `{"done": true}` once all pre-upgrade sessions have been
/// migrated, or `{"done": false, "pending": [id, ...]}` snapshotting the exact
/// pre-upgrade session IDs still awaiting migration. Each session update
/// commits its new `strain` and removes its ID from `pending` in ONE SQLite
/// transaction so a kill at any point never converts a session twice, never
/// drops one, and never touches a newly recorded post-upgrade session.
const String kSessionStrainRescaleKey = 'strain_rescale_sessions_v145';

class StrainBackfillResult {
  /// Days whose `metric_series` strain was rewritten (trends / v_daily).
  final int seriesDays;

  /// Days that got a fresh `day_result` row at the current algo version.
  final int bundleDays;

  /// Stored non-imported `sessions` rows whose strain was updated onto the new
  /// scale (re-scored from raw HR when still on disk, otherwise mapped once via
  /// `oldStrainToNew`).
  final int sessions;

  /// Days left exactly as they were because they could not be rescaled or were
  /// imported.
  final int skipped;

  const StrainBackfillResult({
    required this.seriesDays,
    required this.bundleDays,
    required this.skipped,
    this.sessions = 0,
  });

  bool get didWork => seriesDays > 0 || bundleDays > 0 || sessions > 0;
}

/// Map one stored old-scale 0–21 strain figure onto the new scale.
///
/// Returns null when [oldStrain] is absent or non-finite so an abstaining day
/// is left alone and never silently turned into 0.
double? rescaledStrain(double? oldStrain) => mapOldStrainToNew(oldStrain);

/// Map every stored non-imported day that can no longer be re-derived from raw,
/// and every stored non-imported finished session, onto the new 0–21 strain
/// scale — once only and never twice.
///
/// [female] is retained for caller compatibility; the old-to-new curve map is
/// sex-independent. When [profile] is supplied, sessions whose raw HR is still
/// on disk are re-scored from substrate (recovering walking cadence); sessions
/// without raw HR are mapped once via [oldStrainToNew]. When [rawDays] is
/// supplied (production derive pass), every day returned by it is left for a
/// real re-derive; otherwise days within [rawRetentionDays] of the newest
/// measured day ([strainRescaleCutoff]) are left for a real re-derive. Set
/// [force] to bypass the day one-shot freshness marker (already-current
/// `kAlgoVersion` days and already-completed session migrations are still never
/// mapped twice).
Future<StrainBackfillResult> backfillStrainScale({
  bool female = false,
  bool force = false,
  Profile? profile,
  Future<Set<String>> Function()? rawDays,
  @visibleForTesting Future<void> Function(String stage, String id)?
      debugAfterStep,
}) async {
  var seriesDays = 0;
  var bundleDays = 0;
  var skipped = 0;

  if (force || await LocalDb.computeFreshness(kStrainRescaleKey) == null) {
    final dayRes = await _backfillDays(
      rawDays: rawDays,
      debugAfterStep: debugAfterStep,
    );
    seriesDays = dayRes.seriesDays;
    bundleDays = dayRes.bundleDays;
    skipped = dayRes.skipped;
  }

  final sessions = await _backfillSessions(
    profile: profile,
    debugAfterStep: debugAfterStep,
  );

  return StrainBackfillResult(
    seriesDays: seriesDays,
    bundleDays: bundleDays,
    skipped: skipped,
    sessions: sessions,
  );
}

Future<({int seriesDays, int bundleDays, int skipped})> _backfillDays({
  Future<Set<String>> Function()? rawDays,
  Future<void> Function(String stage, String id)? debugAfterStep,
}) async {
  const none = (seriesDays: 0, bundleDays: 0, skipped: 0);
  final imported = await LocalDb.importedDates();
  final strainRows = await LocalDb.metricSeries('strain', measuredOnly: true);
  // An empty measured store is NOT marked: rows a restore merges in later
  // still need the rescale (and an import-only store has nothing to map).
  if (strainRows.isEmpty) return none;

  final days = <String>[
    for (final r in strainRows)
      if (r['date'] is String && !imported.contains(r['date']))
        r['date'] as String,
  ]..sort();
  if (days.isEmpty) return none;

  final liveRaw = rawDays == null ? null : await rawDays();
  final cutoff = strainRescaleCutoff(days.last);

  var seriesDays = 0;
  var bundleDays = 0;
  var skipped = 0;
  var leftForRawDerive = 0;

  // Served algo_version per day, INCLUDING partial and skipped rows (unlike
  // `dayResultIds` which omits them). Any day already at `kAlgoVersion` was
  // either derived on the new curve or mapped on a prior pass — skip it BEFORE
  // checking `hasRaw` so a partial/skipped v145 row never stalls `_markDone`.
  final versions = await LocalDb.dayResultVersions();

  for (final day in days) {
    if ((versions[day] ?? 0) >= kAlgoVersion) continue;
    final hasRaw = liveRaw != null
        ? liveRaw.contains(day)
        : day.compareTo(cutoff) >= 0;
    if (hasRaw) {
      leftForRawDerive++;
      continue;
    }

    final row = await LocalDb.dayResult(day);
    if (row == null) {
      // No bundle behind the series row, so there is no algo_version to guard
      // against double-mapping on a forced rerun. Leave it alone.
      skipped++;
      continue;
    }
    if (((row['algo_version'] as num?)?.toInt() ?? 0) >= kAlgoVersion) {
      continue;
    }
    if ((row['imported'] as num?)?.toInt() == 1) {
      skipped++;
      continue;
    }

    final payload = _decodeBundle(row['payload_json']);
    if (payload == null ||
        payload['imported'] == true ||
        payload['source'] == 'whoop_export') {
      skipped++;
      continue;
    }
    final scalars = payload['scalars'];
    if (scalars is! Map) {
      skipped++;
      continue;
    }
    final oldStrain = (scalars['strain'] as num?)?.toDouble();
    final next = rescaledStrain(oldStrain);
    if (next == null) {
      skipped++;
      continue;
    }

    scalars['strain'] = next;
    final clinical = payload['clinical'];
    if (clinical is Map && clinical['strain'] is Map) {
      final env = clinical['strain'] as Map;
      if (env['value'] is num) env['value'] = next;
    }
    // Map any stored intraday curve points onto the same new scale so a past
    // day's detail chart never plots old-scale points under a new-scale
    // headline. Their walking part cannot be recovered without raw data.
    final series = payload['series'];
    if (series is Map && series['strain_curve'] is List) {
      series['strain_curve'] = _mapCurve(series['strain_curve'] as List);
    }

    final partial = (row['partial'] as num?)?.toInt() == 1;
    // Write `metric_series` FIRST, then the `day_result` row at `kAlgoVersion`
    // with NO `source`, NO `deviceFamily`, and `series: const {}`:
    //   1. `metric_series_version` (including pre-v143 `versionBreaks`,
    //      `coverage_devices`, `priority_hash`, `device_family`),
    //      `metric_method` (including `'estimated'` tags), and `nap_min` stay
    //      completely untouched.
    //   2. `partial == 1` days whose `metric_series` carries a pre-v145 strain
    //      get BOTH `metric_series` and `day_result` moved to the new scale.
    //   3. A kill between the two writes leaves `day_result` below
    //      `kAlgoVersion`; the next pass reads the unchanged pre-v145 bundle,
    //      computes the identical `next`, and finishes both without doubling.
    await LocalDb.putMetricSeriesValue(day, 'strain', next);
    if (debugAfterStep != null) await debugAfterStep('metric_series', day);
    await LocalDb.putDayResult(
      dayId: day,
      algoVersion: kAlgoVersion,
      payloadJson: jsonEncode(payload),
      windowJson: (row['window_json'] as String?) ?? '{}',
      finalized: (row['finalized'] as num?)?.toInt() == 1,
      skipped: (row['skipped'] as num?)?.toInt() == 1,
      partial: partial,
      rhr: (row['rhr'] as num?)?.toDouble(),
      rmssd: (row['rmssd'] as num?)?.toDouble(),
      readiness: (row['readiness'] as num?)?.toDouble(),
    );
    if (debugAfterStep != null) await debugAfterStep('day_result', day);
    bundleDays++;
    seriesDays++;
  }

  // When called with a live `rawDays` set, stay armed if any pre-version days
  // with raw were deferred to a later derive pass (a light pass may only derive
  // today; already-mapped days are at `kAlgoVersion` and are never mapped
  // twice).
  if (liveRaw == null || leftForRawDerive == 0) {
    await _markDone();
  }
  return (seriesDays: seriesDays, bundleDays: bundleDays, skipped: skipped);
}

/// Migrate stored non-imported finished `sessions.strain` rows onto the new
/// 0–21 scale, once only and never twice.
///
/// Snapshot-then-commit: on the first run, the IDs of all eligible pre-upgrade
/// sessions are persisted to `compute_freshness` under
/// [kSessionStrainRescaleKey] before any row is modified. Each session's new
/// `strain` and its removal from `pending` commit in ONE SQLite transaction,
/// so a kill at any point never converts a session twice, never leaves one out,
/// and never touches sessions created after the snapshot or imported from
/// WHOOP/cloud.
Future<int> _backfillSessions({
  Profile? profile,
  Future<void> Function(String stage, String id)? debugAfterStep,
}) async {
  final state = _decodeBundle(
    (await LocalDb.computeFreshness(kSessionStrainRescaleKey))?['payload_json'],
  );
  if (state?['done'] == true) return 0;

  final db = await LocalDb.instance;
  final List<String> remaining;
  if (state?['pending'] is List) {
    remaining = [
      for (final x in state!['pending'] as List)
        if (x is String) x,
    ];
    if (remaining.isEmpty) {
      await LocalDb.putComputeFreshness(
        kSessionStrainRescaleKey,
        jsonEncode({'done': true}),
      );
      return 0;
    }
  } else {
    final rows = await db.rawQuery(
      "SELECT id FROM sessions WHERE status = 'done' AND strain IS NOT NULL "
      "AND source NOT IN ('whoop', 'cloud') AND substr(id, 1, 6) <> 'whoop_' "
      'ORDER BY start_ts ASC, id ASC',
    );
    remaining = [
      for (final r in rows)
        if (r['id'] is String) r['id'] as String,
    ];
    // Empty store (or WHOOP-only store): leave unmarked so a later restore of
    // measured sessions still gets migrated.
    if (remaining.isEmpty) return 0;
    await LocalDb.putComputeFreshness(
      kSessionStrainRescaleKey,
      jsonEncode({'done': false, 'pending': remaining}),
    );
    if (debugAfterStep != null) await debugAfterStep('sessions_snapshot', '');
  }

  var updated = 0;
  for (final id in List<String>.from(remaining)) {
    final row = await LocalDb.session(id);
    double? nextStrain;
    if (row != null &&
        row['status']?.toString() == 'done' &&
        !isImportedSession(row)) {
      final oldStrain = (row['strain'] as num?)?.toDouble();
      final mapped = rescaledStrain(oldStrain);
      if (mapped != null) {
        if (profile != null) {
          final rescored = await _rescoreSessionFromRaw(row, profile);
          if (rescored != null) {
            nextStrain = rescored.complete
                ? rescored.strain
                : math.max(mapped, rescored.strain);
          } else {
            nextStrain = mapped;
          }
        } else {
          nextStrain = mapped;
        }
      }
    }

    await db.transaction((txn) async {
      if (nextStrain != null) {
        await txn.update(
          'sessions',
          {'strain': nextStrain},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      remaining.remove(id);
      await LocalDb.putComputeFreshness(
        kSessionStrainRescaleKey,
        jsonEncode(
          remaining.isEmpty
              ? {'done': true}
              : {'done': false, 'pending': remaining},
        ),
        txn: txn,
      );
    });
    if (nextStrain != null) updated++;
    if (debugAfterStep != null) await debugAfterStep('session', id);
  }
  return updated;
}

/// Re-score a session from raw HR still on disk using the new strain scale.
/// Returns null when raw HR is absent, a flag-off sensor owns the session, or
/// anchors are insufficient to score.
Future<({double strain, bool complete})?> _rescoreSessionFromRaw(
  Map<String, dynamic> row,
  Profile profile,
) async {
  final id = row['id'];
  final startTs = (row['start_ts'] as num?)?.toInt();
  final endTs = (row['end_ts'] as num?)?.toInt();
  if (id is! String || startTs == null || endTs == null || endTs <= startTs) {
    return null;
  }
  try {
    if ((await LocalDb.sessionSensorsOf(id))
        .any((s) => !LocalDb.sessionSensorSources.contains(s))) {
      return null;
    }
    final hrRows = await LocalDb.hrSamplesInRange(startTs, endTs);
    if (hrRows.isEmpty) return null;

    final startDay =
        dayLabelOf(DateTime.fromMillisecondsSinceEpoch(startTs * 1000));
    final endDay =
        dayLabelOf(DateTime.fromMillisecondsSinceEpoch(endTs * 1000));
    final days = startDay == endDay ? [startDay] : [startDay, endDay];
    final stepSpans = <List<int>>[];
    try {
      for (final d in days) {
        final resolved = await LocalDb.resolvedStepsForDay(d);
        for (final s in resolved.spans) {
          if (s.endTs > startTs && s.startTs < endTs) {
            stepSpans.add([s.startTs, s.endTs, s.steps]);
          }
        }
      }
    } catch (_) {}

    final rhrVals = await LocalDb.trailingSeriesValues(
      'rhr',
      1,
      since: dayLabelBefore(startDay, 7),
      before: dayLabelBefore(startDay, -1),
    );
    final rhr =
        rhrVals.isNotEmpty ? rhrVals.last : profile.restingHrManual?.toDouble();
    final hrMax =
        estimatedMaxHr(profile.ageYears, row['device_family'] as String?)
            ?.round()
            .toDouble();
    final quiet = await personalQuietLevelBefore(startDay);

    final stats = computeManualSessionStats(
      hrTs: [for (final e in hrRows) (e['rec_ts'] as num).toInt()],
      hrBpm: [for (final e in hrRows) (e['hr'] as num).toInt()],
      hrCadenceSec: [
        for (final r in hrRows) kHrCadenceSec[r['source']] ?? 1,
      ],
      endSec: endTs,
      profile: profile,
      hrMax: hrMax,
      restingHr: rhr,
      quietHrr: quiet.value?.hrr,
      quietSettled: quiet.value?.settled ?? true,
      stepSpans: stepSpans,
    );
    final strain = stats.strain;
    if (strain == null) return null;
    final windowSec = endTs - startTs;
    final complete =
        windowSec > 0 && stats.coveredSec >= (windowSec * 0.9).floor();
    return (strain: strain, complete: complete);
  } catch (_) {
    return null;
  }
}

List<Map<String, dynamic>> _mapCurve(List raw) {
  final out = <Map<String, dynamic>>[];
  for (final p in raw) {
    if (p is! Map) continue;
    final t = p['t'];
    final v = p['v'];
    if (t is! num || v is! num) continue;
    final mapped = oldStrainToNew(v.toDouble());
    out.add({'t': t is int ? t : t.round(), 'v': (mapped * 100).round() / 100});
  }
  return out;
}

Future<void> _markDone() =>
    LocalDb.putComputeFreshness(kStrainRescaleKey, jsonEncode({'done': true}));

Map<String, dynamic>? _decodeBundle(Object? json) {
  if (json is! String) return null;
  final decoded = SeriesCodec.decodePayloadJson(json);
  if (decoded != null) return decoded;
  try {
    final v = jsonDecode(json);
    return v is Map ? v.cast<String, dynamic>() : null;
  } catch (_) {
    return null;
  }
}

/// The first day still treated as having raw, [rawRetentionDays] CALENDAR days
/// before the data edge [lastDay].
///
/// Calendar arithmetic, matching the pruner's cut on local day labels. A
/// malformed label falls back to itself, which skips every day: leaving a day
/// for a re-derive is the safe side.
@visibleForTesting
String strainRescaleCutoff(String lastDay) =>
    dayLabelBefore(lastDay, rawRetentionDays) ?? lastDay;
