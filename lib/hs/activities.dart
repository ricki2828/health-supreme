// What the activity screen shows and does. Strap sessions are read from the
// phone and never uploaded; only what Ricki adds or confirms is sent.
library;

import 'package:flutter/foundation.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../data/db.dart';
import 'overlay_host.dart';
import 'timeline.dart';

const int kHsActivityBackDays = 35;

abstract class HsSessionSource {
  /// Edge `sessions` rows starting at or after [from].
  Future<List<Map<String, dynamic>>> since(DateTime from);
}

class HsLocalSessions implements HsSessionSource {
  const HsLocalSessions();
  @override
  Future<List<Map<String, dynamic>>> since(DateTime from) => LocalDb.sessionsInRange(
      from.millisecondsSinceEpoch ~/ 1000, DateTime.now().millisecondsSinceEpoch ~/ 1000);
}

class HsActivities extends ChangeNotifier {
  HsActivities({required this.host, required this.strap, DateTime Function()? now})
      : now = now ?? DateTime.now;

  /// Null before the overlay has started; the strap sessions still show.
  final HsOverlayHost? host;
  final HsSessionSource strap;
  final DateTime Function() now;

  List<HsSession> sessions = const [];
  bool loading = true;
  String? problem;
  bool _disposed = false;

  bool get linked => host?.linked ?? false;

  DateTime daysAgo(int n) {
    final t = now();
    return DateTime(t.year, t.month, t.day - n);
  }

  /// The last seven calendar days, today included.
  List<HsSession> get week {
    final from = daysAgo(6);
    return [for (final s in sessions) if (!s.start.isBefore(from)) s];
  }

  /// Fixed slots up to today with nothing confirming them.
  List<WeekSlot> get openSlots {
    if (!linked) return const [];
    final today = daysAgo(0);
    final taken = {for (final s in sessions) ?s.slotId};
    return [
      for (final s in host!.controller.snapshot?.week?.slots ?? const <WeekSlot>[])
        if (s.kind == SlotKind.fixed &&
            s.state == SlotState.planned &&
            !s.date.isAfter(today) &&
            !taken.contains(s.slotId))
          s,
    ];
  }

  Future<void> load() async {
    problem = null;
    final from = daysAgo(kHsActivityBackDays - 1);
    var local = <HsSession>[];
    try {
      local = [for (final r in await strap.since(from)) ?hsStrapSession(r)];
    } catch (_) {
      problem = 'Could not read the strap sessions.';
    }
    var server = <HsSession>[];
    if (linked) {
      final rows = await host!.activities(from, daysAgo(0));
      if (rows == null) {
        problem = 'Could not load from your server.';
      } else {
        server = rows;
      }
    }
    sessions = hsMergeTimeline(
      server: server,
      pending: [
        if (linked)
          for (final b in host!.uploads.pendingActivities) ?hsPendingSession(b),
      ],
      strap: local,
    );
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
  Future<void> add({required String kind, required DateTime start, required DateTime end, String? slotId}) async {
    final h = host;
    if (h == null || !h.linked || check(start, end) != null) return;
    final id = hsUuid4();
    await h.addActivity({
      'op_id': id,
      'start': start.toUtc().toIso8601String(),
      'end': end.toUtc().toIso8601String(),
      'kind': kind,
      'source': slotId == null ? 'manual' : 'slot_confirm',
      'slot_id': ?slotId,
      'estimated': true,
    });
    await load();
  }

  Future<void> remove(HsSession s) async {
    final id = s.opId, h = host;
    if (id == null || h == null) return;
    final gone = await h.deleteActivity(id);
    await load();
    if (!gone) {
      problem = 'Could not delete. Try again.';
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
