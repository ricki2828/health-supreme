// The hub's own outbox: measured nights now, activities later. Values are
// health data, so nothing here is logged. The file sits beside the overlay
// cache, outside the database and outside Android backup.
library;

import 'dart:convert';
import 'dart:io';

import 'package:supreme_overlay/supreme_overlay.dart';

import 'atomic_file.dart';
import 'sports.dart';

/// One day from one source (`POST /v1/overlay/measured`). A value that is
/// unknown or out of the contract's bounds is left OUT of the body: the server
/// writes only the keys sent, and an explicit null would clear.
class HsMeasured {
  HsMeasured({
    required this.day,
    required this.source,
    required this.computedAt,
    this.coveragePct,
    this.rhr,
    this.hrvMs,
    this.sleepMin,
    this.sleepMidMin,
    this.steps,
  }) : assert(source == 'strap' || source == 'health_connect');

  /// `yyyy-mm-dd`; for night values, the night ENDING that morning.
  final String day, source;
  final DateTime computedAt;

  /// Sleep-window minutes with heart rate, as a share of the window. Without it
  /// the body carries no night value at all (steps only): the server never
  /// counts a night that lacks it.
  final double? coveragePct;
  final int? rhr, sleepMin, sleepMidMin, steps;
  final double? hrvMs;

  Map<String, Object?> toJson() {
    final out = <String, Object?>{
      'day': day,
      'source': source,
      'computed_at': computedAt.toUtc().toIso8601String(),
    };
    final coverage = coveragePct;
    if (coverage != null) {
      out['coverage_pct'] = coverage.isFinite ? coverage.clamp(0, 100) : 0;
    }
    void put(String key, num? v, num min, num max) {
      if (v != null && v >= min && v <= max) out[key] = v;
    }

    if (coverage != null) {
      put('rhr', rhr, 30, 120);
      put('hrv_ms', hrvMs, 5, 250);
      put('sleep_min', sleepMin, 0, 960);
      put('sleep_mid_min', sleepMidMin, 0, 1439);
    }
    put('steps', steps, 0, 150000);
    return out;
  }
}

class HsUploadQueue {
  HsUploadQueue({
    required this.transport,
    required this.token,
    required this.onUnauthorized,
    this.onGateStop,
    this.onGateOff,
    this.file,
  });

  final OverlayTransport transport;
  final String? Function() token;
  final Future<void> Function() onUnauthorized;
  /// Called before the queue is cleared; must not fail or wait.
  final void Function()? onGateStop;
  final Future<void> Function()? onGateOff;

  /// Null keeps the queue in memory (tests).
  final File? file;

  final Map<String, ({String path, Map<String, Object?> body})> _items = {};
  Future<void>? _flushing;
  bool _stopped = false;
  int _epoch = 0;

  int get length => _items.length;

  /// What the queue held is gone or not to be trusted: the collectors must
  /// send it again, then [save] says so on disk.
  bool damaged = false;

  /// The file says how it was written. A bare list is from before imports were
  /// kept out of what is sent: its nights are dropped and collected again under
  /// today's rule. Activities are the runner's own entries and stay.
  static const int _kFormat = 2;

  Future<void> load() async {
    try {
      final f = file;
      if (f == null || !await f.exists()) return;
      final saved = jsonDecode(await f.readAsString());
      final old = saved is List;
      for (final e in (old ? saved : (saved as Map)['items'] as List)) {
        if (old && '${e['key']}'.startsWith('measured:')) {
          damaged = true;
          continue;
        }
        _items['${e['key']}'] =
            (path: '${e['path']}', body: Map<String, Object?>.from(e['body'] as Map));
      }
    } catch (_) {
      // A damaged queue is dropped, and the collector told to send again.
      _items.clear();
      damaged = true;
    }
  }

  final _writer = HsAtomicWriter();

  Future<void> _persist() => _writer.run(_persistNow);

  Future<void> _persistNow() async {
    final f = file;
    if (f == null) return;
    if (_items.isEmpty) {
      await hsDelete(f);
      return;
    }
    await hsReplace(f, jsonEncode({
      'format': _kFormat,
      'items': [
        for (final e in _items.entries)
          {'key': e.key, 'path': e.value.path, 'body': e.value.body},
      ],
    }));
  }

  /// Writes the queue as it now is.
  Future<void> save() => _persist();

  /// Queued only while linked: nothing is collected for later backfill.
  Future<bool> addMeasured(HsMeasured m) async {
    if (token() == null || _stopped) return false;
    _items['measured:${m.day}:${m.source}'] =
        (path: '/v1/overlay/measured', body: m.toJson());
    await _persist();
    return true;
  }

  /// The server no longer takes a sport or "how hard" (its switch went off).
  void Function()? onSportsRefused;

  /// Why the server last refused an activity; the screen reads and clears it.
  String? refused;

  /// An add or slot confirm. `op_id` makes a retry safe.
  Future<bool> addActivity(Map<String, Object?> body) async {
    if (token() == null || _stopped) return false;
    _items['activity:${body['op_id']}'] = (path: '/v1/overlay/activities', body: body);
    await _persist();
    return true;
  }

  Iterable<Map<String, Object?>> get pendingActivities => [
        for (final e in _items.entries)
          if (e.key.startsWith('activity:')) e.value.body,
      ];

  Future<void> dropActivity(String opId) async {
    if (_items.remove('activity:$opId') != null) await _persist();
  }

  Future<void> flush() => _flushing ??= _flush().whenComplete(() => _flushing = null);

  Future<void> _flush() async {
    final epoch = _epoch;
    final keys = _items.keys.toList();
    for (var i = 0; i < keys.length; i++) {
      final key = keys[i];
      final item = _items[key];
      final bearer = token();
      if (_stopped || epoch != _epoch || item == null || bearer == null) return;
      final OverlayReply reply;
      try {
        reply = await transport.send(OverlayRequest(
          method: 'POST',
          path: item.path,
          headers: {
            'Authorization': 'Bearer $bearer',
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode(item.body),
        ));
      } on OverlayNetworkError {
        return;
      }
      if (epoch != _epoch) return;
      switch (reply.status) {
        case 200 || 400 || 422:
          if (key.startsWith('activity:')) {
            final j = reply.status == 200 ? reply.json : null;
            final plain = reply.status != 200 || (j is Map && j['status'] == 'rejected' && j['reason'] == 'kind')
                ? hsPlainActivity(item.body)
                : null;
            // The workout itself must not be lost with its sport: once more,
            // the way every server takes it. Nothing was stored under this id.
            if (plain != null && identical(_items[key]?.body, item.body)) {
              onSportsRefused?.call();
              _items[key] = (path: item.path, body: plain);
              await _persist();
              i--;
              continue;
            }
            if (reply.status != 200) refused = 'invalid';
            if (j is Map && j['status'] == 'rejected') refused = '${j['reason']}';
          }
          // Sent, or never acceptable. A newer value under the key stays.
          if (identical(_items[key]?.body, item.body)) _items.remove(key);
          await _persist();
        case 404:
          // The gate is off. The queued health data goes first; saving that
          // fact comes second, so a failed write cannot leave data queued.
          onGateStop?.call();
          await clear();
          try {
            await onGateOff?.call();
          } on FileSystemException {
            // Still off in memory.
          }
          return;
        case 401:
          await onUnauthorized();
          return;
        case 408 || 425 || 429:
          return;
        case >= 400 && < 500:
          // Never acceptable (405, 409, 413...): it must not block the rest.
          if (identical(_items[key]?.body, item.body)) _items.remove(key);
          await _persist();
        default:
          return;
      }
    }
  }

  /// No new sends, and none still in the air when this returns.
  Future<void> stop() async {
    _stopped = true;
    try {
      await _flushing;
    } catch (_) {}
  }

  void start() => _stopped = false;

  Future<void> clear() async {
    _epoch++;
    _items.clear();
    await _persist();
  }
}
