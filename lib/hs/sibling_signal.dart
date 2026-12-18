// The signal Run Supreme and Gym Supreme send when a session starts, ends,
// changes or is deleted (contract: test/fixtures/sibling_signal_v1.json). The
// Android provider checks WHO called; this checks WHAT was sent, in Dart as
// well, so a queue file that was tampered with cannot write a window either.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import '../sync/reset_gate.dart';

const int kSiblingSignalVersion = 1;
const int kSiblingSkewSec = 300;
const int kSiblingMaxSessionSec = 24 * 3600;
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
HsSiblingSignal? hsParseSiblingSignal(Map<Object?, Object?> extras, {int? nowSec}) {
  int? integer(String k) {
    final v = extras[k];
    return v is int ? v : (v is num && v.isFinite && v == v.truncate() ? v.toInt() : null);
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
  // Plausible only: a buggy or hostile sibling must not be able to cover a year,
  // or sit in the future and win every later report.
  final now = nowSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
  if (start > now + kSiblingSkewSec || sent > now + kSiblingSkewSec) return null;
  if (end != null && (end > now + kSiblingSkewSec || end - start > kSiblingMaxSessionSec)) return null;
  return (app: app, id: id, event: event, kind: kind, startTs: start, endTs: end, sentAt: sent);
}

int _rank(String event) => switch (event) { 'start' => 0, 'edit' || 'end' => 2, _ => 3 };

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
  var inherited = keepEnd ? (prior?['end_ts'] as int?) : null;
  // A delete only keeps the span it had if that still makes sense with its start.
  if (deleted && inherited != null && (inherited <= s.startTs || inherited - s.startTs > kSiblingMaxSessionSec)) {
    inherited = null;
  }
  final end = s.endTs ?? inherited;
  // An edit that moves the start past the end it had must carry its own end.
  if (end != null && !deleted && (end <= s.startTs || end - s.startTs > kSiblingMaxSessionSec)) return false;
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

const String kSiblingChannelName = 'openstrap/sibling_signals';

/// Reads what the Android provider queued, writes it to `sibling_session`, and
/// only then tells the queue to forget it: a crash in between replays, and the
/// write is idempotent. Returns how many reports changed a window.
///
/// A line that does not parse is dropped with the rest. A failed database write
/// stops the drain there: that line and every later one stay queued for the next
/// pass. Never throws (no Android, no queue: nothing happens).
Future<int> hsDrainSiblingSignals(
  DatabaseExecutor db, {
  MethodChannel channel = const MethodChannel(kSiblingChannelName),
}) {
  // One drain at a time: the gate, the foreground sync and a poke can all ask.
  final run = _drainTail.then((_) => _drain(db, channel));
  _drainTail = run.then((_) {}, onError: (_) {});
  return run;
}

Future<void> _drainTail = Future.value();

/// Empties the native queue (a data reset). Never throws. Runs behind any
/// drain in flight, so nothing it already read can be written after it.
Future<void> hsClearSiblingQueue({MethodChannel channel = const MethodChannel(kSiblingChannelName)}) {
  final run = _drainTail.then((_) async {
    try {
      await channel.invokeMethod<void>('clear').timeout(const Duration(seconds: 3));
    } catch (_) {}
  });
  _drainTail = run.then((_) {}, onError: (_) {});
  return run;
}

Future<int> _drain(DatabaseExecutor db, MethodChannel channel) async {
  // Nothing from before a data reset may be written after it.
  if (ResetGate.active) return 0;
  final gen = ResetGate.generation;
  final List<dynamic> entries;
  try {
    // Bounded: this runs inside the detection gate, which must never wait on a
    // channel that has no listener.
    entries = await channel.invokeMethod<List<dynamic>>('peek').timeout(const Duration(seconds: 3)) ?? const [];
  } catch (_) {
    return 0;
  }
  if (entries.isEmpty) return 0;
  var changed = 0;
  var through = 0;
  for (final e in entries) {
    final int seq;
    HsSiblingSignal? parsed;
    try {
      seq = ((e as Map)['seq'] as num).toInt();
    } catch (_) {
      continue;
    }
    try {
      parsed = hsParseSiblingSignal((jsonDecode(e['json'] as String) as Map).cast<String, Object?>());
    } catch (_) {
      parsed = null;
    }
    if (ResetGate.changedSince(gen)) return 0;
    if (parsed != null) {
      try {
        if (await hsApplySiblingSignal(db, parsed)) changed++;
      } catch (_) {
        break;
      }
    }
    if (seq > through) through = seq;
  }
  if (through > 0 && !ResetGate.changedSince(gen)) {
    try {
      // Bounded, like peek: a reply that never comes must not wedge every drain.
      await channel.invokeMethod<void>('ack', {'seq': through}).timeout(const Duration(seconds: 3));
    } catch (_) {}
  }
  // A reset began while we were writing: nothing here counts.
  if (ResetGate.changedSince(gen)) return 0;
  return changed;
}
