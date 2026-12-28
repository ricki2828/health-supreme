// When Run Supreme and Gym Supreme recorded a session, from every place HS can
// learn it: the phone's own signal (works offline and while the session is
// still running), the server's cached runs, and workouts imported from Health
// Connect. One list of windows, one rule for "this bout touches one".
library;

import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../data/db.dart';
import 'detection_gate.dart';
import 'timeline.dart';

/// [key] names the window where a hidden workout points at it: `run:<id>` and
/// `gym:<id>` for a local signal, `srv:<app>:<start>` for the server,
/// `hc:<uuid>` for Health Connect. [open]: still running, [end] is now.
typedef HsSiblingWindow = ({
  String key,
  String app,
  int start,
  int end,
  bool open,
  String source,
});

/// A detected bout that starts or ends this close to a sibling window is part
/// of it: warm-up, cool-down, a late stop. Applies to every source.
const int kHsTouchSec = 5 * 60;

/// An open session older than this is a crashed or forgotten one; it stops
/// suppressing detection (a 12 h cap, so a real ultra still counts).
const int kHsOpenCapSec = 12 * 3600;

/// Whether [start]..[end] overlaps [known], or starts or ends within
/// [kHsTouchSec] of one. The D2 rule that replaced "half the bout".
bool hsTouchesSibling(int start, int end, Iterable<HsSpan> known) {
  for (final k in known) {
    if (k.start - kHsTouchSec < end && k.end + kHsTouchSec > start) return true;
  }
  return false;
}

/// Any positive overlap: for a workout already saved, where only the same
/// stretch of time makes it a copy (a separate one just after is not).
bool hsOverlapsSibling(int start, int end, Iterable<HsSpan> known) =>
    known.any((k) => k.start < end && k.end > start);

class HsSiblingIndex {
  const HsSiblingIndex._();

  static const _packages = ['app.runsolo', 'app.runsupreme', 'app.gymsupreme'];

  /// Local signals (`sibling_session`). Deleted ones are left out here; an open
  /// one ends now, up to [kHsOpenCapSec].
  static Future<List<HsSiblingWindow>> local(DatabaseExecutor db, {int? nowSec}) async {
    final now = nowSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final out = <HsSiblingWindow>[];
    try {
      for (final r in await db.query('sibling_session', where: 'deleted = 0')) {
        final start = r['start_ts'] as int;
        final end = r['end_ts'] as int?;
        final open = (r['open'] as int? ?? 0) == 1 && end == null;
        if (open && now - start > kHsOpenCapSec) continue;
        final stop = open ? math.max(now, start + 1) : end;
        if (stop == null || stop <= start) continue;
        out.add((
          key: '${r['app']}:${r['id']}',
          app: r['app'] as String,
          start: start,
          end: stop,
          open: open,
          source: 'signal',
        ));
      }
    } catch (_) {
      // No table (an export copy): no local signals.
    }
    return out;
  }

  static List<HsSiblingWindow> server(Iterable<HsRecorded> runs) => [
        for (final s in runs)
          (
            key: 'srv:${s.app}:${s.start}',
            app: s.app,
            start: s.start,
            end: s.end,
            open: false,
            source: 'server',
          ),
      ];

  /// Reports the person deleted in Run or Gym (a tombstone with an end).
  static Future<List<({String app, int start, int end})>> tombstones(DatabaseExecutor db) async {
    try {
      final live = await db.query('sibling_session',
          columns: ['app', 'start_ts', 'end_ts', 'sent_at'], where: 'deleted = 0');
      return [
        for (final r in await db.query('sibling_session',
            columns: ['app', 'start_ts', 'end_ts', 'sent_at'], where: 'deleted = 1 AND end_ts IS NOT NULL'))
          // A newer, live report over the same time (a corrected re-log) means the
          // deleted one no longer stands for it.
          if (!live.any((l) =>
              l['app'] == r['app'] &&
              (l['sent_at'] as int) > (r['sent_at'] as int) &&
              (l['start_ts'] as int) < (r['end_ts'] as int) &&
              ((l['end_ts'] as int?) ?? (l['start_ts'] as int) + 1) > (r['start_ts'] as int)))
            (app: r['app'] as String, start: r['start_ts'] as int, end: r['end_ts'] as int),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// A copy left in the server cache or the health store of a report that was
  /// deleted: it must not count, hide or hold anything.
  static bool _deleted(String app, int start, int end, List<({String app, int start, int end})> gone) =>
      gone.any((g) => g.app == app && g.start < end && g.end > start);

  /// [runs] without the ones a deleted report accounts for.
  ///
  /// The one place the phone-first rules live: a copy is dropped when a deleted
  /// report accounts for it, or when a closed report from the SAME app over the
  /// same time is held locally with DIFFERENT bounds (a shortened or re-logged
  /// report supersedes a stale copy). A copy with the same bounds stays: it
  /// carries the server's own figures (strain, estimate) the phone report lacks,
  /// and the list shows it instead of the bare phone entry.
  static Future<List<HsRecorded>> withoutDeleted(DatabaseExecutor db, Iterable<HsRecorded> runs) async =>
      _keep(runs, await tombstones(db), await local(db));

  static List<HsRecorded> _keep(
    Iterable<HsRecorded> runs,
    List<({String app, int start, int end})> gone,
    List<HsSiblingWindow> locals,
  ) =>
      [
        for (final s in runs)
          if (!_deleted(s.app, s.start, s.end, gone) && !supersededByLocal(s.app, s.start, s.end, locals)) s
      ];

  /// A closed same-app local report overlaps the time and none of those has the
  /// same bounds (to the second or two).
  static bool supersededByLocal(String app, int start, int end, List<HsSiblingWindow> locals) {
    var overlaps = false;
    for (final l in locals) {
      if (l.open || l.app != app || l.start >= end || l.end <= start) continue;
      if ((l.start - start).abs() <= 2 && (l.end - end).abs() <= 2) return false;
      overlaps = true;
    }
    return overlaps;
  }

  static bool _coveredByLocal(String app, int start, int end, List<HsSiblingWindow> locals) =>
      locals.any((l) => !l.open && l.app == app && l.start < end && l.end > start);

  /// Workouts Health Connect holds that Run or Gym wrote, less deleted ones and
  /// ones a local report of the same app already stands for.
  static Future<List<HsSiblingWindow>> imported(DatabaseExecutor db) async =>
      _imported(db, await tombstones(db), await local(db));

  static Future<List<HsSiblingWindow>> _imported(
    DatabaseExecutor db,
    List<({String app, int start, int end})> gone,
    List<HsSiblingWindow> locals,
  ) async {
    final out = <HsSiblingWindow>[];
    try {
      for (final r in await db.query('imported_workout', columns: ['uuid', 'start_ts', 'end_ts', 'source'])) {
        final src = '${r['source']}';
        if (!hsSiblingPackage(src)) continue;
        final app = hsPackageUnder(src, 'app.gymsupreme') ? 'gym' : 'run';
        final start = r['start_ts'] as int, end = r['end_ts'] as int;
        if (end <= start) continue;
        if (_deleted(app, start, end, gone) || _coveredByLocal(app, start, end, locals)) continue;
        out.add((key: 'hc:${r['uuid']}', app: app, start: start, end: end, open: false, source: 'health_connect'));
      }
    } catch (_) {}
    return out;
  }

  /// Finished Gym sessions touching [fromSec]..[toSec], from the phone's own
  /// reports and Health Connect, less deleted ones and copies.
  static Future<List<HsSpan>> finishedGym(DatabaseExecutor db,
          {required int fromSec, required int toSec}) async =>
      [
        for (final w in [...await local(db), ...await imported(db)])
          if (w.app == 'gym' && !w.open && w.start < toSec && w.end > fromSec)
            (start: w.start, end: w.end),
      ];

  /// Every window, from one read of the report table.
  static Future<List<HsSiblingWindow>> all(
    DatabaseExecutor db, {
    Iterable<HsRecorded> serverRuns = const [],
    int? nowSec,
  }) async {
    final locals = await local(db, nowSec: nowSec);
    final gone = await tombstones(db);
    return [
      ...locals,
      ...server(_keep(serverRuns, gone, locals)),
      ...await _imported(db, gone, locals),
    ];
  }

  static List<HsSpan> spans(Iterable<HsSiblingWindow> w) =>
      [for (final x in w) (start: x.start, end: x.end)];
}

/// Closed Run and Gym reports as list entries for the Activity page and recap;
/// the figure comes from the band's heart rate (`hsMeasuredTimeline`).
Future<List<HsSession>> hsPhoneSiblingSessions() async {
  final db = await LocalDb.instance;
  final out = <HsSession>[];
  // Local reports first, then Health Connect copies, one entry per stretch.
  for (final w in [...await HsSiblingIndex.local(db), ...await HsSiblingIndex.imported(db)]) {
    if (w.open) continue;
    final s = HsSession(
      start: DateTime.fromMillisecondsSinceEpoch(w.start * 1000),
      end: DateTime.fromMillisecondsSinceEpoch(w.end * 1000),
      kind: w.app,
      from: w.app == 'gym' ? HsFrom.gym : HsFrom.run,
    );
    // Only the same app's own copy covers it: a Gym session straight after a Run
    // can overlap it by a second.
    if (!out.any((o) => o.from == s.from && o.overlaps(s))) out.add(s);
  }
  return out;
}

/// [pkg] is [prefix] or lies under it (`app.runsolo.dogfood`, never `app.runsolo2`).
bool hsPackageUnder(String pkg, String prefix) => pkg == prefix || pkg.startsWith('$prefix.');

/// Whether a Health Connect source is one of Run's or Gym's packages.
bool hsSiblingPackage(String pkg) => HsSiblingIndex._packages.any((p) => hsPackageUnder(pkg, p));

/// Server list entries less the ones a deleted or re-logged phone report
/// replaces (same rules as [HsSiblingIndex.withoutDeleted]). A failed read keeps
/// the list as is.
Future<List<HsSession>> hsDropSiblingCopies(List<HsSession> rows) async {
  try {
    final db = await LocalDb.instance;
    final gone = await HsSiblingIndex.tombstones(db);
    final locals = await HsSiblingIndex.local(db);
    int sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
    return [
      for (final r in rows)
        if ((r.from != HsFrom.run && r.from != HsFrom.gym) ||
            !(() {
              final app = r.from == HsFrom.gym ? 'gym' : 'run';
              final a = sec(r.start), b = sec(r.end);
              return gone.any((g) => g.app == app && g.start < b && g.end > a) ||
                  HsSiblingIndex.supersededByLocal(app, a, b, locals);
            })())
          r
    ];
  } catch (_) {
    return rows;
  }
}
