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
import 'run_strain.dart' show HsWindowScorer, hsMeasuredWindow;
import 'run_types.dart' show kHsGymAppName, kHsRunAppName;
import 'session_detail.dart';
import 'session_screen.dart';
import 'session_synthesis_push.dart' show HsSynthesisPush;
import 'sibling_signal.dart' show hsDrainSiblingSignals;
import 'sibling_strain_push.dart' show hsSentStrain, kHsStrainMinCover;
import 'sibling_sync.dart' show HsSiblingSync;

typedef HsReported = ({String app, String id, int start, int end});

/// The finished, not deleted session reported under [id]; null when the phone
/// was never told of it, it is still running, or it was deleted.
Future<HsReported?> hsReportedSession(DatabaseExecutor db, String id) async {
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
  return end > start ? (app: r['app'] as String, id: id, start: start, end: end) : null;
}

/// The report as an `imported_workout` shaped row, which is what
/// [hsLoadWatchSession] reads.
Map<String, dynamic> hsReportedRow(HsReported s) => {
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

typedef _Figure = ({double strain, double cover, bool currentScale});

/// Enough heart rate first, then a figure scored on today's scale over a mapped
/// one, then the fuller one; [sent] on a tie, as that is what the app shows.
_Figure? _better(_Figure? sent, _Figure? measured) {
  if (sent == null || measured == null) return sent ?? measured;
  final sentEnough = sent.cover >= kHsStrainMinCover;
  if (sentEnough != measured.cover >= kHsStrainMinCover) return sentEnough ? sent : measured;
  if (sent.currentScale != measured.currentScale) return sent.currentScale ? sent : measured;
  return sent.cover >= measured.cover ? sent : measured;
}

/// The session's detail from the band's rows, with the strain the sending app
/// shows for it: what it was sent, unless more heart rate has landed since. Both
/// outlive the heart rate itself, which is kept for a few days.
Future<HsSessionDetail?> hsLoadReportedSession(
  HsSessionData data,
  HsReported s,
  List<Map<String, dynamic>> imported,
  HsWindowScorer score, {
  List<int>? zones,
}) async {
  final row = hsReportedRow(s);
  final d = await hsLoadWatchSession(HsReportedSessionData(data), row, [
    for (final r in imported)
      if (!hsSameReport(r, row)) r,
  ], zones: zones);
  if (d == null) return null;
  final measured = await hsMeasuredWindow(s.start, s.end, score);
  final sent = await hsSentStrain(s.app, s.id, start: s.start, end: s.end);
  final v = _better(sent, measured);
  final enough = v != null && v.cover >= kHsStrainMinCover;
  return d.reportedBy(
    s.app == 'run' ? kHsRunAppName : kHsGymAppName,
    strain: enough ? v.strain : null,
    approx: enough && v.cover < 0.95,
  );
}

/// The screen for [id], or null when the phone does not know it (the caller
/// stays on the Activity tab). Never throws.
Future<Widget?> hsSessionLinkScreen(String id, LocalRepository? repo) async {
  try {
    final db = await LocalDb.instance;
    // First what is still waiting to be read: the finish just tapped from, or
    // an edit or delete of a session already known. Queues behind any drain in
    // flight, so its rows are in too.
    if (await hsDrainSiblingSignals(db) > 0) unawaited(HsSiblingSync.afterSignals());
    final session = await hsReportedSession(db, id);
    if (session == null) return null;
    return HsSessionScreen(
      load: (onScreen) async => hsLoadReportedSession(
        HsLocalSessionData(
          (id) async => await repo?.getWorkout(id) ?? <String, dynamic>{},
          onScreen: onScreen,
        ),
        session,
        await hsImportedWorkouts(),
        (a, b) async => repo?.windowScore(a, b),
        // Not a strap session's, as a watch import does: with runs and weights
        // recorded in their own apps there may be none.
        zones: await HsSynthesisPush.appZoneLower(),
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
