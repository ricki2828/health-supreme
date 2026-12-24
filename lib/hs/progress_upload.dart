// The daily Progress score on its way to the server (`PUT /v1/overlay/progress`).
// Its own queue, one entry per day, newest wins: `uploads` reads a 404 as "the
// gate is off" and wipes itself, and a server without this route also answers
// 404. Only the score and how much it was made of ever go; never a part value.
// Nothing here is logged.
library;

import 'dart:convert';
import 'dart:io';

import 'package:supreme_overlay/supreme_overlay.dart';

import 'progress_score.dart';

/// The server takes days this far back.
const int _kKeepDays = 35;

/// How the queue file was written; without it, before imports were kept out.
const int _kFormat = 2;

class HsProgressQueue {
  HsProgressQueue({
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

  /// Day to the body waiting to go.
  final Map<String, Map<String, Object?>> _pending = {};

  /// Day to what the server last took, so an unchanged score is not sent again.
  final Map<String, String> _sent = {};

  /// Days the version before [_kFormat] sent a number for. Right after the
  /// update every day waits to be scored again, and a dash then says nothing
  /// about the number the server has: it does not replace it.
  final Set<String> _before = {};

  Future<void>? _flushing;
  bool _stopped = false;
  int _epoch = 0;

  int get length => _pending.length;

  Future<void> load() async {
    try {
      final f = file;
      if (f == null || !await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map;
      // A score waiting from before imports were kept out of what is sent is
      // dropped: today's is worked out again, an earlier day's is not sent.
      final own = j['format'] == _kFormat;
      for (final e in (j['pending'] as Map).entries) {
        if (own) _pending['${e.key}'] = Map<String, Object?>.from(e.value as Map);
      }
      _sent.addAll(Map<String, String>.from(j['sent'] as Map));
      if (own) {
        _before.addAll([for (final d in j['before'] as List? ?? const []) '$d']);
      } else {
        for (final e in _sent.entries) {
          if ((jsonDecode(e.value) as Map)['score'] != null) _before.add(e.key);
        }
      }
    } catch (_) {
      // A damaged file is dropped: today is scored again at the next collect.
      _pending.clear();
      _sent.clear();
      _before.clear();
    }
  }

  Future<void> _persist() async {
    final f = file;
    if (f == null) return;
    try {
      // Written empty, not deleted: a delete that fails would bring a cleared
      // queue back after a restart.
      if (_pending.isEmpty && _sent.isEmpty && !await f.exists()) return;
      await f.writeAsString(jsonEncode({
        'format': _kFormat,
        'pending': _pending,
        'sent': _sent,
        if (_before.isNotEmpty) 'before': _before.toList(),
      }));
    } on FileSystemException {
      // Still right in memory.
    }
  }

  static String _signature(Map<String, Object?> body) =>
      jsonEncode({...body}..remove('computed_at'));

  /// [day] is `yyyy-mm-dd`. Queued only while linked.
  Future<void> add(String day, HsProgress p, DateTime computedAt) async {
    if (token() == null || _stopped) return;
    if (p.score == null && _before.contains(day)) return;
    _before.remove(day);
    final body = <String, Object?>{
      'day': day,
      // Sent even when null: the server then shows a dash for the day.
      'score': p.score,
      'parts': p.parts,
      'of': p.of,
      'formula_v': kHsProgressFormulaV,
      'computed_at': computedAt.toUtc().toIso8601String(),
    };
    final waiting = DateTime.tryParse('${_pending[day]?['computed_at']}');
    if (waiting != null && waiting.isAfter(computedAt)) return;
    final oldest = DateTime.parse(day)
        .subtract(const Duration(days: _kKeepDays))
        .toIso8601String()
        .substring(0, 10);
    _pending.removeWhere((d, _) => d.compareTo(oldest) < 0);
    _sent.removeWhere((d, _) => d.compareTo(oldest) < 0);
    _before.removeWhere((d) => d.compareTo(oldest) < 0);
    if (_sent[day] == _signature(body)) {
      _pending.remove(day);
    } else {
      _pending[day] = body;
    }
    await _persist();
  }

  Future<void> flush() =>
      _flushing ??= _flush().whenComplete(() => _flushing = null);

  Future<void> _flush() async {
    final epoch = _epoch;
    for (final day in _pending.keys.toList()) {
      // Again if a newer value arrived while the last one was in the air.
      while (true) {
        final body = _pending[day];
        final bearer = token();
        if (_stopped || epoch != _epoch || bearer == null) return;
        if (body == null) break;
        var kept = false;
        // Unknown until the server answers: the reply can be lost.
        _sent.remove(day);
        final OverlayReply reply;
        try {
          reply = await transport.send(
            OverlayRequest(
              method: 'PUT',
              path: '/v1/overlay/progress',
              headers: {
                'Authorization': 'Bearer $bearer',
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: jsonEncode(body),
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
          // A server from before this route, or the gate off (which the
          // overlay read notices, and clears this queue). Keep it, say nothing.
          case 404 || 405 || 408 || 425 || 429:
            return;
          case 200:
            // A day the server will not take yet (this phone's date is ahead of
            // the account's zone): kept, and tried again at the next collect.
            final answer = reply.json;
            if (answer is Map && answer['status'] == 'rejected') {
              kept = true;
            } else {
              _sent[day] = _signature(body);
            }
          case >= 400 && < 500:
            break; // Never acceptable.
          default:
            return;
        }
        if (!kept && identical(_pending[day], body)) _pending.remove(day);
        await _persist();
        // On to the next day: this one would only be refused again now.
        if (kept) break;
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
    _pending.clear();
    _sent.clear();
    _before.clear();
    await _persist();
  }
}
