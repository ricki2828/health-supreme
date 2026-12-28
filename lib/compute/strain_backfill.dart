// One-time conversion of pre-v145 0–21 strain figures onto `strain_scale.dart`,
// keyed solely on `sessions.strain_scale_v`: missing = old scale, present = v2.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:sqflite/sqflite.dart' show Database, DatabaseException, DatabaseExecutor;

import '../data/whoop_source.dart' show isImportedSession;
import 'strain_scale.dart' show mapOldStrainToNew, oldStrainToNew;

const String kStrainScaleColumn = 'strain_scale_v';
const String _kHasStrainSql =
    '(instr(payload_json, \'"strain"\') > 0 OR instr(payload_json, \'"strain_curve"\') > 0 '
    'OR instr(payload_json, \'"strain_coach"\') > 0 OR instr(payload_json, \'"strain_target"\') > 0)';

/// Conversion failure carrying only SQLite's result text — never SQL or args.
class StrainScaleConversionException implements Exception {
  const StrainScaleConversionException(this.result);
  final String result;
  @override
  String toString() => 'StrainScaleConversionException: $result';
}

String _safeError(Object e) {
  if (e is FileSystemException) return 'disk I/O error';
  if (e is! DatabaseException) return 'conversion failed (${e.runtimeType})';
  var s = e.toString();
  if (s.startsWith('DatabaseException(')) {
    final cut = s.indexOf(") sql '");
    s = s.substring(18, cut != -1 ? cut : (s.endsWith(')') ? s.length - 1 : s.length));
  }
  for (final sep in const ['\n', 'Causing statement', ' sql ', ' args ', ' parameters:']) {
    final i = s.indexOf(sep);
    if (i != -1) s = s.substring(0, i);
  }
  s = s.trim();
  return s.isNotEmpty ? s : 'database error (code ${e.getResultCode() ?? -1})';
}

Future<Set<String>> _cols(DatabaseExecutor db, String table) async => {
  for (final c in await db.rawQuery('PRAGMA table_info($table)'))
    if (c['name'] is String) c['name'] as String,
};

Future<bool> hasStrainScaleColumn(DatabaseExecutor db) async =>
    (await _cols(db, 'sessions')).contains(kStrainScaleColumn);

/// True when `sessions` exists and still lacks [kStrainScaleColumn].
Future<bool> needsStrainScaleConversion(DatabaseExecutor db) async {
  final cols = await _cols(db, 'sessions');
  return cols.isNotEmpty && !cols.contains(kStrainScaleColumn);
}

/// Convert a database in ONE exclusive transaction, adding [kStrainScaleColumn]
/// last. Wraps errors without SQL/arguments so logs and rebuild causes stay clean.
Future<void> convertDatabaseStrainScale(Database db) async {
  Object? first;
  try {
    if (!await needsStrainScaleConversion(db)) return;
    var bad = 0;
    await db.transaction((txn) async {
      try {
        if (!await needsStrainScaleConversion(txn)) return;
        bad = await _convertInTxn(txn);
        await txn.execute('ALTER TABLE sessions ADD COLUMN $kStrainScaleColumn INTEGER NOT NULL DEFAULT 2');
      } catch (e) {
        // On a full disk SQLite rolls back by itself; sqflite's own ROLLBACK then
        // fails and hides this error, which decides between "retry" and "rebuild".
        first = e;
        rethrow;
      }
    }, exclusive: true);
    if (bad > 0) debugPrint('[db] strain scale conversion skipped $bad unreadable row(s)');
  } catch (e) {
    if (e is StrainScaleConversionException) rethrow;
    throw StrainScaleConversionException(_safeError(first ?? e));
  }
}

Future<int> _convertInTxn(DatabaseExecutor txn) async {
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  final srcCol = (await _cols(txn, 'sessions')).contains('source') ? 'source' : "'' AS source";
  var bad = await _rescaleCol(txn, 'sessions', 'id', 'strain',
      'SELECT rowid, id, $srcCol, strain FROM sessions WHERE strain IS NOT NULL', isImportedSession);

  final importedDays = <String>{};
  if ((await _cols(txn, 'metric_series_version')).contains('source')) {
    for (final r in await txn.rawQuery(
      "SELECT date AS d FROM metric_series_version WHERE date IS NOT NULL AND COALESCE(source, 'band') <> 'band'",
    )) {
      if (r['d'] is String) importedDays.add(r['d'] as String);
    }
  }
  final drCols = await _cols(txn, 'day_result');
  final hasImp = drCols.contains('imported');
  if (drCols.contains('payload_json')) {
    final impExpr = hasImp ? 'COALESCE(r.imported, 0)' : '0';
    final impFilter = hasImp ? 'COALESCE(r.imported, 0) = 1 OR ' : '';
    for (final r in await txn.rawQuery(
      'SELECT r.rowid, r.day_id, $impExpr AS imp FROM day_result r '
      'JOIN (SELECT day_id, MAX(algo_version) AS mv FROM day_result GROUP BY day_id) m '
      'ON r.day_id = m.day_id AND r.algo_version = m.mv WHERE $impFilter'
      'instr(r.payload_json, \'"imported"\') > 0 OR instr(r.payload_json, \'"whoop_export"\') > 0 '
      'OR instr(r.payload_json, \'"cloud_v2"\') > 0',
    )) {
      final dayId = r['day_id'];
      if (dayId is! String || r['rowid'] is! int) continue;
      if (r['imp'] == 1) {
        importedDays.add(dayId);
      } else {
        final got = await txn.rawQuery('SELECT payload_json FROM day_result WHERE rowid = ?', [r['rowid']]);
        final p = got.isEmpty ? null : _decodeJsonMap(got.first['payload_json']);
        if (p != null && _isImportedBundle(p)) importedDays.add(dayId);
      }
    }
    final skipSql = drCols.contains('skipped') ? 'skipped = 0 AND ' : '';
    final impSql = hasImp ? 'COALESCE(imported, 0) = 0 AND ' : '';
    bad += await _updateJsonRows(txn, 'day_result', 'computed_at',
        '$skipSql$impSql$_kHasStrainSql ORDER BY day_id ASC, algo_version ASC', nowMs,
        (p) => !_isImportedBundle(p) && _convertDayBundle(p), skipDay: importedDays);
  }
  bad += await _rescaleCol(txn, 'metric_series', 'date', 'value',
      "SELECT rowid, date, value FROM metric_series WHERE key = 'strain' AND value IS NOT NULL",
      (r) => importedDays.contains(r['date']));
  bad += await _updateJsonRows(txn, 'baselines', 'updated_at', "key = 'crossday' LIMIT 1", nowMs,
      (cd) => cd['strain_coach'] is Map && _mapStrainCoach(cd['strain_coach'] as Map));
  bad += await _updateJsonRows(txn, 'wake_day_features', 'computed_at',
      'instr(payload_json, \'"strain"\') > 0', nowMs, (w) => _mapField(w, 'strain'));
  return bad;
}

Future<int> _rescaleCol(
  DatabaseExecutor txn, String table, String keyCol, String valCol, String sql,
  bool Function(Map<String, Object?>) skip,
) async {
  if (!(await _cols(txn, table)).contains(valCol)) return 0;
  var bad = 0;
  for (final r in await txn.rawQuery(sql)) {
    if (r['rowid'] is! int || r[keyCol] is! String) {
      bad++;
    } else if (!skip(r)) {
      if (r[valCol] is! num) {
        bad++;
      } else if (_rescaled(r[valCol]) case final next?) {
        await txn.update(table, {valCol: next}, where: 'rowid = ?', whereArgs: [r['rowid']]);
      }
    }
  }
  return bad;
}

Future<int> _updateJsonRows(
  DatabaseExecutor txn, String table, String tsCol, String where, int nowMs,
  bool Function(Map<String, dynamic>) fn, {Set<String>? skipDay}
) async {
  final c = await _cols(txn, table);
  if (!c.contains('payload_json')) return 0;
  final ts = c.contains(tsCol) ? tsCol : null;
  final cols = ['rowid', ?ts, if (skipDay != null) 'day_id'].join(', ');
  var bad = 0;
  for (final k in await txn.rawQuery('SELECT $cols FROM $table WHERE $where')) {
    final rowid = k['rowid'];
    if (rowid is! int || (skipDay != null && k['day_id'] is! String)) {
      bad++;
    } else if (skipDay == null || !skipDay.contains(k['day_id'])) {
      final got = await txn.rawQuery('SELECT payload_json FROM $table WHERE rowid = ?', [rowid]);
      if (got.isEmpty) continue;
      final m = _decodeJsonMap(got.first['payload_json']);
      if (m == null) {
        bad++;
        continue;
      }
      String? encoded;
      try {
        if (fn(m)) encoded = jsonEncode(m);
      } catch (_) {
        bad++;
      }
      if (encoded != null) {
        final orig = ts == null ? null : k[ts];
        final vals = {'payload_json': encoded, ?ts: math.max(nowMs, (orig is num ? orig.toInt() : 0) + 1)};
        await txn.update(table, vals, where: 'rowid = ?', whereArgs: [rowid]);
      }
    }
  }
  return bad;
}

Map<String, dynamic>? _decodeJsonMap(Object? raw) {
  if (raw is! String) return null;
  try {
    final m = jsonDecode(raw);
    return m is Map<String, dynamic> ? m : null;
  } catch (_) {
    return null;
  }
}

bool _isImportedBundle(Map p) =>
    p['imported'] == true || p['source'] == 'whoop_export' || p['source'] == 'cloud_v2';

double? _rescaled(Object? raw) {
  if (raw is! num) return null;
  final next = mapOldStrainToNew(raw.toDouble());
  return next != null && next != raw ? next : null;
}

bool _mapField(Map m, String k) {
  final next = _rescaled(m[k]);
  if (next == null) return false;
  m[k] = next;
  return true;
}

bool _convertDayBundle(Map<String, dynamic> p) {
  var changed = p['scalars'] is Map && _mapField(p['scalars'] as Map, 'strain');
  if (p['clinical'] case {'strain': final Map s}) changed = _mapField(s, 'value') || changed;
  if (p['series'] case final Map s when s['strain_curve'] != null) {
    final (curve, did) = _mapStrainCurve(s['strain_curve']);
    if (did) {
      s['strain_curve'] = curve;
      changed = true;
    }
  }
  if (p['strain_coach'] case final Map sc) changed = _mapStrainCoach(sc) || changed;
  if (p['coach'] case {'strain_target': final Map t}) changed = _mapCoachTarget(t) || changed;
  return changed;
}

bool _mapStrainCoach(Map sc) {
  if (sc['value'] case {'target_min': final num loRaw, 'target_max': final num hiRaw}) {
    final v = sc['value'] as Map;
    final lo = mapOldStrainToNew(loRaw.toDouble());
    final hi = mapOldStrainToNew(hiRaw.toDouble());
    if (lo == null || hi == null) return false;
    v['target_min'] = lo;
    v['target_max'] = hi;
    return lo != loRaw || hi != hiRaw;
  }
  return false;
}

bool _mapCoachTarget(Map t) {
  var changed = _mapField(t, 'low');
  changed = _mapField(t, 'high') || changed;
  if (!t.containsKey('value')) return changed;
  if (t case {'low': final num lo, 'high': final num hi, 'value': final num old}) {
    final mid = (lo + hi) / 2;
    t['value'] = mid;
    return changed || old != mid;
  }
  return _mapField(t, 'value') || changed;
}

(Object?, bool) _mapStrainCurve(Object? raw) {
  var changed = false;
  double mapOne(num v) {
    final m = (oldStrainToNew(v.toDouble()) * 100).round() / 100;
    if (m != v) changed = true;
    return m;
  }
  if (raw is List) {
    return ([for (final p in raw) p is Map && p['v'] is num ? {...p, 'v': mapOne(p['v'] as num)} : p], changed);
  }
  if (raw is Map && raw['v'] is List) {
    return ({...raw, 'v': [for (final v in raw['v'] as List) v is num ? mapOne(v) : v]}, changed);
  }
  return (raw, false);
}
