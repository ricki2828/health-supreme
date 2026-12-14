// Guards on moving a database from stock Edge into this app. Upstream's import
// is a MERGE with no schema check, so the hub refuses up front instead, and
// reports night and workout counts to compare with the old app.
library;

import 'dart:io';

import 'package:sqflite/sqflite.dart';

import '../data/db.dart';
import '../import/import_container.dart';

/// Set by main(). Null in upstream's tests, where import behaves as upstream.
HsImportGuard? hsImportGuard;

class HsCounts {
  const HsCounts(this.nights, this.workouts);
  final int nights, workouts;
  @override
  String toString() => '$nights nights, $workouts workouts';
}

class HsImportCheck {
  const HsImportCheck.refused(String this.refusal) : source = null;
  const HsImportCheck.ok(HsCounts this.source) : refusal = null;
  final String? refusal;
  final HsCounts? source;
}

/// A night is a scored day with a resting heart rate.
Future<HsCounts> _count(Database db) async {
  Future<int> one(String table, String sql) async {
    final has = await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
      [table],
    );
    if (has.isEmpty) return 0;
    return (await db.rawQuery(sql)).single.values.single as int;
  }

  return HsCounts(
    await one(
      'day_result',
      'SELECT COUNT(DISTINCT day_id) FROM day_result WHERE rhr IS NOT NULL',
    ),
    await one('sessions', 'SELECT COUNT(*) FROM sessions'),
  );
}

class HsImportGuard {
  const HsImportGuard();

  Future<HsImportCheck> check(String path) async {
    const unknown = HsImportCheck.refused(
      'Could not read the version of that database, so it was not imported.',
    );
    Directory? work;
    try {
      var file = path;
      if (await sniffFile(path) == ImportContainer.gzip) {
        work = await Directory.systemTemp.createTemp('hs_guard_');
        final inflated = await inflateGzip(path, work);
        if (inflated == null) return unknown;
        file = inflated;
      }
      if (await sniffFile(file) != ImportContainer.sqlite) return unknown;
      final src = await openDatabase(
        file,
        readOnly: true,
        singleInstance: false,
      );
      final int version;
      final HsCounts counts;
      try {
        version = await src.getVersion();
        counts = await _count(src);
      } finally {
        await src.close();
      }
      if (version <= 0) return unknown;
      if (version > LocalDb.schemaVersion) {
        return HsImportCheck.refused(
          'That database is newer (version $version) than this app reads '
          '(${LocalDb.schemaVersion}). Update this app first.',
        );
      }
      final db = await LocalDb.instance;
      for (final table in const ['day_result', 'sessions', 'journal']) {
        final rows = await db.rawQuery('SELECT COUNT(*) AS n FROM $table');
        if (rows.single['n'] != 0) {
          return const HsImportCheck.refused(
            'This app already holds days, workouts or journal entries. Import '
            "merges, so clear this app's data first and import before "
            'anything else.',
          );
        }
      }
      return HsImportCheck.ok(counts);
    } catch (_) {
      return unknown;
    } finally {
      try {
        await work?.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<String> report(HsCounts source) async {
    final here = await _count(await LocalDb.instance);
    return 'In the file: $source.\nIn this app now: $here.\n'
        'Compare with the old app before you remove it.';
  }
}
