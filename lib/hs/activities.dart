// What the activity screen shows and does. Uploading measured workouts is in
// workouts.dart; here a session is sent only when it is added or confirmed.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../data/db.dart';
import 'activity_changed.dart';
import 'collector.dart' show hsDay;
import 'overlay_host.dart';
import 'run_strain.dart';
import 'sibling_index.dart';
import 'sports.dart';
import 'suggest_policy.dart' show HsPlaced;
import 'timeline.dart';

const int kHsActivityBackDays = 35;

abstract class HsSessionSource {
  /// Edge `sessions` rows starting at or after [from].
  Future<List<Map<String, dynamic>>> since(DateTime from);
}

class HsLocalSessions implements HsSessionSource {
  const HsLocalSessions();
  @override
  // No upper bound: a clock set back must not make a session look deleted.
  Future<List<Map<String, dynamic>>> since(DateTime from) =>
      LocalDb.sessionsInRange(from.millisecondsSinceEpoch ~/ 1000, 1 << 40);
}

class HsActivities extends ChangeNotifier {
  HsActivities({required this.host, required this.strap, this.watch, this.phone, this.serverFilter, this.score, this.waiting, DateTime Function()? now})
      : now = now ?? DateTime.now;

  /// Null before the overlay has started; the strap sessions still show.
  final HsOverlayHost? host;
  final HsSessionSource strap;

  /// Scores a Run window from the strap's heart rate; null keeps the estimate.
  final HsWindowScorer? score;

  /// Efforts on screen that still ask "What was that?".
  final Future<List<HsPlaced>> Function()? waiting;

  /// Null until read with the switch on, or when unreadable: then nothing is
  /// asked.
  List<HsPlaced>? _waiting;

  /// When the last finished [load] began. A day is asked about only if that
  /// was late enough to have seen it, however late it is now.
  DateTime? _readAt;
  bool _notDeleted = false;
  int _loads = 0;

  /// Rows of Edge's `imported_workout`.
  final Future<List<Map<String, dynamic>>> Function()? watch;

  /// What Run and Gym told this phone (closed windows). A strap copy of one is
  /// hidden, so without these the workout would be missing from the list.
  final Future<List<HsSession>> Function()? phone;
  /// Drops server rows a deleted or re-logged phone report replaces.
  final Future<List<HsSession>> Function(List<HsSession>)? serverFilter;
  List<Map<String, dynamic>> _watchRows = const [];

  /// The imported row behind a [HsFrom.watch] entry.
  Map<String, dynamic>? watchRow(HsSession s) {
    for (final r in _watchRows) {
      final mine = hsWatchSession(r);
      if (mine != null && mine.start == s.start && mine.end == s.end) return r;
    }
    return null;
  }
  final DateTime Function() now;

  List<HsSession> sessions = const [];
  bool loading = true;
  String? problem;
  bool _disposed = false;

  /// Set by [load] when a source could not be read, so [sessions] may be short.
  /// Unlike [problem], a refused upload does not count.
  bool loadFailed = false;

  /// The imported rows the last [load] read.
  List<Map<String, dynamic>> get watchRows => _watchRows;

  bool get linked => host?.linked ?? false;

  List<Map<String, dynamic>> _rows = const [];

  /// The phone's own record of [s] (a server row for it hides the local one in
  /// the list): the same kind, sharing at least half of each of the two.
  Map<String, dynamic>? localRow(HsSession s) {
    Map<String, dynamic>? best;
    var most = s.length.inSeconds ~/ 2;
    for (final r in _rows) {
      final mine = hsStrapSession(r);
      // The server has no kind for runs and lifts, and a band-detected workout
      // is typed 'other' until someone names it: either side may be 'other'.
      if (mine == null || !mine.overlaps(s) || !(mine.kind == s.kind || s.kind == 'other' || mine.kind == 'other')) continue;
      final shared = (mine.end.isBefore(s.end) ? mine.end : s.end)
          .difference(mine.start.isAfter(s.start) ? mine.start : s.start)
          .inSeconds;
      if (shared >= most && shared >= mine.length.inSeconds ~/ 2) {
        most = shared;
        best = r;
      }
    }
    return best;
  }

  DateTime daysAgo(int n) {
    final t = now();
    return DateTime(t.year, t.month, t.day - n);
  }

  /// The last seven calendar days, today included.
  List<HsSession> get week {
    final from = daysAgo(6);
    return [for (final s in sessions) if (!s.start.isBefore(from)) s];
  }

  /// The fixed day behind [slot]; null where the server does not give them.
  HsFixedDay? fixedFor(WeekSlot slot) {
    for (final d in host?.sports.fixed ?? const <HsFixedDay>[]) {
      if (d.slotOn(slot.date) == slot.slotId) return d;
    }
    return null;
  }

  /// Whether [slot] still needs an answer where the coach plans around it: it
  /// has started, was not answered "No", and nothing was seen: no session of
  /// that sport that day, and none from an hour before to two hours after. An
  /// effort still asking what it was is seen too: naming it is the answer.
  bool _unanswered(WeekSlot slot) {
    final d = fixedFor(slot);
    if (d == null) return true;
    if (d.missed.contains(hsDay(slot.date))) return false;
    final at = d.startOn(slot.date);
    if (_readAt!.isBefore(at.add(const Duration(hours: 1)))) return false;
    final from = at.subtract(const Duration(hours: 1)), to = at.add(const Duration(hours: 2));
    bool near(DateTime start, DateTime end) => start.isBefore(to) && end.isAfter(from);
    if (_waiting!.any((p) => near(p.verdict.facts.start, p.verdict.facts.end))) return false;
    // The list calls a swim or football "other"; the phone's own row knows.
    if (_rows.any((r) =>
        hsSportOf('${r['type']}') == d.kind &&
        d.kind != 'other' &&
        r['start_ts'] is int &&
        hsDay(DateTime.fromMillisecondsSinceEpoch((r['start_ts'] as int) * 1000)) == hsDay(slot.date))) {
      return false;
    }
    return !sessions.any((s) =>
        (s.kind == d.kind && d.kind != 'other' && hsDay(s.start) == hsDay(slot.date)) ||
        (s.from != HsFrom.run && s.kind != 'walk' && near(s.start, s.end)));
  }

  /// Fixed slots up to today with nothing confirming them.
  List<WeekSlot> get openSlots {
    if (!linked) return const [];
    final today = daysAgo(0);
    final taken = {for (final s in sessions) ?s.slotId};
    final on = host!.sports.on;
    if (on && (_waiting == null || _readAt == null || loadFailed)) return const [];
    final week = host!.controller.snapshot?.week?.slots ?? const <WeekSlot>[];
    return [
      // The server lists this week only, and Sunday evening is asked about on
      // Monday: the last two days come from the fixed days themselves.
      if (on)
        for (final n in const [2, 1])
          for (final d in host!.sports.fixed)
            if (daysAgo(n) case final date when date.weekday - 1 == d.weekday && date.weekday > today.weekday)
              if (WeekSlot(
                slotId: d.slotOn(date), date: date, kind: SlotKind.fixed, title: d.title, size: '',
                state: SlotState.planned,
              ) case final s when !taken.contains(s.slotId) && !week.any((w) => w.slotId == s.slotId) && _unanswered(s))
                s,
      for (final s in week)
        if (s.kind == SlotKind.fixed &&
            s.state == SlotState.planned &&
            !s.date.isAfter(today) &&
            !taken.contains(s.slotId) &&
            (!on || _unanswered(s)))
          s,
    ];
  }

  /// [takeRefused] false leaves a refused upload for the screen that reports it.
  Future<void> load({bool takeRefused = true}) async {
    final mine = ++_loads;
    final began = now();
    // Shown only when this read ends as the newest: until then the page keeps
    // what the last one found, a failure included.
    String? trouble;
    var failed = false;
    final from = daysAgo(kHsActivityBackDays - 1);
    var own = const <Map<String, dynamic>>[], others = own;
    var local = <HsSession>[];
    // Typed by the person, or kept with "Keep both": never dropped for overlapping
    // a report, whichever source it came from.
    var kept = <HsSession>[];
    try {
      final rows = await strap.since(from);
      own = rows;
      for (final r in rows) {
        final one = hsStrapSession(r);
        if (one == null) continue;
        final id = '${r['id']}';
        final typed = r['source'] == 'manual' && !id.startsWith('suggestion:');
        (typed || r['superseded_by'] == '' ? kept : local).add(one);
      }
    } catch (_) {
      trouble = 'Could not read the strap sessions.';
      failed = true;
    }
    // What the phone was told, read first: where it answers, it owns Run's and
    // Gym's Health Connect rows (deleted and shortened ones included), so they
    // are not also listed as watch workouts.
    var phoneSessions = const <HsSession>[];
    var phoneOk = false;
    if (phone != null) {
      try {
        phoneSessions = await phone!();
        phoneOk = true;
      } catch (_) {
        // No local reports is the normal state.
      }
    }
    var imported = <HsSession>[];
    try {
      others = await watch?.call() ?? const [];
      imported = [
        for (final r in others)
          if (!phoneOk || !hsSiblingPackage('${r['source']}')) ?hsWatchSession(r),
      ].where((s) => !s.start.isBefore(from)).toList();
    } catch (_) {
      trouble ??= 'Could not read the imported workouts.';
      failed = true;
    }
    var server = <HsSession>[];
    if (linked) {
      final rows = await host!.activities(from, daysAgo(0));
      if (rows == null) {
        trouble = 'Could not load from your server.';
        failed = true;
      } else {
        server = serverFilter == null ? rows : await serverFilter!(rows);
      }
    }
    // A report only the phone has (offline, no companion, Gym): listed unless the
    // server already lists that time.
    for (final w in phoneSessions) {
      if (w.start.isBefore(from)) continue;
      // Only the same app's report covers it: a typed or uploaded workout does not.
      if (!server.any((s) => s.from == w.from && w.overlaps(s))) server = [...server, w];
    }
    final merged = hsMergeTimeline(
      server: server,
      pending: [
        if (linked)
          for (final b in host!.uploads.pendingActivities) ?hsPendingSession(b),
      ],
      strap: local,
      kept: kept,
      watch: imported,
    );
    final measured = await hsMeasuredTimeline(merged, score);
    final on = host?.sports.on ?? false;
    List<HsPlaced>? efforts = on ? const [] : null;
    if (waiting != null && on) {
      try {
        efforts = await waiting!();
      } catch (_) {
        efforts = null;
      }
    }
    // A newer read is out: what this one saw may be from before an answer.
    if (mine != _loads) return;
    _rows = own;
    _watchRows = others;
    _readAt = began;
    problem = trouble;
    loadFailed = failed;
    sessions = measured;
    _waiting = efforts;
    if (host?.uploads.refused case final why? when takeRefused) {
      host!.uploads.refused = null;
      problem = switch (why) {
        'slot' => 'Your server did not accept that confirmation (already confirmed, or another day).',
        'time' => 'Your server did not accept that time.',
        _ => 'Your server did not accept the last session.',
      };
    }
    if (_notDeleted) {
      _notDeleted = false;
      problem = 'Not deleted on your server yet. It will be tried again.';
    }
    loading = false;
    if (!_disposed) notifyListeners();
  }

  /// Why a session cannot be added, or null.
  String? check(DateTime start, DateTime end) {
    if (end.isAfter(now())) return 'That has not finished yet.';
    if (start.isBefore(daysAgo(kHsActivityBackDays - 1))) {
      return 'Only the last $kHsActivityBackDays days can be added.';
    }
    return null;
  }

  /// Queued first, so it survives being offline. No strain: the server
  /// estimates it and marks it estimated.
  /// False when nothing was saved. Sending carries on after this returns.
  Future<bool> add({required String kind, required DateTime start, required DateTime end, String? slotId}) async {
    final h = host;
    if (h == null || !h.linked || check(start, end) != null) return false;
    final id = hsUuid4();
    final queued = await h.uploads.addActivity({
      'op_id': id,
      'start': start.toUtc().toIso8601String(),
      'end': end.toUtc().toIso8601String(),
      'kind': kind,
      'source': slotId == null ? 'manual' : 'slot_confirm',
      'slot_id': ?slotId,
      'estimated': true,
    });
    if (!queued) return false;
    unawaited(h.flushActivities().then((_) async {
      await load();
      // The other page asking the same question has to look again.
      if (h.sports.on) hsActivityChanged.value++;
    }).catchError((_) {}));
    return true;
  }

  Future<void> remove(HsSession s) async {
    final id = s.opId, h = host;
    if (id == null || h == null) return;
    // Said by the read that ends last, so an older one cannot wipe it.
    if (!await h.deleteActivity(id)) _notDeleted = true;
    await load();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
