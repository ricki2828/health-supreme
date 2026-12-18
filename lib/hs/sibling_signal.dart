// The signal Run Supreme and Gym Supreme send when a session starts, ends,
// changes or is deleted (contract: test/fixtures/sibling_signal_v1.json). The
// Android provider checks WHO called; this checks WHAT was sent, in Dart as
// well, so a queue file that was tampered with cannot write a window either.
library;

import 'package:sqflite/sqflite.dart';

const int kSiblingSignalVersion = 1;
final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');
const _events = {'start', 'end', 'edit', 'delete'};

/// A signal that passed [hsParseSiblingSignal].
typedef HsSiblingSignal = ({
  String app,
  String id,
  String event,
  String kind,
  int startTs,
  int? endTs,
  int sentAt,
});

/// Null for anything the contract does not allow. [extras] is the provider
/// call's Bundle as a plain map.
HsSiblingSignal? hsParseSiblingSignal(Map<Object?, Object?> extras) {
  int? integer(String k) {
    final v = extras[k];
    return v is int ? v : (v is num && v == v.truncate() ? v.toInt() : null);
  }

  if (integer('v') != kSiblingSignalVersion) return null;
  final app = extras['app'], kind = extras['kind'], id = extras['id'], event = extras['event'];
  if (app is! String || kind is! String || id is! String || event is! String) return null;
  if ((app != 'run' && app != 'gym') || kind != app) return null;
  if (!_idPattern.hasMatch(id) || !_events.contains(event)) return null;
  final start = integer('start_ts'), sent = integer('sent_at');
  if (start == null || sent == null || start <= 0 || sent <= 0) return null;
  final hasEnd = extras.containsKey('end_ts') && extras['end_ts'] != null;
  final end = integer('end_ts');
  if (hasEnd && end == null) return null;
  // Written by a session that has not ended.
  if (event == 'start' && hasEnd) return null;
  if (event == 'end' && !hasEnd) return null;
  if (end != null && end <= start) return null;
  return (app: app, id: id, event: event, kind: kind, startTs: start, endTs: end, sentAt: sent);
}

int _rank(String event) => switch (event) { 'start' => 0, 'edit' => 1, 'end' => 2, _ => 3 };

/// Writes [s] to `sibling_session`. The newest report for a session wins; a
/// report of equal time wins only if it is further along (start, edit, end,
/// delete). A delete is kept as a row, so a late `end` cannot bring it back.
/// Returns whether anything changed.
Future<bool> hsApplySiblingSignal(DatabaseExecutor db, HsSiblingSignal s) async {
  final rows = await db.query('sibling_session',
      where: 'app = ? AND id = ?', whereArgs: [s.app, s.id], limit: 1);
  if (rows.isNotEmpty) {
    final old = rows.single;
    final oldSent = old['sent_at'] as int;
    final oldRank = old['deleted'] == 1 ? 3 : (old['end_ts'] != null ? 2 : 0);
    if (s.sentAt < oldSent || (s.sentAt == oldSent && _rank(s.event) < oldRank)) return false;
  }
  final deleted = s.event == 'delete';
  // An edit that carries no end leaves a running session running.
  final prior = rows.isEmpty ? null : rows.single;
  final keepEnd = s.event == 'edit' || deleted;
  final end = s.endTs ?? (keepEnd ? (prior?['end_ts'] as int?) : null);
  if (prior != null &&
      prior['start_ts'] == s.startTs &&
      prior['end_ts'] == end &&
      prior['deleted'] == (deleted ? 1 : 0) &&
      prior['open'] == ((!deleted && end == null) ? 1 : 0) &&
      prior['sent_at'] == s.sentAt) {
    return false;
  }
  await db.insert(
    'sibling_session',
    {
      'id': s.id,
      'app': s.app,
      'kind': s.kind,
      'start_ts': s.startTs,
      'end_ts': end,
      'open': (!deleted && end == null) ? 1 : 0,
      'deleted': deleted ? 1 : 0,
      'sent_at': s.sentAt,
      'source': 'signal',
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
  return true;
}
