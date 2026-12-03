// Uploads workouts Edge measured: detections Ricki accepted (`strap_auto`)
// and ones he recorded live (`manual`). Only ones starting after the link, or after sending
// was switched back on: nothing earlier is ever backfilled. A workout deleted
// or retimed on the phone is deleted on the server.
library;

import 'dart:convert';
import 'dart:io';

import 'package:supreme_overlay/supreme_overlay.dart';

import 'activities.dart';
import 'timeline.dart';
import 'upload_queue.dart';

/// Edge stores an accepted detection under `suggestion:` and a typed past entry
/// under `manual:`; a live recording has neither prefix and source `manual`.
/// Typed entries and imports are not sent (past ones are added on the Activity
/// screen). Null for a row that is not sent.
String? hsUploadSource(Map<String, dynamic> row) {
  final id = '${row['id']}';
  if (id.startsWith('suggestion:')) return 'strap_auto';
  if (id.startsWith('manual:') || row['source'] != 'manual') return null;
  return 'manual';
}

class HsWorkouts {
  HsWorkouts({required this.source, required this.now, this.file});

  final HsSessionSource source;
  final DateTime Function() now;
  final File? file;

  /// The user's setting.
  bool enabled = true;

  /// Epoch seconds; sessions starting before it are never sent. Null while the
  /// gate is off or before the first look.
  int? _from;
  bool _off = false;
  int _epoch = 0;

  /// Session id to `{op, start, sig}` of what was queued.
  final Map<String, Map<String, Object?>> _sent = {};

  /// `op_id`s the server still has to tombstone.
  final Set<String> _deletes = {};
  Future<void>? _loading;
  Future<void>? _running;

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
    } catch (_) {
      // Unreadable: start from now, and keep the switch off until Ricki looks.
      enabled = false;
      _from = null;
      _sent.clear();
      _deletes.clear();
    }
  }

  Future<void> _persist() async {
    await file?.writeAsString(jsonEncode(
        {'on': enabled, 'from': _from, 'off': _off, 'sent': _sent, 'del': _deletes.toList()}));
  }

  /// A new link.
  Future<void> begin() async {
    _epoch++;
    await load();
    _off = false;
    _from = _nowSec;
    _sent.clear();
    _deletes.clear();
    await _persist();
  }

  /// Unlinked: forget everything, the setting included.
  Future<void> reset() async {
    _epoch++;
    await load();
    enabled = true;
    _off = false;
    _from = null;
    _sent.clear();
    _deletes.clear();
    final f = file;
    if (f != null && await f.exists()) await f.delete();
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
    await _persist();
  }

  Future<void> gateOn() async {
    await load();
    if (!_off) return;
    _off = false;
    _from = _nowSec;
    await _persist();
  }

  /// Switching off also drops what is still waiting to be sent.
  Future<void> setEnabled(bool on, HsUploadQueue queue) async {
    _epoch++;
    await load();
    enabled = on;
    if (on) {
      _from = _nowSec;
    } else {
      final waiting = {for (final b in queue.pendingActivities) b['op_id']};
      for (final e in _sent.entries.toList()) {
        final op = '${e.value['op']}';
        if (!waiting.contains(op)) continue;
        await queue.dropActivity(op);
        _sent.remove(e.key);
      }
    }
    await _persist();
  }

  /// Queues new detections and sends tombstones through [delete].
  Future<void> collect(HsUploadQueue queue, Future<bool> Function(String opId) delete) =>
      _running ??= _collect(queue, delete).whenComplete(() => _running = null);

  Future<void> _collect(HsUploadQueue queue, Future<bool> Function(String) delete) async {
    await load();
    if (_off) return;
    final epoch = _epoch;
    _from ??= _nowSec;
    var earliest = _from!;
    for (final s in _sent.values) {
      final start = s['start'];
      if (start is int && start < earliest) earliest = start;
    }
    // Throws when the database cannot be read: nothing is then taken as deleted.
    final rows = await source.since(DateTime.fromMillisecondsSinceEpoch(earliest * 1000));
    final found = {
      for (final r in rows)
        if (hsUploadSource(r) != null) '${r['id']}': r,
    };

    for (final e in _sent.entries.toList()) {
      final row = found[e.key];
      if (row != null && _signature(row) == e.value['sig']) continue;
      if (epoch != _epoch) return;
      _deletes.add('${e.value['op']}');
      _sent.remove(e.key);
    }

    final oldest = _nowSec - kHsActivityBackDays * 86400;
    for (final e in found.entries) {
      final row = e.value, session = hsStrapSession(row);
      final start = row['start_ts'], end = row['end_ts'];
      if (!enabled || _sent.containsKey(e.key) || session == null) continue;
      if (start is! int || end is! int || start < _from! || start < oldest || end > _nowSec) continue;
      if (epoch != _epoch) return;
      final op = uuid4();
      final strain = row['strain'], hr = row['avg_hr'];
      final queued = await queue.addActivity({
        'op_id': op,
        'start': session.start.toUtc().toIso8601String(),
        'end': session.end.toUtc().toIso8601String(),
        'kind': _wireKind(session.kind),
        'source': hsUploadSource(row),
        if (hr is num && hr >= 30 && hr <= 230) 'avg_hr': hr.round(),
        if (strain is num && strain >= 0 && strain <= 21) 'strain': strain.toDouble(),
        // Without a strain the server estimates one from the length.
        'estimated': strain is! num,
      });
      if (!queued) return;
      _sent[e.key] = {'op': op, 'start': start, 'sig': _signature(row)};
    }
    await _persist();

    for (final op in _deletes.toList()) {
      if (epoch != _epoch) return;
      if (!await delete(op)) break;
      _deletes.remove(op);
    }
    await _persist();
  }

  static String _signature(Map<String, dynamic> r) => '${r['start_ts']}-${r['end_ts']}-${r['type']}';

  /// The server's kinds; a detected run or lift has no kind of its own there.
  static String _wireKind(String kind) =>
      const {'hockey', 'walk', 'cycle', 'padel'}.contains(kind) ? kind : 'other';
}
