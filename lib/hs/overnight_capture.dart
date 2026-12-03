// Holds the heart-rate subscription overnight. The radio and the store are
// passed in, so the rules run in tests without either.
library;

import 'dart:async';

import 'overnight_nights.dart';

/// An open subscription. [done] completes when the link drops.
class HrFeed {
  final Future<void> done;
  final Future<void> Function() close;
  const HrFeed({required this.done, required this.close});
}

/// Subscribe, calling [onSample] per notification. Null when it could not.
typedef HrFeedOpener =
    Future<HrFeed?> Function(void Function(HrSample) onSample);

/// Minutes to wait after the 1st, 2nd ... failed or dropped attempt.
const List<int> kReconnectMinutes = [1, 2, 4, 8, 15];

class OvernightCapture {
  OvernightCapture({
    required this.wants,
    required this.open,
    required this.save,
    required this.now,
  });

  final Future<bool> Function() wants;
  final HrFeedOpener open;
  final Future<void> Function(List<HrSample>) save;
  final DateTime Function() now;

  HrFeed? _feed;
  final List<HrSample> _buffer = [];
  int _failures = 0;
  DateTime? _retryAt;
  Future<void>? _running;

  bool get capturing => _feed != null;

  /// Call about once a minute. Overlapping calls share one run.
  Future<void> tick() => _running ??= _tick().whenComplete(() => _running = null);

  Future<void> _tick() async {
    await _flush();
    if (!await wants()) {
      final feed = _feed;
      _feed = null;
      _failures = 0;
      _retryAt = null;
      if (feed != null) await feed.close();
      await _flush();
      return;
    }
    final wait = _retryAt;
    if (_feed != null || (wait != null && now().isBefore(wait))) return;
    HrFeed? feed;
    try {
      feed = await open(_buffer.add);
    } catch (_) {
      feed = null;
    }
    if (feed == null) {
      _failed();
      return;
    }
    _feed = feed;
    _retryAt = null;
    final opened = feed;
    final since = now();
    unawaited(
      opened.done.then((_) {
        if (!identical(_feed, opened)) return;
        _feed = null;
        // A link that held is not a failure streak.
        if (now().difference(since).inMinutes >= 10) _failures = 0;
        _failed();
        unawaited(opened.close());
      }),
    );
  }

  void _failed() {
    final i = _failures < kReconnectMinutes.length
        ? _failures
        : kReconnectMinutes.length - 1;
    _failures++;
    _retryAt = now().add(Duration(minutes: kReconnectMinutes[i]));
  }

  Future<void> _flush() async {
    if (_buffer.isEmpty) return;
    final batch = List<HrSample>.of(_buffer);
    _buffer.clear();
    try {
      await save(batch);
    } catch (_) {
      // Keep them for the next tick.
      _buffer.insertAll(0, batch);
    }
  }
}
