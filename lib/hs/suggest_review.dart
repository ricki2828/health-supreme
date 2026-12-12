// Reads what the band measured over each detected bout and places it with
// suggest_policy.dart. Everything stays on the phone: nothing here is sent,
// logged or exported. The owner tunes the thresholds by reading the in-app
// "why this was shown / hidden" list (HsSuggestionWhyScreen).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show Database;

import '../compute/hr_max.dart';
import '../compute/inputs/garmin_inputs.dart' show kHrCadenceSec;
import '../compute/manual_session.dart' show sampleSpansSec;
import '../data/day_label.dart' show dayLabelOf;
import '../data/db.dart';
import '../models/activity_suggestion.dart';
import 'suggest_policy.dart';

/// "Not a workout" dismissals ([HsDismissal.encode]). Times of day are
/// learned from them ([hsLearnedTimes]), never from one alone.
const String kHsSugRoutinesPref = 'hs_suggestion_routines';

/// The profile AppState persists (`AppState._kProfile`).
const String _kProfilePref = 'local_profile_json';

/// Read-modify-writes of [kHsSugRoutinesPref], one at a time in this isolate.
/// Null when idle, so no finished future outlives the zone it was made in
/// (a widget test's fake clock would never run a callback chained onto it).
Future<void>? _tail;
Future<T> _serial<T>(Future<T> Function() f) async {
  final prev = _tail;
  final done = Completer<void>();
  _tail = done.future;
  try {
    if (prev != null) await prev;
    return await f();
  } finally {
    if (identical(_tail, done.future)) _tail = null;
    done.complete();
  }
}

Future<List<HsDismissal>> _read() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return [
    for (final s in prefs.getStringList(kHsSugRoutinesPref) ?? const <String>[])
      ?HsDismissal.decode(s),
  ];
}

Future<void> _write(List<HsDismissal> all) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setStringList(kHsSugRoutinesPref, [
    for (final d in all) d.encode(),
  ]);
}

/// A failure the suggestion path survives by failing open or closed, in the
/// log, so a path that keeps failing can be found. Only [what] (a fixed
/// string) and the error's type: debugPrint reaches logcat in release builds,
/// and an error's text can carry health data (a FormatException quotes the
/// profile JSON, a DatabaseException its SQL arguments).
void hsSugDiag(String what, Object e) =>
    debugPrint('hs_suggest: $what (${e.runtimeType}): $e');

/// Every dismissal recorded.
Future<List<HsDismissal>> hsDismissals() => _serial(_read);

/// The times of day learned so far.
Future<List<HsLearnedTime>> hsLearned() async =>
    hsLearnedTimes(await hsDismissals(), now: DateTime.now());

/// Records "Not a workout" on bout [id]. Returns the learned time it falls
/// in, or null while it is the only day.
Future<HsLearnedTime?> hsRecordDismissal(String id, DateTime start) =>
    _serial(() async {
      final d = HsDismissal.of(id, start);
      final now = DateTime.now();
      // Aged-out ones are dropped from storage as well as from learning.
      final all = [
        for (final e in await _read())
          if (e.id != id && !hsDismissalAged(e, now)) e,
        d,
      ];
      await _write(all);
      for (final t in hsLearnedTimes(all, now: now)) {
        if (t.from.any((e) => e.id == id)) return t;
      }
      return null;
    });

/// Whether recording [id] at [start] would teach a time (for the SnackBar).
Future<HsLearnedTime?> hsWouldLearn(String id, DateTime start) async {
  final all = [
    for (final e in await hsDismissals())
      if (e.id != id) e,
    HsDismissal.of(id, start),
  ];
  for (final t in hsLearnedTimes(all, now: DateTime.now())) {
    if (t.from.any((e) => e.id == id)) return t;
  }
  return null;
}

/// Forgets [t]: every dismissal behind it, so it does not re-form.
Future<void> hsForgetLearned(HsLearnedTime t) => _serial(() async {
  final gone = {for (final d in t.from) d.encode()};
  await _write([
    for (final d in await _read())
      if (!gone.contains(d.encode())) d,
  ]);
});

/// The seams a review needs. Reads go through the database it is handed (the
/// [ActivityStore]'s), never a second connection; tests replace them.
class HsSuggestionReview {
  const HsSuggestionReview({this.now});

  /// Injected in tests; a caller's own `now` wins.
  final DateTime Function()? now;

  DateTime get clock => now?.call() ?? DateTime.now();

  /// Recent nightly resting HR, and max HR as the zones screen resolves it
  /// (a typed max wins over the age line).
  Future<({int? rhr, int? max})> baselines(Database db, DateTime at) async {
    int? rhr;
    try {
      final vals = await LocalDb.trailingSeriesValues(
        'rhr',
        1,
        since: dayLabelOf(DateTime(at.year, at.month, at.day - 7)),
        executor: db,
      );
      if (vals.isNotEmpty) rhr = vals.last.round();
    } catch (e) {
      hsSugDiag('resting HR read failed', e);
    }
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
    } catch (e) {
      hsSugDiag('max HR read failed', e);
    }
    return (rhr: rhr, max: max);
  }

  /// Heart-rate rows `{rec_ts, hr, source}` over [start]..[end], epoch s.
  Future<List<Map<String, dynamic>>> hr(Database db, int start, int end) =>
      LocalDb.hrSamplesInRange(start, end, executor: db);

  /// Learned times of day, as minutes since midnight.
  Future<List<int>> routines() async => [
    for (final t in await hsLearned()) t.minute,
  ];

  /// Facts for one bout, from the heart rate in [db].
  Future<HsBoutFacts> facts(
    Database db,
    ActivitySuggestion s, {
    int? rhr,
    int? max,
  }) async {
    final rows = await hr(db, s.startTs, s.endTs);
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
    return HsBoutFacts(
      id: s.id,
      start: _local(s.startTs),
      end: _local(s.endTs),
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
      suggestion: s,
    );
  }

  static DateTime _local(int sec) =>
      DateTime.fromMillisecondsSinceEpoch(sec * 1000);

  /// Every workout in [all] placed as at [at] (default [clock]); naps are not
  /// judged here. An expired bout is placed without reading its heart rate.
  Future<List<HsPlaced>> place(
    Database db,
    List<ActivitySuggestion> all, {
    DateTime? at,
  }) async {
    final t = at ?? clock;
    final workouts = [
      for (final s in all)
        if (s.kind == ActivityKind.workout) s,
    ];
    if (workouts.isEmpty) return const [];
    final b = await baselines(db, t);
    final list = [
      for (final s in workouts)
        if (hsExpired(_local(s.endTs), t))
          HsBoutFacts(
            id: s.id,
            start: _local(s.startTs),
            end: _local(s.endTs),
            covered: 0,
            elevated: null,
            sport: s.sport,
            suggestion: s,
            read: false,
          )
        else
          await facts(db, s, rhr: b.rhr, max: b.max),
    ];
    return hsPlace(list, t, routines: await routines());
  }

  /// [all] less the workouts not shown, as at [at]. A failed read keeps
  /// [all]: a broken filter must not empty the list.
  Future<List<ActivitySuggestion>> keep(
    Database db,
    List<ActivitySuggestion> all, {
    DateTime? at,
  }) async {
    try {
      final ok = {
        for (final p in await place(db, all, at: at))
          if (p.shown) p.id,
      };
      return [
        for (final s in all)
          if (s.kind != ActivityKind.workout || ok.contains(s.id)) s,
      ];
    } catch (e) {
      hsSugDiag('list filter failed, showing everything', e);
      return all;
    }
  }

  /// Of [out], what may notify: naps, and workouts that are shown AND strong
  /// when every bout in [pending] is placed (so the daily cap matches the
  /// list). A "Maybe" never notifies. A failed read notifies no workout:
  /// an unfiltered prompt is the noise this filter exists to stop.
  Future<List<ActivitySuggestion>> announce(
    Database db,
    List<ActivitySuggestion> out,
    List<ActivitySuggestion> pending, {
    DateTime? at,
  }) async {
    Set<String> ok;
    try {
      final byId = {for (final s in pending) s.id: s};
      for (final s in out) {
        byId.putIfAbsent(s.id, () => s);
      }
      ok = {
        for (final p in await place(db, byId.values.toList(), at: at))
          if (p.shown && p.verdict.tier == HsTier.strong) p.id,
      };
    } catch (e) {
      hsSugDiag('notify filter failed, no workout notifies', e);
      ok = const {};
    }
    return [
      for (final s in out)
        if (s.kind != ActivityKind.workout || ok.contains(s.id)) s,
    ];
  }
}
