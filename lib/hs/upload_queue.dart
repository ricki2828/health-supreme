// The hub's own outbox: measured nights now, activities later. Values are
// health data, so nothing here is logged. The file sits beside the overlay
// cache, outside the database and outside Android backup.
library;

import 'dart:convert';
import 'dart:io';

import 'package:supreme_overlay/supreme_overlay.dart';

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
    this.zonesAllowed,
    this.zoneFields,
  });

  /// Whether the server's last reply said it takes zone minutes; null before
  /// any reply, when a window upload waits.
  final bool? Function()? zonesAllowed;

  /// Zone keys for an activity, added as it is sent and never saved with it:
  /// an activity queued offline still gets them, and no other server does.
  final Future<Map<String, Object?>> Function(int start, int end)? zoneFields;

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

  /// The saved queue could not be read.
  bool damaged = false;

  Future<void> load() async {
    try {
      final f = file;
      if (f == null || !await f.exists()) return;
      for (final e in (jsonDecode(await f.readAsString()) as List)) {
        _items['${e['key']}'] =
            (path: '${e['path']}', body: Map<String, Object?>.from(e['body'] as Map));
      }
    } catch (_) {
      // A damaged queue is dropped, and the collector told to send again.
      _items.clear();
      damaged = true;
    }
  }

  Future<void> _persist() async {
    final f = file;
    if (f == null) return;
    if (_items.isEmpty) {
      if (await f.exists()) await f.delete();
      return;
    }
    await f.writeAsString(jsonEncode([
      for (final e in _items.entries)
        {'key': e.key, 'path': e.value.path, 'body': e.value.body},
    ]));
  }

  /// Queued only while linked: nothing is collected for later backfill.
  Future<bool> addMeasured(HsMeasured m) async {
    if (token() == null || _stopped) return false;
    _items['measured:${m.day}:${m.source}'] =
        (path: '/v1/overlay/measured', body: m.toJson());
    await _persist();
    return true;
  }

  /// Why the server last refused an activity; the screen reads and clears it.
  String? refused;

  /// An add or slot confirm. `op_id` makes a retry safe.
  Future<bool> addActivity(Map<String, Object?> body) async {
    if (token() == null || _stopped) return false;
    _items['activity:${body['op_id']}'] = (path: '/v1/overlay/activities', body: body);
    await _persist();
    return true;
  }

  static const String _zonesPath = '/v1/overlay/session-zones';

  static const String _withdrawKey = 'zones-withdraw';

  /// "Send workouts" went off: drop the windows not yet sent and take back
  /// those that were, once (kept until the server answers).
  Future<bool> withdrawZones() async {
    if (token() == null || _stopped) return false;
    _items.removeWhere((k, _) => k.startsWith('zones:'));
    _items[_withdrawKey] = (path: _zonesPath, body: const {});
    await _persist();
    return true;
  }

  /// It went on again before the withdrawal was sent.
  Future<void> cancelWithdraw() async {
    if (_items.remove(_withdrawKey) != null) await _persist();
  }

  /// `PUT /v1/overlay/session-zones`, one per window; the newest wins.
  Future<bool> addZones(String window, Map<String, Object?> body) async {
    if (token() == null || _stopped) return false;
    _items['zones:$window'] = (path: _zonesPath, body: body);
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
    for (final key in _items.keys.toList()) {
      final item = _items[key];
      final bearer = token();
      if (_stopped || epoch != _epoch || item == null || bearer == null) return;
      final withdraw = key == _withdrawKey;
      final zones = item.path == _zonesPath && !withdraw;
      var body = item.body;
      if (zones) {
        final allowed = zonesAllowed?.call();
        if (allowed == null) continue;
        // Never to a server that did not ask.
        if (!allowed) {
          _items.remove(key);
          await _persist();
          continue;
        }
      } else if (key.startsWith('activity:') && zoneFields != null) {
        // Before any reply it is not known whether zones are wanted: wait for
        // the overlay fetch rather than send without them for good.
        if (zonesAllowed?.call() == null) continue;
        final start = DateTime.tryParse('${body['start']}'), end = DateTime.tryParse('${body['end']}');
        if (start != null && end != null) {
          final extra = await zoneFields!(
              start.millisecondsSinceEpoch ~/ 1000, end.millisecondsSinceEpoch ~/ 1000);
          if (_stopped || epoch != _epoch || token() != bearer) return;
          if (extra.isNotEmpty) body = {...body, ...extra};
        }
      }
      Future<OverlayReply> send(Map<String, Object?> b) => transport.send(OverlayRequest(
            method: withdraw ? 'DELETE' : (zones ? 'PUT' : 'POST'),
            path: item.path,
            headers: {
              'Authorization': 'Bearer $bearer',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: withdraw ? null : jsonEncode(b),
          ));
      OverlayReply reply;
      try {
        reply = await send(body);
        // A server that took the cap back between the fetch and this send.
        if (reply.status == 422 && !identical(body, item.body)) {
          if (epoch != _epoch) return;
          reply = await send(item.body);
        }
      } on OverlayNetworkError {
        return;
      }
      if (epoch != _epoch) return;
      // A missing zones route (rolled back) is not the gate being off.
      if ((zones || withdraw) && reply.status == 404) {
        _items.remove(key);
        await _persist();
        continue;
      }
      switch (reply.status) {
        case 200 || 400 || 422:
          if (key.startsWith('activity:')) {
            final j = reply.status == 200 ? reply.json : null;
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
          await clear(keepWithdraw: true);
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

  /// [keepWithdraw]: the overlay going off must not lose a withdrawal that has
  /// not been answered; the route works with it off.
  Future<void> clear({bool keepWithdraw = false}) async {
    _epoch++;
    final withdraw = keepWithdraw ? _items[_withdrawKey] : null;
    _items.clear();
    if (withdraw != null) _items[_withdrawKey] = withdraw;
    await _persist();
  }
}
