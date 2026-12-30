// Presses on the habit check-in that the server has not confirmed yet. One per
// day and habit: a newer press replaces the one before. Values are health data,
// so nothing here is logged; the file sits beside the overlay cache.
library;

import 'dart:convert';
import 'dart:io';

import 'atomic_file.dart';
import 'habit_score_model.dart';

class HsHabitEdit {
  const HsHabitEdit({required this.opId, required this.day, required this.pillar, required this.value, required this.editedAt});

  /// Makes a second try of the same press harmless.
  final String opId;
  final String day;
  final HsHabitPillarKind pillar;
  final String? value;
  final DateTime editedAt;

  String get key => '$day|${pillar.wire}';

  Map<String, Object?> toJson() => {
        'op_id': opId,
        'day': day,
        'pillar': pillar.wire,
        'value': value,
        'edited_at': editedAt.toUtc().toIso8601String(),
      };

  static HsHabitEdit? fromJson(Object? j) {
    if (j is! Map) return null;
    final pillar = HsHabitPillarKind.values.where((p) => p.wire == j['pillar']).firstOrNull;
    final at = DateTime.tryParse('${j['edited_at']}');
    final value = j['value'];
    if (pillar == null || at == null || j['op_id'] is! String || j['day'] is! String) return null;
    if (value != null && (value is! String || !pillar.accepts(value))) return null;
    return HsHabitEdit(opId: j['op_id'] as String, day: j['day'] as String, pillar: pillar, value: value as String?, editedAt: at);
  }
}

/// How a send came out. [wait]: try the same presses again later.
enum HsHabitSend { done, wait, refused }

class HsHabitQueue {
  HsHabitQueue({required this.send, this.file});

  /// Sends the presses. It takes the server's new day over before it returns
  /// [HsHabitSend.done], so the press and its result never both go missing.
  final Future<HsHabitSend> Function(List<HsHabitEdit> edits) send;

  /// Null keeps the queue in memory (tests).
  final File? file;

  /// The server takes at most this many in one request.
  static const int kMaxPerSend = 20;

  final Map<String, HsHabitEdit> _items = {};
  final _writer = HsAtomicWriter();
  Future<HsHabitSend>? _flushing;
  bool _stopped = false;
  int _epoch = 0;

  Iterable<HsHabitEdit> get edits => _items.values;
  bool get isEmpty => _items.isEmpty;

  Future<void> load() async {
    try {
      final f = file;
      if (f == null || !await f.exists()) return;
      for (final e in jsonDecode(await f.readAsString()) as List) {
        final edit = HsHabitEdit.fromJson(e);
        if (edit != null) _items.putIfAbsent(edit.key, () => edit);
      }
    } catch (_) {
      // Unreadable: those presses are lost, the rest of the app goes on.
    }
  }

  Future<void> _persist() => _writer.run(() async {
        final f = file;
        if (f == null) return;
        try {
          if (_items.isEmpty) {
            await hsDelete(f);
          } else {
            await hsReplace(f, jsonEncode([for (final e in _items.values) e.toJson()]));
          }
        } on FileSystemException {
          // Still in memory.
        }
      });

  /// In memory at once, so the screen shows the press in the same frame.
  Future<void> add(List<HsHabitEdit> edits) {
    for (final e in edits) {
      _items[e.key] = e;
    }
    return _persist();
  }

  /// One send at a time, shared by everyone who asks meanwhile; a press made
  /// during it goes out right after it.
  Future<HsHabitSend> flush() {
    if (_flushing case final running?) return running;
    if (_items.isEmpty) return Future.value(HsHabitSend.done);
    if (_stopped) return Future.value(HsHabitSend.wait);
    return _flushing = _run();
  }

  Future<HsHabitSend> _run() async {
    var last = HsHabitSend.done;
    try {
      while (_items.isNotEmpty) {
        if (_stopped) return HsHabitSend.wait;
        final epoch = _epoch;
        final batch = _items.values.take(kMaxPerSend).toList();
        final out = await send(batch);
        if (epoch != _epoch) return HsHabitSend.wait;
        if (out == HsHabitSend.wait) return out;
        if (out == HsHabitSend.refused) last = out;
        for (final e in batch) {
          if (identical(_items[e.key], e)) _items.remove(e.key);
        }
        await _persist();
      }
      return last;
    } finally {
      _flushing = null;
    }
  }

  /// No new sends, and none still in the air when this returns. Presses are
  /// still kept meanwhile.
  Future<void> stop() async {
    _stopped = true;
    try {
      await _flushing;
    } catch (_) {}
  }

  void start() => _stopped = false;

  Future<void> clear() {
    _epoch++;
    _items.clear();
    return _persist();
  }
}
