// strain_scale.dart — the ONE 0–21 strain scale across the app.
//
// Pure Dart: no Flutter, no DB, no I/O, isolate-safe.
//
// Minute load uses Banister's exponential heart-rate-reserve weighting:
//   f(x) = x * banisterY(x),  x = clamp((hr - restingHr) / (maxHr - restingHr), 0, 1)
//   banisterY(x) = 0.86 * exp(1.67 * x) for female, 0.64 * exp(1.92 * x) for male
// matching `StrainScorer.banisterY` / `banisterTrimp` in `openstrap_analytics`.
//
// Two rules distinguish this scale from the earlier one:
//   1. Active minutes (x >= 0.40 OR measured cadence >= 60 steps/min from the
//      credited step spans) count their full load f(x) with nothing subtracted
//      and are never offset by calm minutes. A long walk inside a calm day
//      therefore scores the same as the walk alone.
//   2. Every other valid minute nets f(x) - f(quiet) inside one block floored
//      at 0, so a truly still day stays 0.
//   3. Total load L = active + max(0, other) maps onto 0–21 via:
//        strain = min(21, 21 * ln(1 + L / 4) / ln(1 + 400 / 4))
//      (ref load 400, scale factor 4, denominator ln(101)).
//
// Abstain contract: missing or unusable resting HR, max HR ceiling, quiet
// waking level, or zero valid minutes always returns null — never 0.

import 'dart:math' as math;

/// Upper bound of the strain scale.
const double kStrainMax = 21.0;

/// Stored strain scale version (1 = pre-v145 ln(15) scale, 2 = recalibrated
/// ln(101) scale with active-minute cadence rule).
const int kStrainScaleVersion = 2;

/// Load scale divisor in `21 * ln(1 + L / 4) / ln(1 + 400 / 4)`.
const double kStrainLoadScale = 4.0;

/// Reference load mapped to [kStrainMax].
const double kStrainRefLoad = 400.0;

/// Heart-rate-reserve fraction at or above which a minute counts as active.
const double kStrainActiveHrr = 0.40;

/// Measured walking cadence (steps/min, from credited step spans) at or above
/// which a minute counts as active even below [kStrainActiveHrr].
const double kStrainActiveCadenceSpm = 60.0;

/// Old-scale log-compression parameters for one-to-one mapping:
///   old = 21 * ln(1 + 14 * net / 400) / ln(15)
const double _kOldLogBase = 15.0;
const double _kOldK = 14.0;

final double _kNewLogDenom = math.log(1.0 + kStrainRefLoad / kStrainLoadScale);
final double _kOldLogDenom = math.log(_kOldLogBase);

/// Banister exponential weighting factor `y(x)` for heart-rate-reserve share
/// [hrr] clamped to `[0, 1]`, matching `openstrap_analytics` (`banisterTrimp`).
double banisterY(double hrr, {required bool female}) {
  final x = hrr.clamp(0.0, 1.0);
  return female ? 0.86 * math.exp(1.67 * x) : 0.64 * math.exp(1.92 * x);
}

/// One minute's Banister load `f(x) = x * banisterY(x)` for [hrr] clamped to
/// `[0, 1]`.
double minuteStrainLoad(double hrr, {required bool female}) {
  final x = hrr.clamp(0.0, 1.0);
  return x * banisterY(x, female: female);
}

/// Map a non-negative strain load [load] onto `[0, 21]`.
///
/// Non-positive or non-finite load maps to `0.0` (never `-0.0`, never above 21).
double strainFromLoad(double load) {
  if (!load.isFinite || load <= 0.0) return 0.0;
  final s = kStrainMax * math.log(1.0 + load / kStrainLoadScale) / _kNewLogDenom;
  if (s >= kStrainMax) return kStrainMax;
  return s <= 0.0 ? 0.0 : s;
}

/// The load behind a figure on this scale: the inverse of [strainFromLoad].
double loadFromStrain(double strain) {
  if (!strain.isFinite || strain <= 0.0) return 0.0;
  if (strain >= kStrainMax) return kStrainRefLoad;
  return kStrainLoadScale *
      (math
              .pow(1.0 + kStrainRefLoad / kStrainLoadScale,
                  strain / kStrainMax)
              .toDouble() -
          1.0);
}

/// Load one minute of a lifting session adds on top of its heart-rate load.
///
/// Lifting keeps heart rate low, so heart rate alone reads it far too light.
/// Fitted so that a lifting session scores close to what WHOOP gives the same
/// session, on sessions of 10 minutes and more and checked on later ones the fit
/// had not seen. It counts minutes only: not weight, sets or rest.
const double kLiftLoadPerMinute = 1.0;

/// Shorter sessions add nothing (outside the fit, mostly opened by mistake).
const int kLiftMinSec = 10 * 60;

/// Only a session's first 90 minutes add load: a forgotten session must not.
const int kLiftMaxSec = 90 * 60;

/// The stretches of [sessions] (epoch seconds, finished lifting sessions) that
/// add load inside [fromSec]..[toSec], in order. Overlapping ones (two copies
/// of one session) count once.
List<List<int>> liftSpans(
  Iterable<({int start, int end})> sessions, {
  required int fromSec,
  required int toSec,
}) {
  final cut = <List<int>>[
    for (final s in sessions)
      if (s.end - s.start >= kLiftMinSec)
        [
          math.max(s.start, fromSec),
          math.min(math.min(s.end, s.start + kLiftMaxSec), toSec),
        ],
  ]
    ..removeWhere((s) => s[1] <= s[0])
    ..sort((a, b) => a[0].compareTo(b[0]));
  final out = <List<int>>[];
  for (final s in cut) {
    if (out.isNotEmpty && s[0] <= out.last[1]) {
      out.last[1] = math.max(out.last[1], s[1]);
    } else {
      out.add(s);
    }
  }
  return out;
}

/// Load the lifting in [spans] has added by [untilSec] (all of it when null).
double liftLoad(List<List<int>> spans, {int? untilSec}) {
  var sec = 0;
  for (final s in spans) {
    final end = untilSec == null ? s[1] : math.min(s[1], untilSec);
    if (end > s[0]) sec += end - s[0];
  }
  return sec / 60.0 * kLiftLoadPerMinute;
}

/// [strain] with the lifting in [spans] added. Null (nothing measured) stays
/// null: a session alone never makes a day's figure.
double? strainWithLifting(double? strain, List<List<int>> spans,
    {int? untilSec}) {
  if (strain == null) return null;
  final add = liftLoad(spans, untilSec: untilSec);
  return add <= 0.0 ? strain : strainFromLoad(loadFromStrain(strain) + add);
}

/// Map a figure on the old 0–21 strain scale (`21 * ln(1 + 14*net/400) / ln(15)`)
/// onto the new 0–21 strain scale (`21 * ln(1 + net/4) / ln(101)`).
///
/// Monotone on `[0, 21]`, maps `0 -> 0`, `21 -> 21`, never exceeds `21`.
double oldStrainToNew(double oldStrain) {
  if (!oldStrain.isFinite || oldStrain <= 0.0) return 0.0;
  if (oldStrain >= kStrainMax) return kStrainMax;
  final net = (kStrainRefLoad / _kOldK) *
      (math.pow(_kOldLogBase, oldStrain / kStrainMax).toDouble() - 1.0);
  return strainFromLoad(net);
}

/// Nullable variant of [oldStrainToNew]: null or non-finite input stays null
/// (never fabricated into 0).
double? mapOldStrainToNew(double? oldStrain) {
  if (oldStrain == null || !oldStrain.isFinite) return null;
  return oldStrainToNew(oldStrain);
}

/// Inverse of [oldStrainToNew]: map a figure on the new 0–21 strain scale back
/// to the equivalent value on the old 0–21 scale.
///
/// Used so consumers calibrated on the old scale (such as sleep need's strain
/// bonus) keep their exact behaviour when handed a new-scale strain figure.
double newStrainToOld(double newStrain) {
  if (!newStrain.isFinite || newStrain <= 0.0) return 0.0;
  if (newStrain >= kStrainMax) return kStrainMax;
  final load = kStrainLoadScale *
      (math
              .pow(
                1.0 + kStrainRefLoad / kStrainLoadScale,
                newStrain / kStrainMax,
              )
              .toDouble() -
          1.0);
  final s = kStrainMax *
      math.log(1.0 + _kOldK * load / kStrainRefLoad) /
      _kOldLogDenom;
  if (s >= kStrainMax) return kStrainMax;
  return s <= 0.0 ? 0.0 : s;
}

/// Nullable variant of [newStrainToOld]: null or non-finite input stays null.
double? mapNewStrainToOld(double? newStrain) {
  if (newStrain == null || !newStrain.isFinite) return null;
  return newStrainToOld(newStrain);
}

/// Decomposed strain load over a per-minute HR series.
class StrainLoad {
  /// Full Banister load summed across active minutes (HRR >= 0.40 or
  /// measured cadence >= 60 spm). Nothing subtracted, never offset.
  final double active;

  /// Signed net load across all other valid minutes (`sum(f(x) - f(quiet))`),
  /// before the zero floor is applied.
  final double other;

  /// Effective total load `active + max(0, other)`.
  final double total;

  /// Number of valid HR minutes scored.
  final int validMinutes;

  const StrainLoad({
    required this.active,
    required this.other,
    required this.total,
    required this.validMinutes,
  });
}

bool _anchorsValid(double? restingHr, double? maxHr, double? quietHrr) {
  if (restingHr == null || maxHr == null || quietHrr == null) return false;
  if (!restingHr.isFinite || !maxHr.isFinite || !quietHrr.isFinite) {
    return false;
  }
  // Same gate as the analytics package (`maxQuietHrr`): a level above the
  // exercise floor would subtract the day's own training away.
  if (restingHr <= 0.0 || maxHr <= restingHr) return false;
  if (quietHrr <= 0.0 || quietHrr > kStrainActiveHrr) return false;
  return true;
}

/// Compute decomposed strain load over [perMinuteHr], or null when any anchor
/// is missing/invalid or no valid minute exists.
///
/// [cadenceSpmPerMin], when provided, is minute-aligned to [perMinuteHr] (as
/// produced by `cadenceSpmForMinutes` from credited step spans). A null entry
/// means no pedometer covered that minute.
StrainLoad? strainLoadFromSeries(
  List<double> perMinuteHr, {
  required double? restingHr,
  required double? maxHr,
  required double? quietHrr,
  required bool female,
  List<double?>? cadenceSpmPerMin,
}) {
  if (perMinuteHr.isEmpty || !_anchorsValid(restingHr, maxHr, quietHrr)) {
    return null;
  }
  final rhr = restingHr!;
  final reserve = maxHr! - rhr;
  final quietLoad = minuteStrainLoad(quietHrr!, female: female);

  var active = 0.0;
  var other = 0.0;
  var valid = 0;

  for (var i = 0; i < perMinuteHr.length; i++) {
    final hr = perMinuteHr[i];
    if (!hr.isFinite || hr <= 0.0) continue;
    valid++;
    final x = ((hr - rhr) / reserve).clamp(0.0, 1.0);
    final m = minuteStrainLoad(x, female: female);
    final spm =
        (cadenceSpmPerMin != null && i < cadenceSpmPerMin.length)
            ? cadenceSpmPerMin[i]
            : null;
    final isActive = x >= kStrainActiveHrr ||
        (spm != null && spm.isFinite && spm >= kStrainActiveCadenceSpm);
    if (isActive) {
      active += m;
    } else {
      other += m - quietLoad;
    }
  }

  if (valid == 0) return null;
  final total = active + (other > 0.0 ? other : 0.0);
  return StrainLoad(
    active: active,
    other: other,
    total: total,
    validMinutes: valid,
  );
}

/// Headline 0–21 strain over [perMinuteHr], or null when any anchor is
/// missing/invalid or no valid minute exists.
double? strainScoreFromSeries(
  List<double> perMinuteHr, {
  required double? restingHr,
  required double? maxHr,
  required double? quietHrr,
  required bool female,
  List<double?>? cadenceSpmPerMin,
}) {
  final load = strainLoadFromSeries(
    perMinuteHr,
    restingHr: restingHr,
    maxHr: maxHr,
    quietHrr: quietHrr,
    female: female,
    cadenceSpmPerMin: cadenceSpmPerMin,
  );
  return load == null ? null : strainFromLoad(load.total);
}

/// Cumulative 0–21 strain curve, one entry per minute in [perMinuteHr], using
/// the exact arithmetic of [strainScoreFromSeries]. Its last element equals
/// [strainScoreFromSeries] over the same inputs.
///
/// Returns null when any anchor is missing/invalid or no valid minute exists.
List<double>? strainCurveFromSeries(
  List<double> perMinuteHr, {
  required double? restingHr,
  required double? maxHr,
  required double? quietHrr,
  required bool female,
  List<double?>? cadenceSpmPerMin,
}) {
  if (perMinuteHr.isEmpty || !_anchorsValid(restingHr, maxHr, quietHrr)) {
    return null;
  }
  final rhr = restingHr!;
  final reserve = maxHr! - rhr;
  final quietLoad = minuteStrainLoad(quietHrr!, female: female);

  var active = 0.0;
  var other = 0.0;
  var valid = 0;
  final out = <double>[];

  for (var i = 0; i < perMinuteHr.length; i++) {
    final hr = perMinuteHr[i];
    if (hr.isFinite && hr > 0.0) {
      valid++;
      final x = ((hr - rhr) / reserve).clamp(0.0, 1.0);
      final m = minuteStrainLoad(x, female: female);
      final spm =
          (cadenceSpmPerMin != null && i < cadenceSpmPerMin.length)
              ? cadenceSpmPerMin[i]
              : null;
      final isActive = x >= kStrainActiveHrr ||
          (spm != null && spm.isFinite && spm >= kStrainActiveCadenceSpm);
      if (isActive) {
        active += m;
      } else {
        other += m - quietLoad;
      }
    }
    final total = active + (other > 0.0 ? other : 0.0);
    out.add(strainFromLoad(total));
  }

  return valid == 0 ? null : out;
}
