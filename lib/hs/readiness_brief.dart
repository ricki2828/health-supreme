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

import 'package:flutter/services.dart';

import '../compute/derivation_engine.dart' show kAlgoVersion;
import '../data/day_label.dart';
import '../data/db.dart';
import '../sync/reset_gate.dart';
import 'start.dart' show hsRepository;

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
}) {
  if (nowSec < 1000000000 || nowSec > 4000000000 || deriveVersion < 0) return null;
  bool fin(double? x) => x != null && x.isFinite;
  int? whole(double? x, int lo, int hi) {
    if (!fin(x)) return null;
    final r = x!.round();
    return r < lo || r > hi ? null : r;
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
  return out;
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
    i('derive_version', 0, 1 << 30, required: true);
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

/// The stored figures a brief is made from. Absent is null.
class HsBriefInputs {
  const HsBriefInputs({
    this.recovery,
    this.hrvMs,
    this.hrvDeltaPct,
    this.sleepMin,
    this.strainToday,
    this.strainLo,
    this.strainHi,
    this.illness,
    this.restingHr,
  });

  final double? recovery, hrvMs, hrvDeltaPct, sleepMin, strainToday, strainLo, strainHi, restingHr;
  final bool? illness;
}

/// Figures from `metric_series` rows ([series]: key to date to value). Only
/// today's and yesterday's rows count as "latest"; strain is today's alone. HRV
/// against usual needs [_kUsualMinNights] earlier nights.
HsBriefInputs hsBriefInputsFromSeries(
  Map<String, Map<String, double>> series, {
  required String today,
  required String yesterday,
  double? strainLo,
  double? strainHi,
  bool? illness,
}) {
  double? latest(String key) => series[key]?[today] ?? series[key]?[yesterday];
  double? usualDelta(double? now) {
    final m = series['rmssd'];
    if (now == null || m == null) return null;
    // The nights before the one being compared, whichever of today/yesterday that is.
    final at = m[today] != null ? today : yesterday;
    final before = [for (final d in m.keys) if (d.compareTo(at) < 0) d]..sort();
    final from = before.length > _kUsualWindow ? before.length - _kUsualWindow : 0;
    final vals = [for (final d in before.sublist(from)) m[d]!]..sort();
    if (vals.length < _kUsualMinNights) return null;
    final mid = vals.length ~/ 2;
    final median = vals.length.isOdd ? vals[mid] : (vals[mid - 1] + vals[mid]) / 2;
    if (!median.isFinite || median <= 0) return null;
    return (now - median) / median * 100;
  }

  final hrv = latest('rmssd');
  return HsBriefInputs(
    recovery: latest('readiness'),
    hrvMs: hrv,
    hrvDeltaPct: usualDelta(hrv),
    sleepMin: latest('tst_min'),
    strainToday: series['strain']?[today],
    strainLo: strainLo,
    strainHi: strainHi,
    illness: illness,
    restingHr: latest('rhr'),
  );
}

typedef HsBriefRead = Future<HsBriefInputs?> Function(int nowSec);
typedef HsBriefSend = Future<void> Function(Map<String, Object> brief);

class HsReadinessBrief {
  HsReadinessBrief._();

  static const MethodChannel _channel = MethodChannel(kHsBriefChannelName);

  static int _lastSec = 0;
  static int _clearGen = 0;
  static Future<void>? _running;

  static void resetForTest() {
    _lastSec = 0;
    _clearGen = 0;
    _running = null;
  }

  /// Called after a derive or sync. Cheap when called again within a minute.
  /// Never throws, never waits.
  static void nudge() => unawaited(refresh());

  /// Builds the brief from stored figures and hands it to the native cache.
  /// Throttled to [kHsBriefMinGapSec]; a failed attempt does not start the
  /// clock. Never throws.
  static Future<void> refresh({int? nowSec, HsBriefRead? read, HsBriefSend? send}) {
    final running = _running;
    if (running != null) return running;
    final f = _once(nowSec, read, send);
    _running = f;
    // Cleared after the assignment above, even when _once finished at once.
    unawaited(f.whenComplete(() {
      if (identical(_running, f)) _running = null;
    }));
    return f;
  }

  static Future<void> _once(int? nowSec, HsBriefRead? read, HsBriefSend? send) async {
    try {
      // A wipe in flight, or one that ran while this was reading or sending,
      // must not leave deleted figures in the cache.
      if (ResetGate.active) return;
      final resetGen = ResetGate.generation;
      final clearGen = _clearGen;
      bool moved() => ResetGate.changedSince(resetGen) || _clearGen != clearGen;
      final now = nowSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
      if (_lastSec != 0 && now - _lastSec < kHsBriefMinGapSec && now >= _lastSec) return;
      final got = await (read ?? _readStored)(now);
      if (got == null || moved()) return;
      final brief = hsBuildReadinessBrief(
        nowSec: now,
        deriveVersion: kHsBriefDeriveVersion,
        recoveryPct: got.recovery,
        hrvMs: got.hrvMs,
        hrvDeltaPct: got.hrvDeltaPct,
        sleepMin: got.sleepMin,
        strainToday: got.strainToday,
        strainLo: got.strainLo,
        strainHi: got.strainHi,
        illnessWatch: got.illness,
        restingHr: got.restingHr,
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
      _lastSec = 0;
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
  static Future<HsBriefInputs?> _readStored(int nowSec) async {
    final now = DateTime.fromMillisecondsSinceEpoch(nowSec * 1000);
    final today = dayLabelOf(now);
    final yesterday = dayLabelBefore(today, 1)!;
    final from = dayLabelBefore(today, 40)!;
    final series = <String, Map<String, double>>{};
    for (final key in const ['readiness', 'rmssd', 'rhr', 'tst_min', 'strain']) {
      series[key] = {
        for (final r in await LocalDb.metricSeries(key, from: from, measuredOnly: key == 'rmssd'))
          if (r['date'] is String && r['value'] is num) r['date'] as String: (r['value'] as num).toDouble(),
      };
    }
    double? lo, hi;
    bool? illness;
    var settled = false;
    final repo = hsRepository;
    if (repo != null) {
      try {
        final td = await repo.getToday();
        // Today's own night is served only once it has settled (a partial night
        // is not this morning's score), and readiness is the pinned morning
        // headline the Today screen shows.
        final status = td['status'];
        settled = status is Map && status['overnight_state'] == 'ready';
        final daily = td['daily'];
        final pinned = daily is Map && daily['readiness'] is Map ? (daily['readiness'] as Map)['value'] : null;
        if (settled && pinned is num) series['readiness']![today] = pinned.toDouble();
        final t = td['coach'];
        final target = t is Map ? t['strain_target'] : null;
        if (target is Map && target['low'] is num && target['high'] is num) {
          lo = (target['low'] as num).toDouble();
          hi = (target['high'] as num).toDouble();
        }
      } catch (_) {}
      try {
        // The overnight watch's own flag for the latest day it has a row for;
        // no row for either day means unknown, never false.
        final recent = (await repo.getInsights())['recent'];
        if (recent is List) {
          for (final day in [today, yesterday]) {
            final row = recent.whereType<Map>().where((r) => r['date'] == day).firstOrNull;
            if (row != null && row['illness'] is bool) {
              illness = row['illness'] as bool;
              break;
            }
          }
        }
      } catch (_) {}
    }
    if (!settled) {
      // Fail closed: an unsettled (or unreadable) night is not served as today's.
      for (final k in const ['readiness', 'rmssd', 'rhr', 'tst_min']) {
        series[k]!.remove(today);
      }
    }
    return hsBriefInputsFromSeries(series, today: today, yesterday: yesterday, strainLo: lo, strainHi: hi, illness: illness);
  }
}
