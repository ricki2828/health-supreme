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

class OvernightCapture {
  OvernightCapture({
    required this.wants,
    required this.open,
    required this.save,
  });

  final Future<bool> Function() wants;
  final HrFeedOpener open;
  final Future<void> Function(List<HrSample>) save;

  HrFeed? _feed;
  final List<HrSample> _buffer = [];
  Future<void>? _running;

  bool get capturing => _feed != null;

  /// Call about once a minute. Overlapping calls share one run.
  Future<void> tick() => _running ??= _tick().whenComplete(() => _running = null);

  Future<void> _tick() async {
    await _flush();
    if (!await wants()) {
      final feed = _feed;
      _feed = null;
      if (feed != null) await feed.close();
      await _flush();
      return;
    }
    if (_feed != null) return;
    // Opening only attaches to a link that is already up, so trying again each
    // tick costs the radio nothing.
    HrFeed? feed;
    try {
      feed = await open(_buffer.add);
    } catch (_) {
      feed = null;
    }
    if (feed == null) return;
    _feed = feed;
    final opened = feed;
    unawaited(
      opened.done.then((_) {
        if (identical(_feed, opened)) _feed = null;
      }),
    );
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
