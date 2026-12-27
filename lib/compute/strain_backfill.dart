// One-time conversion of pre-v145 0–21 strain figures onto `strain_scale.dart`,
// keyed solely on `sessions.strain_scale_v`: missing = old scale, present = v2.
//
// UNDO: an earlier build opens the database (additive column), shows converted
// figures, and what it writes afterwards is on the old scale; going forward
// again does not convert those.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:sqflite/sqflite.dart' show Database, DatabaseExecutor;

import '../data/whoop_source.dart' show isImportedSession;
import 'strain_scale.dart' show mapOldStrainToNew, oldStrainToNew;

const String kStrainScaleColumn = 'strain_scale_v';
const String _kHasStrainSql =
    '(instr(payload_json, \'"strain"\') > 0 OR instr(payload_json, \'"strain_curve"\') > 0 '
    'OR instr(payload_json, \'"strain_coach"\') > 0 OR instr(payload_json, \'"strain_target"\') > 0)';

Future<bool> hasStrainScaleColumn(DatabaseExecutor db) async =>
    (await db.rawQuery('PRAGMA table_info(sessions)')).any((c) => c['name'] == kStrainScaleColumn);

bool _isImportedBundle(Map<String, dynamic> p) =>
    p['imported'] == true || p['source'] == 'whoop_export' || p['source'] == 'cloud_v2';

int _nextStamp(Object? orig, int nowMs) => math.max(nowMs, (orig is num ? orig.toInt() : 0) + 1);

Map<String, dynamic>? _decodeMap(Object? raw) {
  if (raw is! String) return null;
  final d = jsonDecode(raw);
  return d is Map ? Map<String, dynamic>.from(d) : null;
}

double? _rescaled(Object? raw) {
  if (raw is! num) return null;
  final oldV = raw.toDouble(), next = mapOldStrainToNew(oldV);
  return next != null && next != oldV ? next : null;
}

(String?, bool) _tryJson(Object? raw, bool Function(Map<String, dynamic>) fn) {
  try {
    final m = _decodeMap(raw);
    return m == null ? (null, false) : (fn(m) ? jsonEncode(m) : null, true);
  } catch (_) {
    return (null, false);
  }
}

/// Convert this phone's own database in ONE exclusive transaction, adding
/// [kStrainScaleColumn] last. Rethrows DB errors so `onOpen` can defer cleanly.
Future<void> convertDatabaseStrainScale(Database db) async {
  if (await hasStrainScaleColumn(db)) return;
  var bad = 0;
  await db.transaction((txn) async {
    if (await hasStrainScaleColumn(txn)) return;
    bad = await _convertInTxn(txn);
    await txn.execute('ALTER TABLE sessions ADD COLUMN $kStrainScaleColumn INTEGER NOT NULL DEFAULT 2');
  }, exclusive: true);
  if (bad > 0) debugPrint('[db] strain scale conversion skipped $bad unreadable row(s)');
}

/// Convert ONLY `day_result` and `metric_series` rows merged from an old backup/salvage.
Future<int> convertRestoredDaysInTxn(DatabaseExecutor txn,
        {required Set<(String, int)> dayKeys, required Set<String> seriesDays}) =>
    _convertInTxn(txn, restoreDays: dayKeys, restoreSeries: seriesDays);

Future<int> _convertInTxn(DatabaseExecutor txn,
    {Set<(String, int)>? restoreDays, Set<String>? restoreSeries}) async {
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  final full = restoreDays == null;
  var bad = 0;

  if (full) {
    for (final r in await txn.rawQuery('SELECT rowid, id, source, strain FROM sessions WHERE strain IS NOT NULL')) {
      final rowid = r['rowid'], raw = r['strain'];
      if (rowid is! int || r['id'] is! String) { bad++; continue; }
      if (isImportedSession(r)) continue;
      if (raw is! num) { bad++; continue; }
      final next = _rescaled(raw);
      if (next != null) await txn.update('sessions', {'strain': next}, where: 'rowid = ?', whereArgs: [rowid]);
    }
  }

  final importedDays = {
    for (final r in await txn.rawQuery(
      "SELECT date AS d FROM metric_series_version WHERE date IS NOT NULL AND source IS NOT NULL AND source <> 'band' "
      'UNION SELECT r.day_id AS d FROM day_result r '
      'JOIN (SELECT day_id, MAX(algo_version) AS mv FROM day_result GROUP BY day_id) m '
      'ON r.day_id = m.day_id AND r.algo_version = m.mv WHERE COALESCE(r.imported, 0) = 1',
    ))
      if (r['d'] is String) r['d'] as String,
  };
  final dayKeys = full
      ? await txn.rawQuery(
          'SELECT rowid, day_id, algo_version, computed_at FROM day_result '
          'WHERE skipped = 0 AND COALESCE(imported, 0) = 0 AND $_kHasStrainSql ORDER BY day_id ASC, algo_version ASC')
      : [
          for (final (d, v) in restoreDays.toList()..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2)))
            ...await txn.rawQuery(
              'SELECT rowid, day_id, algo_version, computed_at FROM day_result '
              'WHERE day_id = ? AND algo_version = ? AND skipped = 0 AND COALESCE(imported, 0) = 0 AND $_kHasStrainSql LIMIT 1',
              [d, v],
            ),
        ];
  final importedBundleDays = <String>{}, ownDays = <String>{};
  for (final k in dayKeys) {
    final rowid = k['rowid'], dayId = k['day_id'], algoV = k['algo_version'];
    if (rowid is! int || dayId is! String || algoV is! num) { bad++; continue; }
    if (importedDays.contains(dayId)) continue;
    final got = await txn.rawQuery('SELECT payload_json FROM day_result WHERE rowid = ?', [rowid]);
    if (got.isEmpty) continue;
    String? encoded;
    try {
      final p = _decodeMap(got.first['payload_json']);
      if (p == null) { bad++; continue; }
      if (_isImportedBundle(p)) { importedBundleDays.add(dayId); continue; }
      importedBundleDays.remove(dayId);
      ownDays.add(dayId);
      if (convertDayBundleInPlace(p)) encoded = jsonEncode(p);
    } catch (_) { bad++; continue; }
    if (encoded != null) {
      await txn.update('day_result', {'payload_json': encoded, 'computed_at': _nextStamp(k['computed_at'], nowMs)},
          where: 'rowid = ?', whereArgs: [rowid]);
    }
  }

  final seriesRows = full
      ? await txn.rawQuery("SELECT rowid, date, value FROM metric_series WHERE key = 'strain' AND value IS NOT NULL")
      : [
          for (final d in restoreSeries ?? const <String>{})
            ...await txn.rawQuery("SELECT rowid, date, value FROM metric_series WHERE date = ? AND key = 'strain' AND value IS NOT NULL LIMIT 1", [d]),
        ];
  for (final r in seriesRows) {
    final rowid = r['rowid'], d = r['date'], raw = r['value'];
    if (rowid is! int || d is! String) { bad++; continue; }
    if (!ownDays.contains(d) || importedDays.contains(d) || importedBundleDays.contains(d)) continue;
    if (raw is! num) { bad++; continue; }
    final next = _rescaled(raw);
    if (next != null) await txn.update('metric_series', {'value': next}, where: 'rowid = ?', whereArgs: [rowid]);
  }
  if (!full) return bad;

  final cdRows = await txn.rawQuery("SELECT payload_json, updated_at FROM baselines WHERE key = 'crossday' LIMIT 1");
  if (cdRows.isNotEmpty) {
    final (enc, ok) = _tryJson(cdRows.first['payload_json'], convertCrossDayInPlace);
    if (!ok) bad++;
    if (enc != null) {
      await txn.update('baselines', {'payload_json': enc, 'updated_at': _nextStamp(cdRows.first['updated_at'], nowMs)}, where: "key = 'crossday'");
    }
  }
  for (final k in await txn.rawQuery('SELECT rowid, computed_at FROM wake_day_features WHERE instr(payload_json, \'"strain"\') > 0')) {
    final rowid = k['rowid'];
    if (rowid is! int) { bad++; continue; }
    final got = await txn.rawQuery('SELECT payload_json FROM wake_day_features WHERE rowid = ?', [rowid]);
    if (got.isEmpty) continue;
    final (enc, ok) = _tryJson(got.first['payload_json'], convertWakeFeaturesInPlace);
    if (!ok) { bad++; continue; }
    if (enc != null) {
      await txn.update('wake_day_features', {'payload_json': enc, 'computed_at': _nextStamp(k['computed_at'], nowMs)}, where: 'rowid = ?', whereArgs: [rowid]);
    }
  }
  return bad;
}

void convertSessionRowInPlace(Map<String, Object?> row) {
  try {
    if (isImportedSession(row)) return;
    final next = _rescaled(row['strain']);
    if (next != null) row['strain'] = next;
  } catch (_) {}
}

void convertCrossDayRowInPlace(Map<String, Object?> row, int nowMs) {
  final (enc, _) = _tryJson(row['payload_json'], convertCrossDayInPlace);
  if (enc != null) { row['payload_json'] = enc; row['updated_at'] = _nextStamp(row['updated_at'], nowMs); }
}

bool convertDayBundleInPlace(Map<String, dynamic> p) {
  var changed = false;
  void mapField(Map m, String k) { final n = _rescaled(m[k]); if (n != null) { m[k] = n; changed = true; } }
  if (p['scalars'] is Map) mapField(p['scalars'] as Map, 'strain');
  if (p['clinical'] is Map && (p['clinical'] as Map)['strain'] is Map) mapField((p['clinical'] as Map)['strain'] as Map, 'value');
  final series = p['series'];
  if (series is Map && series['strain_curve'] != null) {
    final (curve, did) = _mapStrainCurve(series['strain_curve']);
    if (did) { series['strain_curve'] = curve; changed = true; }
  }
  if (p['strain_coach'] is Map && _mapStrainCoach(p['strain_coach'] as Map)) changed = true;
  if (p['coach'] is Map && (p['coach'] as Map)['strain_target'] is Map && _mapCoachTarget((p['coach'] as Map)['strain_target'] as Map)) changed = true;
  return changed;
}

bool convertCrossDayInPlace(Map<String, dynamic> cd) =>
    cd['strain_coach'] is Map && _mapStrainCoach(cd['strain_coach'] as Map);

bool convertWakeFeaturesInPlace(Map<String, dynamic> w) {
  final next = _rescaled(w['strain']);
  if (next == null) return false;
  w['strain'] = next;
  return true;
}

bool _mapStrainCoach(Map sc) {
  final v = sc['value'];
  if (v is! Map || v['target_min'] is! num || v['target_max'] is! num) return false;
  final lo = mapOldStrainToNew((v['target_min'] as num).toDouble()), hi = mapOldStrainToNew((v['target_max'] as num).toDouble());
  if (lo == null || hi == null) return false;
  final changed = lo != (v['target_min'] as num).toDouble() || hi != (v['target_max'] as num).toDouble();
  v['target_min'] = lo; v['target_max'] = hi;
  return changed;
}

bool _mapCoachTarget(Map t) {
  var changed = false;
  double? mapKey(String k) {
    if (t[k] is! num) return null;
    final oldV = (t[k] as num).toDouble(), next = mapOldStrainToNew(oldV);
    if (next == null) return null;
    if (next != oldV) changed = true;
    return t[k] = next;
  }
  final lo = mapKey('low'), hi = mapKey('high');
  if (lo != null && hi != null) {
    final mid = (lo + hi) / 2;
    if (t['value'] is num && (t['value'] as num).toDouble() != mid) changed = true;
    t['value'] = mid;
  } else { mapKey('value'); }
  return changed;
}

(Object?, bool) _mapStrainCurve(Object? raw) {
  var changed = false;
  double mapOne(num v) {
    final oldV = v.toDouble(), m = (oldStrainToNew(oldV) * 100).round() / 100;
    if (m != oldV) changed = true;
    return m;
  }
  if (raw is List) return ([for (final p in raw) p is Map && p['v'] is num ? {...p, 'v': mapOne(p['v'] as num)} : p], changed);
  if (raw is Map && raw['v'] is List) return ({...raw, 'v': [for (final v in raw['v'] as List) v is num ? mapOne(v) : v]}, changed);
  return (raw, false);
}
