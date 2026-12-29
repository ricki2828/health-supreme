// Daily vitals on their way to the server (`POST /v1/overlay/vitals`) and the
// server delete when switched off (`DELETE /v1/overlay/vitals`).
//
// Own file and state, never reusing `HsUploadQueue`: that queue wipes itself
// on 404 (the main overlay gate), whereas a 404 or 405 here means the server
// does not take vitals yet (older server or `deck_fitness` off) and the queue
// must keep what is waiting and stay quiet. Nothing here is logged.
library;

import 'dart:convert';
import 'dart:io';

import 'package:supreme_overlay/supreme_overlay.dart';

import '../data/day_label.dart' show dayLabelBefore, dayLabelOf;
import 'atomic_file.dart';

/// Most items in one `POST /v1/overlay/vitals` request.
const int kHsVitalsMaxBatch = 200;

/// Days back the server accepts (`[today - 183, today]`).
const int kHsVitalsMaxDays = 183;

/// How often the whole window is sent again even when values did not change
/// (contract §6).
const Duration kHsVitalsFullResendInterval = Duration(hours: 24);

/// Format version of `vitals_queue.json`.
const int _kFormat = 1;

/// Metric keys this app owns under the deck fitness contract.
const Set<String> kHsOwnedVitalMetrics = {
  'recovery',
  'strain',
  'weight_kg',
  'body_fat_pct',
};

/// One daily vital reading. Values are never null: absent or unreadable inputs
/// are left out rather than turned into tombstones.
class HsVital {
  const HsVital({
    required this.day,
    required this.metric,
    required this.value,
    required this.computedAt,
    this.low,
    this.high,
  });

  /// Local day (`yyyy-mm-dd`).
  final String day;

  /// One of [kHsOwnedVitalMetrics].
  final String metric;

  final double value;

  /// Today's strain target bounds (`strain` only, both or neither).
  final double? low;
  final double? high;

  final DateTime computedAt;

  /// Whether [metric], [value], and any strain target sit inside the contract's
  /// bounds.
  bool get isValid {
    if (!value.isFinite) return false;
    final ok = switch (metric) {
      'recovery' => value >= 0 && value <= 100,
      'strain' => value >= 0 && value <= 21,
      'weight_kg' => value >= 20 && value <= 400,
      'body_fat_pct' => value >= 2 && value <= 70,
      _ => false,
    };
    if (!ok) return false;
    if (low != null || high != null) {
      if (metric != 'strain') return false;
      final lo = low, hi = high;
      if (lo == null || hi == null || !lo.isFinite || !hi.isFinite) {
        return false;
      }
      if (lo < 0 || hi > 21 || lo > hi) return false;
    }
    return true;
  }

  /// Wire item with only the contract's allowed keys.
  Map<String, Object?> toJson() => {
    'day': day,
    'metric': metric,
    'value': value,
    if (metric == 'strain' && low != null && high != null) ...{
      'low': low,
      'high': high,
    },
    'computed_at': computedAt.toUtc().toIso8601String(),
  };
}

/// Queue and switch state for `POST /v1/overlay/vitals` and
/// `DELETE /v1/overlay/vitals`.
class HsVitalsQueue {
  HsVitalsQueue({
    required this.transport,
    required this.token,
    required this.onUnauthorized,
    this.file,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final OverlayTransport transport;
  final String? Function() token;
  final Future<void> Function() onUnauthorized;

  /// Null keeps the queue in memory (tests).
  final File? file;
  final DateTime Function() _now;

  /// User switch ("Send to my desk deck"). Default OFF.
  bool enabled = false;

  /// True after the user switches off until the server confirms
  /// `DELETE /v1/overlay/vitals` with `200 {"status":"ok",...}`.
  bool pendingDelete = false;

  /// `"$day|$metric"` -> wire item waiting to be sent.
  final Map<String, Map<String, Object?>> _pending = {};

  /// `"$day|$metric"` -> signature of what the server last took, so unchanged
  /// values are not sent again.
  final Map<String, String> _sent = {};

  /// UTC time the last full-window send finished with every batch accepted.
  DateTime? _fullSentAt;

  /// UTC time an in-progress full-window resend pass began; persisted so a
  /// multi-batch send, restart, retry, or deferred today does not wipe `_sent`
  /// on the next `addAll`, and still stamps `_fullSentAt` once the final batch
  /// is accepted.
  DateTime? _fullPassStartedAt;

  /// Serializes writes to [file] so concurrent persists never interleave or
  /// let an older snapshot overwrite a newer one.
  final _writer = HsAtomicWriter();

  Future<void>? _flushing;
  bool _stopped = false;

  /// Sending is stopped while the server is being cleared.
  bool get stopped => _stopped;

  /// Items the server has taken since the start.
  int accepted = 0;

  bool waitsFor(Set<String> metrics) =>
      _pending.values.any((v) => metrics.contains(v['metric']));
  int _epoch = 0;

  int get length => _pending.length;

  /// UTC time the last full-window send finished with every batch accepted, or
  /// null if none has completed yet (or after off/gate-off/clear).
  DateTime? get fullSentAt => _fullSentAt;

  bool _isFullResendDue(DateTime nowUtc) {
    final at = _fullSentAt;
    return at == null || nowUtc.difference(at) >= kHsVitalsFullResendInterval;
  }

  bool _hasFreshFullPass(DateTime nowUtc) {
    final started = _fullPassStartedAt;
    return started != null &&
        nowUtc.difference(started) < kHsVitalsFullResendInterval;
  }

  static String _key(String day, String metric) => '$day|$metric';

  static String _dayOfKey(String key) {
    final i = key.indexOf('|');
    return i < 0 ? key : key.substring(0, i);
  }

  static String _signature(Map<String, Object?> item) =>
      jsonEncode({...item}..remove('computed_at'));

  Future<void> load() async {
    try {
      final f = file;
      if (f == null || !await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map;
      if (j['format'] != _kFormat) return;
      enabled = j['on'] == true;
      pendingDelete = j['delete'] == true;
      final fullSent = j['full_sent_at'];
      _fullSentAt = fullSent is String
          ? DateTime.tryParse(fullSent)?.toUtc()
          : null;
      final fullPassStarted = j['full_pass_started_at'];
      _fullPassStartedAt = fullPassStarted is String
          ? DateTime.tryParse(fullPassStarted)?.toUtc()
          : null;
      final pending = j['pending'];
      if (pending is Map) {
        for (final e in pending.entries) {
          if (e.value is Map) {
            _pending['${e.key}'] = Map<String, Object?>.from(e.value as Map);
          }
        }
      }
      final sent = j['sent'];
      if (sent is Map) {
        for (final e in sent.entries) {
          if (e.value is String) _sent['${e.key}'] = e.value as String;
        }
      }
    } catch (_) {
      // A damaged file falls back to safe defaults (off, nothing queued).
      enabled = false;
      pendingDelete = false;
      _fullSentAt = null;
      _fullPassStartedAt = null;
      _pending.clear();
      _sent.clear();
    }
  }

  Future<void> _persist() => _writer.run(_persistNow);

  Future<void> _persistNow() async {
    final f = file;
    if (f == null) return;
    try {
      // Written empty, not deleted: a delete that fails would bring a cleared
      // queue back after a restart. Written in place so a read-only folder can
      // still clear an existing file.
      if (!enabled &&
          !pendingDelete &&
          _pending.isEmpty &&
          _sent.isEmpty &&
          _fullSentAt == null &&
          _fullPassStartedAt == null &&
          !await f.exists()) {
        return;
      }
      await f.writeAsString(
        jsonEncode({
          'format': _kFormat,
          'on': enabled,
          'delete': pendingDelete,
          if (_fullSentAt != null)
            'full_sent_at': _fullSentAt!.toUtc().toIso8601String(),
          if (_fullPassStartedAt != null)
            'full_pass_started_at': _fullPassStartedAt!
                .toUtc()
                .toIso8601String(),
          'pending': _pending,
          'sent': _sent,
        }),
      );
    } on FileSystemException {
      // Still right in memory.
    }
  }

  /// Switch sending on or off. Turning off drops queued items, forgets what was
  /// sent, waits for any request in the air so a late POST cannot land after
  /// the DELETE, and marks a server delete pending until confirmed. Turning on
  /// also waits for any in-flight DELETE so the next flush sends fresh items
  /// afterwards rather than attaching to the finishing DELETE.
  Future<void> setEnabled(bool on) async {
    _epoch++;
    final wasOn = enabled;
    enabled = on;
    if (!on) {
      _pending.clear();
      _sent.clear();
      _fullSentAt = null;
      _fullPassStartedAt = null;
      if (wasOn) pendingDelete = true;
    } else {
      pendingDelete = false;
    }
    await _persist();
    try {
      await _flushing;
    } catch (_) {}
  }

  /// Queue one reading. Ignored when off, deleting, stopped, unlinked, invalid
  /// or outside `[today - 183, today]`.
  Future<void> add(HsVital vital, {String? today}) =>
      addAll([vital], today: today);

  /// Queue a set of readings with a single persist. [some]: only a few of the
  /// figures, so they never count as the daily send of everything.
  Future<void> addAll(
    Iterable<HsVital> vitals, {
    String? today,
    bool some = false,
  }) async {
    if (!enabled || pendingDelete || _stopped || token() == null) return;
    final now = _now();
    final todayDay = today ?? dayLabelOf(now);
    final oldest = dayLabelBefore(todayDay, kHsVitalsMaxDays);
    if (oldest == null) return;

    var changed = false;
    final nowUtc = now.toUtc();
    final startingFullPass =
        !some && _isFullResendDue(nowUtc) && !_hasFreshFullPass(nowUtc);
    if (startingFullPass) {
      if (_sent.isNotEmpty) {
        _sent.clear();
        changed = true;
      }
      if (_fullPassStartedAt != null) {
        _fullPassStartedAt = null;
        changed = true;
      }
    }

    final pendingBefore = _pending.length;
    final sentBefore = _sent.length;
    _pending.removeWhere((k, _) => _dayOfKey(k).compareTo(oldest) < 0);
    _sent.removeWhere((k, _) => _dayOfKey(k).compareTo(oldest) < 0);
    if (_pending.length != pendingBefore || _sent.length != sentBefore) {
      changed = true;
    }

    for (final v in vitals) {
      if (!v.isValid) continue;
      if (v.day.compareTo(oldest) < 0 || v.day.compareTo(todayDay) > 0) {
        continue;
      }
      final key = _key(v.day, v.metric);
      final body = v.toJson();
      final existing = _pending[key];
      if (existing != null) {
        final waiting = DateTime.tryParse('${existing['computed_at']}');
        if (waiting != null && waiting.isAfter(v.computedAt)) continue;
      }
      final sig = _signature(body);
      if (_sent[key] == sig) {
        if (_pending.remove(key) != null) changed = true;
      } else {
        if (existing == null ||
            _signature(existing) != sig ||
            existing['computed_at'] != body['computed_at']) {
          _pending[key] = body;
          changed = true;
        }
      }
    }
    if (startingFullPass && _pending.isNotEmpty) {
      _fullPassStartedAt = nowUtc;
      changed = true;
    }
    if (changed) await _persist();
  }

  Future<void> flush() =>
      _flushing ??= _flush().whenComplete(() => _flushing = null);

  Future<void> _flush() async {
    final epoch = _epoch;
    if (pendingDelete) {
      await _flushDelete(epoch);
      return;
    }
    if (!enabled) return;

    final deferred = <String>{};
    while (true) {
      final bearer = token();
      if (_stopped ||
          epoch != _epoch ||
          bearer == null ||
          !enabled ||
          pendingDelete) {
        return;
      }
      final keys = [
        for (final k in _pending.keys)
          if (!deferred.contains(k)) k,
      ]..sort();
      if (keys.isEmpty) return;
      final batchKeys = keys.length > kHsVitalsMaxBatch
          ? keys.sublist(0, kHsVitalsMaxBatch)
          : keys;
      final batch = [for (final k in batchKeys) _pending[k]!];
      // Unknown until the server answers: the reply can be lost.
      for (final k in batchKeys) {
        _sent.remove(k);
      }

      final OverlayReply reply;
      try {
        reply = await transport.send(
          OverlayRequest(
            method: 'POST',
            path: '/v1/overlay/vitals',
            headers: {
              'Authorization': 'Bearer $bearer',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'items': batch}),
          ),
        );
      } on OverlayNetworkError {
        return;
      }
      if (epoch != _epoch) return;

      switch (reply.status) {
        case 401:
          await onUnauthorized();
          return;
        // 404/405: older server or deck_fitness switch off. Keep and stay quiet.
        case 404 || 405 || 408 || 425 || 429:
          return;
        case 200:
          final answer = reply.json;
          if (answer is! Map || answer['status'] != 'ok') return;
          final rejected = answer['rejected'] is num
              ? (answer['rejected'] as num).toInt()
              : 0;
          final todayDay = dayLabelOf(_now());
          for (var i = 0; i < batchKeys.length; i++) {
            final k = batchKeys[i];
            final body = batch[i];
            final day = '${body['day']}';
            // Phone ahead of the server's zone: keep today's item for the next
            // collect without looping inside this flush.
            if (rejected > 0 && day.compareTo(todayDay) >= 0) {
              deferred.add(k);
              continue;
            }
            _sent[k] = _signature(body);
            accepted++;
            if (identical(_pending[k], body)) _pending.remove(k);
          }
          if (_pending.isEmpty &&
              deferred.isEmpty &&
              _fullPassStartedAt != null) {
            final nowUtc = _now().toUtc();
            if (_hasFreshFullPass(nowUtc)) {
              _fullSentAt = nowUtc;
            }
            _fullPassStartedAt = null;
          }
          await _persist();
        case >= 400 && < 500:
          // Never acceptable: drop this batch so it does not block the rest.
          _fullPassStartedAt = null;
          for (var i = 0; i < batchKeys.length; i++) {
            final k = batchKeys[i];
            if (identical(_pending[k], batch[i])) _pending.remove(k);
          }
          await _persist();
        default:
          return;
      }
    }
  }

  Future<void> _flushDelete(int epoch) async {
    final bearer = token();
    if (_stopped || epoch != _epoch || bearer == null || !pendingDelete) return;
    final OverlayReply reply;
    try {
      reply = await transport.send(
        OverlayRequest(
          method: 'DELETE',
          path: '/v1/overlay/vitals',
          headers: {
            'Authorization': 'Bearer $bearer',
            'Accept': 'application/json',
          },
        ),
      );
    } on OverlayNetworkError {
      return;
    }
    if (epoch != _epoch) return;
    if (reply.status == 401) {
      await onUnauthorized();
      return;
    }
    final answer = reply.status == 200 ? reply.json : null;
    if (answer is Map && answer['status'] == 'ok') {
      pendingDelete = false;
      await _persist();
    }
    // Anything else (404, 405, 5xx, non-ok 200): keep pendingDelete true so it
    // keeps trying until the server confirms, including after a restart.
  }

  /// Main overlay gate off: drop pending uploads while keeping the user's
  /// switch choice and any unconfirmed server delete.
  Future<void> gateOff() async {
    _epoch++;
    _pending.clear();
    _sent.clear();
    _fullSentAt = null;
    _fullPassStartedAt = null;
    await _persist();
  }

  /// No new sends, and none still in the air when this returns.
  Future<void> stop() async {
    _stopped = true;
    try {
      await _flushing;
    } catch (_) {}
  }

  void start() => _stopped = false;

  /// Unlink or Reset all data: wipe queue, sent cache, pending delete and
  /// switch state back to default OFF.
  Future<void> clear() async {
    _epoch++;
    enabled = false;
    pendingDelete = false;
    _pending.clear();
    _sent.clear();
    _fullSentAt = null;
    _fullPassStartedAt = null;
    await _persist();
  }
}
