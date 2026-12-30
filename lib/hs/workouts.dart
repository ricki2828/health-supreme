// Uploads workouts Edge measured: detections the user accepted (`strap_auto`)
// and ones recorded live (`manual`). Only ones starting after the link, or
// after sending was switched back on: nothing earlier is backfilled. A workout
// deleted on the phone (or marked private) is deleted on the server; one that
// changes is deleted and sent again.
//
// The ledger is written BEFORE anything is queued, so a crash can lose a send
// (it is queued again under the same op_id) but never send one twice.
library;

import 'dart:convert';
import 'dart:io';

import '../compute/strain_scale.dart' show kStrainScaleVersion;
import '../data/whoop_source.dart';
import 'activities.dart';
import 'sports.dart';
import 'timeline.dart';
import 'upload_queue.dart';

/// Edge stores an accepted detection under `suggestion:` and a typed past entry
/// under `manual:`; a live recording has neither prefix and source `manual`.
/// Null for a row that is never sent: typed entries, imports, private sessions
/// and ones whose end time Edge had to invent.
String? hsUploadSource(Map<String, dynamic> row) {
  if (row['private'] == 1 || row['end_ts_fabricated'] == 1) return null;
  // WHOOP history imported from an export is never sent to the server (D3).
  if (isWhoopImportedSession(row)) return null;
  final id = '${row['id']}';
  if (id.startsWith('suggestion:')) return 'strap_auto';
  if (id.startsWith('manual:') || row['source'] != 'manual') return null;
  return 'manual';
}

/// Edge writes some figures just after a session is marked done.
const Duration kHsWorkoutSettle = Duration(minutes: 10);

class HsWorkouts {
  HsWorkouts({required this.source, required this.now, this.file, this.sports});

  /// Null or off: a gym session, a swim and football go as "other".
  final HsSports? sports;

  final HsSessionSource source;
  final DateTime Function() now;
  final File? file;

  /// The user's setting. Survives unlinking.
  bool enabled = true;

  /// Epoch seconds; sessions starting before it are not sent for the first
  /// time. Null while the gate is off or before the first look.
  int? _from;
  bool _off = false;
  int _epoch = 0;

  /// Session id to `{op, start, sig, hr, strain, queued}`. `queued` is false
  /// (not yet queued), true, or `'gate'`: cleared by the gate, never again.
  final Map<String, Map<String, Object?>> _sent = {};

  /// Session id to `{hard, start}`: the runner's own word for how hard it was.
  final Map<String, Map<String, Object?>> _effort = {};

  /// `op_id`s the server still has to tombstone. Kept across a re-link.
  final Set<String> _deletes = {};
  Future<void>? _loading;
  Future<void>? _running;
  Future<void> _writing = Future.value();

  int get _nowSec => now().millisecondsSinceEpoch ~/ 1000;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final f = file;
      if (f == null || !await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map;
      enabled = j['on'] != false;
      _from = j['from'] as int?;
      _off = j['off'] == true;
      for (final e in (j['sent'] as Map).entries) {
        _sent['${e.key}'] = Map<String, Object?>.from(e.value as Map);
      }
      _deletes.addAll([for (final d in j['del'] as List) '$d']);
      for (final e in (j['effort'] as Map? ?? const {}).entries) {
        _effort['${e.key}'] = Map<String, Object?>.from(e.value as Map);
      }
    } catch (_) {
      // Unreadable: send nothing until the user switches it on again.
      enabled = false;
      _from = null;
      _sent.clear();
      _deletes.clear();
      _effort.clear();
    }
  }

  /// One write at a time: a screen delete can arrive during a collect.
  Future<void> _persist() {
    final next = _writing.then((_) => _write());
    _writing = next.catchError((_) {});
    return next;
  }

  /// Written aside and renamed, so a kill cannot leave half a ledger.
  Future<void> _write() async {
    final f = file;
    if (f == null) return;
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(
        jsonEncode({'on': enabled, 'from': _from, 'off': _off, 'sent': _sent, 'del': _deletes.toList(),
          if (_effort.isNotEmpty) 'effort': _effort}),
        flush: true);
    await tmp.rename(f.path);
  }

  /// A new link.
  Future<void> begin() async {
    _epoch++;
    await load();
    _off = false;
    _from = _nowSec;
    _sent.clear();
    await _persist();
  }

  /// Unlinked: forget what was sent. The setting and unsent tombstones stay.
  Future<void> reset() async {
    _epoch++;
    await load();
    _effort.clear();
    _off = false;
    _from = null;
    _sent.clear();
    await _persist();
  }

  /// Synchronous: nothing more is queued from this moment.
  void stop() {
    _epoch++;
    _off = true;
  }

  Future<void> gateOff() async {
    stop();
    await load();
    _off = true;
    _from = null;
    // The queue was cleared: nothing waiting is to be queued again.
    for (final e in _sent.values) {
      e['queued'] = 'gate';
    }
    await _persist();
  }

  Future<void> gateOn() async {
    await load();
    if (!_off) return;
    _off = false;
    _from = _nowSec;
    await _persist();
  }

  /// Switching off also withdraws everything still waiting to be sent. One may
  /// already be on its way, so each gets a tombstone too.
  Future<void> setEnabled(bool on, HsUploadQueue queue) async {
    _epoch++;
    await load();
    enabled = on;
    try {
      await _running;
    } catch (_) {}
    if (on) {
      _from = _nowSec;
    } else {
      final waiting = {for (final b in queue.pendingActivities) b['op_id']};
      for (final e in _sent.entries.toList()) {
        final op = '${e.value['op']}';
        if (e.value['queued'] != false && !waiting.contains(op)) continue;
        await queue.dropActivity(op);
        _deletes.add(op);
        _sent.remove(e.key);
      }
    }
    await _persist();
  }

  /// The saved queue was lost: queue unfinished ones again, same `op_id`.
  Future<void> requeue() async {
    await load();
    for (final e in _sent.values) {
      if (e['queued'] != 'gate') e['queued'] = false;
    }
    await _persist();
  }

  /// How hard session [id] was; null takes the answer back. Kept before the
  /// session itself is saved, so the first send already has it.
  Future<void> setHard(String id, bool? hard, {required int startTs}) async {
    await load();
    final oldest = _nowSec - kHsActivityBackDays * 86400;
    _effort.removeWhere((k, e) => k == id || (e['start'] as int? ?? 0) < oldest);
    if (hard != null) _effort[id] = {'hard': hard, 'start': startTs};
    await _persist();
  }

  /// A delete that must reach the server, however long that takes.
  Future<void> tombstone(String op) async {
    await load();
    _deletes.add(op);
    await _persist();
  }

  Future<void> tombstoned(String op) async {
    await load();
    if (_deletes.remove(op)) await _persist();
  }

  /// Queues new sessions and sends tombstones through [delete]: true is gone,
  /// null is not held there now (kept for the next link), false is try again.
  Future<void> collect(HsUploadQueue queue, Future<bool?> Function(String opId) delete) =>
      _running ??= _collect(queue, delete).whenComplete(() => _running = null);

  Future<void> _collect(HsUploadQueue queue, Future<bool?> Function(String) delete) async {
    await load();
    if (!_off) await _queueChanges(queue);
    await _sendDeletes(delete);
  }

  /// Before the link ends: looks once more for sessions deleted or made
  /// private, and deletes everything taken back. True once nothing of it can
  /// still be on the server. Queues nothing, and works with the gate off.
  /// Throws when the phone's sessions cannot be read.
  Future<bool> withdraw(HsUploadQueue queue, Future<bool?> Function(String) delete) async {
    while (_running != null) {
      try {
        await _running;
      } catch (_) {}
    }
    var clean = false;
    await (_running = () async {
      await load();
      if (_sent.isNotEmpty && await _findGone(queue) == null) return;
      clean = await _sendDeletes(delete);
    }()
        .whenComplete(() => _running = null));
    return clean;
  }

  /// False once one failed. Each is tried once, also one added meanwhile.
  Future<bool> _sendDeletes(Future<bool?> Function(String) delete) async {
    final tried = <String>{};
    while (true) {
      final op = _deletes.where((o) => !tried.contains(o)).firstOrNull;
      if (op == null) return true;
      tried.add(op);
      final gone = await delete(op);
      if (gone == null) continue;
      if (!gone) return false;
      _deletes.remove(op);
      await _persist();
    }
  }

  /// The phone's sessions, after a tombstone for each sent one no longer among
  /// them. Null when the link or the setting changed meanwhile.
  Future<Map<String, Map<String, dynamic>>?> _findGone(HsUploadQueue queue) async {
    final epoch = _epoch;
    var earliest = _from ?? _nowSec;
    for (final s in _sent.values) {
      final start = s['start'];
      if (start is int && start < earliest) earliest = start;
    }
    // Throws when the database cannot be read: nothing is then taken as deleted.
    final rows = await source.since(DateTime.fromMillisecondsSinceEpoch(earliest * 1000));
    if (epoch != _epoch) return null;
    final found = {
      for (final r in rows)
        if (hsUploadSource(r) != null) '${r['id']}': r,
    };

    for (final id in _sent.keys.toList()) {
      if (found.containsKey(id)) continue;
      final gone = _sent.remove(id);
      if (gone == null) continue;
      final op = '${gone['op']}';
      await queue.dropActivity(op);
      _deletes.add(op);
    }
    await _persist();
    return found;
  }

  Future<void> _queueChanges(HsUploadQueue queue) async {
    final epoch = _epoch;
    _from ??= _nowSec;
    final found = await _findGone(queue);
    if (found == null) return;

    final oldest = _nowSec - kHsActivityBackDays * 86400;
    final settled = _nowSec - kHsWorkoutSettle.inSeconds;
    for (final e in found.entries) {
      if (epoch != _epoch || !enabled) return;
      final row = e.value, session = hsStrapSession(row);
      final start = row['start_ts'], end = row['end_ts'];
      if (session == null || start is! int || end is! int) continue;
      final before = _sent[e.key], sig = _signature(row);
      final coach = sports?.on ?? false;
      final sport = hsSportOf('${row['type']}'), kind = hsWireKind(sport, coach: coach);
      final told = _effort[e.key];
      final hard = coach && told != null ? told['hard'] : null;
      // Not asked yet whether the server takes sports (started offline): sent
      // now it would stay "other" for good.
      if (sports?.known == false && (told != null || kHsCoachKinds.contains(sport))) continue;
      // Sent before sports had a name: what it is now is what it was. Only a
      // sport changed on the phone sends it again, never the server's switch.
      if (before != null && before['sport'] == null) {
        before['sport'] = sport;
        before['kind'] = hsWireKind(sport, coach: false);
      }
      // Only a figure appearing counts — EXCEPT a strain scale upgrade
      // (stored entry missing `strain_v: 2` counts as old), which replaces the
      // old-scale copy on the server once. One vanishing (Edge hides them when
      // a device flag is off) must not strip the server copy.
      final hasHr = row['avg_hr'] != null, hasStrain = row['strain'] != null;
      final changed = before != null &&
          (before['sig'] != sig ||
              (before['sport'] != sport && before['kind'] != kind) ||
              (hard != null && before['hard'] != hard) ||
              (hasHr && before['hr'] != true) ||
              (hasStrain && before['strain'] != true) ||
              (hasStrain && before['strain_v'] != kStrainScaleVersion));
      if (before != null && !changed && before['queued'] != false) {
        // Off: the server keeps "other" for what it is now, so its switch
        // going on is no reason to send this again.
        if (!coach && (before['sport'] != sport || (told != null && before['hard'] != told['hard']))) {
          before['sport'] = sport;
          if (told != null) before['hard'] = told['hard'];
          await _persist();
        }
        continue;
      }
      // A first send needs a start after the link; a change to one already
      // sent does not.
      if (before == null && start < _from!) continue;
      // Too old for the server: leave whatever it has.
      if (start < oldest || end > settled) continue;
      final op = before == null || changed ? hsUuid4() : '${before['op']}';
      if (changed) {
        await queue.dropActivity('${before['op']}');
        _deletes.add('${before['op']}');
      }
      final entry = <String, Object?>{
        'op': op,
        'start': start,
        'sig': sig,
        'sport': sport,
        'kind': kind,
        'hard': ?told?['hard'],
        'hr': hasHr,
        'strain': hasStrain,
        if (hasStrain) 'strain_v': kStrainScaleVersion,
        'queued': false,
      };
      _sent[e.key] = entry;
      await _persist();
      if (epoch != _epoch || !enabled) return;
      final strain = row['strain'], hr = row['avg_hr'];
      final queued = await queue.addActivity({
        'op_id': op,
        'start': session.start.toUtc().toIso8601String(),
        'end': session.end.toUtc().toIso8601String(),
        'kind': kind,
        'hard': ?hard,
        'source': hsUploadSource(row),
        if (hr is num && hr >= 30 && hr <= 230) 'avg_hr': hr.round(),
        if (strain is num && strain >= 0 && strain <= 21) 'strain': strain.toDouble(),
        // Without a strain the server estimates one from the length.
        'estimated': strain is! num,
      });
      if (!queued) return;
      entry['queued'] = true;
      await _persist();
    }
  }

  /// The times and plain kind of the server copy.
  static String _signature(Map<String, dynamic> r) =>
      '${r['start_ts']}-${r['end_ts']}-${hsWireKind(hsKindOf('${r['type']}'), coach: false)}';
}
