// The activity timeline's data: server sessions (Run, hockey confirms, added
// past), what is still waiting to be sent, and strap sessions that stay on the
// phone. Pure: no I/O.
library;

import 'dart:math';

import '../data/whoop_source.dart';

final Random _secure = Random.secure();

/// A random (version 4) uuid. The shared package has one but does not export it.
String hsUuid4() {
  final b = List<int>.generate(16, (_) => _secure.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final s = [for (final v in b) v.toRadixString(16).padLeft(2, '0')].join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-'
      '${s.substring(16, 20)}-${s.substring(20)}';
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Sun 22 Nov".
String hsShortDay(DateTime d) => '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';

enum HsFrom { run, gym, slot, manual, strapAuto, strap, watch, whoop }

class HsSession {
  const HsSession({
    required this.start,
    required this.end,
    required this.kind,
    required this.from,
    this.strain,
    this.estimated = false,
    this.avgHr,
    this.opId,
    this.slotId,
    this.pending = false,
  });

  /// Local time.
  final DateTime start, end;
  final String kind;
  final HsFrom from;
  final double? strain;
  final bool estimated, pending;
  final int? avgHr;

  /// Set only for what this app sent: the rows it may delete.
  final String? opId;
  final String? slotId;

  Duration get length => end.difference(start);
  bool overlaps(HsSession o) => start.isBefore(o.end) && o.start.isBefore(end);
}

const _from = {
  'run': HsFrom.run,
  'gym': HsFrom.gym,
  'slot_confirm': HsFrom.slot,
  'manual': HsFrom.manual,
  'strap_auto': HsFrom.strapAuto,
};

HsSession? _session(Map j, {String? source, bool pending = false}) {
  final start = DateTime.tryParse('${j['start']}'), end = DateTime.tryParse('${j['end']}');
  if (start == null || end == null || !end.isAfter(start)) return null;
  final from = _from[source ?? j['source']];
  final strain = j['strain'], hr = j['avg_hr'];
  return HsSession(
    start: start.toLocal(),
    end: end.toLocal(),
    kind: '${j['kind']}',
    from: from ?? HsFrom.manual,
    strain: strain is num ? strain.toDouble() : null,
    estimated: j['estimated'] == true,
    avgHr: hr is num ? hr.round() : null,
    opId: j['op_id'] is String ? j['op_id'] as String : null,
    slotId: j['slot_id'] is String ? j['slot_id'] as String : null,
    pending: pending,
  );
}

/// `GET /v1/overlay/activities`; null for a reply this app does not know.
List<HsSession>? hsParseActivities(Object? j) {
  if (j is! Map || j['v'] != 1 || j['sessions'] is! List) return null;
  return [
    for (final s in j['sessions'] as List)
      if (s is Map) ?_session(s),
  ];
}

/// A queued `POST /v1/overlay/activities` body.
HsSession? hsPendingSession(Map<String, Object?> body) => _session(body, pending: true);

String hsKindOf(String edgeType) {
  final t = edgeType.toLowerCase();
  if (t.contains('hockey')) return 'hockey';
  if (t.contains('padel')) return 'padel';
  if (t.contains('run')) return 'run';
  if (t.contains('walk') || t.contains('hik')) return 'walk';
  if (t.contains('cycl') || t.contains('bik') || t.contains('ride')) return 'cycle';
  if (t.contains('strength') || t.contains('weight') || t.contains('lift')) return 'gym';
  return 'other';
}

/// One finished row of Edge's `sessions` table.
HsSession? hsStrapSession(Map<String, dynamic> row) {
  final start = row['start_ts'], end = row['end_ts'];
  if (row['status'] != 'done' || start is! int || end is! int || end <= start) return null;
  // An imported WHOOP workout is shown as WHOOP's, and its strain (WHOOP's own
  // scale and maths) is left out of the load this screen adds up.
  final whoop = isWhoopImportedSession(row);
  final strain = whoop ? null : row['strain'];
  return HsSession(
    start: DateTime.fromMillisecondsSinceEpoch(start * 1000),
    end: DateTime.fromMillisecondsSinceEpoch(end * 1000),
    kind: hsKindOf('${row['type']}'),
    from: whoop ? HsFrom.whoop : HsFrom.strap,
    strain: strain is num ? strain.toDouble() : null,
  );
}

/// One row of Edge's `imported_workout` table: a workout another app or a watch
/// put in the phone's health store. Never sent anywhere by this app.
HsSession? hsWatchSession(Map<String, dynamic> row) {
  final start = row['start_ts'], end = row['end_ts'];
  if (start is! int || end is! int || end <= start) return null;
  return HsSession(
    start: DateTime.fromMillisecondsSinceEpoch(start * 1000),
    end: DateTime.fromMillisecondsSinceEpoch(end * 1000),
    kind: hsKindOf('${row['kind']}'),
    from: HsFrom.watch,
  );
}

/// Time covered by [sessions], overlapping stretches counted once.
Duration hsTimeCovered(List<HsSession> sessions) {
  final sorted = [...sessions]..sort((a, b) => a.start.compareTo(b.start));
  var total = Duration.zero;
  DateTime? until;
  for (final s in sorted) {
    final from = until == null || s.start.isAfter(until) ? s.start : until;
    if (s.end.isAfter(from)) {
      total += s.end.difference(from);
      until = s.end;
    }
  }
  return total;
}

/// Newest first. The server has already removed overlaps among its own rows;
/// a strap session shows only where nothing else covers its time.
List<HsSession> hsMergeTimeline({
  required List<HsSession> server,
  required List<HsSession> pending,
  required List<HsSession> strap,
  List<HsSession> kept = const [],
  List<HsSession> watch = const [],
}) {
  final sent = {for (final s in server) ?s.opId};
  final out = [
    ...server,
    for (final p in pending)
      if (!sent.contains(p.opId)) p,
  ];
  // Typed, live and "Keep both" workouts survive a Run or Gym report over them,
  // but still yield to their own copy on the server, and still cover a watch
  // workout below.
  for (final k in kept) {
    if (!out.any((m) => m.from != HsFrom.run && m.from != HsFrom.gym && m.overlaps(k))) out.add(k);
  }
  for (final s in strap) {
    if (!out.any(s.overlaps)) out.add(s);
  }
  // A watch workout goes only when most of it is already listed: a few minutes
  // the strap picked up by itself must not hide a whole game.
  for (final w in watch) {
    // Overlapping listed entries (a kept double beside its twin) count once.
    final covered = hsTimeCovered([
      for (final s in out)
        if (s.overlaps(w))
          HsSession(
            start: s.start.isAfter(w.start) ? s.start : w.start,
            end: s.end.isBefore(w.end) ? s.end : w.end,
            kind: s.kind,
            from: s.from,
          ),
    ]);
    if (covered * 2 < w.length) out.add(w);
  }
  out.sort((a, b) => b.start.compareTo(a.start));
  return out;
}
