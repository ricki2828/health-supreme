// A Run Supreme session the strap also measured is scored from the strap's own
// heart rate, not the server's per-hour estimate.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../compute/strain_scale.dart' show oldStrainToNew;
import '../sync/reset_gate.dart';
import 'detection_gate.dart';
import 'sibling_strain_push.dart';
import 'timeline.dart';

/// What stored heart rate says about a window: its strain (null under 80%
/// cover), the share of it with heart rate, and whether any lands after it.
typedef HsWindowScore = ({double? strain, double covered, bool after});

/// Over start..end, epoch seconds.
typedef HsWindowScorer = Future<HsWindowScore?> Function(int start, int end);

const String kHsRunStrainPref = 'hs_run_strain';

/// Strain scale version stamped on `kHsRunStrainPref` entries (`'v': 2`).
/// Entries missing this version come from the pre-v145 scale and are either
/// re-scored from raw HR (when still present at >= stored cover) or mapped once
/// via [oldStrainToNew] and stamped `'v': 2`.
const int kHsRunStrainScaleVersion = 2;

/// Test seam invoked right after a legacy pre-v145 entry is migrated and saved
/// to `SharedPreferences`, so tests can simulate a mid-pass kill.
@visibleForTesting
Future<void> Function(String key)? hsRunStrainDebugAfterMigrate;

/// Cover from which a figure is final even before later heart rate lands.
const double _kWhole = 0.98;

/// Below this cover a measured figure keeps its `~`.
const double _kUnmarked = 0.95;

Future<List<HsRecorded>> hsMeasuredRecorded(List<HsRecorded> sessions, HsWindowScorer? score) async {
  // A Run is scored from the band. So is a window the phone was only TOLD about
  // (no figure of its own, e.g. Gym): hiding the strap's copy of it must not take
  // its load away. A Gym row that carries its own figure keeps it.
  bool scored(HsRecorded s) => s.app == 'run' || s.strain == null;
  final measured = await _measure([
    for (final s in sessions)
      if (scored(s)) (start: s.start, end: s.end),
  ], score);
  return [
    for (final s in sessions)
      if (scored(s) && measured['${s.start}-${s.end}'] != null)
        (
          start: s.start,
          end: s.end,
          app: s.app,
          strain: measured['${s.start}-${s.end}']!.strain,
          estimated: measured['${s.start}-${s.end}']!.estimated,
        )
      else
        s,
  ];
}

Future<List<HsSession>> hsMeasuredTimeline(List<HsSession> sessions, HsWindowScorer? score) async {
  int sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
  String key(HsSession s) => '${sec(s.start)}-${sec(s.end)}';
  bool isRun(HsSession s) => s.from == HsFrom.run || (s.from == HsFrom.gym && s.strain == null);
  final measured = await _measure([
    for (final s in sessions)
      if (isRun(s)) (start: sec(s.start), end: sec(s.end)),
  ], score);
  return [
    for (final s in sessions)
      if (isRun(s) && measured[key(s)] != null)
        HsSession(
          start: s.start,
          end: s.end,
          kind: s.kind,
          from: s.from,
          strain: measured[key(s)]!.strain,
          estimated: measured[key(s)]!.estimated,
          avgHr: s.avgHr,
          opId: s.opId,
          slotId: s.slotId,
          pending: s.pending,
        )
      else
        s,
  ];
}

typedef _Measured = ({double strain, double cover, bool estimated, bool currentScale});

/// The strain of one window and the share of it with heart rate: the kept figure
/// once its heart rate is pruned. Null when never scored. A kept figure that
/// could not be re-scored just now (no scorer, or it threw) is still on the old
/// scale in the store: it is mapped here, and `currentScale` is false.
Future<({double strain, double cover, bool currentScale})?> hsMeasuredWindow(int start, int end, HsWindowScorer? score) async {
  final m = (await _measure([(start: start, end: end)], score))['$start-$end'];
  if (m == null) return null;
  return (
    strain: m.currentScale ? m.strain : oldStrainToNew(m.strain),
    cover: m.cover,
    currentScale: m.currentScale,
  );
}

/// Serializes `_measure` calls on this isolate so overlapping callers
/// (`Activities.load()` and `workout_screen.dart`) never load stale copies of
/// `kHsRunStrainPref` and overwrite each other's `'v': 2` migrations or scores.
///
/// Cleared when idle (never retaining a completed `Future` across calls): a
/// completed `Future` keeps the `Zone` it was created in, so awaiting one left
/// over from an earlier `FakeAsync` widget test schedules its continuation on
/// that dead zone and hangs the next test.
Future<void>? _measureTail;
Zone? _measureZone;

/// Window to strain. Kept as `{s: strain or null, c: cover, f: final, v: 2}`:
/// the raw heart rate is pruned after a few days. A figure is scored again
/// while the strap may still be syncing the window (under 98% cover and
/// nothing later). Legacy entries missing `v: 2` are re-scored from raw HR
/// when cover still holds, or mapped once via [oldStrainToNew] and stamped
/// `v: 2`. When [score] is null or throws, legacy entries are left unmutated
/// and unstamped so the next call with a live scorer retries.
Future<Map<String, _Measured>> _measure(List<HsSpan> runs, HsWindowScorer? score) {
  if (runs.isEmpty) return Future<Map<String, _Measured>>.value(const {});
  final zone = Zone.current;
  final prev = identical(_measureZone, zone) ? _measureTail : null;
  final done = Completer<void>();
  final mine = done.future;
  _measureTail = mine;
  _measureZone = zone;
  return () async {
    try {
      if (prev != null) await prev;
      return await _measureSerialized(runs, score);
    } finally {
      if (identical(_measureTail, mine)) {
        _measureTail = null;
        _measureZone = null;
      }
      done.complete();
    }
  }();
}

Future<Map<String, _Measured>> _measureSerialized(
  List<HsSpan> runs,
  HsWindowScorer? score,
) async {
  if (ResetGate.active) return const {};
  final resetGen = ResetGate.generation;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (ResetGate.changedSince(resetGen)) return const {};
    final saved = <String, Map<String, Object?>>{
      for (final e in (jsonDecode(prefs.getString(kHsRunStrainPref) ?? '{}') as Map).entries)
        if (e.value is Map) '${e.key}': Map<String, Object?>.from(e.value as Map),
    };
    final oldest = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 32 * 86400;
    var changed = false;
    for (final r in runs) {
      if (ResetGate.changedSince(resetGen)) return const {};
      final key = '${r.start}-${r.end}';
      final had = saved[key];
      if (had != null) {
        final currentScale = had['v'] == kHsRunStrainScaleVersion;
        if (currentScale && had['f'] == true) continue;

        if (!currentScale) {
          // Missing or throwing scorer must NEVER stamp `v: 2` or map onto
          // the fallback curve: raw HR may still be on disk for the next
          // call with a live scorer to re-score with walking cadence.
          if (score == null) continue;
          final oldStrain = had['s'];
          final oldCover = (had['c'] as num?)?.toDouble() ?? 0.0;
          final wasFinal = had['f'] == true;
          if (oldStrain == null && wasFinal) {
            saved[key] = {
              's': null,
              'c': oldCover,
              'f': true,
              'v': kHsRunStrainScaleVersion,
            };
          } else {
            HsWindowScore? v;
            var threw = false;
            try {
              v = await score(r.start, r.end);
            } catch (_) {
              threw = true;
            }
            if (threw) continue;
            if (ResetGate.changedSince(resetGen)) return const {};
            if (v != null && v.strain != null && v.covered >= oldCover) {
              final done = v.after || v.covered >= _kWhole || wasFinal;
              saved[key] = {
                's': v.strain,
                'c': v.covered,
                'f': done,
                'v': kHsRunStrainScaleVersion,
              };
            } else if (oldStrain is num) {
              final mapped = oldStrainToNew(oldStrain.toDouble());
              final done =
                  (v != null && (v.after || v.covered >= _kWhole)) || wasFinal;
              saved[key] = {
                's': mapped,
                'c': oldCover,
                'f': done,
                'v': kHsRunStrainScaleVersion,
              };
            } else {
              saved[key] = {
                's': null,
                'c': oldCover,
                'f': (v != null && v.after) || wasFinal,
                'v': kHsRunStrainScaleVersion,
              };
            }
          }
          if (ResetGate.changedSince(resetGen)) return const {};
          changed = true;
          saved.removeWhere((k, _) => (int.tryParse(k.split('-').first) ?? 0) < oldest);
          await prefs.setString(kHsRunStrainPref, jsonEncode(saved));
          if (hsRunStrainDebugAfterMigrate != null) {
            await hsRunStrainDebugAfterMigrate!(key);
          }
          continue;
        }
      }

      if (score == null) continue;
      HsWindowScore? v;
      try {
        v = await score(r.start, r.end);
      } catch (_) {}
      if (ResetGate.changedSince(resetGen)) return const {};
      if (v == null) continue;
      final done = v.after || v.covered >= _kWhole;
      final before = had == null ? null : (had['c'] as num).toDouble();
      if (v.strain != null && (before == null || v.covered >= before)) {
        saved[key] = {
          's': v.strain,
          'c': v.covered,
          'f': done,
          'v': kHsRunStrainScaleVersion,
        };
      } else if (had != null) {
        // Less heart rate than last time (pruned): the figure stands.
        had['f'] = done;
      } else if (v.after && v.covered < 0.8) {
        saved[key] = {
          's': null,
          'c': v.covered,
          'f': true,
          'v': kHsRunStrainScaleVersion,
        };
      } else {
        continue;
      }
      changed = true;
    }
    if (ResetGate.changedSince(resetGen)) return const {};
    if (changed) {
      // The lists look back 31 days.
      saved.removeWhere((k, _) => (int.tryParse(k.split('-').first) ?? 0) < oldest);
      await prefs.setString(kHsRunStrainPref, jsonEncode(saved));
      // The band may have synced since: tell Run and Gym what moved.
      HsStrainPush.nudge(score);
    }
    return {
      for (final e in saved.entries)
        if (e.value['s'] != null)
          e.key: (
            strain: (e.value['s'] as num).toDouble(),
            cover: (e.value['c'] as num).toDouble(),
            estimated: (e.value['c'] as num) < _kUnmarked,
            currentScale: e.value['v'] == kHsRunStrainScaleVersion,
          ),
    };
  } catch (_) {
    return const {};
  }
}
