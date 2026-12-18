// A session Run or Gym recorded is the record; the strap's own copy of the same
// stretch is not asked about, not shown and not counted. Nothing is deleted:
// the 1 Hz heart rate stays, and the hidden workout comes back with one tap.
library;

import 'package:sqflite/sqflite.dart';

import 'detection_gate.dart';
import 'sibling_index.dart';

/// What one pass changed.
typedef HsSiblingResult = ({
  int suggestions,
  int hidden,
  int restored,
  List<String> askManual,
});

const HsSiblingResult kHsSiblingNothing = (suggestions: 0, hidden: 0, restored: 0, askManual: []);

/// Accepted detections carry this id prefix (`suggestion:<id>`); a live
/// recording or a typed entry does not.
const String kHsAcceptedPrefix = 'suggestion:';

/// Runs the whole pass over [db]. Idempotent: a second call changes nothing.
/// [serverRuns] is the server cache ([HsDetectionGate.sessions]).
///
/// - A pending detection that touches a window (5 min either side) is retired.
///   It has no `linked_id`, so a re-detection of that time stays retired
///   (`ActivityStore.reconcile` reads it as already decided).
/// - An accepted detection that overlaps a window gets `superseded_by` set to
///   the window's key. A session you logged yourself never does: it is listed
///   in `askManual` and asked about. `superseded_by = ''` is "keep both" and is
///   never touched again.
/// - A hide made for a local signal is lifted when that signal is deleted or
///   edited away from the workout. One made for the server or Health Connect
///   is not lifted by a cache that has since moved on.
Future<HsSiblingResult> hsReconcileSiblings(
  Database db, {
  Iterable<HsRecorded> serverRuns = const [],
  int? nowSec,
}) async {
  return db.transaction((tx) async {
    // `all` already leaves out the server and Health Connect copies of a report
    // that was deleted in Run or Gym, so they cannot re-hide what the delete lifted.
    final windows = await HsSiblingIndex.all(tx, serverRuns: serverRuns, nowSec: nowSec);
    final spans = HsSiblingIndex.spans(windows);
    var suggestions = 0, hidden = 0, restored = 0;

    if (spans.isNotEmpty) {
      for (final r in await tx.query(
        'activity_suggestions',
        columns: ['id', 'start_ts', 'end_ts'],
        where: "kind = 'workout' AND status = 'pending'",
      )) {
        if (!hsTouchesSibling(r['start_ts'] as int, r['end_ts'] as int, spans)) continue;
        suggestions += await tx.update(
          'activity_suggestions',
          {'status': 'superseded'},
          where: "id = ? AND status = 'pending'",
          whereArgs: [r['id']],
        );
      }
    }

    final now = nowSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    // Lift first, so a workout whose window moved is re-hidden by the right one
    // in this same pass (a second pass then changes nothing).
    final live = {for (final w in windows) w.key: w};
    final gone = await HsSiblingIndex.tombstones(tx);
    for (final r in await tx.query(
      'sessions',
      columns: ['id', 'start_ts', 'end_ts', 'superseded_by'],
      where: "COALESCE(superseded_by, '') != ''",
    )) {
      final key = '${r['superseded_by']}';
      final w = live[key];
      final start = r['start_ts'] as int, end = (r['end_ts'] as int?) ?? now;
      if (w != null && w.start < end && w.end > start) continue;
      if (!(key.startsWith('run:') || key.startsWith('gym:'))) {
        // A hide made for a server or Health Connect copy is not lifted just
        // because that cache moved on; only when the report was deleted in Run
        // or Gym. (If another window still covers it, the hide pass below puts it
        // back under that one.)
        // Only a window that is GONE waits for a tombstone; one that is still
        // live but no longer overlaps (trimmed or retimed in place) lifts now.
        if (w == null) {
          final app = key.startsWith('srv:run:') ? 'run' : key.startsWith('srv:gym:') ? 'gym' : null;
          final deleted = gone.any((g) => (app == null || g.app == app) && g.start < end && g.end > start);
          if (!deleted) continue;
        }
      }
      restored += await tx.update('sessions', {'superseded_by': null},
          where: 'id = ?', whereArgs: [r['id']]);
    }
    final askManual = <String>[];
    for (final r in await tx.query(
      'sessions',
      columns: ['id', 'start_ts', 'end_ts', 'source', 'private', 'superseded_by'],
      // sessions.source is NOT NULL, so NOT IN cannot skip a row on a NULL.
      where: "superseded_by IS NULL AND source NOT IN ('whoop', 'scored_import')",
    )) {
      final start = r['start_ts'] as int;
      final end = (r['end_ts'] as int?) ?? now;
      if (end <= start) continue;
      final hit = windows.where((w) => w.start < end && w.end > start).toList()
        ..sort((a, b) {
          // The phone's own report first: it is the one a delete or edit can lift.
          final src = _rank(a.source).compareTo(_rank(b.source));
          if (src != 0) return src;
          return a.start != b.start ? a.start.compareTo(b.start) : a.key.compareTo(b.key);
        });
      if (hit.isEmpty) continue;
      final id = r['id'] as String;
      if (id.startsWith(kHsAcceptedPrefix)) {
        hidden += await tx.update(
          'sessions',
          {'superseded_by': hit.first.key},
          where: "id = ? AND superseded_by IS NULL",
          whereArgs: [id],
        );
      } else if (r['source'] == 'manual' && r['private'] != 1) {
        askManual.add(id);
      }
    }

    return (suggestions: suggestions, hidden: hidden, restored: restored, askManual: askManual);
  });
}

/// Keep both: the workout shows again, and no later pass hides it. Returns
/// whether a row changed.
Future<bool> hsKeepSessionBoth(DatabaseExecutor db, String id) async =>
    // Any row: a typed or still-visible workout the person chose to keep is
    // marked too, or the next pass would hide or ask again.
    await db.update('sessions', {'superseded_by': ''}, where: 'id = ?', whereArgs: [id]) > 0;

/// Choices made before sessions carried their own flag (`hs_kept_doubles`) move
/// into `superseded_by = ''`, so the first reconcile after an upgrade does not
/// hide a copy the person chose to keep. Untouched rows only; safe to repeat.
Future<void> hsBackfillKeptDoubles(DatabaseExecutor db) async {
  for (final id in await hsKeptDoubles()) {
    await db.update('sessions', {'superseded_by': ''},
        where: 'id = ? AND superseded_by IS NULL', whereArgs: [id]);
  }
}

int _rank(String source) => switch (source) { 'signal' => 0, 'server' => 1, _ => 2 };
