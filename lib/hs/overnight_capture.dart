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

/// Minutes to wait after the 1st, 2nd ... failed subscribe. The sixth failure
/// in a row ends the attempts until capture is next wanted.
const List<int> kSubscribeBackoffMinutes = [1, 2, 4, 8, 15];

class OvernightCapture {
  OvernightCapture({
    required this.wants,
    required this.open,
    required this.save,
    required this.now,
    this.onOutcome,
  });

  final Future<bool> Function() wants;
  final HrFeedOpener open;
  final Future<void> Function(List<HrSample>) save;

  final DateTime Function() now;

  /// Told each time what an attempt came to differs from the time before.
  final Future<void> Function(String outcome)? onOutcome;

  HrFeed? _feed;
  int _failures = 0;
  DateTime? _retryAt;
  String? _outcome;
  String? _night;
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
      _failures = 0;
      _retryAt = null;
      _outcome = null;
      if (feed != null) await feed.close();
      await _flush();
      return;
    }
    if (_feed != null) return;
    // Always mode is wanted round the clock, so a new night starts the count
    // (and the log) again.
    final night = OvernightStore.dayOf(now().millisecondsSinceEpoch ~/ 1000);
    if (night != _night) {
      _night = night;
      _failures = 0;
      _retryAt = null;
      _outcome = null;
    }
    if (_failures > kSubscribeBackoffMinutes.length) return;
    final wait = _retryAt;
    if (wait != null && now().isBefore(wait)) return;
    // With no ready link, opening only looks, so each tick may try again. A
    // subscribe the link refuses is backed off.
    HrFeed? feed;
    try {
      feed = await open(_buffer.add);
    } catch (e) {
      _failures++;
      if (_failures > kSubscribeBackoffMinutes.length) {
        await _note('gave up after $_failures failed subscribes');
      } else {
        _retryAt = now().add(
          Duration(minutes: kSubscribeBackoffMinutes[_failures - 1]),
        );
        await _note('subscribe failed: ${e.runtimeType}');
      }
      return;
    }
    if (feed == null) {
      await _note('no ready link');
      return;
    }
    _failures = 0;
    _retryAt = null;
    await _note('attached');
    _feed = feed;
    final opened = feed;
    unawaited(
      opened.done.then((_) {
        if (!identical(_feed, opened)) return;
        _feed = null;
        // So the next attach is logged again.
        _outcome = null;
      }),
    );
  }

  Future<void> _note(String outcome) async {
    if (outcome == _outcome) return;
    _outcome = outcome;
    try {
      await onOutcome?.call(outcome);
    } catch (_) {
      // A log line is not worth the night.
    }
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
