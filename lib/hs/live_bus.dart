// Run's live heart rate from the strap (live_hr_v1, fixture test/fixtures/live_hr_v1.json).
//
// The lease, the latest sample and every reply belong to the NATIVE side
// (`LiveHrBus.kt`, answering Run's 1 Hz `SiblingProvider` calls from memory). This
// file is Dart's half, and only does three things:
//
//  1. Knows whether a lease is live, so the engine's stream reconciler can OWN the
//     realtime-HR stream for it (`LiveStreamOwners.siblingRun`) and, as soon as the
//     lease ends, stop owning it. The native side is the single source of truth: Dart
//     asks it on [attach], is told about changes, and re-checks every
//     [verifyEvery] while it believes a lease is live, so a notify that never arrived
//     (no engine at the time, a restart, a reset) cannot leave the owner stuck on.
//  2. Hands every strap heart-rate frame to native, only while a lease is live.
//  3. Releases the lease when the app resets/wipes or the link is torn down on purpose.
//
// Nothing here is stored. A process restart has no lease; Run starts a new one.
library;

import 'dart:async';

import 'package:flutter/services.dart';

import '../sync/reset_gate.dart';

const String kHsLiveBusChannelName = 'openstrap/live_hr';

/// The contract's heart-rate bounds (fixture constants.hr_min / hr_max).
const int kHsLiveHrMin = 30;
const int kHsLiveHrMax = 230;

/// Whether the strap is on a wrist as far as HS can tell: a believable rate, and a
/// wrist that is not KNOWN to be off. An unknown wrist state does not hide a rate.
bool hsLiveContact(int hr, bool? wristOn) =>
    hr >= kHsLiveHrMin && hr <= kHsLiveHrMax && wristOn != false;

/// A whole 0..100 battery percentage, or null when HS holds none (never invented).
int? hsLiveBattery(double? pct) {
  if (pct == null || !pct.isFinite) return null;
  final r = pct.round();
  return r >= 0 && r <= 100 ? r : null;
}

class HsLiveBus {
  HsLiveBus({MethodChannel? channel, this.verifyEvery = const Duration(seconds: 5)})
      : _channel = channel ?? const MethodChannel(kHsLiveBusChannelName);

  /// The one the engine and app use.
  static final HsLiveBus instance = HsLiveBus();

  final MethodChannel _channel;

  /// How often a believed-live lease is checked against native.
  final Duration verifyEvery;

  /// The lease went on or off (effective value): nudge the stream reconciler.
  void Function()? onChanged;

  bool _active = false;
  bool _disposed = false;
  String _strap = 'off';
  Timer? _verify;
  // Bumped by anything that decides the lease (a notify, a release): a verify reply
  // that was asked before it is out of date and is ignored.
  int _epoch = 0;

  /// Whether a Run lease is live AND no reset is in flight. This is what the stream
  /// reconciler reads; it is false the moment [dispose] or [release] has run.
  bool get leaseActive => _active && !_disposed && !ResetGate.active;

  /// Starts listening to native and finds out whether a lease is already live (one can
  /// be taken while no Dart ran). Never throws; no native side means no lease.
  Future<void> attach() async {
    if (_disposed) return;
    try {
      _channel.setMethodCallHandler(_fromNative);
    } catch (_) {
      // No binding (a bare unit test): there is no native side to ask.
      _set(false);
      return;
    }
    // Native's link state is only ever what Dart last said (and a restarted process
    // has none): say it now, whether or not a lease is live.
    unawaited(_sendLink());
    await _verifyNow();
  }

  Future<dynamic> _fromNative(MethodCall call) async {
    if (call.method == 'leaseChanged') {
      _epoch++;
      final active = call.arguments == true;
      final wasActive = _active;
      _set(active);
      // Native may have changed its lease without Dart seeing an off in between
      // (a stop and a start, an expiry inside a start): say where the link is again.
      if (active && wasActive && !_disposed) unawaited(_sendLink());
    }
    return null;
  }

  /// One strap heart-rate frame. Sent to native only while a lease is live; a rate
  /// outside the contract range is not a sample. Fire and forget.
  void pushSample({required int hr, required bool? wristOn, double? batteryPct}) {
    if (!leaseActive || hr < kHsLiveHrMin || hr > kHsLiveHrMax) return;
    unawaited(_send(hr, wristOn, batteryPct));
  }

  Future<void> _send(int hr, bool? wristOn, double? batteryPct) async {
    final epoch = _epoch;
    try {
      final live = await _channel.invokeMethod<bool>('sample', {
        'hr': hr,
        'contact': hsLiveContact(hr, wristOn),
        'battery': hsLiveBattery(batteryPct),
      });
      // Native says there is no lease any more: do not keep owning the stream.
      if (live == false && epoch == _epoch) _set(false);
    } catch (_) {
      // Best effort; the verify tick settles what a lost call leaves unknown.
    }
  }

  /// The BLE link as HS sees it: 'connected', 'searching' or 'off'. Remembered and
  /// forwarded EVERY time (a rare event), lease or no lease: native keeps only what
  /// Dart said and never depends on seeing a lease edge to learn it.
  void noteLink(String strap) {
    if (strap != 'connected' && strap != 'searching' && strap != 'off') return;
    _strap = strap;
    unawaited(_sendLink());
  }

  Future<void> _sendLink() async {
    try {
      await _channel.invokeMethod<void>('link', {'strap': _strap});
    } catch (_) {}
  }

  /// Ends the lease now: the link was torn down on purpose, or the app is resetting.
  /// Run's next poll then gets `reason:"lease"` and starts again. Idempotent. Never throws.
  Future<void> release() async {
    _epoch++;
    _set(false);
    try {
      await _channel.invokeMethod<void>('release');
    } catch (_) {}
  }

  /// Stops listening and owning anything.
  void dispose() {
    _disposed = true;
    _verify?.cancel();
    _verify = null;
    _channel.setMethodCallHandler(null);
    onChanged = null;
  }

  Future<void> _verifyNow() async {
    final epoch = _epoch;
    try {
      final live = await _channel.invokeMethod<bool>('lease');
      if (epoch == _epoch) _set(live == true);
    } catch (_) {
      // Cannot reach native (no plugin, a dead engine): fail OFF, never stuck on.
      if (epoch == _epoch) _set(false);
    }
  }

  void _set(bool active) {
    if (_disposed) return;
    final before = _active;
    _active = active;
    if (active) {
      _verify ??= Timer.periodic(verifyEvery, (_) => unawaited(_verifyNow()));
      if (!before) unawaited(_sendLink());
    } else {
      _verify?.cancel();
      _verify = null;
    }
    // Compared raw, not through the reset mask: a release during a wipe still nudges.
    if (_active != before) onChanged?.call();
  }
}
