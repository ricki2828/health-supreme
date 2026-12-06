// A Run Supreme session the strap also measured is scored from the strap's own
// heart rate, not the server's per-hour estimate.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'detection_gate.dart';
import 'timeline.dart';

/// What stored heart rate says about a window: its strain (null under 80%
/// cover), the share of it with heart rate, and whether any lands after it.
typedef HsWindowScore = ({double? strain, double covered, bool after});

/// Over start..end, epoch seconds.
typedef HsWindowScorer = Future<HsWindowScore?> Function(int start, int end);

const String kHsRunStrainPref = 'hs_run_strain';

Future<List<HsRecorded>> hsMeasuredRecorded(List<HsRecorded> sessions, HsWindowScorer? score) async {
  final measured = await _measure([
    for (final s in sessions)
      if (s.app == 'run') (start: s.start, end: s.end),
  ], score);
  return [
    for (final s in sessions)
      if (s.app == 'run' && measured['${s.start}-${s.end}'] != null)
        (start: s.start, end: s.end, app: s.app, strain: measured['${s.start}-${s.end}'], estimated: false)
      else
        s,
  ];
}

Future<List<HsSession>> hsMeasuredTimeline(List<HsSession> sessions, HsWindowScorer? score) async {
  int sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
  bool isRun(HsSession s) => s.from == HsFrom.run;
  final measured = await _measure([
    for (final s in sessions)
      if (isRun(s)) (start: sec(s.start), end: sec(s.end)),
  ], score);
  return [
    for (final s in sessions)
      if (isRun(s) && measured['${sec(s.start)}-${sec(s.end)}'] != null)
        HsSession(
          start: s.start,
          end: s.end,
          kind: s.kind,
          from: s.from,
          strain: measured['${sec(s.start)}-${sec(s.end)}'],
          avgHr: s.avgHr,
          opId: s.opId,
          slotId: s.slotId,
          pending: s.pending,
        )
      else
        s,
  ];
}

/// Window to strain, kept: the raw heart rate is pruned after a few days.
Future<Map<String, double>> _measure(List<HsSpan> runs, HsWindowScorer? score) async {
  if (runs.isEmpty) return const {};
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final saved = <String, double>{
      for (final e in (jsonDecode(prefs.getString(kHsRunStrainPref) ?? '{}') as Map).entries)
        '${e.key}': (e.value as num).toDouble(),
    };
    var changed = false;
    for (final r in runs) {
      final key = '${r.start}-${r.end}';
      // Scored once, as a saved session is: resting HR moves nightly.
      if (saved.containsKey(key)) continue;
      double? v;
      try {
        v = (await score?.call(r.start, r.end))?.strain;
      } catch (_) {}
      if (v != null) {
        saved[key] = v;
        changed = true;
      }
    }
    if (changed) {
      // The lists look back 31 days.
      final oldest = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 32 * 86400;
      saved.removeWhere((k, _) => (int.tryParse(k.split('-').first) ?? 0) < oldest);
      await prefs.setString(kHsRunStrainPref, jsonEncode(saved));
    }
    return saved;
  } catch (_) {
    return const {};
  }
}
