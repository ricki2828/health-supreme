// A Run Supreme session the strap also measured is scored from the strap's own
// heart rate, not the server's per-hour estimate.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'detection_gate.dart';
import 'sibling_strain_push.dart';
import 'timeline.dart';

/// What stored heart rate says about a window: its strain (null under 80%
/// cover), the share of it with heart rate, and whether any lands after it.
typedef HsWindowScore = ({double? strain, double covered, bool after});

/// Over start..end, epoch seconds.
typedef HsWindowScorer = Future<HsWindowScore?> Function(int start, int end);

const String kHsRunStrainPref = 'hs_run_strain';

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

typedef _Measured = ({double strain, double cover, bool estimated});

/// The strain of one window and the share of it with heart rate: the kept figure
/// once its heart rate is pruned, as the lists show it. Null when never scored.
Future<({double strain, double cover})?> hsMeasuredWindow(int start, int end, HsWindowScorer? score) async {
  final m = (await _measure([(start: start, end: end)], score))['$start-$end'];
  return m == null ? null : (strain: m.strain, cover: m.cover);
}

/// Window to strain. Kept as `{s: strain or null, c: cover, f: final}`: the raw
/// heart rate is pruned after a few days. A figure is scored again while the
/// strap may still be syncing the window (under 98% cover and nothing later).
Future<Map<String, _Measured>> _measure(List<HsSpan> runs, HsWindowScorer? score) async {
  if (runs.isEmpty) return const {};
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final saved = <String, Map<String, Object?>>{
      for (final e in (jsonDecode(prefs.getString(kHsRunStrainPref) ?? '{}') as Map).entries)
        if (e.value is Map) '${e.key}': Map<String, Object?>.from(e.value as Map),
    };
    var changed = false;
    for (final r in runs) {
      final key = '${r.start}-${r.end}';
      final had = saved[key];
      if (had != null && had['f'] == true) continue;
      HsWindowScore? v;
      try {
        v = await score?.call(r.start, r.end);
      } catch (_) {}
      if (v == null) continue;
      final done = v.after || v.covered >= _kWhole;
      final before = had == null ? null : (had['c'] as num).toDouble();
      if (v.strain != null && (before == null || v.covered >= before)) {
        saved[key] = {'s': v.strain, 'c': v.covered, 'f': done};
      } else if (had != null) {
        // Less heart rate than last time (pruned): the figure stands.
        had['f'] = done;
      } else if (v.after && v.covered < 0.8) {
        saved[key] = {'s': null, 'c': v.covered, 'f': true};
      } else {
        continue;
      }
      changed = true;
    }
    if (changed) {
      // The lists look back 31 days.
      final oldest = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 32 * 86400;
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
          ),
    };
  } catch (_) {
    return const {};
  }
}
