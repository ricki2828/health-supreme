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
    required this.coveragePct,
    this.rhr,
    this.hrvMs,
    this.sleepMin,
    this.sleepMidMin,
    this.steps,
  }) : assert(source == 'strap' || source == 'health_connect');

  /// `yyyy-mm-dd`; for night values, the night ENDING that morning.
  final String day, source;
  final DateTime computedAt;

  /// Sleep-window minutes with heart rate, as a share of the window. Required
  /// for every source: the server never counts a night without it.
  final double coveragePct;
  final int? rhr, sleepMin, sleepMidMin, steps;
  final double? hrvMs;

  Map<String, Object?> toJson() {
    final out = <String, Object?>{
      'day': day,
      'source': source,
      'computed_at': computedAt.toUtc().toIso8601String(),
      'coverage_pct': coveragePct.isFinite ? coveragePct.clamp(0, 100) : 0,
    };
    void put(String key, num? v, num min, num max) {
      if (v != null && v >= min && v <= max) out[key] = v;
    }

    put('rhr', rhr, 30, 120);
    put('hrv_ms', hrvMs, 5, 250);
    put('sleep_min', sleepMin, 0, 960);
    put('sleep_mid_min', sleepMidMin, 0, 1439);
    put('steps', steps, 0, 150000);
    return out;
  }
}

class HsUploadQueue {
  HsUploadQueue({
    required this.transport,
    required this.token,
    required this.onUnauthorized,
    this.file,
  });

  final OverlayTransport transport;
  final String? Function() token;
  final Future<void> Function() onUnauthorized;

  /// Null keeps the queue in memory (tests).
  final File? file;

  final Map<String, ({String path, Map<String, Object?> body})> _items = {};
  Future<void>? _flushing;
  bool _stopped = false;
  int _epoch = 0;

  int get length => _items.length;

  Future<void> load() async {
    try {
      final f = file;
      if (f == null || !await f.exists()) return;
      for (final e in (jsonDecode(await f.readAsString()) as List)) {
        _items['${e['key']}'] =
            (path: '${e['path']}', body: Map<String, Object?>.from(e['body'] as Map));
      }
    } catch (_) {
      // A damaged queue is dropped: the next night is computed afresh.
      _items.clear();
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
  Future<void> addMeasured(HsMeasured m) async {
    if (token() == null || _stopped) return;
    _items['measured:${m.day}:${m.source}'] =
        (path: '/v1/overlay/measured', body: m.toJson());
    await _persist();
  }

  Future<void> flush() => _flushing ??= _flush().whenComplete(() => _flushing = null);

  Future<void> _flush() async {
    final epoch = _epoch;
    for (final key in _items.keys.toList()) {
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
          // Sent, or never acceptable. A newer value under the key stays.
          if (identical(_items[key]?.body, item.body)) _items.remove(key);
          await _persist();
        case 404:
          await clear(); // the gate is off: drop everything, never backfill
          return;
        case 401:
          await onUnauthorized();
          return;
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
