// Brings Run's and Gym's reports into HS and keeps the Activity data in step:
// drain the native queue, write the windows, reconcile, and (throttled) read
// Health Connect again so a Gym copy there is seen without a tap.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import '../data/activity_store.dart';
import '../data/db.dart';
import '../health/auto_workout_import.dart';
import 'activity_changed.dart';
import 'detection_gate.dart';
import 'sibling_signal.dart';

const MethodChannel _channel = MethodChannel('openstrap/sibling_signals');

/// Reads what the Android provider queued, writes it to `sibling_session`, and
/// only then tells the queue to forget it: a crash in between replays, and the
/// write is idempotent. Returns how many reports changed a window. Never throws
/// (no Android, no queue, a bad entry: nothing happens).
Future<int> hsDrainSiblingSignals(DatabaseExecutor db, {MethodChannel channel = _channel}) async {
  final List<dynamic> entries;
  try {
    entries = await channel.invokeMethod<List<dynamic>>('peek') ?? const [];
  } catch (_) {
    return 0;
  }
  if (entries.isEmpty) return 0;
  var changed = 0;
  var through = 0;
  for (final e in entries) {
    try {
      final seq = ((e as Map)['seq'] as num).toInt();
      final parsed = hsParseSiblingSignal(
        (jsonDecode(e['json'] as String) as Map).cast<String, Object?>(),
      );
      if (parsed != null && await hsApplySiblingSignal(db, parsed)) changed++;
      if (seq > through) through = seq;
    } catch (_) {
      // A line that does not parse is dropped with the rest, not retried for ever.
      try {
        final seq = ((e as Map)['seq'] as num).toInt();
        if (seq > through) through = seq;
      } catch (_) {}
    }
  }
  if (through > 0) {
    try {
      await channel.invokeMethod<void>('ack', {'seq': through});
    } catch (_) {}
  }
  return changed;
}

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
  static void start() {
    if (!_listening) {
      _listening = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'poke') unawaited(run());
        return null;
      });
      // A change in the server's list of runs is a source too.
      HsStoredGate.onServerRuns = () => unawaited(reconcile());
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
          final db = await LocalDb.instance;
          final got = await hsDrainSiblingSignals(db);
          await reconcile();
          if (got > 0) {
            final out = await AutoWorkoutImport.maybeRun(interval: kImportAfterSignal);
            if (out == AutoImportOutcome.ran) await reconcile();
          }
        } while (_again);
      } catch (_) {
        // Best effort: the next pass tries again.
      } finally {
        _running = null;
      }
    }();
  }

  /// One reconcile pass over everything known now. Tells the Activity pages when
  /// something moved.
  static Future<void> reconcile() async {
    try {
      final r = await ActivityStore(await LocalDb.instance).reconcileSiblings();
      if (r.suggestions + r.hidden + r.restored > 0) hsActivityChanged.value++;
    } catch (_) {}
  }
}
