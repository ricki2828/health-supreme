// The readiness brief Run and Gym may read from Health Supreme
// (readiness_brief_v1, contract test/fixtures/readiness_brief_v1.json).
//
// HS writes it, from values it has already stored, to a small file in its own
// app directory (through the native `openstrap/readiness_brief` channel).
// `SiblingProvider` hands that file to a verified Run or Gym caller and does
// nothing else: it does not compute, and it does not start Dart. So everything
// here is a copy of a stored number, stamped with the derivation version it
// came from, and a number that is not known is left out. A receiver never turns
// an absent field into 0 or false, and refuses a brief older than 18 h.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../compute/derivation_engine.dart' show kAlgoVersion;
import '../compute/hr_max.dart' show HrZoneSettings, MaxHrSource, resolveMaxHr;
import '../data/day_label.dart';
import '../data/db.dart';
import '../data/local_repository.dart';
import '../sync/reset_gate.dart';
import 'progress_inputs.dart';
import 'progress_score.dart' show hsProgressDelta;
import 'start.dart' show hsRepository;
import 'today_progress.dart' show hsServerProgressSeries;

/// The derivation version the numbers came from: the app's own constant, read
/// and never set here.
const int kHsBriefDeriveVersion = kAlgoVersion;

const String kHsBriefChannelName = 'openstrap/readiness_brief';

/// A receiver shows nothing from a brief older than this (or from the future).
const int kHsBriefMaxAgeSec = 64800;
const int _kFutureSkewSec = 300;

/// At most one write per this long.
const int kHsBriefMinGapSec = 60;

// Nights of earlier HRV a "vs usual" needs, and how far back it looks.
const int _kUsualMinNights = 7;
const int _kUsualWindow = 28;

/// The brief for these figures, or null when the clock or version is not one
/// the contract allows. Anything out of range or not finite is left out (never
/// clamped into a claim); a pair that cannot both hold is dropped whole.
Map<String, Object>? hsBuildReadinessBrief({
  required int nowSec,
  required int deriveVersion,
  double? recoveryPct,
  double? hrvMs,
  double? hrvDeltaPct,
  double? sleepMin,
  double? sleepDebtMin,
  double? strainToday,
  double? strainLo,
  double? strainHi,
  bool? illnessWatch,
  double? maxHrUsed,
  double? restingHr,
  HsBriefScore? score,
  String? readinessDay,
}) {
  if (nowSec < 1000000000 || nowSec > 4000000000 || deriveVersion < 0 || deriveVersion > 0x7fffffff) return null;
  bool fin(double? x) => x != null && x.isFinite;
  int? whole(double? x, int lo, int hi) {
    if (!fin(x) || x! < lo || x > hi) return null;
    return x.round();
  }

  final out = <String, Object>{'v': 1, 'as_of': nowSec, 'derive_version': deriveVersion};
  final rec = whole(recoveryPct, 0, 100);
  if (rec != null) out['recovery_pct'] = rec;
  if (fin(hrvMs) && hrvMs! > 0 && hrvMs <= 400) out['hrv_ms'] = hrvMs;
  if (fin(hrvDeltaPct) && hrvDeltaPct! >= -100 && hrvDeltaPct <= 300) out['hrv_delta_pct'] = hrvDeltaPct;
  final sleep = whole(sleepMin, 0, 1440);
  if (sleep != null) out['sleep_min'] = sleep;
  final debt = whole(sleepDebtMin, 0, 1440);
  if (debt != null) out['sleep_debt_min'] = debt;
  if (fin(strainToday) && strainToday! >= 0 && strainToday <= 21) out['strain_today'] = strainToday + 0.0;
  if (fin(strainLo) &&
      fin(strainHi) &&
      strainLo! >= 0 &&
      strainHi! <= 21 &&
      strainLo <= strainHi) {
    out['strain_lo'] = strainLo + 0.0;
    out['strain_hi'] = strainHi + 0.0;
  }
  if (illnessWatch != null) out['illness_watch'] = illnessWatch;
  final max = whole(maxHrUsed, 100, 230);
  final rest = whole(restingHr, 25, 120);
  if (max != null && rest != null) {
    if (rest < max) {
      out['max_hr_used'] = max;
      out['resting_hr'] = rest;
    }
  } else {
    if (max != null) out['max_hr_used'] = max;
    if (rest != null) out['resting_hr'] = rest;
  }
  if (readinessDay != null && _isDay(readinessDay)) out['readiness_day'] = readinessDay;
  if (score != null && _isDay(score.day)) {
    out['score_day'] = score.day;
    final n = score.score;
    if (n != null && n >= 0 && n <= 100) {
      out['score'] = n;
      final d = score.delta;
      if (d != null && d >= -100 && d <= 100) out['score_delta'] = d;
    }
    if (score.of >= 1 && score.of <= 10 && score.parts >= 0 && score.parts <= score.of) {
      out['score_parts'] = score.parts;
      out['score_of'] = score.of;
    }
  }
  return out;
}

final RegExp _dayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// A real calendar day written yyyy-mm-dd (2025-02-30 is not one).
bool _isDay(String s) {
  if (!_dayPattern.hasMatch(s)) return false;
  final d = DateTime.tryParse('${s}T00:00:00Z');
  return d != null && d.toIso8601String().startsWith(s);
}

/// What a receiver does with a reply, as a check: true when the reply is a
/// brief it would use (it may still be stale, see [hsReadinessBriefStale]).
/// Unknown extra keys are ignored; an unknown `v` is refused whole.
bool hsReadinessBriefValid(Object? reply) {
  try {
    if (reply is! Map || reply['ok'] != true) return false;
    int? i(String k, int lo, int hi, {bool required = false}) {
      final v = reply[k];
      if (v == null) return required ? throw const FormatException() : null;
      if (v is! int || v < lo || v > hi) throw const FormatException();
      return v;
    }

    double? d(String k, double lo, double hi, {bool loOpen = false}) {
      final v = reply[k];
      if (v == null) return null;
      if (v is! num || !v.isFinite) throw const FormatException();
      final x = v.toDouble();
      if (x < lo || x > hi || (loOpen && x == lo)) throw const FormatException();
      return x;
    }

    if (i('v', 1, 1, required: true) != 1) return false;
    i('as_of', 1000000000, 4000000000, required: true);
    i('derive_version', 0, 0x7fffffff, required: true);
    i('recovery_pct', 0, 100);
    d('hrv_ms', 0, 400, loOpen: true);
    d('hrv_delta_pct', -100, 300);
    i('sleep_min', 0, 1440);
    i('sleep_debt_min', 0, 1440);
    d('strain_today', 0, 21);
    final lo = d('strain_lo', 0, 21), hi = d('strain_hi', 0, 21);
    if ((lo == null) != (hi == null)) return false;
    if (lo != null && lo > hi!) return false;
    final ill = reply['illness_watch'];
    if (ill != null && ill is! bool) return false;
    final max = i('max_hr_used', 100, 230), rest = i('resting_hr', 25, 120);
    if (max != null && rest != null && rest >= max) return false;
    final morning = reply['readiness_day'];
    if (morning != null && (morning is! String || !_isDay(morning))) return false;
    final day = reply['score_day'];
    if (day != null && (day is! String || !_isDay(day))) return false;
    final score = i('score', 0, 100), delta = i('score_delta', -100, 100);
    final parts = i('score_parts', 0, 10), of = i('score_of', 1, 10);
    if (score != null && day == null) return false;
    if (delta != null && score == null) return false;
    if ((parts == null) != (of == null)) return false;
    if (parts != null && (day == null || parts > of!)) return false;
    return true;
  } catch (_) {
    return false;
  }
}

/// True when a receiver must show nothing from [reply]: older than 18 h, or
/// dated more than five minutes ahead of [nowSec].
bool hsReadinessBriefStale(Map reply, int nowSec) {
  final at = reply['as_of'];
  if (at is! int) return true;
  return nowSec - at > kHsBriefMaxAgeSec || at > nowSec + _kFutureSkewSec;
}

/// The Progress score as the brief carries it. [score] null: [day] has none.
class HsBriefScore {
  const HsBriefScore({required this.day, this.score, this.delta, required this.parts, required this.of});

  /// yyyy-mm-dd, the phone's local day the score belongs to.
  final String day;
  final int? score, delta;
  final int parts, of;
}

/// Today's score from the stored series, or null when they could not all be
/// read (an unread series would pass for a missing part) or the day turned
/// while they were.
HsBriefScore? hsBriefScoreOf(HsProgressSeries? series, {required String day, required String dayAfterRead}) {
  if (series == null || series.failed.isNotEmpty || day != dayAfterRead) return null;
  final now = hsProgressAt(series, 0);
  return HsBriefScore(
    day: day,
    score: now.score,
    delta: hsProgressDelta(now, hsProgressAt(series, 7)),
    parts: now.parts,
    of: now.of,
  );
}

/// The max heart rate Health's own zones use, or null when it is only the
/// 190 default: that is not something anyone knows about this person.
double? hsBriefMaxHr(Map<String, dynamic>? profile, {double? observedCeilingBpm}) {
  if (profile == null) return null;
  final r = resolveMaxHr(
    age: profile['age'] as num?,
    typedMaxHr: HrZoneSettings.fromProfile(profile).typedMaxHr,
    observedCeilingBpm: observedCeilingBpm,
  );
  return r.source == MaxHrSource.fallback ? null : r.maxHr.toDouble();
}

/// The stored figures a brief is made from. Absent is null.
class HsBriefInputs {
  const HsBriefInputs({
    this.recovery,
    this.hrvMs,
    this.hrvDeltaPct,
    this.sleepMin,
    this.sleepDebtMin,
    this.strainToday,
    this.strainLo,
    this.strainHi,
    this.illness,
    this.restingHr,
    this.maxHr,
    this.score,
    this.readinessDay,
  });

  final double? maxHr;
  final HsBriefScore? score;

  /// The day whose morning the figures are about: yesterday until last night
  /// has settled.
  final String? readinessDay;
  final double? recovery, hrvMs, hrvDeltaPct, sleepMin, sleepDebtMin, strainToday, strainLo, strainHi, restingHr;
  final bool? illness;
}

/// The ONE day every day-scoped figure of a brief comes from: today once its
/// night has settled, yesterday until then. A brief never mixes the two: a
/// figure with no value for this day is left out, not borrowed from the other.
String hsBriefAnchor({required String today, required String yesterday, required bool settled}) =>
    settled ? today : yesterday;

/// Figures from `metric_series` rows ([series]: key to date to value), all taken
/// from [anchor] and nowhere else (see [hsBriefAnchor]). Strain so far is the
/// live figure of [today]. HRV against usual needs [_kUsualMinNights] nights
/// before [anchor].
HsBriefInputs hsBriefInputsFromSeries(
  Map<String, Map<String, double>> series, {
  required String today,
  required String anchor,
  double? strainLo,
  double? strainHi,
  double? sleepDebtMin,
  bool? illness,
  double? maxHr,
  HsBriefScore? score,
}) {
  double? at(String key) => series[key]?[anchor];
  double? usualDelta(double? now) {
    final m = series['rmssd'];
    if (now == null || m == null) return null;
    final before = [for (final d in m.keys) if (d.compareTo(anchor) < 0) d]..sort();
    final from = before.length > _kUsualWindow ? before.length - _kUsualWindow : 0;
    final vals = [for (final d in before.sublist(from)) m[d]!]..sort();
    if (vals.length < _kUsualMinNights) return null;
    final mid = vals.length ~/ 2;
    final median = vals.length.isOdd ? vals[mid] : (vals[mid - 1] + vals[mid]) / 2;
    if (!median.isFinite || median <= 0) return null;
    return (now - median) / median * 100;
  }

  final hrv = at('rmssd');
  final tst = at('tst_min');
  return HsBriefInputs(
    recovery: at('readiness'),
    hrvMs: hrv,
    hrvDeltaPct: usualDelta(hrv),
    // 0 minutes asleep is how an unscored night can be stored: not a claim.
    sleepMin: (tst ?? 0) > 0 ? tst : null,
    sleepDebtMin: sleepDebtMin,
    strainToday: series['strain']?[today],
    strainLo: strainLo,
    strainHi: strainHi,
    illness: illness,
    restingHr: at('rhr'),
    maxHr: maxHr,
    score: score,
    readinessDay: anchor,
  );
}

/// The illness watch's verdict as the brief states it, for the [anchor] night
/// only: true when that night is red, false when it was really evaluated and is
/// not red, null (unknown) for another night, no entry, or an abstention.
bool? hsBriefIllness(Object? entry, {required String anchor}) {
  if (entry is! Map) return null;
  final state = entry['state'];
  if (state != 'green' && state != 'yellow' && state != 'red') return null;
  // The detector abstains (a baseline under 7 nights, constant or too tight)
  // with state 'green', no cusum and a note. Abstained is unknown, not "well".
  if (entry['note'] != null || entry['cusum'] is! num || !(entry['cusum'] as num).isFinite) return null;
  if (entry['date'] != anchor) return null;
  return state == 'red';
}

/// Whether a cross-day rollup was built for the [anchor] day. Its target and
/// debt are only that day's.
bool hsBriefCrossDayFresh(Object? builtForDay, {required String anchor}) => builtForDay == anchor;

/// The rollup reads its newest 90 stored days; a week more, for days stored
/// since it was built.
const int _kDebtDays = 97;

/// Sleep debt in minutes from the rollup's `sleep_debt` metric
/// (`value.debt_hours`). The metric always carries a descriptive `note`, so the
/// note says nothing: on abstention `debt_hours` is simply absent. A negative
/// gap (longer free nights are shorter than the usual night) is no debt: 0.
double? hsBriefSleepDebtMin(Object? envelope) {
  final v = envelope is Map ? envelope['value'] : null;
  final h = v is Map ? v['debt_hours'] : null;
  if (h is! num || !h.isFinite) return null;
  return h < 0 ? 0.0 : h * 60.0;
}

/// Today as the app itself calls it (`status.today_day` of the Today payload),
/// else the phone's local date: the two can differ around midnight, and every
/// other day here is counted from this one.
String hsBriefToday(Object? status, DateTime now) {
  final d = status is Map ? status['today_day'] : null;
  return d is String && dayLabelBefore(d, 0) != null ? d : dayLabelOf(now);
}

/// The strain target range from the rollup's `strain_coach` metric
/// (`value.target_min` / `target_max`), or null when it abstained or is not a
/// proper range. Both ends or neither.
({double lo, double hi})? hsBriefStrainRange(Object? strainCoach) {
  final v = strainCoach is Map ? strainCoach['value'] : null;
  final lo = v is Map ? v['target_min'] : null, hi = v is Map ? v['target_max'] : null;
  if (lo is! num || hi is! num || !lo.isFinite || !hi.isFinite || lo < 0 || hi > 21 || lo > hi) return null;
  return (lo: lo.toDouble(), hi: hi.toDouble());
}

typedef HsBriefRead = Future<HsBriefInputs?> Function(int nowSec);
typedef HsBriefSend = Future<void> Function(Map<String, Object> brief);

class HsReadinessBrief {
  HsReadinessBrief._();

  static const MethodChannel _channel = MethodChannel(kHsBriefChannelName);

  static int _lastSec = 0;
  static int _clearGen = 0;
  static HsBriefScore? _lastScore;
  static bool _again = false, _againForce = false;
  // What a request that arrived mid-run asked with (the latest of each).
  static int? _againNow;
  static HsBriefRead? _againRead;
  static HsBriefSend? _againSend;
  static Future<void>? _running;

  static void resetForTest() {
    _lastSec = 0;
    _clearGen = 0;
    _lastScore = null;
    _again = _againForce = false;
    _againNow = _againRead = _againSend = null;
    _running = null;
  }

  /// Called after a derive or sync. A [force] (a derive just finished, so there
  /// is something new) skips the one-a-minute throttle. Never throws, never
  /// waits.
  static void nudge({bool force = false}) => unawaited(refresh(force: force));

  /// Builds the brief from stored figures and hands it to the native cache.
  /// Throttled to [kHsBriefMinGapSec] unless [force]d; a failed attempt does not
  /// start the clock. A request that arrives while one is running is not
  /// dropped: it runs once more afterwards. Never throws.
  static Future<void> refresh({bool force = false, int? nowSec, HsBriefRead? read, HsBriefSend? send}) {
    final running = _running;
    if (running != null) {
      _again = true;
      if (force) _againForce = true;
      _againNow = nowSec ?? _againNow;
      _againRead = read ?? _againRead;
      _againSend = send ?? _againSend;
      return running;
    }
    Future<void>? f;
    // Cleared in the same turn the loop ends, so a request arriving after that
    // starts its own run and one arriving before it is picked up by the loop.
    f = _run(force, nowSec, read, send, () {
      if (identical(_running, f)) _running = null;
    });
    _running = f;
    return f;
  }

  static Future<void> _run(
    bool force,
    int? nowSec,
    HsBriefRead? read,
    HsBriefSend? send,
    void Function() clearRunning,
  ) async {
    try {
      var f = force;
      var now = nowSec, rd = read, sd = send;
      do {
        _again = false;
        _againForce = false;
        _againNow = _againRead = _againSend = null;
        await _once(f, now, rd, sd);
        f = _againForce;
        // The request that came in mid-run decides how the next run goes.
        now = _againNow ?? now;
        rd = _againRead ?? rd;
        sd = _againSend ?? sd;
      } while (_again);
    } finally {
      clearRunning();
    }
  }

  static Future<void> _once(bool force, int? nowSec, HsBriefRead? read, HsBriefSend? send) async {
    try {
      // A wipe in flight, or one that ran while this was reading or sending,
      // must not leave deleted figures in the cache.
      if (ResetGate.active) return;
      final resetGen = ResetGate.generation;
      final clearGen = _clearGen;
      bool moved() => ResetGate.changedSince(resetGen) || _clearGen != clearGen;
      final now = nowSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
      if (!force && _lastSec != 0 && now - _lastSec < kHsBriefMinGapSec && now >= _lastSec) return;
      final got = await (read ?? readStored)(now);
      if (got == null || moved()) return;
      // A read that failed is not a day without a score: today's stands.
      final day = dayLabelOf(DateTime.fromMillisecondsSinceEpoch(now * 1000));
      final score = got.score ?? (_lastScore?.day == day ? _lastScore : null);
      _lastScore = score;
      final brief = hsBuildReadinessBrief(
        nowSec: now,
        deriveVersion: kHsBriefDeriveVersion,
        recoveryPct: got.recovery,
        hrvMs: got.hrvMs,
        hrvDeltaPct: got.hrvDeltaPct,
        sleepMin: got.sleepMin,
        sleepDebtMin: got.sleepDebtMin,
        strainToday: got.strainToday,
        strainLo: got.strainLo,
        strainHi: got.strainHi,
        illnessWatch: got.illness,
        restingHr: got.restingHr,
        maxHrUsed: got.maxHr,
        score: score,
        readinessDay: got.readinessDay,
      );
      if (brief == null || moved()) return;
      await (send ?? _nativeSend)(brief);
      if (!moved()) _lastSec = now;
    } catch (_) {
      // Best effort: the next derive tries again.
    }
  }

  /// "Delete everything": the cached brief goes too. Waits for a refresh in
  /// flight (which will not write: it sees the bumped generation), then clears.
  /// Never throws.
  static Future<void> clear() async {
    try {
      _clearGen++;
      _lastScore = null;
      _lastSec = 0;
      _again = _againForce = false;
      final running = _running;
      if (running != null) {
        try {
          await running;
        } catch (_) {}
      }
      await _channel.invokeMethod<void>('clear');
    } catch (_) {}
  }

  static Future<void> _nativeSend(Map<String, Object> brief) =>
      _channel.invokeMethod<void>('write', brief);

  /// The app's stored rows only: nothing is derived or recomputed here.
  @visibleForTesting
  static Future<HsBriefInputs?> readStored(int nowSec) async {
    final now = DateTime.fromMillisecondsSinceEpoch(nowSec * 1000);
    final repo = hsRepository;
    // Before the app's repository exists (a cold start) nothing can be judged:
    // keep whatever brief is already cached rather than replace it with less.
    if (repo == null) return null;
    double? lo, hi, debtMin;
    bool? illness;
    var settled = false;
    var anchor = dayLabelBefore(hsBriefToday(null, now), 1)!;
    Map<String, dynamic> td;
    try {
      td = await repo.getToday();
    } catch (_) {
      // Cannot tell what is settled: keep the cached brief rather than guess.
      return null;
    }
    final today = hsBriefToday(td['status'], now);
    final from = dayLabelBefore(today, 40)!;
    // A WHOOP export's days never leave the app (D3), and Run and Gym are
    // outside it. Not caught here: unknown means no new brief, not a leak.
    final whoopDays = await LocalDb.whoopImportedDayIds();
    final series = <String, Map<String, double>>{};
    for (final key in const ['readiness', 'rmssd', 'rhr', 'tst_min', 'strain']) {
      series[key] = {
        for (final r in await LocalDb.metricSeries(key, from: from, measuredOnly: key == 'rmssd'))
          if (r['date'] is String && r['value'] is num && !whoopDays.contains(r['date'])) r['date'] as String: (r['value'] as num).toDouble(),
      };
    }
    try {
      // Today's own night is served only once it has settled (a partial night
      // is not this morning's score), and readiness is the pinned morning
      // headline the Today screen shows.
      final status = td['status'];
      settled = status is Map && status['overnight_state'] == 'ready';
      anchor = hsBriefAnchor(today: today, yesterday: dayLabelBefore(today, 1)!, settled: settled);
      final daily = td['daily'];
      final pinned = daily is Map && daily['readiness'] is Map ? (daily['readiness'] as Map)['value'] : null;
      if (settled && pinned is num && !whoopDays.contains(today)) series['readiness']![today] = pinned.toDouble();
      // Everything cross-day comes from ONE read of the rollup, so its day, its
      // target, its debt and its illness verdict cannot belong to different builds.
      Map? ins;
      try {
        ins = await repo.getInsights();
      } catch (_) {}
      // Its verdicts are about the anchor night: an imported one's stay here.
      if (ins != null && !whoopDays.contains(anchor)) {
        illness = hsBriefIllness(ins['illness'], anchor: anchor);
        if (hsBriefCrossDayFresh(ins['built_for_day'], anchor: anchor)) {
          final r = hsBriefStrainRange(ins['strain_coach']);
          if (r != null) {
            lo = r.lo;
            hi = r.hi;
          }
          // Made from the nights of the last 90 stored days, imported ones too.
          final window = await LocalDb.recentDayResultsMeta(_kDebtDays);
          if (!window.any((d) => whoopDays.contains(d['day_id']))) {
            debtMin = hsBriefSleepDebtMin(ins['sleep_debt']);
          }
        }
      }
    } catch (_) {
      // Cannot tell what is settled: keep the cached brief rather than guess.
      return null;
    }
    return hsBriefInputsFromSeries(
      series,
      today: today,
      anchor: anchor,
      strainLo: lo,
      strainHi: hi,
      sleepDebtMin: debtMin,
      illness: illness,
      maxHr: await _maxHr(),
      score: await readScore(repo),
    );
  }

  /// Null when anything it needs could not be read: absent, never a guess.
  static Future<double?> _maxHr() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString('local_profile_json');
      if (raw == null) return null;
      return hsBriefMaxHr(
        (jsonDecode(raw) as Map).cast<String, dynamic>(),
        observedCeilingBpm: (await LocalDb.observedHrCeiling())?.bpm,
      );
    } catch (_) {
      return null;
    }
  }

  /// The score the hub is sent, so every app shows one number. Days that are a
  /// WHOOP export's stay out of it: they never leave the app (D3).
  @visibleForTesting
  static Future<HsBriefScore?> readScore(LocalRepository repo) async {
    try {
      final day = dayLabelOf(DateTime.now());
      final series = await hsServerProgressSeries(repo);
      return hsBriefScoreOf(series, day: day, dayAfterRead: dayLabelOf(DateTime.now()));
    } catch (_) {
      return null;
    }
  }
}
