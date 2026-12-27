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

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../data/day_label.dart';
import '../data/db.dart';
import '../data/series_codec.dart';
import 'derivation_engine.dart' show kAlgoVersion, rawRetentionDays;
import 'strain_scale.dart' show mapOldStrainToNew, oldStrainToNew;

/// `compute_freshness` key marking the rescale as already applied. Bumped with
/// the algo version so a future rescale is a new one-shot rather than a no-op.
const String kStrainRescaleKey = 'strain_rescale_v145';

class StrainBackfillResult {
  /// Days whose `metric_series` strain was rewritten (trends / v_daily).
  final int seriesDays;

  /// Days that got a fresh `day_result` row at the current algo version.
  final int bundleDays;

  /// Days left exactly as they were because they could not be rescaled or were
  /// imported.
  final int skipped;

  const StrainBackfillResult({
    required this.seriesDays,
    required this.bundleDays,
    required this.skipped,
  });

  bool get didWork => seriesDays > 0 || bundleDays > 0;
}

/// Map one stored old-scale 0–21 strain figure onto the new scale.
///
/// Returns null when [oldStrain] is absent or non-finite so an abstaining day
/// is left alone and never silently turned into 0.
double? rescaledStrain(double? oldStrain) => mapOldStrainToNew(oldStrain);

/// Map every stored non-imported day that can no longer be re-derived from raw
/// onto the new 0–21 strain scale, once only and never twice.
///
/// [female] is retained for caller compatibility; the old-to-new curve map is
/// sex-independent. When [rawDays] is supplied (production derive pass), every
/// day returned by it is left for a real re-derive; otherwise days within
/// [rawRetentionDays] of the newest measured day ([strainRescaleCutoff]) are
/// left for a real re-derive. Set [force] to bypass the one-shot freshness
/// marker (already-current `kAlgoVersion` rows are still never mapped twice).
Future<StrainBackfillResult> backfillStrainScale({
  bool female = false,
  bool force = false,
  Future<Set<String>> Function()? rawDays,
}) async {
  const none = StrainBackfillResult(seriesDays: 0, bundleDays: 0, skipped: 0);
  if (!force && await LocalDb.computeFreshness(kStrainRescaleKey) != null) {
    return none;
  }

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

  // Days already complete at the current version were either derived on the
  // new curve or mapped on a prior pass — never map them twice.
  final alreadyCurrent = await LocalDb.dayResultIds(kAlgoVersion);

  for (final day in days) {
    if (alreadyCurrent.contains(day)) continue;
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
      source: 'band',
      deviceFamily: payload['device_family'] as String?,
      series: {'strain': next},
    );
    bundleDays++;
    if (!partial) seriesDays++;
  }

  // When called with a live `rawDays` set, stay armed if any pre-version days
  // with raw were deferred to a later derive pass (a light pass may only derive
  // today; already-mapped days are at `kAlgoVersion` and are never mapped
  // twice).
  if (liveRaw == null || leftForRawDerive == 0) {
    await _markDone();
  }
  return StrainBackfillResult(
    seriesDays: seriesDays,
    bundleDays: bundleDays,
    skipped: skipped,
  );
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
