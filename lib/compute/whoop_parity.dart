// whoop_parity.dart — principled, hardware-neutral physiological estimators
// aligning sleep windowing, nocturnal WASO, SWS-weighted RHR, and NREM HRV
// across band generations (gen4 + gen5/MG).
//
// Pure & isolate-safe: zero DB, IO, or Flutter dependencies.
//
// Every heuristic here is grounded in human sleep/autonomic physiology rather
// than person-specific offsets:
//   1. Symmetric sleep boundary refinement:
//      - When the band's own sleep-state channel (`band_sleep_state`, gen5/MG)
//        covers >=80% of the auto window, find the main contiguous/bridged
//        SLEEP (`== 2`) block (bridging mid-night awakenings <=45 min while
//        dropping disconnected evening couch dozes and pre-bed/post-wake
//        stillness).
//      - When `band_sleep_state` is absent (gen4 / legacy), apply a universal
//        HR + 5-s median wrist-angle settling trim to remove elevated-HR
//        evening couch stillness and morning lie-in tails.
//   2. Late-night live-sync unfinished-sleep guard:
//      - An evening sleep block that ends within 15 min of the record tail
//        (>=20:00 local, onset >=18:00 local, span <5 h, !recordContinues) is
//        an in-progress overnight sleep truncated by a pre-midnight BLE sync,
//        not a completed main sleep for the evening calendar day.
//   3. Universal 5-s median 5° z-angle WASO refinement:
//      - `cardioStager`'s motion threshold + Webster rescoring has 29–52% wake
//        specificity and erases genuine nocturnal awakenings. Refining 30-s
//        observed epochs with 5-s median-filtered wrist z-angle changes >=5°
//        (adapting the 5° arm-angle criterion of van Hees et al. 2015, PLoS
//        ONE to 30-s epochs) — plus band awake/up (`0`/`3`) when present —
//        restores physiological WASO & efficiency while preserving
//        single-source accounting and unobserved gaps.
//   4. SWS-circadian-weighted nocturnal RHR:
//      - Replaces the lowest-30-min nadir (`low30Mean`, an extreme-order
//        statistic biased ~7 bpm below sleeping physiology and blind to
//        early-night cardiac stress) with an exponentially front-loaded
//        asleep-HR average (`w(t) = exp(-k * frac)`, k = 2.5, τ ≈ 40% of the
//        night matching human SWS cycles 1–2). Exact identity on constant HR
//        (zero artificial offset).

import 'dart:math' as math;

import 'package:openstrap_analytics/onehz.dart' as ana;

/// Maximum non-SLEEP gap (seconds) bridged between any `band_sleep_state == 2`
/// runs when assembling a contiguous sleep cluster (suppresses short
/// disconnected evening couch dozes separated by >45 min).
const int kBandSleepMaxBridgeSec = 45 * 60;

/// Minimum cumulative `band_sleep_state == 2` seconds for a secondary sleep
/// cluster to be considered a substantial sleep block (e.g. first or second
/// half of a night split by a long 45–120 min awakening) rather than a short
/// evening doze or morning snooze.
const int kBandSleepSubstantialGroupSec = 60 * 60;

/// Maximum awakening gap (seconds) bridged between two substantial
/// (`>= kBandSleepSubstantialGroupSec`) overnight sleep clusters so long
/// mid-night awakenings (insomnia, infant waking, bathroom breaks) never drop
/// half the night's sleep.
const int kBandSleepBiphasicBridgeSec = 120 * 60;

/// Minimum continuous `band_sleep_state == 2` run (seconds) counted toward a
/// sleep block (suppresses brief transient glitches).
const int kBandSleepMinRunSec = 120;

/// Minimum fraction of the auto window that must carry a known
/// `band_sleep_state` (0..3) before band-envelope boundary refinement runs.
const double kBandSleepMinCoverage = 0.80;

/// Minimum wall-clock span (seconds) required for a refined main sleep window.
const int kMinRefinedSleepSpanSec = 3 * 3600;

/// Minimum cumulative `band_sleep_state == 2` seconds inside the refined main
/// block so a mostly-awake window cannot be selected.
const int kMinRefinedBandSleepSec = 150 * 60;

/// Exponential circadian SWS weighting constant (`w(frac) = exp(-k * frac)`)
/// for nocturnal resting heart rate. `k = 2.5` corresponds to a decay constant
/// `τ = 0.40` of the sleep period (~2.8–3.0 h for a 7 h night), matching the
/// physiological concentration of human Slow-Wave Sleep in cycles 1–2.
const double kSwsRhrDecayK = 2.5;

/// Van Hees 5-s median-filtered wrist z-angle change threshold (degrees) for
/// nocturnal wake epochs (30 s).
const double kWasoAngleThreshDeg = 5.0;

/// Maximum distance (seconds) from `dataEnd` for an evening sleep block to be
/// recognized as an in-progress live-sync sleep truncated before midnight.
const int kUnfinishedEveningTailSec = 15 * 60;

/// Returns whether a detected auto sleep ending near [dataEnd] in the late
/// evening is an in-progress overnight sleep truncated by a pre-midnight sync
/// (rather than a completed daytime/evening sleep).
///
/// Never fires when [recordContinues] is true (next day's data is already on
/// disk and `segmentSleep`'s own continuation logic handles the midnight cut).
bool isUnfinishedEveningSleep({
  required int onsetSec,
  required int offsetSec,
  required int dataEndSec,
  required bool recordContinues,
  required int Function(int epochSec) tzOffsetAt,
}) {
  if (recordContinues) return false;
  if (offsetSec <= onsetSec) return false;
  if (dataEndSec - offsetSec > kUnfinishedEveningTailSec) return false;
  final spanSec = offsetSec - onsetSec;
  // A long >=5 h block ending late evening could be an unusual shift-work rest;
  // pre-midnight live-sync splits are partial evening prefixes (<5 h).
  if (spanSec >= 5 * 3600) return false;
  int localHour(int ts) {
    final s = ((ts + tzOffsetAt(ts)) % 86400 + 86400) % 86400;
    return s ~/ 3600;
  }

  final onH = localHour(onsetSec);
  final offH = localHour(offsetSec);
  return onH >= 18 && offH >= 20;
}

/// Finds the main contiguous/bridged `band_sleep_state == 2` block inside
/// `[onsetSec, offsetSec)`.
///
/// [tsSec] and [bandSleepState] are parallel 1 Hz arrays covering at least the
/// search slice. Returns `null` when `band_sleep_state` coverage is below
/// [kBandSleepMinCoverage] (e.g., gen4 / legacy rows) or no qualifying main
/// sleep block exists.
({int onsetSec, int offsetSec})? bandMainSleepBounds({
  required List<int> tsSec,
  required List<int> bandSleepState,
  required int onsetSec,
  required int offsetSec,
  int maxGapSec = kBandSleepMaxBridgeSec,
  int minRunSec = kBandSleepMinRunSec,
}) {
  final total = offsetSec - onsetSec;
  if (total < kMinRefinedSleepSpanSec) return null;
  if (bandSleepState.length != tsSec.length || tsSec.isEmpty) return null;

  var known = 0;
  final runs = <(int start, int end)>[];
  int? runStart;
  int? runEnd;

  for (var i = 0; i < tsSec.length; i++) {
    final t = tsSec[i];
    if (t < onsetSec) continue;
    if (t >= offsetSec) break;
    final st = bandSleepState[i];
    if (st >= 0 && st <= 3) known++;
    if (st == 2) {
      if (runStart == null) {
        runStart = t;
        runEnd = t + 1;
      } else if (t - runEnd! <= 5) {
        runEnd = t + 1;
      } else {
        if (runEnd - runStart >= minRunSec) runs.add((runStart, runEnd));
        runStart = t;
        runEnd = t + 1;
      }
    } else if (runStart != null) {
      if (runEnd! - runStart >= minRunSec) runs.add((runStart, runEnd));
      runStart = null;
      runEnd = null;
    }
  }
  if (runStart != null && runEnd! - runStart >= minRunSec) {
    runs.add((runStart, runEnd));
  }
  if (runs.isEmpty || known < total * kBandSleepMinCoverage) return null;

  final groups = <(int start, int end, int sleepSec)>[];
  for (final r in runs) {
    if (groups.isEmpty || r.$1 - groups.last.$2 > maxGapSec) {
      groups.add((r.$1, r.$2, r.$2 - r.$1));
    } else {
      final prev = groups.last;
      groups[groups.length - 1] = (prev.$1, r.$2, prev.$3 + (r.$2 - r.$1));
    }
  }
  // Find the anchor group with the largest cumulative sleep, then expand
  // outward to retain any adjacent substantial sleep block (>=60 min sleep)
  // separated by a long mid-night awakening (<=120 min). Disconnected small
  // fragments (<60 min sleep separated by >45 min, such as an evening couch
  // doze or post-wake snooze) stay dropped.
  var bestIdx = 0;
  for (var i = 1; i < groups.length; i++) {
    if (groups[i].$3 > groups[bestIdx].$3) bestIdx = i;
  }
  var loIdx = bestIdx;
  var hiIdx = bestIdx;
  var totalSleepSec = groups[bestIdx].$3;
  while (loIdx > 0) {
    final prev = groups[loIdx - 1];
    final cur = groups[loIdx];
    if (prev.$3 >= kBandSleepSubstantialGroupSec &&
        cur.$1 - prev.$2 <= kBandSleepBiphasicBridgeSec) {
      loIdx--;
      totalSleepSec += prev.$3;
    } else {
      break;
    }
  }
  while (hiIdx + 1 < groups.length) {
    final cur = groups[hiIdx];
    final next = groups[hiIdx + 1];
    if (next.$3 >= kBandSleepSubstantialGroupSec &&
        next.$1 - cur.$2 <= kBandSleepBiphasicBridgeSec) {
      hiIdx++;
      totalSleepSec += next.$3;
    } else {
      break;
    }
  }
  final mergedStart = groups[loIdx].$1;
  final mergedEnd = groups[hiIdx].$2;
  if (mergedEnd - mergedStart < kMinRefinedSleepSpanSec ||
      totalSleepSec < kMinRefinedBandSleepSec) {
    return null;
  }
  return (onsetSec: mergedStart, offsetSec: mergedEnd);
}

/// Universal (gen4 + gen5) HR + 5-s median wrist-angle boundary trimmer used
/// when `band_sleep_state` is absent.
///
/// Trims leading evening couch stillness and trailing morning lie-in where
/// 1-min mean HR remains elevated (`> coreMed + 5 bpm`) or wrist orientation
/// changes by `>= 5°`. Preserves clean settled windows verbatim (no-op when
/// already settled at the edges) and never shrinks below
/// [kMinRefinedSleepSpanSec].
({int onsetSec, int offsetSec}) hrMotionTrimBounds({
  required List<int> tsSec,
  required List<int> hr,
  required List<ana.AccelSample> accel,
  required int onsetSec,
  required int offsetSec,
}) {
  final n = offsetSec - onsetSec;
  if (n < 4 * 3600 || tsSec.isEmpty) {
    return (onsetSec: onsetSec, offsetSec: offsetSec);
  }

  // Core-night median HR from the middle 50% of the window.
  final coreStart = onsetSec + n ~/ 4;
  final coreEnd = offsetSec - n ~/ 4;
  final coreHrs = <double>[];
  for (var i = 0; i < tsSec.length; i++) {
    final t = tsSec[i];
    if (t < coreStart) continue;
    if (t >= coreEnd) break;
    if (hr[i] > 0) coreHrs.add(hr[i].toDouble());
  }
  final coreMed = _median(coreHrs);
  if (coreMed == null) {
    return (onsetSec: onsetSec, offsetSec: offsetSec);
  }

  final nMin = n ~/ 60;
  if (nMin < 24) return (onsetSec: onsetSec, offsetSec: offsetSec);

  // Dense per-second z-angle inside [onsetSec, offsetSec) for 5-s median.
  final ang = List<double>.filled(n, double.nan);
  final hrSums = List<double>.filled(nMin, 0);
  final hrCnts = List<int>.filled(nMin, 0);
  for (var i = 0; i < tsSec.length; i++) {
    final off = tsSec[i] - onsetSec;
    if (off < 0) continue;
    if (off >= n) break;
    final m = off ~/ 60;
    if (m < nMin && hr[i] > 0) {
      hrSums[m] += hr[i];
      hrCnts[m]++;
    }
    if (i < accel.length && accel[i].valid) {
      ang[off] = ana.zAngle(accel[i].x, accel[i].y, accel[i].z);
    }
  }

  final medAng = _rollingMedian5(ang);
  final minMove = List<bool>.filled(nMin, false);
  for (var s = 5; s < n; s++) {
    final m = s ~/ 60;
    if (m >= nMin) break;
    final a = medAng[s];
    final b = medAng[s - 5];
    if (!a.isNaN && !b.isNaN && (a - b).abs() >= kWasoAngleThreshDeg) {
      minMove[m] = true;
    }
  }

  final minHr = List<double?>.filled(nMin, null);
  for (var m = 0; m < nMin; m++) {
    if (hrCnts[m] >= 10) minHr[m] = hrSums[m] / hrCnts[m];
  }

  bool minuteSettled(int k) =>
      minHr[k] != null && minHr[k]! <= coreMed + 5.0 && !minMove[k];

  bool settledAt(int m) {
    if (m + 10 > nMin) return false;
    var okHr = 0;
    var mv = 0;
    for (var k = m; k < m + 10; k++) {
      final h = minHr[k];
      if (h != null && h <= coreMed + 5.0) okHr++;
      if (minMove[k]) mv++;
    }
    return okHr >= 8 && mv <= 2;
  }

  var newOnMin = 0;
  for (var m = 0; m < nMin ~/ 2; m++) {
    if (minuteSettled(m) && settledAt(m)) {
      newOnMin = m;
      break;
    }
  }
  var newOffMin = nMin;
  for (var m = nMin - 10; m > nMin ~/ 2; m--) {
    if (minuteSettled(m + 9) && settledAt(m)) {
      newOffMin = m + 10;
      break;
    }
  }

  final newOn = onsetSec + newOnMin * 60;
  final newOff = newOffMin == nMin ? offsetSec : onsetSec + newOffMin * 60;
  if (newOff - newOn < kMinRefinedSleepSpanSec) {
    return (onsetSec: onsetSec, offsetSec: offsetSec);
  }
  return (onsetSec: newOn, offsetSec: newOff);
}

/// Returns a copy of [seg] with [bandOffsetTrimSec] set, preserving all other
/// fields verbatim. Used when re-staging a refined auto window via
/// `forcedWindow` (which does not run analytics' internal `band_offset.dart`).
ana.SleepSegmentation withBandOffsetTrim(
  ana.SleepSegmentation seg,
  int? bandOffsetTrimSec,
) {
  if (seg.bandOffsetTrimSec == bandOffsetTrimSec) return seg;
  return ana.SleepSegmentation(
    window: seg.window,
    stages: seg.stages,
    stages4: seg.stages4,
    tstSec: seg.tstSec,
    wasoSec: seg.wasoSec,
    inBedSec: seg.inBedSec,
    unobservedSec: seg.unobservedSec,
    efficiencyPct: seg.efficiencyPct,
    nremSec: seg.nremSec,
    lightSec: seg.lightSec,
    deepSec: seg.deepSec,
    remSec: seg.remSec,
    wakeSec: seg.wakeSec,
    sustainedAwakenings: seg.sustainedAwakenings,
    longestSleepRunSec: seg.longestSleepRunSec,
    confidence: seg.confidence,
    absenceReason: seg.absenceReason,
    bandOffsetTrimSec: bandOffsetTrimSec,
  );
}

/// Refines [seg]'s per-second wake/sleep labels inside its window using
/// 5-second median-filtered wrist z-angle changes (`>= 5°` per 30-s epoch,
/// van Hees et al. 2015) plus optional `band_sleep_state` awake/up (`0`/`3`).
///
/// Recomputes every accounting field strictly from the refined `stages4` to
/// maintain single-source consistency, never re-labels `'unobserved'` seconds,
/// and returns [seg] unchanged if refinement would eliminate all sleep.
ana.SleepSegmentation refineSleepStagesWaso(
  ana.SleepSegmentation seg, {
  required List<int> tsSec,
  required List<ana.AccelSample> accel,
  List<int> bandSleepState = const [],
}) {
  if (!seg.present || seg.window == null || seg.stages4.isEmpty) return seg;
  final onsetMs = seg.window!.onsetMs;
  final offsetMs = seg.window!.offsetMs;
  if (onsetMs == null || offsetMs == null) return seg;
  final onsetSec = onsetMs ~/ 1000;
  final offsetSec = offsetMs ~/ 1000;
  final n = seg.stages4.length;
  if (n <= 0 || offsetSec <= onsetSec) return seg;

  final hasBand = bandSleepState.length == tsSec.length;
  final ang = List<double>.filled(n, double.nan);
  final band = List<int>.filled(n, -1);
  for (var i = 0; i < tsSec.length; i++) {
    final off = tsSec[i] - onsetSec;
    if (off < 0) continue;
    if (off >= n) break;
    if (i < accel.length && accel[i].valid) {
      ang[off] = ana.zAngle(accel[i].x, accel[i].y, accel[i].z);
    }
    if (hasBand) band[off] = bandSleepState[i];
  }

  final medAng = _rollingMedian5(ang);
  final out4 = List<String>.from(seg.stages4);
  var changed = false;

  for (var ep = 0; ep < n; ep += 30) {
    final epEnd = math.min(n, ep + 30);
    var obs = 0;
    var bandWake = 0;
    var maxDa = 0.0;
    for (var s = ep; s < epEnd; s++) {
      if (out4[s] == 'unobserved') continue;
      obs++;
      final st = band[s];
      if (st == 0 || st == 3) bandWake++;
      if (s >= 5) {
        final a = medAng[s];
        final b = medAng[s - 5];
        if (!a.isNaN && !b.isNaN) {
          final da = (a - b).abs();
          if (da > maxDa) maxDa = da;
        }
      }
    }
    if (obs < 15) continue;
    final isWake = maxDa >= kWasoAngleThreshDeg || bandWake * 2 >= obs;
    if (isWake) {
      for (var s = ep; s < epEnd; s++) {
        if (out4[s] != 'unobserved' && out4[s] != 'wake') {
          out4[s] = 'wake';
          changed = true;
        }
      }
    }
  }

  // Same floor as below, for a night already staged almost all awake: with
  // nothing left to refine it used to be published as a few minutes of sleep.
  if (!changed) {
    return n >= kMinRefinedSleepSpanSec && (seg.tstSec ?? 0) < 1800
        ? ana.SleepSegmentation.unobservedWindow('wake_dominated_window')
        : seg;
  }

  // Recompute single-source accounting strictly from out4.
  var tstSec = 0;
  var lightSec = 0;
  var deepSec = 0;
  var remSec = 0;
  var wakeSec = 0;
  var unobservedSec = 0;
  var firstAsleep = -1;
  var lastAsleep = -1;

  final out3 = List<ana.SleepStage>.filled(n, ana.SleepStage.wake);
  for (var i = 0; i < n; i++) {
    switch (out4[i]) {
      case 'unobserved':
        unobservedSec++;
        out3[i] = ana.SleepStage.wake; // legacy lossy view matches segment.dart
      case 'wake':
        wakeSec++;
        out3[i] = ana.SleepStage.wake;
      case 'light':
        lightSec++;
        tstSec++;
        if (firstAsleep < 0) firstAsleep = i;
        lastAsleep = i;
        out3[i] = ana.SleepStage.nrem;
      case 'deep':
        deepSec++;
        tstSec++;
        if (firstAsleep < 0) firstAsleep = i;
        lastAsleep = i;
        out3[i] = ana.SleepStage.nrem;
      case 'rem':
        remSec++;
        tstSec++;
        if (firstAsleep < 0) firstAsleep = i;
        lastAsleep = i;
        out3[i] = ana.SleepStage.rem;
      default:
        // Any legacy 'nrem' label counts as light NREM.
        lightSec++;
        tstSec++;
        if (firstAsleep < 0) firstAsleep = i;
        lastAsleep = i;
        out3[i] = ana.SleepStage.nrem;
    }
  }

  // Re-validate automatic sleep qualification after wake refinement (P1.8):
  // if wake evidence eliminates sleep (or leaves under 30 min of sleep on a
  // qualifying >=3 h window), return an explicit absent result with reason
  // rather than reverting to contradictory unrefined sleep.
  if (tstSec == 0 || (n >= kMinRefinedSleepSpanSec && tstSec < 1800)) {
    return ana.SleepSegmentation.unobservedWindow('wake_dominated_window');
  }

  var wasoSec = 0;
  var sustainedAwakenings = 0;
  var wakeRun = 0;
  if (firstAsleep >= 0) {
    for (var i = firstAsleep; i <= lastAsleep; i++) {
      if (out4[i] == 'wake') {
        wasoSec++;
        wakeRun++;
      } else {
        if (wakeRun >= ana.kSustainedAwakeningSec) sustainedAwakenings++;
        wakeRun = 0;
      }
    }
    if (wakeRun >= ana.kSustainedAwakeningSec) sustainedAwakenings++;
  }

  var longestSleepRunSec = 0;
  var sleepRun = 0;
  for (var i = 0; i < n; i++) {
    final s = out4[i];
    if (s != 'wake' && s != 'unobserved') {
      sleepRun++;
      if (sleepRun > longestSleepRunSec) longestSleepRunSec = sleepRun;
    } else {
      sleepRun = 0;
    }
  }

  final observedSec = n - unobservedSec;
  final effPct = observedSec > 0 ? 100.0 * tstSec / observedSec : 0.0;

  return ana.SleepSegmentation(
    window: seg.window,
    stages: out3,
    stages4: out4,
    tstSec: tstSec,
    wasoSec: wasoSec,
    inBedSec: seg.inBedSec ?? n,
    unobservedSec: unobservedSec,
    efficiencyPct: effPct,
    nremSec: lightSec + deepSec,
    lightSec: lightSec,
    deepSec: deepSec,
    remSec: remSec,
    wakeSec: wakeSec,
    sustainedAwakenings: sustainedAwakenings,
    longestSleepRunSec: longestSleepRunSec,
    confidence: seg.confidence,
    absenceReason: seg.absenceReason,
    bandOffsetTrimSec: seg.bandOffsetTrimSec,
  );
}

/// Computes SWS-circadian-weighted nocturnal resting heart rate over valid
/// asleep seconds in `[onsetSec, offsetSec)`.
///
/// Weights each valid HR sample (`hr > 0`) at normalized sleep progress
/// `frac = (ts - onsetSec) / span` by `exp(-decayK * frac)`, matching human
/// Slow-Wave Sleep concentration in the early sleep cycles. When [hypnoStages]
/// is non-empty, strictly requires samples to fall inside `[0, hypnoStages.length)`
/// with an asleep stage (`!= 'wake'` and `!= 'unobserved'`) — never falling
/// back to awake or unobserved heart rate.
///
/// Exact identity on constant HR (zero hardcoded offset). Returns `null` if no
/// valid asleep HR samples exist.
double? swsWeightedNocturnalRhr({
  required List<int> sleepTsSec,
  required List<int> sleepHr,
  required int onsetSec,
  required int offsetSec,
  List<String> hypnoStages = const [],
  double decayK = kSwsRhrDecayK,
}) {
  final span = offsetSec - onsetSec;
  if (span <= 0 || sleepTsSec.isEmpty || sleepHr.isEmpty) return null;
  final len = math.min(sleepTsSec.length, sleepHr.length);
  final hasStages = hypnoStages.isNotEmpty;

  var numSum = 0.0;
  var denSum = 0.0;
  for (var i = 0; i < len; i++) {
    final h = sleepHr[i];
    if (h <= 0) continue;
    final off = sleepTsSec[i] - onsetSec;
    if (off < 0 || off >= span) continue;
    if (hasStages) {
      if (off >= hypnoStages.length) continue;
      final st = hypnoStages[off];
      if (st == 'wake' || st == 'unobserved') continue;
    }
    final frac = off / span;
    final w = decayK == 0.0 ? 1.0 : math.exp(-decayK * frac);
    numSum += h * w;
    denSum += w;
  }
  return denSum > 0 ? numSum / denSum : null;
}

List<double> _rollingMedian5(List<double> xs) {
  final n = xs.length;
  final out = List<double>.filled(n, double.nan);
  final buf = <double>[];
  for (var i = 0; i < n; i++) {
    buf.clear();
    final lo = math.max(0, i - 2);
    final hi = math.min(n - 1, i + 2);
    for (var j = lo; j <= hi; j++) {
      final v = xs[j];
      if (!v.isNaN) buf.add(v);
    }
    if (buf.length >= 3) {
      buf.sort();
      out[i] = buf[buf.length ~/ 2];
    }
  }
  return out;
}

double? _median(List<double> xs) {
  if (xs.isEmpty) return null;
  final s = [...xs]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2.0;
}
