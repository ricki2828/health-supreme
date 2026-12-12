// Reads what the band measured over each detected bout and places it with
// suggest_policy.dart. Everything stays on the phone: nothing here is sent,
// logged or exported. The owner tunes the thresholds by reading the in-app
// "why this was shown / hidden" list (HsSuggestionWhyScreen).
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../compute/hr_max.dart';
import '../compute/inputs/garmin_inputs.dart' show kHrCadenceSec;
import '../compute/manual_session.dart' show sampleSpansSec;
import '../data/day_label.dart' show dayLabelOf;
import '../data/db.dart';
import '../models/activity_suggestion.dart';
import 'suggest_policy.dart';

/// Time-of-day filters taught by "Not a workout": minutes since midnight.
const String kHsSugRoutinesPref = 'hs_suggestion_routines';

/// The profile AppState persists (`AppState._kProfile`).
const String _kProfilePref = 'local_profile_json';

/// The routines learned so far.
Future<List<int>> hsRoutines() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return [
    for (final s in prefs.getStringList(kHsSugRoutinesPref) ?? const <String>[])
      ?int.tryParse(s),
  ];
}

/// Learn [start]'s time of day. Returns the minute stored, for undo.
Future<int> hsLearnRoutine(DateTime start) async {
  final m = start.hour * 60 + start.minute;
  final prefs = await SharedPreferences.getInstance();
  await prefs.setStringList(kHsSugRoutinesPref, [
    ...(await hsRoutines()).map((e) => '$e'),
    '$m',
  ]);
  return m;
}

/// Undo one [hsLearnRoutine].
Future<void> hsForgetRoutine(int minute) async {
  final list = await hsRoutines();
  list.remove(minute);
  final prefs = await SharedPreferences.getInstance();
  await prefs.setStringList(kHsSugRoutinesPref, [for (final e in list) '$e']);
}

/// The seams a review needs. Replaced in tests with synthetic data.
class HsSuggestionReview {
  const HsSuggestionReview({this.now});

  /// Injected in tests.
  final DateTime Function()? now;

  DateTime get clock => now?.call() ?? DateTime.now();

  /// Recent nightly resting HR, and max HR as the zones screen resolves it
  /// (a typed max wins over the age line).
  Future<({int? rhr, int? max})> baselines() async {
    int? rhr;
    try {
      final t = clock;
      final vals = await LocalDb.trailingSeriesValues(
        'rhr',
        1,
        since: dayLabelOf(DateTime(t.year, t.month, t.day - 7)),
      );
      if (vals.isNotEmpty) rhr = vals.last.round();
    } catch (_) {}
    int? max;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kProfilePref);
      final p = raw == null
          ? null
          : (jsonDecode(raw) as Map).cast<String, dynamic>();
      max = resolveMaxHr(
        age: p?['age'] as num?,
        typedMaxHr: HrZoneSettings.fromProfile(p).typedMaxHr,
      ).maxHr;
    } catch (_) {}
    return (rhr: rhr, max: max);
  }

  /// Heart-rate rows `{rec_ts, hr, source}` over [start]..[end], epoch s.
  Future<List<Map<String, dynamic>>> hr(int start, int end) =>
      LocalDb.hrSamplesInRange(start, end);

  Future<List<int>> routines() => hsRoutines();

  /// Facts for one bout.
  Future<HsBoutFacts> facts(ActivitySuggestion s, {int? rhr, int? max}) async {
    final rows = await hr(s.startTs, s.endTs);
    final len = s.endTs - s.startTs;
    final ts = [for (final r in rows) (r['rec_ts'] as num).toInt()];
    final bpm = [for (final r in rows) (r['hr'] as num).toInt()];
    final spans = rows.isEmpty
        ? const <int>[]
        : sampleSpansSec(
            ts,
            capsSec: [for (final r in rows) kHrCadenceSec[r['source']] ?? 1],
            endSec: s.endTs,
          );
    final covered = spans.fold<int>(0, (a, b) => a + b);
    final thr = hsElevatedFrom(rhr, max);
    var high = 0, sum = 0;
    for (var i = 0; i < bpm.length; i++) {
      sum += bpm[i] * spans[i];
      if (thr != null && bpm[i] >= thr) high += spans[i];
    }
    final minutes = (len / 60).ceil();
    final perMin = List<List<int>>.generate(minutes, (_) => []);
    for (var i = 0; i < ts.length; i++) {
      final m = (ts[i] - s.startTs) ~/ 60;
      if (m >= 0 && m < minutes) perMin[m].add(bpm[i]);
    }
    DateTime local(int sec) => DateTime.fromMillisecondsSinceEpoch(sec * 1000);
    return HsBoutFacts(
      id: s.id,
      start: local(s.startTs),
      end: local(s.endTs),
      covered: len <= 0 ? 0 : (covered / len).clamp(0.0, 1.0),
      elevated: thr == null || covered == 0 ? null : high / covered,
      avgBpm: covered == 0 ? null : (sum / covered).round(),
      restingBpm: rhr,
      maxBpm: max,
      sport: s.sport,
      trace: [
        for (final m in perMin)
          m.isEmpty ? null : m.reduce((a, b) => a + b) / m.length,
      ],
    );
  }

  /// Every workout in [all] placed; naps are not judged here.
  Future<List<HsPlaced>> place(List<ActivitySuggestion> all) async {
    final b = await baselines();
    final list = [
      for (final s in all)
        if (s.kind == ActivityKind.workout)
          await facts(s, rhr: b.rhr, max: b.max),
    ];
    return hsPlace(list, clock, routines: await routines());
  }

  /// [all] less the workouts not shown; with [strongOnly], less the
  /// moderate ones too (a "Maybe" never notifies). A failed read keeps [all]:
  /// a broken filter must not hide everything.
  Future<List<ActivitySuggestion>> keep(
    List<ActivitySuggestion> all, {
    bool strongOnly = false,
  }) async {
    try {
      final placed = await place(all);
      final ok = {
        for (final p in placed)
          if (p.shown && (!strongOnly || p.verdict.tier == HsTier.strong)) p.id,
      };
      return [
        for (final s in all)
          if (s.kind != ActivityKind.workout || ok.contains(s.id)) s,
      ];
    } catch (_) {
      return all;
    }
  }
}
