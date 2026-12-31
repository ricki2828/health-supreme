// Models for Daily Habit Score (0-100, formula_v = 1) returned by Companion
// (`GET /v1/overlay.habit_score`, `GET /api/habits/today`, `POST /v1/overlay/habits/v2`).
//
// Lives in lib/hs/ so vendored packages/supreme_overlay stays byte-identical
// with run-solo (tool/ci/check_overlay_parity.py).
library;

import 'package:flutter/foundation.dart' show immutable;

/// Solid colour bands locked on card b_204fd303cd9c (75/50 thresholds).
enum HsHabitBand {
  green('green'),
  amber('amber'),
  red('red'),
  none('none');

  const HsHabitBand(this.wire);
  final String wire;

  static HsHabitBand fromWire(Object? v) => switch (v) {
        'green' => HsHabitBand.green,
        'amber' => HsHabitBand.amber,
        'red' => HsHabitBand.red,
        _ => HsHabitBand.none,
      };

  static HsHabitBand ofScore(int? score, {int greenMin = 75, int amberMin = 50}) {
    if (score == null) return HsHabitBand.none;
    if (score >= greenMin) return HsHabitBand.green;
    if (score >= amberMin) return HsHabitBand.amber;
    return HsHabitBand.red;
  }
}

/// The five Daily Habit Score pillars on the wire.
enum HsHabitPillarKind {
  alcohol('alcohol', ['none', 'few', 'mod', 'lot']),
  nutrition('nutrition', ['clean', 'mixed', 'poor']),
  sugar('sugar', ['none', 'little', 'lot']),
  sleepNight('sleep_night', ['great', 'okay', 'poor']),
  exercise('exercise', ['workout', 'active', 'rest', 'none']);

  const HsHabitPillarKind(this.wire, this.choices);
  final String wire;
  final List<String> choices;

  bool accepts(String? value) => value == null || choices.contains(value);
}

@immutable
class HsHabitPillarState {
  const HsHabitPillarState({
    required this.value,
    required this.mode,
    this.effective,
    this.autoValue,
    this.detail,
    this.source,
    this.editedAt,
    this.points,
    this.maxPoints,
    this.multiplier,
    this.autoSleepMin,
    this.autoMidDevMin,
    this.canSet = true,
    this.neutralRest = false,
  });

  /// Explicit manual or override value (null = unlogged or auto).
  final String? value;

  /// `manual` | `auto` | `override` | `pending` | `missing` | `unlogged`.
  final String mode;
  final String? effective;
  final String? autoValue;
  final String? detail;
  final String? source;
  final String? editedAt;
  final double? points;
  final double? maxPoints;
  final double? multiplier;
  final double? autoSleepMin;
  final double? autoMidDevMin;

  /// False when a measured night counts whatever is tapped.
  final bool canSet;
  final bool neutralRest;

  bool get isAuto => mode == 'auto';
  bool get isOverride => mode == 'override';

  /// The measured night as `7h24`, also while an own answer stands in its place.
  String? get measuredSleep {
    final m = autoSleepMin?.round();
    return m == null ? null : '${m ~/ 60}h${(m % 60).toString().padLeft(2, '0')}';
  }

  static double? _num(Object? v) => v is num ? v.toDouble() : null;

  static HsHabitPillarState fromJson(Object? j) {
    if (j is! Map) {
      return const HsHabitPillarState(value: null, mode: 'unlogged');
    }
    return HsHabitPillarState(
      value: j['value'] is String ? j['value'] as String : null,
      mode: j['mode'] is String ? j['mode'] as String : 'unlogged',
      effective: j['effective'] is String ? j['effective'] as String : null,
      autoValue: j['auto_value'] is String ? j['auto_value'] as String : null,
      detail: j['detail'] is String ? j['detail'] as String : null,
      source: j['source'] is String ? j['source'] as String : null,
      editedAt: j['edited_at'] is String ? j['edited_at'] as String : null,
      points: _num(j['points']),
      maxPoints: _num(j['max_points']),
      multiplier: _num(j['multiplier']),
      autoSleepMin: _num(j['auto_sleep_min']),
      autoMidDevMin: _num(j['auto_mid_dev_min']),
      canSet: j['can_set'] != false,
      neutralRest: j['neutral_rest'] == true,
    );
  }

  /// This habit right after a press on [kind]. The points and the source belong
  /// to the old answer, so they go until the server has counted again.
  HsHabitPillarState pressed(HsHabitPillarKind kind, String? newValue, String at) {
    if (!canSet) return this; // the night came in after the press and counts
    final auto = kind == HsHabitPillarKind.sleepNight || kind == HsHabitPillarKind.exercise;
    final measured = autoValue != null || autoSleepMin != null;
    return HsHabitPillarState(
      value: newValue,
      mode: newValue != null ? (auto ? 'override' : 'manual') : (auto && measured ? 'auto' : 'unlogged'),
      effective: newValue ?? autoValue,
      autoValue: autoValue,
      detail: newValue == null && (!auto || value != null) ? null : detail, // it told of the old answer
      source: newValue == null ? null : 'health',
      editedAt: at,
      maxPoints: maxPoints,
      autoSleepMin: autoSleepMin,
      autoMidDevMin: autoMidDevMin,
      canSet: canSet,
    );
  }
}

@immutable
class HsHabitHistoryPoint {
  const HsHabitHistoryPoint({
    required this.day,
    required this.score,
    required this.band,
    required this.status,
    this.baseScore,
    this.alcoholMult = 1.0,
    this.loggedN = 0,
    this.totalN = 5,
    this.usedNeutralRest = false,
  });

  final String day;
  final int? score;
  final HsHabitBand band;
  final String status;
  final double? baseScore;
  final double alcoholMult;
  final int loggedN;
  final int totalN;
  final bool usedNeutralRest;

  static HsHabitHistoryPoint? fromJson(Object? j) {
    if (j is! Map || j['day'] is! String) return null;
    final score = j['score'] is int ? j['score'] as int : null;
    return HsHabitHistoryPoint(
      day: j['day'] as String,
      score: score,
      band: HsHabitBand.fromWire(j['band']),
      status: j['status'] is String ? j['status'] as String : 'unlogged',
      baseScore: j['base_score'] is num ? (j['base_score'] as num).toDouble() : null,
      alcoholMult: j['alcohol_mult'] is num ? (j['alcohol_mult'] as num).toDouble() : 1.0,
      loggedN: j['logged_n'] is int ? j['logged_n'] as int : 0,
      totalN: j['total_n'] is int ? j['total_n'] as int : 5,
      usedNeutralRest: j['used_neutral_rest'] == true,
    );
  }
}

@immutable
class HsHabitDayScore {
  const HsHabitDayScore({
    required this.day,
    required this.score,
    required this.band,
    required this.status,
    required this.baseScore,
    required this.alcoholMult,
    required this.loggedN,
    required this.totalN,
    required this.usedNeutralRest,
    required this.earnedRestEligible,
    required this.workoutsPrior6d,
    required this.neutralRestsPrior6d,
    required this.dayClosed,
    required this.parts,
    required this.pillars,
  });

  final String day;
  final int? score;
  final HsHabitBand band;

  /// `final` | `provisional` | `incomplete` | `unlogged`.
  final String status;
  final double? baseScore;
  final double alcoholMult;
  final int loggedN;
  final int totalN;
  final bool usedNeutralRest;
  final bool earnedRestEligible;
  final int workoutsPrior6d;
  final int neutralRestsPrior6d;
  final bool dayClosed;
  final Map<String, double?> parts;
  final Map<HsHabitPillarKind, HsHabitPillarState> pillars;

  bool get isProvisional => status == 'provisional';
  bool get isUnlogged => status == 'unlogged' || score == null;
  bool get isIncomplete => status == 'incomplete';

  /// A day the server has not told anything about yet.
  static HsHabitDayScore blank(String day) => HsHabitDayScore(
        day: day,
        score: null,
        band: HsHabitBand.none,
        status: 'unlogged',
        baseScore: null,
        alcoholMult: 1,
        loggedN: 0,
        totalN: 5,
        usedNeutralRest: false,
        earnedRestEligible: false,
        workoutsPrior6d: 0,
        neutralRestsPrior6d: 0,
        dayClosed: false,
        parts: const {},
        pillars: const {},
      );

  HsHabitPillarState pillar(HsHabitPillarKind kind) =>
      pillars[kind] ?? const HsHabitPillarState(value: null, mode: 'unlogged');

  static HsHabitDayScore? fromJson(Object? j) {
    if (j is! Map || j['day'] is! String) return null;
    final rawParts = j['parts'] is Map ? j['parts'] as Map : const <Object?, Object?>{};
    final parts = <String, double?>{
      for (final k in const ['exercise', 'sleep', 'nutrition', 'sugar'])
        k: rawParts[k] is num ? (rawParts[k] as num).toDouble() : null,
    };
    final rawPillars = j['pillars'] is Map ? j['pillars'] as Map : const <Object?, Object?>{};
    final pillars = <HsHabitPillarKind, HsHabitPillarState>{
      for (final p in HsHabitPillarKind.values) p: HsHabitPillarState.fromJson(rawPillars[p.wire]),
    };
    return HsHabitDayScore(
      day: j['day'] as String,
      score: j['score'] is int ? j['score'] as int : null,
      band: HsHabitBand.fromWire(j['band']),
      status: j['status'] is String ? j['status'] as String : 'unlogged',
      baseScore: j['base_score'] is num ? (j['base_score'] as num).toDouble() : null,
      alcoholMult: j['alcohol_mult'] is num ? (j['alcohol_mult'] as num).toDouble() : 1.0,
      loggedN: j['logged_n'] is int ? j['logged_n'] as int : 0,
      totalN: j['total_n'] is int ? j['total_n'] as int : 5,
      usedNeutralRest: j['used_neutral_rest'] == true,
      earnedRestEligible: j['earned_rest_eligible'] == true,
      workoutsPrior6d: j['workouts_prior_6d'] is int ? j['workouts_prior_6d'] as int : 0,
      neutralRestsPrior6d: j['neutral_rests_prior_6d'] is int ? j['neutral_rests_prior_6d'] as int : 0,
      dayClosed: j['day_closed'] == true,
      parts: parts,
      pillars: pillars,
    );
  }

  HsHabitDayScore withOptimisticPillar(HsHabitPillarKind kind, String? value, String at) {
    final nextPillars = Map<HsHabitPillarKind, HsHabitPillarState>.from(pillars);
    nextPillars[kind] = pillar(kind).pressed(kind, value, at);
    return HsHabitDayScore(
      day: day,
      score: score,
      band: band,
      status: status,
      baseScore: baseScore,
      alcoholMult: alcoholMult,
      loggedN: loggedN,
      totalN: totalN,
      usedNeutralRest: usedNeutralRest,
      earnedRestEligible: earnedRestEligible,
      workoutsPrior6d: workoutsPrior6d,
      neutralRestsPrior6d: neutralRestsPrior6d,
      dayClosed: dayClosed,
      parts: parts,
      pillars: nextPillars,
    );
  }
}

@immutable
class HsHabitScoreSnapshot {
  const HsHabitScoreSnapshot({
    required this.formulaV,
    required this.todayDay,
    required this.yesterdayDay,
    required this.rolloverHour,
    required this.greenMin,
    required this.amberMin,
    required this.editableDays,
    required this.today,
    required this.yesterday,
    required this.days,
    required this.avg7d,
    required this.avg7dN,
    required this.avg30d,
    required this.avg30dN,
    required this.greenStreak,
    required this.history,
    this.generatedAt,
  });

  final int formulaV;
  final String todayDay;
  final String yesterdayDay;
  final int rolloverHour;
  final int greenMin;
  final int amberMin;
  final List<String> editableDays;
  final HsHabitDayScore today;
  final HsHabitDayScore yesterday;
  final Map<String, HsHabitDayScore> days;
  final int? avg7d;
  final int avg7dN;
  final int? avg30d;
  final int avg30dN;
  final int? greenStreak;
  final List<HsHabitHistoryPoint> history;
  final String? generatedAt;

  HsHabitDayScore dayOrFallback(String dayIso) {
    if (days[dayIso] case final d?) return d;
    if (dayIso == todayDay) return today;
    if (dayIso == yesterdayDay) return yesterday;
    return today;
  }

  DateTime? get generatedTime => DateTime.tryParse(generatedAt ?? '');

  /// This answer [passed] days later: days it does not know yet are blank, and
  /// so are the averages and the streak, which only the server can count.
  HsHabitScoreSnapshot afterDays(int passed) {
    final from = DateTime.tryParse('${todayDay}T00:00:00Z');
    if (from == null || passed <= 0) return this;
    final to = from.add(Duration(days: passed));
    final day = to.toIso8601String().substring(0, 10);
    String back(int n) => to.subtract(Duration(days: n)).toIso8601String().substring(0, 10);
    HsHabitDayScore at(String d) => days[d] ?? HsHabitDayScore.blank(d);
    final editable = [for (var i = editableDays.length - 1; i >= 0; i--) back(i)];
    final yesterday = back(1);
    return HsHabitScoreSnapshot(
      formulaV: formulaV,
      todayDay: day,
      yesterdayDay: yesterday,
      rolloverHour: rolloverHour,
      greenMin: greenMin,
      amberMin: amberMin,
      editableDays: editable,
      today: at(day),
      yesterday: at(yesterday),
      days: {for (final d in {...editable, yesterday, day}) d: at(d)},
      avg7d: null,
      avg7dN: 0,
      avg30d: null,
      avg30dN: 0,
      greenStreak: null,
      history: [
        ...history,
        for (var i = passed.clamp(0, 30) - 1; i >= 0; i--)
          HsHabitHistoryPoint(day: back(i), score: null, band: HsHabitBand.none, status: 'unlogged'),
      ],
      generatedAt: generatedAt,
    );
  }

  bool isEditable(String dayIso) => editableDays.contains(dayIso);

  /// Last 14 days for the compact dot strip on the Habit Score card.
  List<HsHabitHistoryPoint> get last14Days =>
      history.length <= 14 ? history : history.sublist(history.length - 14);

  /// Last 30 days for the 30-day trend view.
  List<HsHabitHistoryPoint> get last30Days =>
      history.length <= 30 ? history : history.sublist(history.length - 30);

  static HsHabitScoreSnapshot? fromJson(Object? j) {
    if (j is! Map || j['v'] != 1) return null;
    final todayDay = j['today_day'];
    final yesterdayDay = j['yesterday_day'];
    final today = HsHabitDayScore.fromJson(j['today']);
    final yesterday = HsHabitDayScore.fromJson(j['yesterday']);
    if (todayDay is! String || yesterdayDay is! String || today == null || yesterday == null) {
      return null;
    }
    final bands = j['bands'] is Map ? j['bands'] as Map : const <Object?, Object?>{};
    final daysMap = <String, HsHabitDayScore>{
      todayDay: today,
      yesterdayDay: yesterday,
    };
    if (j['days'] is Map) {
      for (final e in (j['days'] as Map).entries) {
        if (e.key is String) {
          final parsed = HsHabitDayScore.fromJson(e.value);
          if (parsed != null) daysMap[e.key as String] = parsed;
        }
      }
    }
    return HsHabitScoreSnapshot(
      formulaV: j['formula_v'] is int ? j['formula_v'] as int : 1,
      todayDay: todayDay,
      yesterdayDay: yesterdayDay,
      rolloverHour: j['rollover_hour'] is int ? j['rollover_hour'] as int : 4,
      greenMin: bands['green_min'] is int ? bands['green_min'] as int : 75,
      amberMin: bands['amber_min'] is int ? bands['amber_min'] as int : 50,
      editableDays: [
        if (j['editable_days'] is List)
          for (final d in j['editable_days'] as List)
            if (d is String) d,
      ],
      today: today,
      yesterday: yesterday,
      days: daysMap,
      avg7d: j['avg_7d'] is int ? j['avg_7d'] as int : null,
      avg7dN: j['avg_7d_n'] is int ? j['avg_7d_n'] as int : 0,
      avg30d: j['avg_30d'] is int ? j['avg_30d'] as int : null,
      avg30dN: j['avg_30d_n'] is int ? j['avg_30d_n'] as int : 0,
      greenStreak: j['green_streak'] is int ? j['green_streak'] as int : null,
      history: [
        if (j['history'] is List)
          for (final h in j['history'] as List) ?HsHabitHistoryPoint.fromJson(h),
      ],
      generatedAt: j['generated_at'] is String ? j['generated_at'] as String : null,
    );
  }

  HsHabitScoreSnapshot withOptimisticDay(HsHabitDayScore updated) {
    final nextDays = Map<String, HsHabitDayScore>.from(days)..[updated.day] = updated;
    return HsHabitScoreSnapshot(
      formulaV: formulaV,
      todayDay: todayDay,
      yesterdayDay: yesterdayDay,
      rolloverHour: rolloverHour,
      greenMin: greenMin,
      amberMin: amberMin,
      editableDays: editableDays,
      today: updated.day == todayDay ? updated : today,
      yesterday: updated.day == yesterdayDay ? updated : yesterday,
      days: nextDays,
      avg7d: avg7d,
      avg7dN: avg7dN,
      avg30d: avg30d,
      avg30dN: avg30dN,
      greenStreak: greenStreak,
      history: history,
      generatedAt: generatedAt,
    );
  }
}
