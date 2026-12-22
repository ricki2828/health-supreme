// healthsupreme://session/{id}: opens the session Run or Gym means. The id is
// the sender's own session id, the one it gave in its `sibling_session` signal.
// Read-only: it finds what the phone already has and shows it.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../data/db.dart';
import '../data/local_repository.dart';
import 'match.dart' show HsBeat;
import 'route.dart' show HsFix;
import 'run_strain.dart' show HsWindowScorer;
import 'run_types.dart' show kHsGymAppName, kHsRunAppName;
import 'session_detail.dart';
import 'session_screen.dart';
import 'sibling_signal.dart' show hsDrainSiblingSignals;
import 'sibling_strain_push.dart' show kHsStrainMinCover;
import 'sibling_sync.dart' show HsSiblingSync;

/// The finished, not deleted session reported under [id]; null when the phone
/// was never told of it, it is still running, or it was deleted.
Future<({String app, int start, int end})?> hsReportedSession(DatabaseExecutor db, String id) async {
  final rows = await db.query(
    'sibling_session',
    columns: ['app', 'start_ts', 'end_ts'],
    where: 'id = ? AND deleted = 0 AND end_ts IS NOT NULL',
    whereArgs: [id],
    orderBy: 'sent_at DESC',
    limit: 1,
  );
  if (rows.isEmpty) return null;
  final r = rows.single;
  final start = r['start_ts'] as int, end = r['end_ts'] as int;
  return end > start ? (app: r['app'] as String, start: start, end: end) : null;
}

/// The report as an `imported_workout` shaped row, which is what
/// [hsLoadWatchSession] reads.
Map<String, dynamic> hsReportedRow(({String app, int start, int end}) s) => {
      'uuid': 'signal:${s.app}:${s.start}',
      'start_ts': s.start,
      'end_ts': s.end,
      'kind': s.app == 'run' ? 'running' : 'weight_training',
      'source': s.app == 'run' ? 'app.runsolo' : 'app.gymsupreme',
    };

/// Heart rate for a reported session comes from the band's own rows. Never
/// asks for a permission: a link only shows what is already here.
class HsReportedSessionData implements HsSessionData {
  const HsReportedSessionData(this.inner);
  final HsSessionData inner;

  @override
  Future<bool> watchAllowed() async => true;
  @override
  Future<List<HsBeat>> watchBeats(int from, int to, String source) => inner.beats(from, to);
  @override
  Future<List<HsBeat>> beats(int from, int to) => inner.beats(from, to);
  @override
  Future<List<Map<String, dynamic>>> sessions(int from, int to) => inner.sessions(from, to);
  @override
  Future<Map<String, dynamic>> workout(String id) => inner.workout(id);
  @override
  // The app that recorded it shows its own map.
  Future<List<HsFix>?> route(int from, int to) async => const [];
}

/// The session's detail from the band's rows, with the band's strain when it
/// covers enough of it: the rule for the number Run and Gym are sent.
Future<HsSessionDetail?> hsLoadReportedSession(
  HsSessionData data,
  ({String app, int start, int end}) s,
  List<Map<String, dynamic>> imported,
  HsWindowScorer score,
) async {
  final row = hsReportedRow(s);
  final d = await hsLoadWatchSession(HsReportedSessionData(data), row, [
    for (final r in imported)
      if (!hsSameReport(r, row)) r,
  ]);
  if (d == null) return null;
  double? strain;
  var approx = false;
  try {
    final v = await score(s.start, s.end);
    if (v != null && v.strain != null && v.covered >= kHsStrainMinCover) {
      strain = v.strain;
      approx = v.covered < 0.95;
    }
  } catch (_) {}
  return d.reportedBy(s.app == 'run' ? kHsRunAppName : kHsGymAppName, strain: strain, approx: approx);
}

/// The screen for [id], or null when the phone does not know it (the caller
/// stays on the Activity tab). Never throws.
Future<Widget?> hsSessionLinkScreen(String id, LocalRepository? repo) async {
  try {
    final db = await LocalDb.instance;
    var found = await hsReportedSession(db, id);
    // Finish, then the tap: the report can still be waiting to be read.
    if (found == null && await hsDrainSiblingSignals(db) > 0) {
      unawaited(HsSiblingSync.afterSignals());
      found = await hsReportedSession(db, id);
    }
    if (found == null) return null;
    final session = found;
    return HsSessionScreen(
      load: (onScreen) async => hsLoadReportedSession(
        HsLocalSessionData(
          (id) async => await repo?.getWorkout(id) ?? <String, dynamic>{},
          onScreen: onScreen,
        ),
        session,
        await hsImportedWorkouts(),
        (a, b) async => repo?.windowScore(a, b),
      ),
    );
  } catch (_) {
    return null;
  }
}

/// Health Connect's copy of the same session: the report stands for it.
bool hsSameReport(Map<String, dynamic> imported, Map<String, dynamic> report) {
  final a = imported['start_ts'], b = imported['end_ts'];
  if (a is! int || b is! int) return false;
  final c = report['start_ts'] as int, d = report['end_ts'] as int;
  final shared = (b < d ? b : d) - (a > c ? a : c);
  final shorter = b - a < d - c ? b - a : d - c;
  return shorter > 0 && shared * 2 >= shorter;
}
