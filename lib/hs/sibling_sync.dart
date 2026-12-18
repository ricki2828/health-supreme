// Brings Run's and Gym's reports into HS and keeps the Activity data in step:
// drain the native queue, write the windows, reconcile, and (throttled) read
// Health Connect again so a Gym copy there is seen without a tap.
library;

import 'dart:async';
import 'package:flutter/services.dart';

import '../data/activity_store.dart';
import '../data/db.dart';
import '../health/auto_workout_import.dart';
import 'activity_changed.dart';
import 'detection_gate.dart';
import '../sync/reset_gate.dart';
import 'run_strain.dart';
import 'sibling_strain_push.dart';
import 'sibling_signal.dart';

const MethodChannel _channel = MethodChannel(kSiblingChannelName);

class HsSiblingSync {
  HsSiblingSync._();

  static bool _listening = false;
  static Future<void>? _running;
  static bool _again = false;

  /// How soon after a report Health Connect is read again. The hourly cadence
  /// pass still runs; this only brings a finished session's copy in sooner.
  static const Duration kImportAfterSignal = Duration(minutes: 2);

  /// Starts listening for the provider's "something new" poke, and runs once.
  /// Safe to call from every foreground pass.
  static void start({HsWindowScorer? score}) {
    if (score != null) HsStrainPush.scorer = score;
    if (!_listening) {
      _listening = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'poke') unawaited(run());
        return null;
      });
      // A change in the server's list of runs is a source too.
      HsStoredGate.onServerRuns = () => unawaited(reconcile());
      HsStoredGate.onSignals = () => unawaited(afterSignals());
    }
    unawaited(run());
  }

  /// Drain, reconcile, and read Health Connect after a report. Runs one at a
  /// time; a request that arrives meanwhile runs once more afterwards.
  static Future<void> run() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = () async {
      try {
        do {
          _again = false;
          // Inside the loop: a failure in one pass must not drop a rerun queued
          // while it was running.
          final gen = ResetGate.generation;
          try {
            final db = await LocalDb.instance;
            final got = await hsDrainSiblingSignals(db);
            final told = await reconcile();
            // A new report is news even when it hid nothing (a typed workout to
            // ask about, a delete with nothing to restore).
            if (got > 0 && !told) hsActivityChanged.value++;
            if (got > 0) {
              try {
                await _importSoon();
              } catch (_) {
                // The import failing must not skip the push below.
              }
            }
          } catch (_) {
            // Best effort: the next pass tries again.
          }
          // Whatever moved, tell Run and Gym what the band measured. Never throws.
          // The push itself is single-flight (a request meanwhile runs once more)
          // and keeps per-package state, so an overlap with [afterSignals] is a
          // no-op, not a double send.
          await pushStrainIfCurrent(gen);
        } while (_again);
      } finally {
        _running = null;
      }
    }();
  }

  /// Reports the detection gate drained before this class could: the same
  /// after-work as [run].
  static Future<void> afterSignals() async {
    if (ResetGate.active) return;
    final gen = ResetGate.generation;
    try {
      final told = await reconcile();
      if (!told) hsActivityChanged.value++;
      await _importSoon();
    } catch (_) {}
    await pushStrainIfCurrent(gen);
  }

  /// Tells Run and Gym what the band measured, unless a reset or unlink began or
  /// finished since [gen] was taken (the pass is then from before it).
  static Future<void> pushStrainIfCurrent(int gen, {Future<void> Function()? push}) async {
    if (ResetGate.changedSince(gen)) return;
    await (push ?? HsStrainPush.runDefault)();
  }

  static Future<void> _importSoon() async {
    if (ResetGate.active) return;
    final gen = ResetGate.generation;
    final out = await AutoWorkoutImport.maybeRun(interval: kImportAfterSignal);
    if (out == AutoImportOutcome.ran && !ResetGate.changedSince(gen)) await reconcile();
  }

  /// One reconcile pass over everything known now. Tells the Activity pages when
  /// something moved.
  static Future<bool> reconcile() async {
    if (ResetGate.active) return false;
    final gen = ResetGate.generation;
    try {
      final r = await ActivityStore(await LocalDb.instance).reconcileSiblings();
      if (ResetGate.changedSince(gen)) return false;
      if (r.suggestions + r.hidden + r.restored > 0) {
        hsActivityChanged.value++;
        return true;
      }
    } catch (_) {}
    return false;
  }
}
